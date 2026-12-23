#!/bin/bash
# Exercise the packaged installer in an isolated home. No real jobs are loaded.
set -euo pipefail
cd "$(dirname "$0")/.."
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
(cd Release && shasum -a 256 -c NotchIsland-Setup.zip.sha256)
ditto -x -k Release/NotchIsland-Setup.zip "$work"
app="$work/NotchIsland Setup.app"
codesign --verify --deep --strict "$app"
contents="$app/Contents"
script="$contents/Resources/install.sh"
payload="$contents/Helpers/NotchIsland"
bin="$HOME/Applications/NotchIsland"
job="$HOME/Library/LaunchAgents/com.local.notchisland.plist"
test -x "$contents/MacOS/Setup"
plutil -lint "$contents/Info.plist"
for executable in "$payload" "$contents/MacOS/Setup"; do
    lipo "$executable" -verify_arch arm64
    lipo "$executable" -verify_arch x86_64
done
"$payload" --check-preferences | grep -Eq "^(Music|Spotify)$"
bash "$script" --prebuilt "$payload"
cmp "$payload" "$bin"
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
[[ ! -e "$HOME/active" && ! -e "$bin" && ! -e "$job" ]]
echo 'user file' > "$bin"
if bash "$script" --prebuilt "$payload" 2>"$work/expected"; then exit 1; fi
[[ "$(cat "$bin")" == 'user file' ]]
echo "Passed setup, update, failed-start recovery, removal and collision checks."
