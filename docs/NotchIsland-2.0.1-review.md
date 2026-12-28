# NotchIsland 2.0.1 review

This report describes the 2.0.1 release. See [the 2.0.2 changes and test results](NotchIsland-2.0.2-fixes.md) for the follow-up to each finding.

**52 findings** · 8 high · 34 medium · 10 low · [Search and filter the report offline](NotchIsland-2.0.1-review.html) · [Reviewed revision](https://github.com/William168899/NotchIsland/tree/08c4ddeb0181e52a8c8f50c1895c32650513af05)

The installed app and the [public release](https://github.com/William168899/NotchIsland/releases/tag/v2.0.1) were both 2.0.1. Clipboard History and SnapPaste replied to the status check, and Margin Study reported ready. A connection can be healthy while a copy fails. The most important issues involve losing a new clipboard item or silently skipping a screenshot.

**How to read the evidence** — 17 findings came from focused behavior tests, 3 from performance measurements, 4 from file or build checks and 1 from a process-matching dry run. The other 27 are risks or usability gaps found by reading the code. Each item describes the evidence and a recommended change. [Test results and limits](#checks-and-limitations) · [Checks before release](#before-publishing-a-fix)

## What to fix first

| Finding | What can go wrong | First change |
| --- | --- | --- |
| 01 and 04 | A delayed screenshot or an outdated History row can replace newer text. | Check the clipboard sequence again before writing. |
| 02 | SnapPaste succeeds but History silently skips a full-size image. | Store one lossless representation. Explain any size rejection. |
| 03 | SnapPaste can look ready despite a failed copy. | Report folder access and the last copy result separately. |
| 11 | An update can miss helper processes running at temporary paths. | Confirm each embedded helper has exited before replacing it. |
| 12 | Older installations can start newly added tools without a choice. | Preserve recorded preferences and ask about any new tools. |
| 18 | Weather can stay stuck after location approval during sleep. | Read the current authorization on wake and start a fresh lookup. |
| 47 | Several local installers have the same name and different versions. | Verify the embedded versions and published checksum. |

For immediate setup help, see [Install and test each tool](../README.md#install) and [Troubleshooting](../README.md#troubleshooting). The setup guide and release notes have been revised locally. The findings below refer to the original 2.0.1 release.

## Full list

Each item links to the reviewed source revision. **High** covers potential data loss, unexpected background collection, blocked functionality or distribution mistakes. **Medium** affects reliability or clarity. **Low** covers polish, performance and maintenance.

[Clipboard History and SnapPaste (10)](#clipboard-history-and-snappaste) · [Installation, startup and setup (7)](#installation-startup-and-setup) · [Weather (2)](#weather) · [Music, lyrics and YouTube Music (8)](#music-lyrics-and-youtube-music) · [Timers, events and downloads (5)](#timers-events-and-downloads) · [Margin Study (3)](#margin-study) · [ChatGPT (4)](#chatgpt) · [Audio, AirPods and camera (3)](#audio-airpods-and-camera) · [File shelf and AirDrop (1)](#file-shelf-and-airdrop) · [Performance and responsiveness (3)](#performance-and-responsiveness) · [Distribution, documentation and tests (6)](#distribution-documentation-and-tests)

## Clipboard History and SnapPaste

### 01 · A delayed screenshot can overwrite newly copied text

**High · Tested** — I saved a test image, copied text, then supplied the screenshot metadata. SnapPaste replaced the newer text. It records clipboard ownership only after recognizing the screenshot.

**Recommended change** — Record the pasteboard sequence when the file is first detected and recheck just before writing. Test delayed saves and delayed metadata.

[SnapPaste/Watcher.swift 114–140](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Watcher.swift#L114-L140) · [SnapPaste/Capture.swift 170–180](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Capture.swift#L170-L180)

### 02 · Full-size screenshots can disappear from History

**High · Tested** — The demo screenshot pasted successfully, yet History recorded nothing. The 3024 × 1964 PNG alone was only 160,756 bytes. Its additional TIFF copy took 23,761,486 bytes, pushing the combined item over the 8 MiB limit. A 4K image also disappeared. A small crop worked.

**Recommended change** — Keep one lossless representation per screenshot and generate the other on paste if needed. Show a size notice when an item still exceeds the limit.

[ClipboardHistory/main.swift 32–34](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L32-L34) · [ClipboardHistory/main.swift 71–85](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L71-L85) · [SnapPaste/Capture.swift 142–152](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Capture.swift#L142-L152)

### 03 · Setup can say Ready after a copy fails

**High · Tested** — A marked but unreadable file exhausted the retries. The copy failed but the status used by the island still returned ready. The detailed helper window alone tracks the last failure.

**Recommended change** — Send the last copy outcome and a retry action separately from folder status. Keep the error until a successful copy.

[SnapPaste/main.swift 62–67](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/main.swift#L62-L67) · [SnapPaste/main.swift 167–184](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/main.swift#L167-L184) · [SnapPaste/main.swift 259–275](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/main.swift#L259-L275)

### 04 · History can replace a new copy before it records it

**High · Tested** — I copied a second word and requested the list before the next poll. The first row still showed the original word. Copying that row replaced the new word, and the next poll never saved it. Pressing Return in the search field uses the same first-row action.

**Recommended change** — Check for pending clipboard changes before returning the list and again before replacing the clipboard. Refresh a stale selection before accepting Return.

[ClipboardHistory/main.swift 55–66](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L55-L66) · [ClipboardHistory/main.swift 127–137](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L127-L137) · [ClipboardHistory/main.swift 241–264](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L241-L264) · [IslandClipboard.swift 384–389](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandClipboard.swift#L384-L389)

### 05 · Rapid copies lose entries

**Medium · Tested** — Two copies before the next half-second poll saved only the second. App changes that occur between polls cannot be reconstructed from the final pasteboard.

**Recommended change** — Use a shorter adaptive interval while copying, include common run-loop modes, and describe the limit accurately.

[ClipboardHistory/main.swift 50–65](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L50-L65)

### 06 · A rename can make SnapPaste skip a new image

**Medium · Tested** — I renamed a new file while SnapPaste was waiting for metadata and then marked it as a screenshot. It was still missing after the retry window. The file ID was known, but retries used the old path.

**Recommended change** — Track pending paths by file ID and restart inspection on rename without recopying already handled files.

[SnapPaste/Watcher.swift 110–143](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Watcher.swift#L110-L143)

### 07 · Some formats are accepted and then silently discarded

**Medium · Tested** — PDF-only and HTML-only clipboard items produced no rows. Both pass the format allowlist but lack a display fallback. SnapPaste accepts a PDF extension while its image decoder rejected a one-page test PDF.

**Recommended change** — Give supported documents a generic preview, rasterize a PDF when appropriate, or clearly label the format unsupported.

[ClipboardHistory/main.swift 38–43](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L38-L43) · [ClipboardHistory/main.swift 84–124](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L84-L124) · [SnapPaste/Capture.swift 66–74](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Capture.swift#L66-L74) · [SnapPaste/Capture.swift 118–126](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Capture.swift#L118-L126)

### 08 · A failed first read can be lost even after permission is allowed

**Medium · Code review** — History advances lastChange before it knows if a read succeeded. A denied or temporarily unavailable read will never be retried for that copy. The guide also shows a green check before a first copy succeeds.

**Recommended change** — Track pending permission separately from processed items, retry only temporary failures, and show confirmation after an actual successful read.

[ClipboardHistory/main.swift 61–69](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L61-L69) · [ClipboardHistory/main.swift 226–239](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L226-L239) · [FeatureSetup.swift 87–98](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L87-L98)

### 09 · Control–V can look available before it has been tested

**Medium · Code review** — In Screenshots Only mode the shortcut is registered only after a screenshot is current. The guide infers availability from permission and the absence of a prior registration error. An existing conflict may surface only after capture.

**Recommended change** — Distinguish permission granted from shortcut registered. Confirm the first registration and display any conflict where people enabled it.

[SnapPaste/main.swift 62–67](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/main.swift#L62-L67) · [SnapPaste/main.swift 215–232](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/main.swift#L215-L232) · [FeatureSetup.swift 123–133](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L123-L133)

### 10 · Offline actions can get stuck checking an old helper

**Medium · Code review** — Launch skips opening the bundled copy when an older helper process exists. A failed status probe only writes a log. An unsupported reply can leave the panel on Checking even though the connection has no usable status.

**Recommended change** — Negotiate a helper version and show an explicit incompatible or timed-out state with a safe reconnect. Preserve any in-memory list until the user chooses to quit it.

[Companions.swift 278–305](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Companions.swift#L278-L305) · [Companions.swift 345–360](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Companions.swift#L345-L360) · [IslandClipboard.swift 192–195](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandClipboard.swift#L192-L195) · [IslandClipboard.swift 277–285](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandClipboard.swift#L277-L285)

## Installation, startup and setup

### 11 · The updater can miss all three running helpers

**High · Dry run** — All three embedded tools ran from temporary macOS paths on this Mac. In a dry run without stopping anything, Setup matched only the main app. Normal app termination asks embedded tools to quit, but the installer does not verify the result on those paths. Old helpers could keep shortcuts or block a replacement.

**Recommended change** — Shut down verified embedded helpers through the running app before stopping its login job. Wait for them to exit, with a verified fallback for the old build. Leave standalone apps alone.

[install.sh 44–84](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L44-L84) · [Companions.swift 51–78](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Companions.swift#L51-L78) · [main.swift 4570–4572](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4570-L4572)

### 12 · Updates from older versions can enable tools people never selected

**High · Code review** — A fresh install initializes missing Clipboard and SnapPaste preferences to off. An update with no preferences treats both as on. Margin Study also defaults to starting in the background. This matters most on a pre-2.0 upgrade.

**Recommended change** — Use explicit opt-in for new data-reading features on upgrades. Preserve prior explicit choices and explain which background processes will start.

[Companions.swift 198–204](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Companions.swift#L198-L204) · [Companions.swift 225–247](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Companions.swift#L225-L247) · [main.swift 4541](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4541) · [install.sh 199–211](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L199-L211)

### 13 · Setup can freeze during a slow install or rollback

**Medium · Code review** — The setup window reads the child process output and waits for it to exit on the main thread. Startup polling alone can take close to ten seconds. There is no progress indicator.

**Recommended change** — Run the task asynchronously, show progress and prevent duplicate updates while it runs.

[Setup.swift 35–48](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/Setup.swift#L35-L48) · [Setup.swift 64–79](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/Setup.swift#L64-L79) · [install.sh 224–234](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L224-L234)

### 14 · A damaged installation can block the advised reinstall

**Medium · Code review** — If the launch plist is missing while the app remains, Setup offers Update but the script rejects the existing path. A missing executable also fails the app check. The suggested rerun cannot repair either case.

**Recommended change** — Add a repair flow for verified NotchIsland remnants and a distinct recovery message for unknown files. Preserve ambiguous paths and provide a backup option.

[Setup.swift 6–11](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/Setup.swift#L6-L11) · [install.sh 17–42](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L17-L42) · [IslandStartup.swift 52–64](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandStartup.swift#L52-L64)

### 15 · The installer accepts a downgrade without saying so

**Medium · Code review** — The dialog checks for the presence of an app, never its version. Opening an older Setup offers Update and Restart even when the installed version is newer.

**Recommended change** — Compare both version numbers before installing. Show the source and destination versions and ask explicitly before a downgrade.

[Setup.swift 6–27](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/Setup.swift#L6-L27) · [install.sh 96–101](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L96-L101) · [install.sh 199–222](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L199-L222)

### 16 · A successful install does not prove the island reached a usable state

**Medium · Code review** — Two matching process IDs 350 ms apart are enough for Setup to report success. An app that cannot create a panel or connect a service can satisfy the check. The app also exits its startup method early if no screen is available.

**Recommended change** — Have the installed app acknowledge a ready panel and both local services. Wait for a display-change notification when started without a screen.

[install.sh 221–235](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L221-L235) · [main.swift 4411–4431](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4411-L4431) · [main.swift 4540–4562](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4540-L4562)

### 17 · Finish Later is remembered as completion

**Low · Code review** — Closing the window saves the completed identifier, including when the button says Finish Later. Next launch does not automatically offer to resume incomplete setup.

**Recommended change** — Label the action Close for now, show the menu path for reopening, or save the current page and offer Resume Setup.

[FeatureSetup.swift 262–265](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L262-L265) · [FeatureSetup.swift 344–365](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L344-L365)

## Weather

### 18 · Weather can get stuck waiting for location after wake

**High · Tested** — I simulated location approval while the Mac was asleep, waited past the permission deadline, then simulated wake and a forced refresh. Weather stayed in the asking state and made zero location requests. This is a specific failure path. It does not explain every failed refresh.

**Recommended change** — On wake, recheck authorization and clear any pending request whose prompt has finished. Start one lookup or show a retry action.

[IslandTools.swift 419–431](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandTools.swift#L419-L431) · [IslandTools.swift 447–487](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandTools.swift#L447-L487)

### 19 · The guide can show healthy weather when no forecast is available

**Medium · Code review** — The setup row checks the permission and selected source only. A failed lookup, stale response or network outage can still show the same green check.

**Recommended change** — Include the last successful reading time, current phase and Retry in the setup row. Distinguish permission from actual forecast availability.

[FeatureSetup.swift 219–231](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L219-L231) · [FeatureSetup.swift 447–451](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L447-L451) · [IslandTools.swift 298–312](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandTools.swift#L298-L312)

## Music, lyrics and YouTube Music

### 20 · YouTube Music can confirm a jump without evidence of movement

**Medium · Tested** — With a simulated player paused at second 23, the code marked a requested jump to 23.94 confirmed by another 23-second sample. The display anchored to 23.94. That reading alone cannot prove movement or failure.

**Recommended change** — Treat an unchanged, rounded sample as ambiguous. Keep the source position until movement or a higher precision slider confirms the change. Keep failures quiet as requested.

[YouTubeMusic.swift 323–347](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L323-L347) · [YouTubeMusic.swift 371–392](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L371-L392) · [main.swift 707–729](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L707-L729)

### 21 · Different recordings can share one song identity

**Medium · Tested** — Two simulated YouTube tracks on different albums with the same title, artist and duration received the same key. The native key also omits the persistent track ID already returned by the player. A collision can reuse lyrics, calibration or artwork.

**Recommended change** — Prefer a stable player or video ID. When unavailable, include album and other reliable metadata, with tests for late metadata.

[YouTubeMusic.swift 239–245](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L239-L245) · [main.swift 837–843](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L837-L843) · [main.swift 860–902](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L860-L902)

### 22 · The lyric search can select the wrong version

**Medium · Tested** — A mismatched result survived normal search ranking. The broader matcher accepted the short title “thing” within “something” for the same artist and duration. The first parseable timed result wins.

**Recommended change** — Require a minimum match on all search paths. Compare whole title tokens, artist, recording duration and version before ranking.

[main.swift 1045–1089](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1045-L1089) · [main.swift 1107–1124](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1107-L1124)

### 23 · Imported lyric files can lose or display timestamps

**Medium · Tested** — Two timestamps on one row produced one occurrence and left the second tag visible. A file with a UTF-8 byte order mark lost the opening line. Equal-time entries also compete for one active position.

**Recommended change** — Normalize the file header, expand repeated timestamps, and group simultaneous lines for display. Reject invalid or nonfinite times.

[main.swift 1146–1180](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1146-L1180) · [main.swift 1217–1228](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1217-L1228) · [main.swift 1274–1282](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1274-L1282)

### 24 · Some localized YouTube Music buttons are ignored

**Medium · Tested** — The parser recognized none of four sample play labels in Italian, Portuguese, Korean and Dutch. The player bar may be found but rejected when its toggle label is unfamiliar.

**Recommended change** — Prefer stable control identifiers and playback attributes. Keep localized labels as fallbacks and test more languages.

[YouTubeMusic.swift 213–219](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L213-L219) · [YouTubeMusic.swift 644–660](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L644-L660) · [YouTubeMusic.swift 679–707](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L679-L707)

### 25 · One missed native player read can blank Now Playing

**Medium · Code review** — An Apple Music or Spotify script timeout yields no track. If no other source answers, the current art, title, clock and lyrics are cleared immediately. YouTube has a short grace period.

**Recommended change** — Keep the last good native sample briefly while its process is alive. Clear immediately on quit and let a newly playing app win.

[main.swift 743–753](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L743-L753) · [main.swift 833–843](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L833-L843) · [main.swift 867–873](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L867-L873) · [YouTubeMusic.swift 263–275](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/YouTubeMusic.swift#L263-L275)

### 26 · Album artwork can stay blank after a temporary error

**Medium · Code review** — Native artwork is requested only when the key changes. A missing Apple Music cover or a failed Spotify request leaves no retry on later samples of that track.

**Recommended change** — Retry with a short bounded delay while the same track is active. Cancel the retry on a song change.

[main.swift 751–781](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L751-L781) · [main.swift 896–916](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L896-L916)

### 27 · Pausing near a word boundary can move the highlight backward

**Low · Tested** — The simulated position lost 0.25 seconds of display lead on pause. A word or line beginning in that interval can lose its highlight. The lead while playing was intentional.

**Recommended change** — Freeze the displayed lyric position on pause. Preserve the requested lead while playing and reset on an explicit seek.

[main.swift 1265–1282](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1265-L1282)

## Timers, events and downloads

### 28 · Repeated pause and resume extends a timer

**Medium · Tested** — A five-second timer still showed five seconds after four 0.36-second runs. The code rounds remaining time up, then reuses the rounded value to resume.

**Recommended change** — Store fractional time when paused. Round only for the label and compare deadlines on resume.

[main.swift 1831–1838](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1831-L1838) · [main.swift 1890–1899](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1890-L1899) · [main.swift 1920–1932](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1920-L1932)

### 29 · Two timers finishing together generate one alert

**Medium · Tested** — In a simulated simultaneous finish, only one timer ID appeared across 15 seconds. The other was already marked processed. The compact display picks the first finished timer while the editor selects the last.

**Recommended change** — Group simultaneous completions or queue them, and make the compact view open the same timer it displays.

[IslandActivities.swift 258–277](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandActivities.swift#L258-L277) · [main.swift 1850–1855](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1850-L1855) · [main.swift 1920–1935](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1920-L1935)

### 30 · Simultaneous calendar events hide each other

**Medium · Tested** — Two appointments starting at the same time produced one event ID throughout the reminder window. The selection always takes the first eligible event.

**Recommended change** — Group overlapping events or rotate through unseen reminders. Reconcile changes and cancellations by event ID.

[ActivitySources.swift 69–87](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/ActivitySources.swift#L69-L87) · [ActivitySources.swift 105–121](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/ActivitySources.swift#L105-L121)

### 31 · A temporary folder outage turns download tracking off

**Medium · Code review** — An unavailable or renamed download folder sends a failure that clears the saved folder. A disconnected drive or unavailable cloud folder then needs manual setup again.

**Recommended change** — Keep the user’s chosen folder through temporary failures. Retry on wake or remount and offer a separate change-folder action.

[ActivitySources.swift 281–292](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/ActivitySources.swift#L281-L292) · [ActivitySources.swift 332–336](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/ActivitySources.swift#L332-L336) · [IslandActivities.swift 530–549](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandActivities.swift#L530-L549)

### 32 · Some activity cards expire before they become visible

**Low · Code review** — Expiration starts when a card enters the board. A higher-priority card can cover its entire lifetime. The displaced card can still be marked seen.

**Recommended change** — Allow a short queue for actionable alerts, coalesce duplicates and measure display time from first appearance.

[IslandActivities.swift 174–198](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandActivities.swift#L174-L198) · [IslandActivities.swift 221–255](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandActivities.swift#L221-L255)

## Margin Study

### 33 · Margin Study can say Ready before it can answer

**Medium · Code review** — The status checks screen access and shortcut registration. It never checks whether the selected provider is signed in, has a key, or is available on this Mac. A new installation can pass setup and fail on its first question.

**Recommended change** — Show separate Capture ready and Answer provider states. Offer an offline sample and an explicit provider check that sends no screen content.

[MarginStudy/MarginStudy.swift 338–344](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/MarginStudy.swift#L338-L344) · [MarginStudy/PracticeProvider.swift 20–41](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/PracticeProvider.swift#L20-L41) · [FeatureSetup.swift 135–151](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/FeatureSetup.swift#L135-L151)

### 34 · A canceled selection clears the previous answer

**Medium · Code review** — The previous result is cleared as soon as a new selection begins. Escape or a failed drag returns without restoring it, so the book can lose the answer the user was reading.

**Recommended change** — Keep the last completed answer separate from the in-progress selection. Replace it on success and honor explicit Clear, sign-out and privacy resets.

[MarginStudy/PreviewPractice.swift 193–223](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/PreviewPractice.swift#L193-L223) · [StudyReader.swift 457–469](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/StudyReader.swift#L457-L469)

### 35 · Margin Study retains the latest image after hiding the answer

**Medium · Code review** — The reader clears its copy on screen sleep or a user switch. The helper keeps the last image and answer and can supply the answer again when the connection resumes. This is relevant for sensitive questions.

**Recommended change** — Define a retention option. Discard the captured image once no longer needed and let users clear the last result on lock while preserving the usual reread feature.

[MarginStudy/PreviewPractice.swift 223–233](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/PreviewPractice.swift#L223-L233) · [MarginStudy/PreviewPractice.swift 275–281](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/PreviewPractice.swift#L275-L281) · [StudyReader.swift 259–275](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/StudyReader.swift#L259-L275) · [StudyReader.swift 378–386](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/StudyReader.swift#L378-L386)

## ChatGPT

### 36 · The ChatGPT panel can still be open after wake

**Medium · Code review** — The host closes Camera and Clipboard on sleep or switching users, but excludes the chat page. The chat view keeps the draft and conversation in memory.

**Recommended change** — Hide the chat panel on the same events. Keep the draft in memory for reopening unless the user chooses to clear it.

[main.swift 4450–4453](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4450-L4453) · [main.swift 4595–4597](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L4595-L4597) · [IslandChat.swift 115–126](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L115-L126)

### 37 · Stopping a reply can erase both the text received and the question

**Medium · Code review** — Stop cancels the task. Cleanup discards the partial reply. If the user already started a new draft, it also skips restoring the previous prompt. The exchange is added only after success.

**Recommended change** — Keep partial replies labeled Interrupted with Copy and Retry. Restore the original question without overwriting a new draft.

[IslandChat.swift 148–163](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L148-L163) · [IslandChat.swift 258–276](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L258-L276) · [IslandChat.swift 598–610](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L598-L610)

### 38 · Reading older messages gets interrupted while an answer streams

**Low · Code review** — Each text update scrolls to the bottom unless text is actively selected. Manually scrolling up to read a previous reply does not suspend following.

**Recommended change** — Follow only while the scroll view is near the bottom. Show a jump-to-latest control when the user has scrolled up.

[IslandChat.swift 548–583](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L548-L583)

### 39 · Long sessions keep growing in memory

**Low · Code review** — Every successful exchange is retained for the entire session. Only the last four are used for new requests. The full array is combined with the streaming reply for display.

**Recommended change** — Bound retained history by memory or page older turns. Keep New Chat and sign-out clearing behavior.

[IslandChat.swift 41–49](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L41-L49) · [IslandChat.swift 119–126](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L119-L126) · [IslandChat.swift 258–275](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandChat.swift#L258-L275)

## Audio, AirPods and camera

### 40 · Beat lighting can stop trying until the player changes

**Medium · Code review** — After three unsuccessful audio tap starts on the same route, the polling task continues but never starts another attempt. This can outlast a temporary device or approval problem.

**Recommended change** — Retry with a capped backoff while visible, reset on wake or approval, and stop polling when the effect is not visible.

[main.swift 2483–2512](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L2483-L2512)

### 41 · Turning off AirPods alerts still runs the battery lookup

**Low · Code review** — The monitor starts independently of the alert switch and can launch a Bluetooth report on connection or wake. The setting is checked only when showing the alert.

**Recommended change** — Start and stop the monitor with the setting. Read levels on demand if another feature needs them.

[main.swift 3027–3037](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L3027-L3037) · [AirPods.swift 208–219](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/AirPods.swift#L208-L219) · [AirPods.swift 300–335](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/AirPods.swift#L300-L335) · [IslandActivities.swift 414–427](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandActivities.swift#L414-L427)

### 42 · Camera tracking can be switched on when no tracking output exists

**Low · Code review** — If the camera session cannot add the tracking output, setup continues with preview. The tracking button has no way to show that face tracking is unavailable.

**Recommended change** — Report tracking capability independently from preview availability and disable the switch when the output cannot be attached.

[IslandCamera.swift 59–83](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandCamera.swift#L59-L83) · [IslandCamera.swift 139–170](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandCamera.swift#L139-L170)

## File shelf and AirDrop

### 43 · One unreadable file discards the whole drop

**Medium · Code review** — The receiver collects valid URLs, but when any item fails it shows a warning without invoking completion for the valid files. One provider that never answers also stalls the group.

**Recommended change** — Report the failed items, return partial success for the shelf, and ask before sending a partial AirDrop. Bound the wait for providers.

[IslandTools.swift 801–822](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandTools.swift#L801-L822)

## Performance and responsiveness

### 44 · Searching large clipboard entries can delay other copies

**Medium · Measured** — The helper performs full-text search on the same main thread as its clipboard poll. With 28 synthetic entries of about 1 MiB each, a search with no match took a median of 368 ms. With one entry it took 14 ms. These are large test entries. Ordinary short copies may be much faster.

**Recommended change** — Filter an immutable snapshot off the main thread, cancel obsolete searches and return only the latest result. Check that a new copy still appears during a long search.

[ClipboardHistory/main.swift 50–65](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L50-L65) · [ClipboardHistory/main.swift 241–254](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/main.swift#L241-L254) · [ClipboardHistory/NotchLink.swift 121–132](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/NotchLink.swift#L121-L132) · [IslandClipboard.swift 77–96](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/IslandClipboard.swift#L77-L96)

### 45 · Large covers can delay the player interface

**Medium · Measured** — Spotify loads the image and samples the palette on the main actor. YouTube Music also samples covers there. On a synthetic 3000 × 3000 PNG, image creation and sampling took 41–42 ms. A 640 × 640 JPEG took under 0.3 ms. Actual cover sizes vary.

**Recommended change** — Decode a downsampled image and calculate its colors off the main thread. Check the current track before displaying it. Compare frame times across repeated skips with cached and uncached covers.

[main.swift 71–83](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L71-L83) · [main.swift 905–916](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L905-L916) · [main.swift 943–974](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L943-L974)

### 46 · Unchanged player samples still notify the interface

**Low · Measured** — Ten repeated empty player samples sent 110 model change notifications. Ten identical paused samples sent 60. The main island and lyrics observe this model. SwiftUI can combine notifications, so these counts cannot be read as frame counts.

**Recommended change** — Skip redundant assignments, clear empty state once and keep the playback clock separate from track metadata. Preserve timing corrections. Compare view updates and CPU with a paused track and with no player open.

[main.swift 436–453](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L436-L453) · [main.swift 605–611](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L605-L611) · [main.swift 867–880](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L867-L880) · [main.swift 1668–1673](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L1668-L1673) · [main.swift 2803–2816](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/main.swift#L2803-L2816)

## Distribution, documentation and tests

### 47 · The wrong installer is easy to share

**High · Verified** — Release/NotchIsland-Setup.zip and Release/NotchIsland-Setup copy.zip contain 2.0.0. Release/personal contains 1.5.0. Release/local-2.0.1/NotchIsland-Setup.zip matches the GitHub asset digest. Its embedded app matches the installed copy. This mix-up affects the local release folder.

**Recommended change** — Use versioned output folders and validate the embedded versions of both Setup and the app against the intended tag before publishing. Keep private builds separate.

[build.sh 11–17](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/build.sh#L11-L17) · [build.sh 48–53](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/build.sh#L48-L53) · [test.sh 50–81](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/test.sh#L50-L81)

### 48 · The version and setup illustrations disagree with the app

**Medium · Verified** — The published README identifies the app as 2.0.0. The original local release notes link to 2.0.0, although the live GitHub notes point to 2.0.1. The original Clipboard History and SnapPaste illustrations were identical. The updated local guide uses separate examples for each tool.

**Recommended change** — Updated locally in this review. Generate versioned links from the tag and verify future setup images and headings before publishing.

[README.md 1–15](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/README.md#L1-L15) · [release.md 1–24](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/release.md#L1-L24) · [.github/workflows/release.yml 14–29](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/.github/workflows/release.yml#L14-L29)

### 49 · Public downloads lack Apple notarization

**Medium · Verified** — The reviewed installer and installed app use ad hoc signatures. The tag workflow selects the local build mode. It skips Apple notarization, so people may see a verification warning. A replacement build may also require fresh permission approvals.

**Recommended change** — Disclose the signing status. For a verified download, use the existing notarization path only with an authorized Developer ID and check the final archive.

[build.sh 11–32](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/build.sh#L11-L32) · [build.sh 76–106](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/build.sh#L76-L106) · [.github/workflows/release.yml 14–28](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/.github/workflows/release.yml#L14-L28)

### 50 · The release suite misses user-facing failures

**Medium · Code review** — The tag workflow runs the baseline suite and a simulated login manager. It skips optional UI tests, actual temporary helper paths, and an end-to-end test that a SnapPaste image appears in History. The individual tests passed despite the combined failure.

**Recommended change** — Add isolated cross-tool and relocated-path tests. Run window tests in a logged-in GUI session and document a clean-install check before release.

[.github/workflows/release.yml 14–29](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/.github/workflows/release.yml#L14-L29) · [test.sh 20–52](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/test.sh#L20-L52) · [Tests/run.sh 5–51](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Tests/run.sh#L5-L51)

### 51 · Strict Swift concurrency checks report isolation warnings

**Low · Verified** — All five targets passed type checking in Swift 5 mode. Complete concurrency checking reported warnings at 135 distinct source locations under the review SDK. Several warnings can share one cause. The count does not establish that a crash occurred.

**Recommended change** — Prioritize UI calls outside the main actor and mutable state crossing queues. Enable stricter checks per target as the warnings are addressed.

[SnapPaste/Interface.swift 5–12](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Interface.swift#L5-L12) · [SnapPaste/Watcher.swift 24–42](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/SnapPaste/Watcher.swift#L24-L42) · [ActivitySources.swift 99–119](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/ActivitySources.swift#L99-L119)

### 52 · Build paths can drift apart

**Low · Code review** — The host source list is repeated in the source installer, release builder and default test runner. The two NotchLink.swift files also carry the same protocol and retry logic in separate copies.

**Recommended change** — Use a shared host file list and a shared helper link source. Test both build paths after a file is added.

[install.sh 112–115](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/install.sh#L112-L115) · [build.sh 54–58](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/packaging/build.sh#L54-L58) · [Tests/run.sh 40–45](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Tests/run.sh#L40-L45) · [ClipboardHistory/NotchLink.swift 1–30](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/ClipboardHistory/NotchLink.swift#L1-L30) · [MarginStudy/NotchLink.swift 1–30](https://github.com/William168899/NotchIsland/blob/08c4ddeb0181e52a8c8f50c1895c32650513af05/Suite/MarginStudy/NotchLink.swift#L1-L30)

## Checks and limitations

| Area | Result |
| --- | --- |
| Installed release | The installed app matched the app in the local 2.0.1 Setup bundle. The running login job had one host and three helper processes. The helper responses showed connectivity at the time checked. |
| Distribution | The SHA-256 digest of `Release/local-2.0.1/NotchIsland-Setup.zip` matched the [GitHub release asset](https://github.com/William168899/NotchIsland/releases/tag/v2.0.1). Architecture and signature checks passed. Intel was checked as a binary target only. |
| Installer | `bash packaging/test.sh Release/local-2.0.1` passed in an isolated home with a simulated login manager. Coverage includes fresh setup, migration, update, rollback, uninstall and path collisions. The real running app was left alone. |
| UI | `bash Tests/run.sh --guide-window` and `--menu-bar` passed. They exercised guide navigation, smaller layouts, hiding and restoring the capsule, and SnapPaste controls. |
| Music | The suite covered 324 player combinations. `--youtube-window` passed in the test web player for foreground and background seeks. The optional `--beat-route` check could not find a live YouTube Music audio route. |
| Margin Study | `--study-window` passed 80 selection scenarios. ScreenCaptureKit returned no eligible display to the test process. A separate test rendered its own sample native and web views. OCR and local arithmetic returned 24 for both. Live screen capture remains unverified. |
| Other features | Automated checks covered weather, battery, AirPods data, camera lifecycle, gestures, activities, file handling, lyrics, chat and beat calculations. These used fixtures. No third-party account, actual AirDrop transfer, camera feed, personal clipboard contents or live location was needed. |

### Screenshot tests

SnapPaste wrote these generated images to a private pasteboard. History was empty before each case. Its 8 MiB cap applies to the sum of all stored representations. The original file was preserved.
    
| Sample in pixels | PNG bytes | TIFF bytes | SnapPaste copied | History entries |
| --- | ---: | ---: | --- | ---: |
| 480 × 300 | 11,041 | 579,406 | Yes | 1 |
| 3024 × 1964 | 160,756 | 23,761,486 | Yes | 0 |
| 3840 × 2160 | 211,851 | 33,183,126 | Yes | 0 |

### Performance measurements

The optimized Swift probes used generated data. For each search size, the median covers seven misses. Each cover result gives the two medians from independent runs of eleven iterations. These checks isolate code paths. They do not measure dropped frames, everyday battery drain or the frequency of the failures.

| Scenario | Result | How to check a fix |
| --- | --- | --- |
| Search without a match, about 1 MiB per text entry | 1 entry 13.5 ms · 8 entries 110.8 ms · 28 entries 367.6 ms | Search while making another copy. The new item should be recorded while filtering runs. |
| Load and sample a 640 px JPEG | 0.22 and 0.26 ms | Check the player still shows the right colors and cover after rapid skips. |
| Load and sample a 3000 px PNG | 42.43 and 40.90 ms | Look for main-thread work and hitching with large artwork. |
| Ten identical samples | 110 model notifications for no player · 60 for a paused track | Compare view updates with no player and while paused. Confirm the visible clock still advances during playback. |

### Reproducing the important checks

1. On a private pasteboard, create a sample image, write newer text, then attach the screenshot marker. Check that the newer text survives. For History, sample one word, write another, request the list before polling, then choose the first row and poll again.
2. In a temporary screenshot folder, save invalid image data with the screenshot marker. Let the watcher exhaust retries. Compare its copy result with the Setup status.
3. Use an isolated preferences domain and simulated location service. Begin with permission undetermined, start a request, mark the app asleep, grant access and let the request time out before wake. Check whether a forced refresh starts a lookup.
4. For upgrades, use a disposable login session with all three tools open. Compare process paths against the installer’s matching rules. The dry run only checked matching and sent no termination signals.
5. The published ZIP matched the SHA-256 digest of the local 2.0.1 package, `c310e82c2dcc77f12d8227d5a75bad05a55b4aac4d7756ca04cb49c8d9832e47`. The installed bundle matched the one embedded in that package.

## Before publishing a fix

- [ ] Upgrade a fresh 2.0.0 installation with all three helpers running and confirm there is only one current process per tool.
- [ ] Paste a small crop and a full-size screenshot, confirm both History entries and repeat while copying text during a delayed save.
- [ ] Check first launch, denial, later approval and wake during a location prompt.
- [ ] Test a sign-in and an answer provider with a designated test account and a non-sensitive question.
- [ ] Repeat paused and playing seeks in a real YouTube Music web app and check the audio route.
- [ ] Compare the app version, setup version, release notes, ZIP and published checksum on both supported architectures.

Reviewed on Apple silicon with macOS 27.4. The public build uses ad hoc signing. See [Apple’s download guidance](https://support.apple.com/en-us/102445) for verification prompts.
