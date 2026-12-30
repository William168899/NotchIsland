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
bash packaging/build.sh 2.1.1 --notarize
```

The build signs the nested helpers, then the player, then Setup with Hardened Runtime and secure timestamps. It waits for Apple to accept the submission, attaches the verification tickets to all signed bundles, then creates a fresh ZIP and signs that exact archive with the [Notcha release key](../docs/Updates.md). The tests check the signatures, tickets and macOS distribution policy on the extracted apps and the installed copy in a temporary home. If a check fails, the build stops before placing the ZIP in the notarized release folder.

For the example version, the finished files are in `Release/notarized/2.1.1/`. To repeat the checks without submitting again, run `bash packaging/test.sh Release/notarized/2.1.1 --notarized`.

## Distribution check

1. Run `bash Tests/desktop.sh --required` in a logged-in Mac session. Complete the [clean installation checklist](../docs/Release-testing.md).
2. Push the matching tag. This runs automated checks and leaves the public download unchanged.
3. Create a draft release for that tag. Attach `Notcha-Setup.zip`, `Notcha-Setup.zip.sha256` and `Notcha-Setup.zip.sig` from the notarized folder. Never upload a personal build.
4. From **Actions → Check and publish Mac installer**, run the workflow on that tag and choose **Verify and publish a notarized draft**. This is the publication step. The workflow checks the draft, confirms the files are unchanged, and generates the download link and release notes from the tag. See the GitHub CLI documentation for [downloading](https://cli.github.com/manual/gh_release_download) and [publishing a draft](https://cli.github.com/manual/gh_release_edit).
5. A test build or absent Apple certificate leaves the draft unpublished. Follow [Apple’s notarization requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) before retrying.

Before announcing the release, download it using a browser on a clean Mac. Open Setup, install, and confirm Notcha starts. A normal [first-open confirmation](https://support.apple.com/en-us/102445) may appear. Stop if macOS reports malware, damaged software or an unverified developer.
