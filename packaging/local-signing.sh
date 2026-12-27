#!/bin/bash
# Only source builds and explicitly requested personal builds use this key.
# Never install a trusted root, sign a download, or pick an Apple team identity.
set -euo pipefail
name="NotchIsland Local Development"
keychain="$HOME/Library/Keychains/login.keychain-db"
mode="${1:-}"
find_identity() {
    # A locally issued certificate needn't be a trusted distribution identity.
    # Match the full name, including the quotes, in this user's login keychain.
    /usr/bin/security find-identity -p codesigning "$keychain" |
        /usr/bin/awk -F '"' -v name="$name" '$2 == name {split($1, fields, " "); print fields[2]}' |
        /usr/bin/sort -u
}
case "$mode" in
    --create|--identity) ;;
    *) echo 'Usage: bash packaging/local-signing.sh --create | --identity' >&2; exit 2 ;;
esac
if [[ ! -e "$keychain" && "$mode" == --identity ]]; then exit 0; fi
id=$(find_identity)
if [[ -z "$id" && "$mode" == --create ]]; then
    if /usr/bin/security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
        echo "A NotchIsland certificate already exists but its private key is unavailable." >&2
        exit 1
    fi
    # Keep the private key in the pipe and then in Keychain. Never write it to
    # disk as a file, print it or pass it as a command-line argument.
    /usr/bin/openssl req -batch -newkey rsa:3072 -x509 -nodes -sha256 -keyout /dev/stdout \
        -days 3650 -config /dev/stdin <<'CERT' |
[req]
prompt = no
distinguished_name = signer
x509_extensions = usage
[signer]
CN = NotchIsland Local Development
[usage]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CERT
        /usr/bin/swift -suppress-warnings "$(dirname "$0")/ImportLocalIdentity.swift" "$keychain" >&2
    id=$(find_identity)
    [[ -n "$id" ]] || { echo "No matching signing identity was created." >&2; exit 1; }
fi
if [[ -n "$id" ]]; then
    [[ "$id" =~ ^[0-9A-F]{40}$ ]] || { echo "Check for duplicate local signing identities." >&2; exit 1; }
    printf '%s\n' "$id"
fi

