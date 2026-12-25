#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/NotchChecks.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
swiftc -D ISLAND_CHECKS main.swift StudyReader.swift IslandTools.swift IslandCamera.swift IslandChat.swift ChatLogin.swift \
    Tests/Checks.swift -o "$work/checks"
"$work/checks" "$@"
