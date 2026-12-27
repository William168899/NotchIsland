# Signing and notarizing the Mac installer

The ordinary build runs locally. Only the explicit `--notarize` option submits software to Apple. Neither command publishes a GitHub release.

## Before a public release

Use an authorized release Mac with a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) and its matching private key in Keychain. Setup and the player are both apps inside a ZIP. An Apple Development certificate can’t sign this distribution.

The release maintainer needs an existing [notarytool Keychain profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) for the same team. Keep credentials and private keys out of the repository and chat.

## Build and verify

From the project root, select the authorized Developer ID Application identity from the local list. Replace the two placeholders below with its 40-character fingerprint and the Keychain profile name. Use a new version for each release.

```sh
security find-identity -v -p codesigning
export DEVELOPER_ID_APPLICATION='<certificate fingerprint>'
export NOTARY_PROFILE='<Keychain profile name>'
bash packaging/build.sh 1.1.11 --notarize
```

The build signs the nested helpers, then the player, then Setup with Hardened Runtime and secure timestamps. It waits for Apple to accept the submission, attaches the verification tickets to all signed bundles, then creates a fresh ZIP. The tests check the signatures, tickets and macOS distribution policy on the extracted apps and the installed copy in a temporary home. If a check fails, the build stops before placing the ZIP in the notarized release folder.

For the example version, the finished files are in `Release/notarized/1.1.11/`. To repeat the checks without submitting again, run `bash packaging/test.sh Release/notarized/1.1.11 --notarized`.

## Distribution check

Use only the ZIP and matching checksum from that version’s notarized folder. The existing GitHub tag workflow builds its own ad-hoc ZIP, so coordinate publishing before pushing a release tag. Update the release notes, versioned links and signing status only after successful verification.

Before announcing the release, download it using a browser on a clean Mac. Open Setup, install, and confirm NotchIsland starts. A normal [first-open confirmation](https://support.apple.com/en-us/102445) may appear. Stop if macOS reports malware, damaged software or an unverified developer.
