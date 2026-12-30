#!/bin/bash
# Exercise the packaged installer in an isolated home. No real jobs are loaded.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw -o - packaging/Player.plist)
release="${1:-Release/local/$version}"
if (( $# > 2 )) || [[ $# == 2 && "${2:-}" != --notarized ]]; then
    echo "Usage: bash packaging/test.sh [release-directory] [--notarized]" >&2
    exit 2
fi
# Require the single digest and filename produced by build.sh. A checksum
# list for another file can pass shasum -c without ever reading the installer.
if ! (cd "$release" && shasum -a 256 Notcha-Setup.zip | cmp -s - Notcha-Setup.zip.sha256); then
    echo "The checksum does not match Notcha-Setup.zip." >&2
    exit 1
fi
echo "PASS Notcha-Setup.zip checksum."
if [[ "${2:-}" == --notarized || -e "$release/Notcha-Setup.zip.sig" ]]; then
    bash packaging/sign-update.sh --verify "$release"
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
# AppKit needs the resolved path when launching a nested helper directly
# from a temporary test folder. On macOS /var can point to /private/var.
work="$(cd "$work" && pwd -P)"
trap 'rm -rf -- "$work"' EXIT
source packaging/sources.sh
swiftc "${strict_flags[@]}" -parse-as-library UpdateTrust.swift UpdateHandoff.swift UpdatePackage.swift Tests/UpdateChecks.swift -o "$work/update-checks"
"$work/update-checks" --package "$release/Notcha-Setup.zip" "$version"
export HOME="$work/Space & Test"
export PATH="$work:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir "$HOME"
cat > "$work/launchctl" <<'MOCK'
#!/bin/bash
set -eu
if [[ "$1" == print ]]; then
    [[ "$2" == "gui/$(id -u)/com.local.notchisland" && -e "$HOME/active" ]] || exit 1
    job="$HOME/Library/LaunchAgents/com.local.notchisland.plist"
    if plutil -type EnvironmentVariables.NOTCHISLAND_READY_ID "$job" >/dev/null 2>&1; then
        if [[ -e "$HOME/crash" ]]; then rm "$HOME/crash"; exit 1; fi
        if [[ -e "$HOME/slow" ]]; then rm "$HOME/slow"; echo 'state = starting'; exit 0; fi
        if [[ -e "$HOME/changed" ]]; then rm "$HOME/changed"; echo 'pid = 1233'; exit 0; fi
    fi
    if [[ -e "$HOME/wrong-job" ]]; then
        echo "program = $HOME/Applications/Notcha.app/Contents/MacOS/NotchIsland-Other"
    elif [[ -e "$job" ]]; then
        echo "   program = $(plutil -extract ProgramArguments.0 raw -o - "$job")"
    else
        echo "   program = $HOME/Applications/Notcha.app/Contents/MacOS/NotchIsland"
    fi
    echo "pid = 1234"
    exit 0
fi
if [[ "$1" == bootout && -e "$HOME/fail-bootout" ]]; then exit 1; fi
if [[ "$1" == bootout && "$2" == "gui/$(id -u)/com.local.notchisland" ]]; then rm -f "$HOME/active"; exit 0; fi
[[ "$2" == "gui/$(id -u)" && "$3" == "$HOME/Library/LaunchAgents/com.local.notchisland.plist" ]] || exit 2
case "$1" in
    bootstrap)
        if [[ -f "$HOME/fail-next" ]]; then rm "$HOME/fail-next"; exit 1; fi
        [[ -x "$HOME/Applications/NotchIsland" ]]
        touch "$HOME/active"
        if token=$(plutil -extract EnvironmentVariables.NOTCHISLAND_READY_ID raw -o - "$3" 2>/dev/null); then
            [[ "$token" =~ ^[A-F0-9-]{36}$ ]]
            if [[ -f "$HOME/no-reply" ]]; then rm "$HOME/no-reply"
            else echo 1234 > "$HOME/Applications/.notchisland.$token/ready"; fi
        fi ;;
    bootout) rm -f "$HOME/active" ;;
    *) exit 3 ;;
esac
MOCK
# A test install never inspects or stops processes in the live session.
printf '#!/bin/bash\nexit 0\n' > "$work/ps"
chmod +x "$work/launchctl" "$work/ps"
[[ "$(command -v ps)" == "$work/ps" ]]
[[ "$(command -v launchctl)" == "$work/launchctl" ]]
ditto -x -k "$release/Notcha-Setup.zip" "$work/archive"
app="$work/archive/Notcha Setup.app"
codesign --verify --all-architectures --deep --strict "$app"
expected="$version"
if [[ "${GITHUB_REF_TYPE:-}" == tag ]]; then expected="$GITHUB_REF_NAME"; fi
bash packaging/check-version.sh "$app" "$expected"
if bash packaging/check-version.sh "$app" "v$version.1" 2>/dev/null; then exit 1; fi
if bash packaging/check-version.sh "$app" "v${version}0" 2>/dev/null; then exit 1; fi
contents="$app/Contents"
script="$contents/Resources/install.sh"
payload="$contents/Helpers/Notcha.app"
if [[ "${2:-}" == --notarized ]]; then
    verify_distribution "$app"
    verify_distribution "$payload"
fi
player="$payload/Contents/MacOS/NotchIsland"
installed="$HOME/Applications/Notcha.app"
bin="$installed/Contents/MacOS/NotchIsland"
legacy="$HOME/Applications/NotchIsland"
job="$HOME/Library/LaunchAgents/com.local.notchisland.plist"
test -x "$contents/MacOS/Setup"
plutil -lint "$contents/Info.plist"
plutil -lint "$payload/Contents/Info.plist"
for bundle in "$app" "$payload"; do
    icon=$(plutil -extract CFBundleIconFile raw -o - "$bundle/Contents/Info.plist")
    [[ "$icon" == Notcha.icns && -s "$bundle/Contents/Resources/$icon" ]]
    [[ ! -e "$bundle/Contents/Resources/NotchIsland.icns" ]]
done
cmp "$contents/Resources/Notcha.icns" "$payload/Contents/Resources/Notcha.icns"
iconutil -c iconset "$payload/Contents/Resources/Notcha.icns" -o "$work/Notcha.iconset"
swift -O Tests/AppIconChecks.swift "$work/Notcha.iconset"
echo "PASS Notcha Setup and Notcha use the same branded icon."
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
        if [[ "$name" == SnapPaste ]]; then
            if plutil -extract NSAccessibilityUsageDescription raw -o - "$tool/Contents/Info.plist" >/dev/null 2>&1 ||
               grep -Eq '_(RegisterEventHotKey|CG(Preflight|Request)PostEventAccess|CGEvent(Post|CreateKeyboardEvent)|AXIsProcessTrusted)' "$work/helper-imports"; then
                echo "SnapPaste should only copy files to the clipboard, never register or send keystrokes ($arch)." >&2
                exit 1
            fi
            echo "PASS SnapPaste uses native paste without keyboard access ($arch)."
        fi
        if grep -Fq '_OBJC_CLASS_$_NSStatusBar' "$work/helper-imports"; then
            echo "Unexpected menu bar icon in embedded $name ($arch)" >&2
            exit 1
        fi
    done
    if [[ "${2:-}" == --notarized ]]; then verify_distribution "$tool"; fi
done
echo "PASS all three embedded tools have no status bar dependency on either architecture."
"$payload/Contents/Helpers/Clipboard History.app/Contents/MacOS/ClipboardHistory" --self-test
mkdir -p "$HOME/Applications" "$HOME/Library/Caches"
lock="$HOME/Library/Caches/com.local.notchisland.setup.lock"
/usr/bin/shlock -f "$lock" -p "$$"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'already running' "$work/expected"
[[ -e "$lock" && ! -e "$installed" && ! -e "$job" ]]
rm "$lock"
echo "PASS simultaneous Setup refused before any changes."
touch "$HOME/active"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'still loaded' "$work/expected"
[[ -e "$HOME/active" && ! -e "$installed" && ! -e "$job" ]]
rm "$HOME/active"
echo "PASS a fresh install leaves an existing login job alone."
# Simulate a Finder move after validation, between the app and link moves.
if bash -c '
    mv() {
        command mv "$@" || return
        if [[ "${!#}" == "$DEST" ]]; then echo preserve > "$OLD"; fi
    }
    source "$0" --prebuilt "$1"
' "$script" "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'unrecognized file' "$work/expected"
[[ ! -L "$legacy" && "$(cat "$legacy")" == preserve && ! -e "$installed" && ! -e "$job" ]]
rm "$legacy"
echo "PASS late destination collision keeps the unrelated file and rolls back only Setup's moves."
touch "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ ! -e "$HOME/fail-next" && ! -e "$installed" && ! -e "$HOME/Library/Caches/com.local.notchisland.setup.lock" ]]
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
# Reproduce interruption after each of the three original moves and three
# replacements. Only the isolated installer subprocess signals itself.
cp "$job" "$work/before-interrupt.plist"
before_app="$(stat -f %i "$installed")"
before_link="$(stat -f %i "$legacy")"
for step in 1 2 3 4 5 6; do
    if bash -c '
        step=$2
        moves=0
        mv() {
            command mv "$@" || return
            moves=$((moves + 1))
            if [[ "$moves" == "$step" ]]; then
                touch "$HOME/interrupted"
                kill -TERM "$$"
            fi
        }
        source "$0" --prebuilt "$1"
    ' "$script" "$payload" "$step" 2>"$work/expected"; then exit 1; fi
    [[ -f "$HOME/interrupted" && -e "$HOME/active" && ! -e "$lock" ]]
    rm "$HOME/interrupted"
    [[ "$(stat -f %i "$installed")" == "$before_app" && "$(stat -f %i "$legacy")" == "$before_link" ]]
    [[ -L "$legacy" && "$legacy" -ef "$bin" ]]
    cmp "$job" "$work/before-interrupt.plist"
    cmp "$player" "$bin"
    check_standalone
done
echo "PASS interrupted upgrades restore the previous app, link and login job at all six moves."
touch "$HOME/wrong-job"
if bash "$script" remove 2>"$work/expected"; then exit 1; fi
grep -q 'Quit the current Notcha session' "$work/expected"
rm "$HOME/wrong-job"
touch "$HOME/fail-bootout"
if bash "$script" remove 2>"$work/expected"; then exit 1; fi
grep -q 'unload the Notcha login item' "$work/expected"
rm "$HOME/fail-bootout"
plutil -insert Program -string /usr/bin/true "$job"
if bash "$script" remove 2>"$work/expected"; then exit 1; fi
grep -q 'unrecognized file' "$work/expected"
plutil -remove Program "$job"
[[ -e "$HOME/active" && -x "$bin" && "$legacy" -ef "$bin" && -f "$job" ]]
echo "PASS removal refuses a different loaded job, failed unload or conflicting Program."
# Restore the exact path layout of a signed pre-rename installation and
# exercise both rollback and successful migration under the mocked job.
earlier="$HOME/Applications/NotchIsland.app"
former="$earlier/Contents/MacOS/NotchIsland"
mv "$installed" "$earlier"
rm "$legacy"
ln -s "NotchIsland.app/Contents/MacOS/NotchIsland" "$legacy"
# Rebuild the array. On some macOS versions replacing index zero inserts a second argument.
plutil -replace ProgramArguments -json '[]' "$job"
plutil -insert ProgramArguments.0 -string "$former" "$job"
if plutil -extract ProgramArguments.1 raw -o - "$job" >/dev/null 2>&1; then exit 1; fi
echo keep > "$installed"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ -e "$HOME/active" && "$(cat "$installed")" == keep && "$legacy" -ef "$former" ]]
rm "$installed"
touch "$HOME/fail-next"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ ! -e "$HOME/fail-next" && -e "$HOME/active" && -x "$former" && ! -e "$installed" && "$legacy" -ef "$former" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$former" ]]
bash "$script" --prebuilt "$payload"
[[ ! -e "$earlier" && -x "$bin" && "$legacy" -ef "$bin" ]]
[[ "$(plutil -extract ProgramArguments.0 raw -o - "$job")" == "$bin" ]]
[[ "$(plutil -extract CFBundleName raw -o - "$installed/Contents/Info.plist")" == Notcha ]]
[[ "$(plutil -extract CFBundleDisplayName raw -o - "$installed/Contents/Info.plist")" == Notcha ]]
if plutil -extract EnvironmentVariables.NOTCHISLAND_SETUP_ID raw -o - "$job" >/dev/null 2>&1; then exit 1; fi
check_standalone
echo "PASS NotchIsland to Notcha rename, collision protection, rollback and login link."
(
    APP="$installed"
    BIN="$bin"
    source "$contents/Resources/processes.sh"
    temp="$work/AppTranslocation/$(uuidgen)/d"
    mkdir -p "$temp"
    ditto "$payload" "$temp/Notcha.app"
    island_process_path "$temp/Notcha.app/Contents/MacOS/NotchIsland"
    for name in "${companions[@]}"; do
        source_app="$payload/Contents/Helpers/$name.app"
        exe="$(plutil -extract CFBundleExecutable raw -o - "$source_app/Contents/Info.plist")"
        relative="$name.app/Contents/MacOS/$exe"
        ditto "$source_app" "$temp/$name.app"
        island_process_path "$temp/$relative"
        island_process_path "$temp/Notcha.app/Contents/Helpers/$relative"
        island_process_path "$APP/Contents/Helpers/$relative"
        if island_process_path "$HOME/Applications/$relative"; then exit 1; fi
        printf 'changed' >> "$temp/$relative"
        if island_process_path "$temp/$relative"; then exit 1; fi
    done
)
echo "PASS both macOS temporary paths for every helper, mismatches and standalone exclusions."
# Exercise the one-click version guard under the setup lock.
for previous in "$version" "0.0.1"; do
    if NOTCHA_UPDATE_FROM="$previous" NOTCHA_UPDATE_TO="$version" bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
    grep -q 'installed version changed' "$work/expected"
    [[ -e "$HOME/active" ]]
    cmp "$player" "$bin"
done
plutil -replace CFBundleShortVersionString -string 0.0.1 "$installed/Contents/Info.plist"
touch "$HOME/fail-next"
if NOTCHA_UPDATE_FROM=0.0.1 NOTCHA_UPDATE_TO="$version" bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ -e "$HOME/active" && "$(plutil -extract CFBundleShortVersionString raw -o - "$installed/Contents/Info.plist")" == 0.0.1 ]]
NOTCHA_UPDATE_FROM=0.0.1 NOTCHA_UPDATE_TO="$version" bash "$script" --prebuilt "$payload"
cmp "$player" "$bin"
for marker in NOTCHISLAND_SETUP_ID NOTCHISLAND_REVIEW_ID; do
    if plutil -type "EnvironmentVariables.$marker" "$job" >/dev/null 2>&1; then exit 1; fi
done
check_standalone
echo "PASS in-app version guard, failed update rollback and retry without setup prompts."
# A failed upgrade must leave the prior bundle, job and link together.
touch "$HOME/no-reply"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'did not become ready' "$work/expected"
[[ -e "$HOME/active" && -L "$legacy" && -x "$bin" && ! -e "$HOME/Library/Caches/com.local.notchisland.setup.lock" ]]
cmp "$player" "$bin"
echo "PASS a stable PID without confirmation rolls back."
plutil -replace CFBundleShortVersionString -string 99.0.10 "$installed/Contents/Info.plist"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'is newer' "$work/expected"
[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$installed/Contents/Info.plist")" == 99.0.10 ]]
NOTCHISLAND_DOWNGRADE_FROM=99.0.10 bash "$script" --prebuilt "$payload"
check_standalone
echo "PASS downgrade refused until explicitly confirmed for the installed version."
mv "$job" "$work/lost.plist"
touch "$HOME/wrong-job"
if NOTCHISLAND_REPAIR=1 bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'Quit the current Notcha session' "$work/expected"
[[ -e "$HOME/active" && ! -e "$job" && -x "$bin" ]]
rm "$HOME/wrong-job"
echo "PASS orphan recovery refuses a different job with a similar program path."
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'needs repair' "$work/expected"
NOTCHISLAND_REPAIR=1 bash "$script" --prebuilt "$payload"
[[ -f "$job" && -x "$bin" && -e "$HOME/active" ]]
mv "$bin" "$work/lost-executable"
touch "$HOME/fail-next"
if NOTCHISLAND_REPAIR=1 bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ ! -e "$bin" && -f "$job" && -L "$legacy" ]]
NOTCHISLAND_REPAIR=1 bash "$script" --prebuilt "$payload"
cmp "$player" "$bin"
backups=("$HOME/Library/Application Support/NotchIsland/Repairs/"*.zip)
[[ "${#backups[@]}" -eq 4 ]]
for backup in "${backups[@]}"; do unzip -tqq "$backup"; done
check_standalone
echo "PASS lost job and missing executable repairs, backups and failed repair rollback."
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
chmod -x "$legacy"
if bash "$script" remove 2>"$work/expected"; then exit 1; fi
grep -q 'unrecognized file' "$work/expected"
[[ -f "$legacy" && -f "$job" ]]
mv "$legacy" "$work/saved-legacy"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
grep -q 'needs repair' "$work/expected"
mv "$work/saved-legacy" "$legacy"
chmod +x "$legacy"
echo "PASS a stale legacy job cannot remove an unrelated document or skip repair."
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

if [[ "${NOTCHISLAND_TEST_SOURCE:-0}" == 1 ]]; then
    # Run the exact source installer in this temporary home. There is no
    # login keychain in it and both service commands must still be mocks.
    [[ "$HOME" == "$work/Space & Test" && ! -e "$HOME/Library/Keychains/login.keychain-db" ]]
    [[ "$(command -v ps)" == "$work/ps" && "$(command -v launchctl)" == "$work/launchctl" ]]
    bash install.sh
    codesign --verify --strict --deep "$installed"
    iconutil -c iconset "$installed/Contents/Resources/Notcha.icns" -o "$work/Source.iconset"
    swift -O Tests/AppIconChecks.swift "$work/Source.iconset"
    [[ -L "$legacy" && -x "$bin" && -f "$job" && -e "$HOME/active" ]]
    [[ "$(plutil -extract CFBundleShortVersionString raw -o - "$installed/Contents/Info.plist")" == "$version" ]]
    for name in "${companions[@]}"; do
        codesign --verify --strict --deep "$installed/Contents/Helpers/$name.app"
    done
    bash install.sh remove
    [[ ! -e "$installed" && ! -L "$legacy" && ! -e "$job" && ! -e "$HOME/active" ]]
    check_standalone
    echo "PASS source installation and removal with the same manifest and three helpers."
fi
echo 'user file' > "$legacy"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ "$(cat "$legacy")" == 'user file' ]]
mv "$legacy" "$installed"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
if NOTCHISLAND_REPAIR=1 bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ "$(cat "$installed")" == 'user file' ]]
echo "Passed setup, migration, update, failed-start recovery, removal and collision checks."
