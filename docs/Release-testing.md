# Notcha release checks

Use this checklist before publishing a Mac download. Record the tag, ZIP checksum, macOS version, processor and result for each test. Mark a skipped check as untested. Keep personal account details, clipboard contents and screenshots out of the report.

## Automated checks

From the project root in a Mac developer account with Xcode 26 or later, run the commands below. The package test uses temporary files and a simulated login manager. It leaves the live LaunchAgent and the installed app alone.

```sh
bash packaging/check-swift.sh
bash packaging/build.sh
NOTCHISLAND_TEST_SOURCE=1 bash packaging/test.sh
bash Tests/desktop.sh --required
bash Tests/run.sh --loopback
bash Tests/run.sh --player-performance
```

- Both the ZIP installer and the source installer must pass. Check that Setup, Notcha and each helper have the intended architecture slices in the ZIP. The source installation builds the host for the current Mac.
- The desktop checks exercise generated windows on a logged-in desktop. They should cover help, navigation, a smaller screen, the menu bar switch, SnapPaste controls, player jumps, area selection, local arithmetic and full-screen panel visibility. A skipped desktop job on CI leaves this check open.
- The loopback check uses a local sign-in callback with test data. The player comparison uses generated artwork and simulated samples. Treat timings as measurements from the test Mac.
- Run `bash Tests/run.sh --study-window` where ScreenCaptureKit can supply a display for the self-owned test window. A missing display leaves this check open. The separate study view test uses the app’s own rendered content and cannot verify macOS capture access.
- Check the matching release notes with `bash packaging/release-notes.sh v2.1.1`, substituting the intended tag. Verify that the README, both app versions and the links agree.
- For a public download, follow [signing and notarization](../packaging/NOTARIZATION.md). Use the final extracted ZIP with `bash packaging/test.sh Release/notarized/2.1.1 --notarized`, substituting the version.

Before tagging, run **Actions → Check and publish Mac installer → Run workflow** on **main** with **Verify and publish a notarized draft** unchecked. This checks the version in the app, builds both architectures and tests the installer on GitHub’s Mac. Publishing requires a release tag and a separate, explicit draft check.

## Fresh Mac or disposable test account

Use a clean account without a previous login job, permissions, companion apps or saved preferences. Keep a display connected. For a public candidate, download the final ZIP through a browser so the test includes the normal download checks. Stop on an unverified developer, damaged file or malware warning and review the signing results.

- [ ] Expand the ZIP, open **Notcha Setup** and check the displayed version. Click **Install** once. The progress indicator stays responsive, a second installation cannot start and the N appears in the menu bar.
- [ ] Hover at the top center of the display. There is one working island and one N icon. No helper gets a separate menu bar button. Hide the N in Menu Bar Controls, then use the island’s right-click menu to bring it back.
- [ ] Leave every tool off, visit **Music** and click **Finish Later**. Quit and reopen Notcha. The guide resumes on Music. Complete the last page using **Done**, then reopen again. The guide stays closed.
- [ ] Enable Clipboard History. Copy two harmless words a second apart. Pasting the older one leaves History open. Deny access in a separate test, then allow it. Confirm the first permitted copy appears and Setup reflects the actual status.
- [ ] Enable SnapPaste. Use **⇧⌘5 → Options → Save to** to select a folder. Capture a small area and a full display of test content. Paste into Notes with **⌘V**, inspect History → Images, then paste again from History. The source files stay in the folder. Copy some text while a later screenshot is still being saved and confirm that newer text survives.
- [ ] Open SnapPaste in the guide and in the clipboard panel. A ready folder gets one green check. Neither view should request keyboard access. In **Setup → Controls**, pause and resume copying and try **Copy Last Screenshot**. Verify that ⌘V pastes into a native editor.
- [ ] Start Margin Study. Review **Study answers** separately from screen access. Use **Try sample**, then open [the practice page](../Tests/StudySample.html) in Chrome. Approve only the permission offered for area capture. Press **⌃⌥R** and drag around the expression once. Confirm **24**, a brief preview and a readable answer in the book. Cancel the next drag. Lock the screen and check the default clearing behavior after unlocking.
- [ ] If using an answer provider, run **Check setup** and check a harmless sample with an authorized test account. A saved key alone cannot prove billing or access. Confirm signing out clears the session.
- [ ] Reopen after logging out and in. Only tools explicitly enabled to start with the island should run. Make a fresh copy and repeat one screenshot check.

- [ ] Reopen each setup tab after changing access. Match green checks to their labels. A saved sign-in or API key must not imply a successful request. Verify that taking the first screenshot does not open a keyboard permission dialog.

## Hardware and everyday use

- [ ] Check the mirror has no light or brightness control. Verify tracking and closing still work.
- [ ] Update from NotchIsland.app with the icon hidden. Verify one Notcha.app, one login item, the same hidden preference, and three connected helpers. Click Restore Icon in the island’s settings. Verify that the N appears, then switch Notcha off and on in Menu Bar Controls.
- [ ] Verify the timer opens at 0 min 0 sec with Start disabled. Start two timers, pause one and hover over Home and Now Playing. The selected countdown should be visible without hovering over the timer itself. Reopen the duration picker to check its reset.

- [ ] With authorized test players, switch between Apple Music, Spotify and the YouTube Music Safari web app. Check player priority, pause, a short seek, a long seek, a fast skip and cover changes. Use a local test LRC file and check that a paused highlight stays still.
- [ ] Play a track and start a timer. Open the [silent test page](../Tests/FullScreenVideo.html) locally in Safari. Try both video and page full screen, starting from a normal window and again from a full-screen Safari window. Also try a borderless player, Split View and the island’s own lyrics view. Album art, countdown, alerts and previews should disappear. Hold the pointer at the very top center for 175 ms, then move away. Verify the island opens and hides again even with History pinned. Check that the timer kept counting and the previous desktop pin setting still works.
- [ ] With two displays, play full-screen video in Safari on the MacBook and switch focus to a window on the other display. The island should stay hidden on the MacBook even when the video controls fade away. Then switch the video to the other display. The island should be visible on the MacBook’s regular desktop. Repeat with the menu bar set to stay visible, then a maximized desktop window. Check Space transitions and waking from sleep.
- [ ] Check that the expanded island pulses with the music and its wave responds to stronger beats. Pause to confirm the light settles, then check Reduce Motion, a player change and recovery after wake.
- [ ] Swipe horizontally with two fingers over the notch and full-screen player. Right advances one track and left goes back one. Try both natural scrolling settings. Check that vertical lyric, timer and volume scrolling never changes tracks.
- [ ] With natural scrolling both on and off, scroll up and down on Home, the open sound row, the speaker, play, previous and next, including both full-screen layouts. Watch the percentage and verify it disappears. Check that a sideways tail on a volume adjustment cannot skip, a diagonal tail on a skip cannot change volume and the timer still scrolls separately.
- [ ] Start a horizontal swipe on each timeline. Check the time preview, reverse direction and lift to seek once. Repeat with track swipes disabled and while paused. Verify a song change during a gesture cancels the preview.
- [ ] Check the active lyric is sharp. Scroll vertically, including with momentum. All lyrics should become clear until the five-second reading period ends or you select a line. Check Increase Contrast and Reduce Motion.
- [ ] Exercise the offline responses in Tests/PlayerChecks.swift for mixed scripts, short titles, Traditional and Simplified Chinese, Romanization, localized album and duet titles, the Jay Chou recording with missing credits, delayed metadata, different-length video cuts and conflicting recordings. Plain lyrics should scroll without seeking. A late result must never replace a new track or imported LRC.
- [ ] Click the cover to open full-screen lyrics. Check that the blurred cover colors stay still through strong beats, pauses and seeks, with no wave. Switch tracks and confirm the background picks up the new cover colors. Try bright and grayscale covers and check lyric contrast. Return to the expanded island and confirm the wave and lighting resume during playback.
- [ ] Test weather once without permission, then allow it. Sleep and wake the Mac and check the time of the next successful forecast. Disconnect and restore the network to confirm retry guidance.
- [ ] Finish two short timers together during other alerts. Check two simultaneous test events. Disconnect and reconnect a test download folder and verify that its saved selection survives.
- [ ] Start a long browser download in the selected folder. After three seconds check for a slim blue bar below the closed notch. Hover on Home and Now Playing to see progress on the same glass surface as the controls. Repeat with an unknown total and two simultaneous transfers. Confirm a pause keeps the bar visible, canceling clears it without a check, and a finished file gets a green check and a working **Show** button.
- [ ] Check the download bar stays hidden in full screen until hover. Check the compact playback meter follows both dark and pale album colors. Enable Reduce Motion and verify the download bar still reports progress without a sweep.
- [ ] Run the simulated discharge tests for amber at 20% and red at 2%, skipped readings, reconnecting, sleep and suppressed alerts. Run the desktop activity test with `bash Tests/run.sh --activity-window` to verify published progress and both notch widths.
- [ ] Connect AirPods with a custom name while another output is active. Expect one popup, even if battery readings arrive later. Disconnect and reconnect, then reselect an already-listed pair. Check that starting the app with connected headphones, falling back to a speaker and disabling AirPods alerts stay silent.
- [ ] Test camera preview with and without tracking support. Verify that the mirror, chat and clipboard close on lock.
- [ ] Drag a readable file with a missing one. Confirm the shelf retains the readable file. Cancel partial AirDrop at its confirmation and verify nothing was sent.
- [ ] Repeat on an external display, an Intel Mac and an Apple silicon Mac where available. Record any hardware or OS versions that still need coverage.

## Update, recovery and public verification

- [ ] Use the [in-app update checks](Updates.md) with a test installation. Verify only metadata is fetched in the background, and **Later**, **Cancel**, invalid signatures and stale versions leave the old copy running.
- [ ] Verify the ZIP signature with the same public key embedded in the previous release. Confirm the GitHub draft contains the ZIP, its exact checksum and its detached signature.
- [ ] On a disposable Mac, start an update from 2.1.1 with a newer signed test release. If macOS blocks the launch, confirm **Show in Finder** selects the original installer and the guide link opens Apple’s support page. Confirm that reopening requires fresh confirmation. Keep macOS protections enabled.
- [ ] Remove only the staged test installer and verify the updater no longer offers it. Failed signature checks must never offer an installer.
- [ ] On a separate Mac with a prior updater-enabled version, choose **Check for Updates… → Update and Restart**. Confirm a single copy, no browser, no forced guide, saved tool choices and working permissions. Record any macOS prompts.

Use disposable installations for recovery. Save temporary clipboard entries, chat and shelf items and finish timers before restarting. Never remove files from someone’s everyday installation to reproduce damage.

- [ ] On a separate Mac or test account, install a browser-downloaded ZIP and enable all three tools. Update while they are running, then check the three helper connections and the screen permission separately. Record any Finder error, especially −47. Confirm that **Study answers** appears after connection and **More features → ChatGPT → Open** works even when Margin Study is off.
- [ ] Update from the previous public version with one tool enabled and one disabled. Confirm preferences survive, the old helpers exit, only one set starts, and missing preferences stay off. Recheck macOS permissions.
- [ ] Try **Back Up and Repair** on a recognized incomplete installation. Verify the archive under `~/Library/Application Support/NotchIsland/Repairs` opens. Confirm unrelated files and standalone apps stay intact.
- [ ] Open an older Setup. The dialog must show both versions and require explicit confirmation. Cancel and verify the current copy still runs.
- [ ] Uninstall using Setup. Confirm the login item, island and embedded helpers are gone. Standalone apps and original files remain.
- [ ] After an authorized publication, download the public ZIP and checksum, compare the digest with the tested draft, repeat the fresh install and confirm the public download link opens the intended version.
