# NotchIsland

## [Download NotchIsland for Mac ↓](https://github.com/William168899/NotchIsland/releases/latest/download/NotchIsland-Setup.zip)

macOS 15 or later · Apple silicon and Intel · [Releases](https://github.com/William168899/NotchIsland/releases)

**NotchIsland 2.0.0** puts music controls, timers, files and three built-in tools at the top of your Mac’s screen. Pause your pointer at the top center to open the island. Drag a file there to keep it handy or share it with AirDrop.

| Now Playing | SnapPaste |
| --- | --- |
| <img src="docs/player.png" width="400" alt="Sample track with playback, seek and volume controls"> | <img src="docs/snappaste.png" width="400" alt="SnapPaste with screenshot, images and setup buttons"> |

## What’s new in 2.0.0

- **Clipboard History** lets you search recent copies and pin the list while you paste across apps.
- **SnapPaste** copies new screenshots to the clipboard and keeps the original files. Paste with Command–V.
- **Margin Study** lets you select a question with Control–Option–R and reopen the explanation from the book icon.

All three tools share one installer and one menu bar capsule. The setup guide lets you enable each feature separately.

## Install

1. **[Download NotchIsland Setup](https://github.com/William168899/NotchIsland/releases/latest/download/NotchIsland-Setup.zip)** and double-click the ZIP if your browser hasn’t opened it.
2. Double-click **NotchIsland Setup** and choose **Install**. If you’re updating, save anything you need from the clipboard list, shelf or chat before choosing **Update and Restart**. NotchIsland starts now and at login for your account.
3. Follow **Set up NotchIsland**. Pick the features you want or choose **Finish Later**. Move the pointer to the very top center of your screen and pause briefly to open the island.

Setup installs one **NotchIsland.app** in your home Applications folder, including all three tools. You can move **NotchIsland Setup** to the Trash afterward. Download Setup again to update or uninstall. No additional downloads, Terminal or Xcode are needed for the built-in tools.

### Set up features

The guide opens automatically on a fresh installation. To return anytime, click the capsule in the menu bar and choose **Set Up Features…**. If the capsule is hidden, right-click the open island and choose **Settings… → Set Up Features…**. Updates keep your choices.

| Page | What you can set up |
| --- | --- |
| **Built-in tools** | Enable Clipboard History and SnapPaste, choose your screenshot folder if needed, review optional Control–V, allow screen recording for area selection and choose your Margin Study answer provider. |
| **Music** | Open Apple Music or Spotify and choose **Allow** to connect each player. Connect the Safari YouTube Music app separately. With a song playing, choose **Test** to check beat lighting. The short test stops automatically and saves no audio. |
| **More features** | Choose local weather, camera preview, upcoming calendar events, a folder for download progress or ChatGPT sign-in. Weather sends rounded coordinates to Open-Meteo. |

<img src="docs/setup.png" width="500" alt="Sample setup window showing the built-in tools, permission buttons and Finish Later option">

Each permission comes from the app or tool that uses it. Review the Mac’s prompt and approve only what you need. If prompted, choose **Quit & Reopen**, then return to the guide. Some requests appear on first use, such as when you copy a new item. You can use the clock and timers without enabling any of these features.

If a standalone copy is already running, the island can finish that session with it. To switch, save anything you need from the old clipboard list, quit the standalone tools, and reopen NotchIsland. Setup leaves standalone apps alone. After you’ve checked the built-in tools, you can move the standalone copies to the Trash.

### Menu bar

Only the NotchIsland capsule creates a menu bar item. The three built-in tools open from the island. On a Mac that ran older versions, System Settings may still list a former menu bar item. Choose **Settings…** from the capsule and turn off **Show NotchIsland in the menu bar** to hide it. The island and its tools keep running.

To bring the capsule back, open the island and right-click its background. Choose **Settings…** and turn the switch on. Choose **NotchIsland Menu…** from the same right-click menu to access all the controls while the capsule is hidden.

Clipboard History and SnapPaste wait for you to enable them on a fresh install. Use **Start with NotchIsland** in the capsule menu to choose whether Clipboard History and SnapPaste start with the island. Turning off automatic startup leaves the current session running.

**If macOS can’t verify the developer**

This build is ad-hoc signed and hasn’t been notarized by Apple. Only if you trust this download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **System Settings → Privacy & Security → Open Anyway** after the first attempt. Stop if macOS reports malware or a damaged file.

**Try it without a music player.** Scroll over the timer icon to change the minutes, then press play. Move away to see the countdown.

## Music and navigation

Hover at the top center for 0.175 seconds to open the notch. In the clock view, the center **Play** triangle opens Now Playing. Click the **house** next to the camera on the right to go back. The island resizes before the new buttons fade in. Switching views leaves playback alone, including when no music app is open.

Choose **Default Music App** from the capsule menu for Apple Music, Spotify or YouTube Music. Apple Music is the initial default. To start a song or resume a paused track, click the Play button **beside the title** in Now Playing.

If multiple apps are playing, the island follows your default. If you pause it or close it, the island follows another app that’s playing. It switches back when your default resumes. When all players are paused, the island prefers your default’s current track. Switching the controls leaves each app’s playback alone.

The island measures the camera cutout in screen points and aligns the controls to the display’s pixel grid. It checks again after a resolution change or wake. On displays without a cutout, it uses a compact centered layout. No Mac model or screen size setting is needed.

For Apple Music and Spotify, NotchIsland remembers the most recent track identifier and position in local preferences. It tries the player's queue first and restores a position only for a matching track. YouTube Music keeps its own queue and position.

### YouTube Music

1. Open [YouTube Music](https://music.youtube.com) in Safari and choose **File → Add to Dock** if you don't already have the YT Music web app.
2. Open the web app and select a song. If Now Playing shows **Connect YouTube Music**, click it once.
3. Allow **NotchIsland** in **System Settings → Privacy & Security**. Look for **System & App Protection Override** on macOS 27.3 or later or **Accessibility** on earlier versions. If offered **Choose Apps**, select just the YouTube Music web app. This permission is separate from SnapPaste's. NotchIsland automatically reconnects as the web app opens, when your Mac wakes, and after you grant access. Reconnecting leaves playback alone.

[YouTubeMusic.swift](YouTubeMusic.swift) checks the Safari web app’s manifest and page address before reading its player bar. It uses the track name, artist, album, duration, elapsed time, playback state and available buttons. It sends player commands to that bar. Regular browser tabs are outside this integration.

Click a synced lyric in the notch or in full-screen lyrics to jump to that part of the song. Dragging the progress bar works the same way. Leave the YT Music window open and unminimized. It can stay behind other apps. Plain lyrics have no timestamps to jump to.

Click the lyric normally. NotchIsland verifies the song and the seek bar before sending a Command-click directly to the YT Music window. That lets the player stay behind another app. A small ring on the progress bar marks the requested time if the jump takes more than a moment.

The highlight follows the time YT Music reports. The island allows up to 6.5 seconds for a long jump or buffering. It retries an ignored click once and can make a small correction if the player lands early or late. If the jump fails, the ring clears quietly. Longer tracks and narrow windows can make jumps less precise.

When the player provides an album link, NotchIsland requests the public album page and its cover from YouTube and Google. A video link can supply a thumbnail when there’s no album link. These requests omit the web app’s cookies, credentials and queue. The last 24 covers can be reused in memory. If no artwork is available, the island uses the web app icon.

During a skip, the last song stays visible while the next one loads. The island checks for the next song several times a second and stops holding the old song after seven seconds without fresh data. Closing the player or revoking access clears it on the next check.

## Controls

| To do this | Use these controls |
| --- | --- |
| Switch views | Use the house on the right of Now Playing to see the clock. Use the center triangle in the clock view to return. Paused tracks stay paused. |
| Play music | Click the Play or Pause button beside the track title. Use the adjacent buttons for previous and next, or the seek bar below the title. |
| Skip a track | With a song loaded, put the pointer over the compact player or the expanded artwork, title or lyrics. Swipe **right for next** or **left for previous** with two fingers. Turn this off with **Swipe to Change Tracks** in the capsule menu. |
| Follow lyrics | Click the album cover at either size or choose **Full-screen Lyrics** from the capsule menu. Click a line to jump to its timestamp. Scroll to browse, then click **Follow lyrics** or wait five seconds. Press **Escape** or click the inward arrows in the upper right to exit. |
| Use the camera | Click the camera beside the weather for a live mirror. Allow camera access on first use. Click **×**, press **Escape**, or click outside to stop the preview. It uses video only and never saves or sends images. |
| Fix a held word | While playing in full-screen lyrics, tap **T** as each word of a line starts, beginning with the first. Wait while the singer holds a note. Completing the line saves your timing locally. **Escape** cancels an unfinished take. Right-click the line and choose **Reset Word Timing** to undo a saved take. |
| Run several timers | Scroll over the timer icon to set minutes, even while a timer is running or paused. Scroll over seconds for finer control. Use **+** for another countdown, the arrows to switch timers and **×** to remove the selected one. Backing out of the duration picker resets it to one minute and keeps existing timers. |
| Change the volume | Scroll over the speaker to adjust volume or hover for audio controls. Click the speaker or timer icon to keep that row open while using the panel. |
| Check local weather | Click the location arrow at the top right and approve the macOS prompt. The current weather symbol and °F appear there. Click the reading to refresh. Right-click for **Weather Settings…** or to turn weather off. |
| Ask ChatGPT | Click the ChatGPT logo at the top left, then **Continue with ChatGPT**. After signing in, type a question and press Return. **Back** or Escape returns to the island. |
| Browse copied items | Click the clipboard beside ChatGPT. Search the list and click a result or press Return to copy the first match. Press **⌘V** in the destination app. The blue pin keeps the page open across copies. |
| Check AirPods | Connect your AirPods for a brief battery popup. |
| AirDrop files | Drag one or more files to the island and drop on the blue **AirDrop** target. Pick a recipient in the macOS window. You can also click **AirDrop** on the shelf or right-click one item. |
| Hold a file | Drag a file from Finder to the top center, even if the tray is hidden. Drop it, then hover over the tray to open the file or drag it to another app. Right-click to remove one item or choose **Clear**. |

The shelf holds references to the original files in memory. Removing an item leaves the file on disk. Moving the original can break its reference. Quitting clears the shelf and timers.

## Live Activities

Click the menu bar capsule and choose **Live Activities**. Battery and timer alerts briefly expand on either side of the camera. File names and event titles appear below it. When the island is open, the same information appears beneath the controls. Alerts clear automatically. Full-screen apps keep the idle island hidden.

![Sample charging, charge limit, file, timer, event, update and low battery cards](docs/activities.png)

- **Battery Alerts** are on by default. A green light travels around the island when you plug in. The battery shows your actual charge, even at a custom charge limit. An amber alert appears below 20%, with a separate red alert at 2% or lower. Reduce Motion keeps the island and its green edge still.
- **Charge Limit Alert → Automatic** uses macOS’s charged signal and watches for charging to settle near the top of the range while the Mac stays connected. For a specific target such as 80%, choose the matching percentage. This sets a reminder only. Your Mac still controls charging.
- **Timer Highlights** show starts, resumes, the final ten seconds and completion. Click the countdown to open its timer. An orange ring counts down the last ten seconds. Choose **Dismiss** to remove the finished timer.
- **Downloads…** lets you choose the folder your browser uses. The island watches that folder for common browser transfers, including Safari, Chrome and Firefox. It shows the byte count when the total is unknown. A finished download’s **Show** button reveals the file in Finder. Browsers that keep partial files elsewhere may only show completion or no activity.
- **Upcoming Events…** asks once for calendar access. macOS requires full calendar access to read events. NotchIsland reads upcoming event titles and times locally, skips all-day, canceled and declined events, and never edits events. Look for a reminder ten minutes before, one minute before and at the start.

Downloads and calendar reminders start off. Toggle either off again in the same menu. Download names and calendar details stay on the Mac.

### AirPods

A brief connection animation shows the left and right earbuds and the case. You may see a single reading, fewer gauges or just the connection status depending on what macOS reports. The icon disappears with the popup. Turn off automatic alerts under **Live Activities → AirPods Connections**. Reduce Motion keeps the illustration still.

<img src="docs/airpods.png" width="535" alt="Sample AirPods Pro connection with three separate battery rings">

[AirPods.swift](AirPods.swift) watches Core Audio for Bluetooth output changes. It matches the connected device against local Bluetooth and power reports. The first scan establishes which devices are already connected. Later updates to a reading do not replay the animation.

## Clipboard History

Click the clipboard next to ChatGPT. **History** stays open while you paste in another app. Click an entry, paste with **⌘V**, then pick the next entry. **Back** or **Escape** leaves the page. Click the blue pin if you prefer to close after each copy. Use **Text**, **Images** or **Files** to filter results. You can pause collection, remove individual entries or choose **Clear** and confirm.


[IslandClipboard.swift](IslandClipboard.swift) asks for short previews and small thumbnails while the page is open. Clipboard History searches its own list and restores the original formats when you select a result. It holds up to 50 entries in memory, skips items marked concealed or transient and clears the list when you quit Clipboard History or its host. Closing the island drops its previews. [Companions.swift](Companions.swift) connects the tools locally and checks the current user and the running executables.

### SnapPaste

Open **Clipboard → SnapPaste**. Click **Screenshot…** to close the island and open the Mac screenshot toolbar. Choose a folder in **Options → Save to**. SnapPaste watches for newly saved screenshots and copies them while keeping your files in place. **Images** shows the images Clipboard History has recorded, including screenshots within its size limits.

<img src="docs/snappaste.png" width="535" alt="SnapPaste tab with the system screenshot toolbar shortcut, image filter and setup">

Allow the screenshot folder if macOS asks. Paste with **⌘V** without extra permissions. Open **Clipboard → SnapPaste → Setup** to see the current status. Click **Controls** to pause or resume SnapPaste, open the screenshot folder or change how Control–V works.

**Optional Control–V** sends the paste command to the frontmost app. Choose **Setup** in SnapPaste. Under **Privacy & Security**, look for **System & App Protection Override** on macOS 27.3 or later, or **Accessibility** on earlier versions. If you see **Choose Apps**, limit access to the apps where you paste. You can keep using **⌘V** if Control–V is unavailable. [Apple explains how to limit app access](https://support.apple.com/en-us/149699).

If SnapPaste is missing, choose **Show App** in the setup guide after clicking **Allow**. Drag the selected SnapPaste app into the permission list. Alternatively, click **+**, press **⇧⌘G** and enter `~/Applications/NotchIsland.app/Contents/Helpers/`. Select the built-in **SnapPaste.app**. Reopen it if macOS asks.

## Update notifications

Once a day, NotchIsland checks the public [latest GitHub release](https://github.com/William168899/NotchIsland/releases/latest). A newer stable version gets a brief island notice and a persistent link in the capsule menu. **Check for Updates…** checks immediately. Turn off **Automatically Check for Updates** to check only on demand. Downloading and installing remain manual.

## Local weather

**Apple Weather on your Mac** — In Shortcuts, create a shortcut named **NotchIsland Weather** with just the **Get Current Weather** action set to **Current Location**. Run it once and allow location access. Right-click the island’s weather icon and choose **Use Apple Weather via Shortcuts**. Only select this after checking the named shortcut, since it runs automatically about every 30 minutes. Choose **Open Weather** to see the full forecast.

Apple mode uses the shortcut’s temperature and English condition text. Sun and moon icons use an approximate local daytime window from 6 AM to 6 PM. If the shortcut fails, NotchIsland retries after 15 seconds, then a minute, then every five minutes. A small clock marks an earlier reading during refresh or recovery. The app caches only the reading and its time for up to two hours. Turning off weather clears it. City searches and manually selected cities use Open-Meteo.

**Open-Meteo (default)**

Right-click the weather icon and choose **Use Open-Meteo at My Location**. Allow location access when macOS asks. A crossed-out arrow opens Location Services settings. You can also right-click and choose **Weather Settings…** to enter a city.

NotchIsland refreshes automatically after your Mac wakes. If Wi-Fi or location is still starting up, it retries after 8 seconds, then after 25 seconds, a minute, two minutes and every five minutes after that. Reconnecting to the network brings the next retry forward. A small clock marks a previous reading during recovery. The app keeps the conditions and their timestamp for up to two hours.

[IslandTools.swift](IslandTools.swift) requests a one-time location fix roughly every 30 minutes and rounds coordinates to the nearest tenth of a degree before requesting the current conditions in Fahrenheit from [Open-Meteo](https://open-meteo.com/). The island does not save your device coordinates. Manual search sends the city or postal code to Open-Meteo and saves the selected place on this Mac. Right-click the temperature and choose **Turn Off Weather** to stop updates and forget the selection.

## ChatGPT in the island

1. Click the ChatGPT logo in the expanded island and choose **Continue with ChatGPT**. Finish sign-in in your browser and allow ChatGPT plan usage if available on your account. Return to the island and click the logo again if the panel closed.
2. Press Return or click the arrow to send a question. Replies appear here as they arrive. Use the stop button to cancel a reply. **Back** preserves this chat while NotchIsland runs.
3. Drag across part of a reply and press **⌘C** to copy the selection. For the entire answer, click **Copy reply**. **Copied** confirms success.
4. Click the model name beneath the message box or **…** to choose a model inside the island. NotchIsland remembers your choice while that model is available.
5. Click the pencil for a new chat. Use **…** to manage plan usage or sign out.

[Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) uses an eligible ChatGPT plan and its usage limits. You don’t need an API key. This conversation is separate from your existing ChatGPT history. [ChatLogin.swift](ChatLogin.swift) uses browser sign-in, a temporary callback on this Mac and macOS Keychain for the sign-in credentials. To disconnect, choose **Sign Out** before uninstalling.

[IslandChat.swift](IslandChat.swift) requests the models available to your account. When you send a question, it sends your text and up to four recent exchanges to OpenAI with response storage disabled. It does not attach files, music, location or clipboard contents. New chat, sign-out and quitting clear the conversation from memory.

## Full screen

In full-screen apps, the cover and countdown disappear. New Margin Study answers can still appear briefly. Hover at the very top center to open the island. Move away to hide it again. Timers continue running.

Click the cover to open full-screen lyrics. While music plays, the album colors brighten gently near the edges and a faint wave moves across the center. Pausing the song or turning on Reduce Motion stops the effect. Use the center Play or Pause symbol to control the song, or press **Space**. Click the inward arrows in the top right or press **Escape** to return.

![Full-screen lyrics with a sample track and the inward arrows at the top right](docs/fullscreen.png)

## How it works

<img src="docs/player.png" width="535" alt="Now Playing with Home on the right next to the camera">

- **Panel and pointer.** [main.swift](main.swift) hosts SwiftUI in a transparent AppKit panel. In the collapsed music view, clicks pass through everywhere except the album cover. Mouse movement and drag tracking tell the panel when to expand. The trigger gets wider while you drag a file.
- **Now playing.** The app asks Spotify and Apple Music for playback state through AppleScript and uses the YouTube Music web app’s player controls through Accessibility. It prefers a playing track and reads the artwork when the track changes. Allow Automation access for the player if macOS asks. A separate countdown clock follows the track’s end time and updates the collapsed display at second boundaries between player samples.
- **Music lighting.** During playback, the expanded player and full-screen lyrics share a single local audio connection to the selected player. For YouTube Music, it looks for the Safari web app’s own media process and checks again if that process restarts. If it can’t identify the source, the lighting stays quiet. The detector compares each bass attack with the preceding sound and the strongest recent accents. Light taps barely lift the wave. Strong kicks lift it farther and brighten the rim. Higher frequencies shape the fine ripples, and sustained sound deepens the album colors. The wave clears when you adjust the timer or volume. Reduce Motion turns off audio analysis and keeps the lighting still.
- **Synced lyrics.** On track changes, NotchIsland reads the lyrics field Music exposes locally. It uses timestamped lyrics directly and displays plain text in a scrollable view when available. If local timing is unavailable, the app sends the artist and title to [LRCLIB](https://lrclib.net/) and compares duration, title, artist, album and word cues. For recordings without word timestamps it estimates the vocal pace from denser lines. Manual corrections save only timing values under a local identifier for the track and lyric version. It uses word timestamps when available and estimates timing for lyrics with only line timestamps. Spotify artwork also loads from the URL supplied by Spotify. Some songs have no matching lyrics. If the usual lookup misses, a broader title search accepts only a strong match. When no synced match is found, matching plain LRCLIB lyrics can be shown without timing.
- **Timers and audio.** Each countdown has its own deadline. When one finishes, the island shows **Done** and plays the system alert sound. Core Audio controls the selected output device. A Bluetooth battery percentage appears only when macOS supplies a matching reading.

## Connect Margin Study

The built-in Margin Study runs in the background without a separate menu bar icon. In the NotchIsland capsule, choose **Margin Study → Show Controls…** to open its controls. **Settings…** lets you check permissions, choose an answer provider or **Try sample**. **Start with NotchIsland** controls whether it starts automatically next time.

Press **Control–Option–R**, drag around the question and release. You can drag in any direction and keep Control held as you start. Press **Escape** to cancel. If you enabled Shift in Settings, use **Control–Option–Shift–R**. Only the area you select is captured. A click on its own captures nothing.

For a question you’ve already copied, open the study editor and choose **Practice → Explain Copied Question**.

To use the area shortcut, choose **Margin Study → Review Screen Recording Permission…** in the capsule menu. Under **Privacy & Security → Screen & System Audio Recording**, macOS can list **NotchIsland** for the built-in version or **Margin Study** for a standalone copy. Enable the app macOS requests, then choose **Quit & Reopen** if prompted. The capsule menu displays the active shortcut once ready. **Settings… → Try sample** works without screen access.

With **Show Answer Previews** enabled, new answers appear below the notch, even over a regular full-screen app. The preview adjusts to the answer’s length. With the island open, the answer appears beneath the controls. The clock disappears while you read. Click the answer to open a larger view and scroll through longer explanations.

**Automatic** gives you 10–15 seconds depending on length. **Quick** gives you 10 seconds and **Extended** gives you 15. Hover to pause the countdown or use **×** to dismiss. If you're using another island page, full-screen lyrics or a file drop, the answer waits for the home view.

Click the **book** to read the latest answer again. When idle, the weekday, date and time appear to the left of Play. The book icon sits on the right and fills with color when an answer is ready. During playback, the book sits beside Clipboard History at the top left. Battery alerts still appear briefly when needed. The next answer replaces it. If a capture fails, the notice explains the issue. Click it or reopen the book for details.

For an area selection in Chrome, keep the question in front and select inside one window. Margin Study requests only the rectangle in the selected window. The shade closes on release, including when a trackpad release event arrives late. The app briefly retries an empty capture or a window that is still settling. These retries stay inside the original selection and happen before requesting an answer. An overlapping window, a moved window, lost permission and blocked sharing give separate messages. A change of application cancels the capture.

<img src="docs/study-popup.png" width="535" alt="An answer preview that expands to fit the text below the camera cutout">

<img src="docs/study.png" width="535" alt="Sample answer beneath the regular controls with buttons to read or dismiss it">

<img src="docs/answer.png" width="535" alt="Latest answer with the original explanation, copy and close controls">

[StudyReader.swift](StudyReader.swift) uses a verified local connection for answer updates. With previews on, NotchIsland keeps only the current result and explanation in memory. The connection carries no screen images or account credentials. Clearing the result in Margin Study clears the island too. The island clears its copy at sleep, session changes and disconnect. Reconnecting can restore the current result from Margin Study without replaying its popup. Study features pause in supported restricted exam browsers.

Margin Study uses the answer provider you choose. A cloud provider can receive the question and selected area when you request help. The built-in examples and basic arithmetic work offline.

## Update or uninstall

- **Update** by downloading the latest Setup and selecting **Update and Restart**. Restarting clears timers, temporary shelf entries, chat and the built-in clipboard list.
- **Quit NotchIsland** in the capsule menu stops this session and its built-in tools. Reopen the app in Applications or wait until your next login.
- **Uninstall** by opening Setup again, choosing **Uninstall…** and confirming. This removes the app, its built-in tools, compatibility link and login item. Preferences, original files, saved sign-ins and separate installations stay on the Mac.

## Build from source

Developers can build the app and its three helpers with Xcode and the macOS 26 SDK or later. The helper sources are in [Suite](Suite). Both build paths sign the helpers inside `NotchIsland.app/Contents/Helpers` before signing the outer app.

```sh
git clone https://github.com/William168899/NotchIsland.git
cd NotchIsland
bash install.sh
```

Both installation methods install `~/Applications/NotchIsland.app` so macOS can associate the location prompt with the app. A compatibility link at `~/Applications/NotchIsland` preserves the executable path that existing versions of Margin Study check. The LaunchAgent at `~/Library/LaunchAgents/com.local.notchisland.plist` starts it at login and registers the local companion and study connections. Run `bash install.sh remove` to uninstall from the command line.

For an optional check with the Safari YT Music app open, run `bash Tests/run.sh --beat-route`. It checks which audio processes the island would use without starting audio capture.

To build the universal installer for local testing, run `bash packaging/build.sh` followed by `bash packaging/test.sh`. The tests cover AirPods readings, clipboard filtering, screenshot detection and Control–V dispatch, preview timing, light and heavy beat responses, scroll gestures, countdown timing, weather formatting, file drops, chat and installer recovery. The installer checks use a temporary home and a simulated login manager. The ZIP and SHA-256 checksum appear in `Release/`.

For an Apple-verified download, see [Signing and notarizing the Mac installer](packaging/NOTARIZATION.md). The default installer build and GitHub tag workflow use ad-hoc signatures.

### Keeping permissions across local rebuilds

When you frequently rebuild from source on your own Mac, you can opt into a consistent local signing identity. Run `bash packaging/local-signing.sh --create` once before building. This creates a code-signing certificate called **NotchIsland Local Development** with a non-exportable private key in your login Keychain. The script leaves trust settings unchanged. The key stays on your Mac.

Subsequent `bash install.sh` source builds use that identity for the player and its three helpers. For a personal installer, run `bash packaging/build.sh 2.0.0 --personal` and `bash packaging/test.sh Release/personal`. Keep the resulting `Release/personal/` archive for your Mac. Prebuilt installers preserve their original signatures. Switching signing identities can require fresh approvals in Privacy & Security. See [how macOS identifies an app across updates](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).

### Running the tests

To check compilation and run the feature tests without installing or changing login items, run these commands from the repository folder.

```sh
swiftc -typecheck main.swift StudyReader.swift IslandTools.swift IslandCamera.swift IslandChat.swift ChatLogin.swift IslandActivities.swift ActivitySources.swift LiveActivityView.swift Companions.swift IslandClipboard.swift AirPods.swift YouTubeMusic.swift IslandStartup.swift FeatureSetup.swift
bash Tests/run.sh
# Optional menu bar switch and relaunch test
bash Tests/run.sh --menu-bar
# Check all three setup pages with sample data and no real permission requests
bash Tests/run.sh --guide-window
# Optional macOS capture tests using only the test program's generated windows
bash Tests/run.sh --study-window
# Optional timeline test using a local web page and synthetic clicks
bash Tests/run.sh --youtube-window
# Optional local sign-in callback test with sample data
bash Tests/run.sh --loopback
```

## Troubleshooting

- **Panel seems missing?** With no player open the idle target is narrow. Move to the very top center. Check the login job with `launchctl print "gui/$(id -u)/com.local.notchisland"`.
- **No music or lyrics?** Start playback in a supported app. Check Automation for Apple Music and Spotify, or Accessibility for the YouTube Music web app. Lyrics also need a network connection and a timed match.
- **Testing Chrome capture?** Open [the sample page](Tests/StudySample.html) locally in Chrome and use **Control + Option + R** to select just the equation. The expected result is **24**. Click the book to read the explanation or see the specific reason a selection failed.
- **No study preview?** Launch NotchIsland from your home Applications folder. Check **Margin Study** in the capsule menu for area selection and permission status. Return to the home controls and check **Show Answer Previews**. Use the book to check the current answer. For a failed request, open **Margin Study → Show Controls…**.
