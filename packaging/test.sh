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
for key in NSLocationUsageDescription NSLocationWhenInUseUsageDescription NSAppleEventsUsageDescription NSCameraUsageDescription NSAudioCaptureUsageDescription NSCalendarsFullAccessUsageDescription NSDownloadsFolderUsageDescription; do
    test -n "$(plutil -extract "$key" raw -o - "$payload/Contents/Info.plist")"
done
for executable in "$player" "$contents/MacOS/Setup"; do
    lipo "$executable" -verify_arch arm64
    lipo "$executable" -verify_arch x86_64
done
"$player" --check-preferences | grep -Eq "^(Music|Spotify)$"
bash "$script" --prebuilt "$payload"
cmp "$player" "$bin"
[[ -L "$legacy" && "$legacy" -ef "$bin" ]]
codesign --verify --deep --strict "$installed"
if [[ "${2:-}" == --notarized ]]; then
    # Verify the actual installed copy also retained the offline ticket.
    verify_distribution "$installed"
fi
[[ -e "$HOME/active" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$bin" ]]
if plutil -extract ProgramArguments.1 raw -o - "$job" >/dev/null 2>&1; then exit 1; fi
[[ "$(plutil -extract Label raw -o - "$job")" == com.local.notchisland ]]
plutil -convert xml1 -o - "$job" | grep -q 'com.local.notchisland.study'
bash "$script" --prebuilt "$payload"
echo 'previous version' > "$bin"
touch "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ -e "$HOME/active" && "$(cat "$bin")" == 'previous version' ]]
touch "$HOME/crash"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'exited during startup' "$work/expected"
[[ -e "$HOME/active" && "$(cat "$bin")" == 'previous version' ]]
bash "$script" remove
[[ ! -e "$HOME/active" && ! -e "$installed" && ! -e "$job" && ! -L "$legacy" ]]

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
