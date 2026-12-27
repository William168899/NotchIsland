#!/bin/bash
# Exercise the packaged installer in an isolated home. No real jobs are loaded.
set -euo pipefail
cd "$(dirname "$0")/.."
release="${1:-Release}"
if (( $# > 2 )) || [[ $# == 2 && "${2:-}" != --notarized ]]; then
    echo "Usage: bash packaging/test.sh [release-directory] [--notarized]" >&2
    exit 2
fi
verify_distribution() {
    local details
    details=$(codesign -dvvv "$1" 2>&1)
    grep -q '^Authority=Developer ID Application: ' <<< "$details" || {
        echo "Missing Developer ID Application signature on $1" >&2
        exit 1
    }
    grep -q '^Timestamp=' <<< "$details"
    grep -q '^CodeDirectory .*runtime' <<< "$details"
    xcrun stapler validate "$1"
    syspolicy_check distribution "$1"
}
bash Tests/run.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchTest.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/Space & Test"
export PATH="$work:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir "$HOME"
cat > "$work/launchctl" <<'MOCK'
#!/bin/bash
set -eu
if [[ "$1" == print ]]; then
    [[ "$2" == "gui/$(id -u)/com.local.notchisland" && -e "$HOME/active" ]] || exit 1
    if [[ -e "$HOME/crash" ]]; then rm "$HOME/crash"; exit 1; fi
    if [[ -e "$HOME/slow" ]]; then rm "$HOME/slow"; echo 'state = starting'; exit 0; fi
    if [[ -e "$HOME/changed" ]]; then rm "$HOME/changed"; echo 'pid = 1233'; exit 0; fi
    echo "pid = 1234"
    exit 0
fi
[[ "$2" == "gui/$(id -u)" && "$3" == "$HOME/Library/LaunchAgents/com.local.notchisland.plist" ]] || exit 2
case "$1" in
    bootstrap)
        if [[ -f "$HOME/fail-next" ]]; then rm "$HOME/fail-next"; exit 1; fi
        [[ -x "$HOME/Applications/NotchIsland" ]]
        touch "$HOME/active" ;;
    bootout) rm -f "$HOME/active" ;;
    *) exit 3 ;;
esac
MOCK
chmod +x "$work/launchctl"
[[ "$(command -v launchctl)" == "$work/launchctl" ]]
(cd "$release" && shasum -a 256 -c NotchIsland-Setup.zip.sha256)
ditto -x -k "$release/NotchIsland-Setup.zip" "$work"
app="$work/NotchIsland Setup.app"
codesign --verify --deep --strict "$app"
contents="$app/Contents"
script="$contents/Resources/install.sh"
payload="$contents/Helpers/NotchIsland.app"
if [[ "${2:-}" == --notarized ]]; then
    verify_distribution "$app"
    verify_distribution "$payload"
fi
player="$payload/Contents/MacOS/NotchIsland"
installed="$HOME/Applications/NotchIsland.app"
bin="$installed/Contents/MacOS/NotchIsland"
legacy="$HOME/Applications/NotchIsland"
job="$HOME/Library/LaunchAgents/com.local.notchisland.plist"
test -x "$contents/MacOS/Setup"
plutil -lint "$contents/Info.plist"
plutil -lint "$payload/Contents/Info.plist"
for key in NSLocationUsageDescription NSLocationWhenInUseUsageDescription NSAppleEventsUsageDescription NSAccessibilityUsageDescription NSCameraUsageDescription NSAudioCaptureUsageDescription NSCalendarsFullAccessUsageDescription NSDownloadsFolderUsageDescription; do
    test -n "$(plutil -extract "$key" raw -o - "$payload/Contents/Info.plist")"
done
for executable in "$player" "$contents/MacOS/Setup"; do
    lipo "$executable" -verify_arch arm64
    lipo "$executable" -verify_arch x86_64
done
"$player" --check-preferences | grep -Eq "^(Music|Spotify|YouTube Music)$"
# Verify all of the companion payloads in this one archive before installing.
companions=("Clipboard History" "Margin Study" "SnapPaste")
for name in "${companions[@]}"; do
    tool="$payload/Contents/Helpers/$name.app"
    codesign --verify --strict --deep --all-architectures "$tool"
    exe="$(plutil -extract CFBundleExecutable raw -o - "$tool/Contents/Info.plist")"
    for arch in arm64 x86_64; do
        lipo "$tool/Contents/MacOS/$exe" -verify_arch "$arch"
        nm -arch "$arch" -u "$tool/Contents/MacOS/$exe" > "$work/helper-imports"
        if grep -Fq '_OBJC_CLASS_$_NSStatusBar' "$work/helper-imports"; then
            echo "Unexpected menu bar icon in embedded $name ($arch)" >&2
            exit 1
        fi
    done
    if [[ "${2:-}" == --notarized ]]; then verify_distribution "$tool"; fi
done
echo "PASS all three embedded tools have no status bar dependency on either architecture."
"$payload/Contents/Helpers/Clipboard History.app/Contents/MacOS/ClipboardHistory" --self-test
mkdir -p "$HOME/Applications"
touch "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ ! -e "$HOME/fail-next" && ! -e "$installed" ]]
for name in "${companions[@]}"; do [[ ! -e "$HOME/Applications/$name.app" ]]; done
# A damaged or incomplete embedded tool must never displace a working install.
ditto "$payload" "$work/Incomplete.app"
mv "$work/Incomplete.app/Contents/Helpers/SnapPaste.app" "$work/missing.app"
codesign --force --sign - "$work/Incomplete.app"
if bash "$script" --prebuilt "$work/Incomplete.app" 2>"$work/expected"; then exit 1; fi
[[ ! -e "$installed" && ! -e "$job" ]]
bash "$script" --prebuilt "$payload"
cmp "$player" "$bin"
for name in "${companions[@]}"; do
    [[ ! -e "$HOME/Applications/$name.app" && ! -e "$contents/Helpers/$name.app" ]]
    tool="$installed/Contents/Helpers/$name.app"
    codesign --verify --strict --deep "$tool"
    exe="$(plutil -extract CFBundleExecutable raw -o - "$tool/Contents/Info.plist")"
    cmp "$tool/Contents/MacOS/$exe" "$payload/Contents/Helpers/$name.app/Contents/MacOS/$exe"
done
[[ "$(plutil -extract EnvironmentVariables.NOTCHISLAND_SUITE raw -o - "$job")" == 1 ]]
[[ "$(plutil -extract EnvironmentVariables.NOTCHISLAND_SETUP_ID raw -o - "$job")" =~ ^[A-Fa-f0-9-]{36}$ ]]
echo "Passed single-app install, nested helpers, missing tool rejection and interrupted install."
[[ -L "$legacy" && "$legacy" -ef "$bin" ]]
codesign --verify --deep --strict "$installed"
if [[ "${2:-}" == --notarized ]]; then
    # Verify the actual installed copy also retained the offline ticket.
    verify_distribution "$installed"
fi
[[ -e "$HOME/active" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$bin" ]]
[[ "$(plutil -extract EnvironmentVariables.NOTCHISLAND_AGENT raw -o - "$job")" == 1 ]]
if plutil -extract ProgramArguments.1 raw -o - "$job" >/dev/null 2>&1; then exit 1; fi
[[ "$(plutil -extract Label raw -o - "$job")" == com.local.notchisland ]]
plutil -convert xml1 -o - "$job" | grep -q 'com.local.notchisland.study'
plutil -convert xml1 -o - "$job" | grep -q 'com.local.notchisland.companions'
# Existing standalone apps, symlinks and unrelated files are outside Setup's scope.
echo 'keep' > "$HOME/Applications/SnapPaste.app"
ln -s "$HOME/Applications/SnapPaste.app" "$HOME/Applications/Margin Study.app"
ditto "$payload/Contents/Helpers/Clipboard History.app" "$HOME/Applications/Clipboard History.app"
standalone="$(stat -f %i "$HOME/Applications/Clipboard History.app")"
check_standalone() {
    [[ "$(cat "$HOME/Applications/SnapPaste.app")" == keep ]]
    [[ -L "$HOME/Applications/Margin Study.app" ]]
    [[ "$(stat -f %i "$HOME/Applications/Clipboard History.app")" == "$standalone" ]]
}
bash "$script" --prebuilt "$payload"
check_standalone
if plutil -extract EnvironmentVariables.NOTCHISLAND_SETUP_ID raw -o - "$job" >/dev/null 2>&1; then
    echo "An upgrade must not force a new setup session." >&2
    exit 1
fi
echo "PASS first install opens the guide, upgrades preserve preferences."
touch "$HOME/slow" "$HOME/changed"
NOTCHISLAND_REVIEW_AFTER_UPDATE=1 bash "$script" --prebuilt "$payload"
[[ ! -e "$HOME/slow" && ! -e "$HOME/changed" ]]
[[ "$(plutil -extract EnvironmentVariables.NOTCHISLAND_REVIEW_ID raw -o - "$job")" =~ ^[A-Fa-f0-9-]{36}$ ]]
if plutil -extract EnvironmentVariables.NOTCHISLAND_SETUP_ID raw -o - "$job" >/dev/null 2>&1; then exit 1; fi
check_standalone
echo "PASS opt-in guide after updating, separate from fresh defaults, slow login and changing startup PID."
codesign --verify --deep --strict "$installed"
echo "Passed upgrade without overwriting standalone apps or unrelated files."
echo 'keep this build' > "$installed/Contents/Helpers/SnapPaste.app/Contents/build-marker"
echo 'previous version' > "$bin"
touch "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ -e "$HOME/active" && "$(cat "$bin")" == 'previous version' ]]
[[ "$(cat "$installed/Contents/Helpers/SnapPaste.app/Contents/build-marker")" == 'keep this build' ]]
touch "$HOME/crash"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'exited during startup' "$work/expected"
[[ -e "$HOME/active" && "$(cat "$bin")" == 'previous version' ]]
[[ "$(cat "$installed/Contents/Helpers/SnapPaste.app/Contents/build-marker")" == 'keep this build' ]]
bash "$script" remove
[[ ! -e "$HOME/active" && ! -e "$installed" && ! -e "$job" && ! -L "$legacy" ]]

check_standalone
# A pre-1.1.1 job launched a single executable at the old path.
printf '#!/bin/bash\nexit 0\n' > "$legacy"
chmod +x "$legacy"
plutil -create xml1 "$job"
plutil -insert Label -string com.local.notchisland "$job"
plutil -insert ProgramArguments -json '[]' "$job"
plutil -insert ProgramArguments.0 -string "$legacy" "$job"
touch "$HOME/active" "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ -f "$legacy" && ! -L "$legacy" && ! -e "$installed" && -e "$HOME/active" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$legacy" ]]
bash "$script" --prebuilt "$payload"
[[ -L "$legacy" && "$legacy" -ef "$bin" && -e "$HOME/active" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$bin" ]]
codesign --verify --deep --strict "$installed"
bash "$script" remove
[[ ! -e "$installed" && ! -L "$legacy" && ! -e "$job" ]]

echo 'user file' > "$legacy"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ "$(cat "$legacy")" == 'user file' ]]
mv "$legacy" "$installed"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ "$(cat "$installed")" == 'user file' ]]
echo "Passed setup, migration, update, failed-start recovery, removal and collision checks."
