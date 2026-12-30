# Updating Notcha

Choose **N → Check for Updates…**. If you see **Update and Restart**, save your temporary work first. Restarting clears clipboard history, shelf entries, timers and chat. Original files stay on disk.

- **Later** keeps the offer in the menu. **Cancel** stops a download before installation starts.
- **Automatically Check for Updates** checks once a day while Notcha is running. It only checks for an offer. If a check fails, Notcha retries in about an hour.
- The update keeps your app location, saved settings, sign-ins and tool choices. It skips onboarding and leaves the contents of Downloads alone.
- macOS controls access to protected features. A change in the app or helper's [signing identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) can require approval again. Review only the affected feature in **N → Set Up Features…**.
- If the installer is incomplete or a verification fails, keep the current copy and check again later. If Setup starts but the new app fails to become ready, Setup restores the previous app and login job. Stop if macOS reports malware or a damaged app.

If you use the public 2.0.5 release or earlier, [download Setup](https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip) and install 2.1.0 manually. For future signed releases, use the N menu.

## Preparing a release

Use the original release Mac. The app contains the public verification key from [UpdateTrust.swift](../UpdateTrust.swift). The corresponding private key stays in the maintainer's login Keychain as **Notcha Release Signing**. Users never need that key.

1. Update both bundle versions, the README version and the release notes. Use a newer stable tag such as `v2.1.0`. Check the key with `bash packaging/sign-update.sh --self-test`. The test signs a fixed sample message.
2. Follow the [Developer ID and notarization steps](../packaging/NOTARIZATION.md). The notarized build signs the final ZIP after stapling. For an authorized ad hoc test release, first build and test the exact archive, then run `bash packaging/sign-update.sh --sign Release/local/VERSION`. Substitute the actual version. A release signature does not provide Apple notarization. Never publish a personal build.
3. Verify with `bash packaging/sign-update.sh --verify Release/notarized/VERSION`, using the folder containing the release. Run `bash packaging/test.sh Release/notarized/VERSION --notarized` on the final distribution files.
4. Attach all three files from that folder to the same GitHub release. Keep their names and bytes unchanged.

| File | Purpose |
| --- | --- |
| `Notcha-Setup.zip` | Universal Mac installer and all three bundled tools |
| `Notcha-Setup.zip.sha256` | Checksum for manual verification |
| `Notcha-Setup.zip.sig` | Detached signature covering the archive name, version and SHA-256 digest |

The updater takes the digest and sizes from GitHub release metadata. It verifies the signature against the key already installed on the Mac, validates the exact downloaded archive, and checks the setup app, player and three embedded tools. Setup rechecks version order while holding the installer lock. It accepts an in-app confirmation only once, while the installed copy owns the matching file lock. Older, missing, unverified and duplicate assets cannot trigger replacement.

If the release signing key is unavailable, stop. A new key by itself cannot authorize an update for existing copies. Plan a verified key transition before changing the public key. Keep signing credentials out of Git, release assets and CI logs.

## Checks

- `bash Tests/run.sh` exercises version handling, synthetic GitHub responses, an ephemeral signing identity, corrupted downloads, cancellation and one-use handoff.
- `bash Tests/run.sh --fullscreen-window` checks update states in light and dark appearances alongside the two player layouts.
- `bash packaging/test.sh RELEASE_DIRECTORY` verifies the packaged apps and exercises upgrades, competing versions, failed startup, rollback and retries in a temporary home with simulated login jobs.
- Before publishing, use a separate Mac or test account for a real update from the previous release. Check macOS prompts, restored settings and the enabled helpers. An automated test cannot establish which permissions another Mac will keep.
