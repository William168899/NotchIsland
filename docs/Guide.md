# Notcha user guide

[Download for Mac](https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip) · [Overview](../README.md) · [Release notes](https://github.com/William168899/Notcha/releases/tag/v2.1.1)

| Get started | Use the island | Maintenance |
| --- | --- | --- |
| [Install](#install) | [Music and lyrics](#music-and-navigation) | [Updates](#update-from-the-menu-bar) |
| [Choose your tools](#choose-your-tools) | [Live Activities](#live-activities) | [How it works](#how-it-works) |
| [Menu bar](#menu-bar) | [Clipboard and screenshots](#clipboard-history) | [Repair or uninstall](#update-or-uninstall) |
| [Controls](#controls) | [Margin Study](#connect-margin-study) | [Build from source](#build-from-source) |
| [Local weather](#local-weather) | [ChatGPT](#chatgpt-in-the-island) | [Troubleshooting](#troubleshooting) |

Screenshots use sample data. Some windows show optional features that require permission.

## Install

1. **[Download Notcha for Mac](https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip)**. If it hasn’t opened automatically, double-click **Notcha-Setup.zip**.
2. **Open Notcha Setup** and choose **Install**. For an update, save any temporary clipboard items, files from the shelf and chat messages first. Restarting clears the session and stops timers.
3. **Choose your tools** in **Set up Notcha**. You can skip every permission and choose **Finish Later**. No separate apps, Terminal or Xcode are required.
4. **Try it out.** Move your pointer to the very top center and pause. Scroll up over the timer icon to set a minute, then press play.

> **macOS may block this download.** Version 2.1.1 is ad hoc signed and has no Apple notarization. Review [Apple’s guidance](https://support.apple.com/en-us/102445) before opening it. Stop if macOS reports malware or damage.

<details>
<summary>Where Notcha installs and which copies Setup moves to the Trash</summary>

Setup installs `~/Applications/Notcha.app` and starts it at login. When you update from `NotchIsland.app`, Setup moves your installation to the new name and keeps your menu bar preference. If startup fails, Setup restores the previous app, login item and compatibility link. Once the new app is running, Setup moves recognized, signed copies of the same or older version to the Trash in your personal Applications folder. Setup also checks Downloads, even when opened from another folder. If it finds eligible copies in the shared `/Applications` folder, it lists their paths and asks before moving them. Choose **Keep Shared Copies** if other users need them. Setup skips newer versions, other running copies, items owned by another user, symlinks and subfolders. You can restore items from the Trash. Use Setup for a repair or uninstall. Once your copy has the in-app updater, you can update from the N menu.

</details>

## Choose your tools

| Tool | What it does | First step |
| --- | --- | --- |
| [Clipboard History](#check-clipboard-history) | Find text and images you copied earlier in this session. | Enable it, then copy two words separately. |
| [SnapPaste](#check-snappaste) | Copy new screenshots while keeping the files. | Enable it, take a screenshot and paste with ⌘V. |
| [Margin Study](#check-margin-study) | Select a question on screen and read the explanation in the island. | Choose a provider, then press ⌃⌥R and drag. |
| [ChatGPT](#chatgpt-in-the-island) | Type a question directly in the island. | Choose **More features → ChatGPT → Open**. |

### Set up features

**Finish Later** or closing the window saves your current page for the next launch. **Done** on the last page completes setup. Click the N in the menu bar → **Set Up Features…** to return anytime. If the icon is hidden, right-click the background of the open island and choose **Settings… → Set Up Features…**.

| Setup controls | How to use each tool |
| --- | --- |
| <img src="setup.png" width="410" alt="Built-in tools with green checks for enabled features and granted permissions"> | <img src="setup-help.png" width="410" alt="How to use view with numbered steps and Back to setup"> |

A green check shows what Notcha confirmed. **Enabled** means the tool is on. **Allowed** means macOS granted permission. **Saved** means a sign-in or key is stored, and opening the tool checks access. **Ready** means the tool reported it’s configured. Orange labels explain what needs attention. Open a closed music player to verify its permission.

### Check Clipboard History

1. In **Built-in tools**, click **Enable** next to **Clipboard History**. If you see **Open**, check that recording is running. Click ▶ to resume if paused. If you see **Settings**, review paste access for Clipboard History.
2. In Notes, copy a harmless word with **⌘C**. Allow clipboard access if macOS asks. Wait a second and copy another word.
3. Open the island → **Clipboard → History**. Wait until both words appear, with the newest at the top. Click the older word. Return to Notes and press **⌘V**. You should see the first word again.

The blue pin keeps History open on the desktop. In full screen, moving away hides it. History starts with new copies and clears when its helper quits. If an item is missing, try [the clipboard checks](#troubleshooting).

### Check SnapPaste

1. In **Built-in tools**, click **Enable** beside **SnapPaste**. If it’s already on, use **Manage** to check copying. Follow **Set Up** if a folder is missing.
2. Press **⇧⌘5** (Shift–Command–5). In **Options → Save to**, choose **Desktop** or another folder and press **Escape**. If SnapPaste asks for folder access, click **Choose Folder…** and select that same folder.
3. Press **⇧⌘4**, drag over a small sample area, and wait for the screenshot file to appear. Press **⌘V** in Notes. The image should paste, and the original file should remain in the folder.

SnapPaste uses the Mac’s standard **⌘V** command. You can paste directly into Notes even if Clipboard History is off. The **Images** filter only shows items within the [history limits](#clipboard-history).

### Check Margin Study

1. Click **Start** if shown. Once Margin Study connects, **Study answers** appears below it. Open that row and choose a provider. **Check setup** checks availability without sending a question or screenshot. **Try sample** works offline. ChatGPT for study has its own sign-in. A cloud provider receives the selected area when you ask a question.
2. For area selection, click **Allow** and review **Privacy & Security → Screen & System Audio Recording**. Use the app name shown by macOS. If prompted to quit and reopen, save any temporary work first.
3. Type `18 + 6 =` in a visible document. Press **⌃⌥R** (Control–Option–R) and drag around the expression. Look for **24**, then click the book to read it again. This checks capture and local arithmetic. Check the selected provider separately with a practice question.

### Music and other permissions

- **Music** — Open Apple Music or Spotify, then allow Automation for that player. For YouTube Music, use the [Safari web app instructions](#youtube-music). Play a track before testing beat lighting.
- **More features** — Choose whether to use local weather, camera, calendar events, download progress or ChatGPT. Location-based weather sends rounded coordinates to Open-Meteo. The clock and timers work independently.

Approve only the features you use. After an update, return to the guide if a permission needs review. If you had standalone copies of the tools, save any temporary history before quitting those copies. Leave the helpers inside Notcha in place.

### Menu bar

The **N** opens the Notcha menu. Clipboard History, SnapPaste and Margin Study share it. You can right-click the open island and choose **Notcha Menu…** even when the icon is hidden.

- **macOS 26 and later** — Open **System Settings → Menu Bar → Menu Bar Controls** and toggle **Notcha**. An old **NotchIsland** entry can remain after an update. Leave that entry off.
- **Upgraded with the icon hidden** — Right-click the open island, choose **Settings…** and click **Restore Icon** if it appears. Then use the macOS control above.
- **macOS 15** — Right-click the open island, choose **Settings…** and use **Show Notcha in the menu bar**.

Clipboard History and SnapPaste wait for you to enable them on a fresh install. Use **Start with Notcha** in the Notcha menu to choose whether Clipboard History and SnapPaste start with the island. Turning off automatic startup leaves the current session running.

**Try it without a music player.** Scroll up over the timer icon to set a minute and press play. Move away, then hover over the notch to see the countdown without opening the controls.

## Music and navigation

Rest the pointer at the top center of your display for a moment to open the island. In the clock view, the center **Play** triangle opens Now Playing. Click the **house** next to the camera on the right to go back. The island resizes before the new buttons fade in. Switching views leaves playback alone, including when no music app is open.

Choose **Default Music App** from the Notcha menu for Apple Music, Spotify or YouTube Music. Apple Music is the initial default. To start a song or resume a paused track, click the Play button **beside the title** in Now Playing.

If multiple apps are playing, the island follows your default. If you pause it or close it, the island follows another app that’s playing. It switches back when your default resumes. When all players are paused, the island prefers your default’s current track. Switching the controls leaves each app’s playback alone.

The island measures the camera cutout in screen points and aligns the controls to the display’s pixel grid. It checks again after a resolution change or wake. On displays without a cutout, it uses a compact centered layout. No Mac model or screen size setting is needed.

For Apple Music and Spotify, Notcha remembers the most recent track identifier and position in local preferences. It tries the player's queue first and restores a position only for a matching track. YouTube Music keeps its own queue and position.

### YouTube Music

1. Open [YouTube Music](https://music.youtube.com) in Safari and choose **File → Add to Dock** if you don't already have the YT Music web app.
2. Open the web app and select a song. If Now Playing shows **Connect YouTube Music**, click it once.
3. Allow **Notcha** in **System Settings → Privacy & Security**. Look for **System & App Protection Override** on macOS 27.3 or later or **Accessibility** on earlier versions. If offered **Choose Apps**, select just the YouTube Music web app. SnapPaste only needs its screenshot folder. Notcha automatically reconnects as the web app opens, when your Mac wakes, and after you grant access. Reconnecting leaves playback alone.

[YouTubeMusic.swift](../YouTubeMusic.swift) checks the Safari web app’s manifest and page address before reading its player bar. It uses the track name, artist, album, duration, elapsed time, playback state and available buttons. It sends player commands to that bar. Regular browser tabs are outside this integration.

Click a synced lyric in the notch or in full-screen lyrics to jump to that part of the song. Dragging the progress bar works the same way. Leave the YT Music window open and unminimized. It can stay behind other apps. Plain lyrics have no timestamps to jump to.

Click the lyric normally. Notcha verifies the song and the seek bar before sending a Command-click directly to the YT Music window. That lets the player stay behind another app. A small ring on the progress bar marks the requested time if the jump takes more than a moment.

The highlight follows the time YT Music reports. The island allows up to 6.5 seconds for a long jump or buffering. It retries an ignored click once and can make a small correction if the player lands early or late. If the jump fails, the ring clears quietly. Longer tracks and narrow windows can make jumps less precise.

When the player provides an album link, Notcha requests the public album page and its cover from YouTube and Google. A video link can supply a thumbnail when there’s no album link. These requests omit the web app’s cookies, credentials and queue. The last 24 covers can be reused in memory. If no artwork is available, the island uses the web app icon.

During a skip, the last song stays visible while the next one loads. The island checks for the next song several times a second and stops holding the old song after seven seconds without fresh data. Closing the player or revoking access clears it on the next check.

## Controls

| To do this | Use these controls |
| --- | --- |
| Switch views | Use the house on the right of Now Playing to see the clock. Use the center triangle in the clock view to return. Paused tracks stay paused. |
| Play music | Click the Play or Pause button beside the track title. Use the adjacent buttons for previous and next, or the seek bar below the title. |
| Skip a track | Swipe with two fingers over Now Playing or the full-screen player. Swipe **right for next** and **left for previous**. To disable this, turn off **Swipe to Change Tracks** in the Notcha menu. |
| Move within a song | Start over the progress bar in either player. Slide two fingers **right to go forward** or **left to go back**. The times show a preview. Lift your fingers to seek once. You can also click or drag the bar. This still works with track swipes disabled. |
| Follow lyrics | Click the cover to open full-screen lyrics. The current line stays sharp and words brighten as they’re sung. Scroll vertically to bring every line into focus. Click a timed line to jump, choose **Follow lyrics** in full screen or wait five seconds after scrolling stops. Press **Escape** or click the inward arrows to exit. |
| Use the camera | Click the camera beside the weather for a live mirror. Allow camera access on first use. Click **×**, press **Escape**, or click outside to stop the preview. It uses video only and never saves or sends images. |
| Fix a held word | While playing in full-screen lyrics, tap **T** as each word of a line starts, beginning with the first. Wait while the singer holds a note. Completing the line saves your timing locally. **Escape** cancels an unfinished take. Right-click the line and choose **Reset Word Timing** to undo a saved take. |
| Run several timers | Scroll over the timer icon to set minutes, even while a timer is running or paused. Scroll over seconds for finer control. Use **+** for another countdown, the arrows to switch timers and **×** to remove the selected one. Every new timer starts at **0 min 0 sec**. On Home and Now Playing, hover over the notch to see the selected countdown under the timer icon. A pause symbol means it’s paused. |
| Change the volume | Scroll **up to raise** or **down to lower** the volume over the middle buttons, the speaker, the sound controls or the playback buttons in either player view. A percentage appears briefly. Timer and lyric scrolling keep their own actions. Click the speaker or timer icon to keep that row open. |
| Check local weather | Click the location arrow at the top right and approve the macOS prompt. The current weather symbol and °F appear there. Click the reading to refresh. Right-click for **Weather Settings…** or to turn weather off. |
| Ask ChatGPT | Click the ChatGPT logo at the top left, then **Continue with ChatGPT**. After signing in, type a question and press Return. **Back** or Escape returns to the island. |
| Browse copied items | Click the clipboard beside ChatGPT. Search the list and click a result or press Return to copy the first match. Press **⌘V** in the destination app. The blue pin keeps the page open across copies. |
| Check AirPods | Connect your AirPods for a brief battery popup. |
| AirDrop files | Drag one or more files to the island and drop on the blue **AirDrop** target. Pick a recipient in the macOS window. You can also click **AirDrop** on the shelf or right-click one item. |
| Hold a file | Drag a file from Finder to the top center, even if the tray is hidden. Drop it, then hover over the tray to open the file or drag it to another app. Right-click to remove one item or choose **Clear**. |

The shelf holds references to the original files in memory. Removing an item leaves the file on disk. Moving the original can break its reference. Quitting clears the shelf and timers.

## Live Activities

Click the **N** in the menu bar and choose **Live Activities**. Alerts share the island’s glass background and follow the album colors in Now Playing. When the island opens, details appear beneath the controls. In full screen, they stay hidden until you hover over the notch.

| Download in progress | Ready to reveal in Finder |
| --- | --- |
| <img src="download-start.png" alt="Field Notes.zip at 40 percent" width="425"> | <img src="download-finished.png" alt="Completed download and Show button" width="425"> |
| <img src="battery-low.png" alt="Low battery warning at 20 percent" width="425"> | <img src="timer-alert.png" alt="Eight seconds left on the timer" width="425"> |

- **Battery Alerts** are on by default. A green light travels around the island when you plug in. While unplugged, you’ll see one amber warning at 20% and a separate red warning at 2%. If macOS skips a reading, for example during sleep, the alert shows the first lower level it reports. Reduce Motion keeps the green edge still.
- **Charge Limit Alert → Automatic** uses macOS’s charged signal and watches for charging to settle near the top of the range while the Mac stays connected. For a specific target such as 80%, choose the matching percentage. This sets a reminder only. Your Mac still controls charging.
- **Timer Highlights** show starts, resumes, the final ten seconds and completion. Click the countdown to open its timer. An orange ring counts down the last ten seconds. Choose **Dismiss** to remove the finished timer.
- **Downloads…** lets you select the folder your browser saves to. **Downloading** and the filename appear for three seconds, then shrink to a blue bar below the closed notch. Hover to see details again. Once the file is ready, a green check appears. Click **Show** to reveal it in Finder.
- **Upcoming Events…** asks once for calendar access. macOS requires full calendar access to read events. Notcha reads upcoming event titles and times locally, skips all-day, canceled and declined events, and never edits events. Look for a reminder ten minutes before, one minute before and at the start.

<img src="download-compact.png" width="560" alt="A thin blue line under the closed notch">

<img src="download-open.png" width="560" alt="The expanded island with the file name and 87 percent progress">

The bar combines active downloads. If Safari or macOS supplies the total size, Notcha shows a percentage. Otherwise it shows the bytes received and a moving highlight that rests when the transfer stalls. Browsers that keep temporary files outside the selected folder may not show progress.

Downloads and calendar reminders start off. Turn them off again in the same menu. Download names and calendar details stay on the Mac.

### AirPods

A brief connection animation shows the left and right earbuds and the case. You may see a single reading, fewer gauges or just the connection status depending on what macOS reports. The icon disappears with the popup. Turn off automatic alerts under **Live Activities → AirPods Connections**. Reduce Motion keeps the illustration still.

<img src="airpods.png" width="535" alt="Sample AirPods Pro connection with three separate battery rings">

You can keep a custom name for your AirPods. [Notcha](../AirPods.swift) checks the connected device’s model and battery readings locally when a new Bluetooth audio output appears or becomes active. A late reading updates the same popup. If your AirPods were already connected when Notcha started, reconnect them or switch your audio output back to them. In full screen, hover at the top of the notch to see alerts.

## Clipboard History

<img src="clipboard.png" width="504" alt="Pinned History in the island, with sample entries and category filters">

Click the clipboard next to ChatGPT. On the desktop, pinned **History** stays open while you paste in another app. In full screen, it hides when you move away. Your pin setting stays saved. Click an entry, paste with **⌘V**, then pick the next entry. **Back** or **Escape** leaves the page. Click the blue pin if you prefer to close after each copy. Use **Text**, **Images** or **Files** to filter results. You can pause collection, remove individual entries or choose **Clear** and confirm.

[IslandClipboard.swift](../IslandClipboard.swift) asks for short previews and small thumbnails while the page is open. Clipboard History searches in the background. It stores one lossless PNG for images that arrive with both PNG and TIFF. When a selection contains several items, a concealed or transient marker on any item excludes the whole selection. Apps do not always mark sensitive content, so pause History before copying secrets. The Mac exposes only the current clipboard. Copies that replace each other between checks can be missed. If another copy arrives as you click an older result, review the refreshed list and select the result again. It holds up to 50 entries and 32 MiB in memory, skips entries over 8 MiB and items marked concealed or transient and clears the list when you quit Clipboard History or its host. Closing the island drops its previews. [Companions.swift](../Companions.swift) connects the tools locally and checks the current user and the running executables.

### SnapPaste

Open **Clipboard → SnapPaste**. Click **Screenshot…** to close the island and open the Mac screenshot toolbar. Choose a folder in **Options → Save to**. SnapPaste watches for newly saved screenshots and keeps your files in place. If you copy something else while an image is being saved, the newer copy takes priority. If the last copy failed, open **Setup → Retry Copy**. **Images** shows the images Clipboard History has recorded, including screenshots within its size limits.

<img src="snappaste.png" width="535" alt="SnapPaste tab with the system screenshot toolbar shortcut, image filter and setup">

SnapPaste checks again before it copies a screenshot. If the file has been removed, replaced or edited, the queued copy is discarded. Press **⌘V** where you want to paste the image. SnapPaste only needs access to the screenshot folder. Open **Clipboard → SnapPaste → Setup → Controls** to pause, resume, open the folder or copy the last screenshot again.

## Update from the menu bar

1. Click the **N** and choose **Check for Updates…**. Notcha checks the latest stable release on GitHub and shows the installed version. You can also click an update notice in the island.
2. If a newer signed installer is available, save anything you need from chat, the file shelf and clipboard history. A restart clears those items and stops timers.
3. Choose **Update and Restart**. Notcha downloads and checks the installer, then updates the existing app and all three tools. You can cancel before installation starts. **Later** keeps the update available in the N menu.

**Automatically Check for Updates** checks once a day while Notcha is running. A background check only looks for a newer version. It never downloads an installer or restarts the app.

**Upgrading from the public 2.0.5 release or earlier?** [Download Setup](https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip) and install 2.1.1 once. Older releases link to GitHub. Use the same ZIP if the original 2.1.0 updater loses its installer after macOS blocks it.

**Setup didn’t open?** Starting with 2.1.1, use **Show in Finder** to locate the verified installer if it’s still available. Review [Apple’s guidance](https://support.apple.com/en-us/102445). Stop if macOS reports malware or damage. If Setup opens, confirm **Update and Restart** again.

| Check the installed version | Download a future release |
| --- | --- |
| <img src="update-current.png" alt="Notcha 2.1.0 is up to date" width="406"> | <img src="update-progress.png" alt="Example of a download that can still be canceled" width="406"> |

Your settings carry over. The in-app updater skips the setup guide. macOS can ask for access again, particularly if the developer signature changed. For a missing permission, open **N → Set Up Features…** and check the tool that needs it. See the [update and release guide](Updates.md).

## Local weather

**Apple Weather on your Mac** — In Shortcuts, create a shortcut named **NotchIsland Weather** with just the **Get Current Weather** action set to **Current Location**. Run it once and allow location access. Right-click the island’s weather icon and choose **Use Apple Weather via Shortcuts**. Only select this after checking the named shortcut, since it runs automatically about every 30 minutes. Choose **Open Weather** to see the full forecast.

Apple mode uses the shortcut’s temperature and English condition text. Sun and moon icons use an approximate local daytime window from 6 AM to 6 PM. If the shortcut fails, Notcha retries after 15 seconds, then a minute, then every five minutes. A small clock marks an earlier reading during refresh or recovery. The app caches only the reading and its time for up to two hours. Turning off weather clears it. City searches and manually selected cities use Open-Meteo.

**Open-Meteo (default)**

Right-click the weather icon and choose **Use Open-Meteo at My Location**. Allow location access when macOS asks. A crossed-out arrow opens Location Services settings. You can also right-click and choose **Weather Settings…** to enter a city.

Notcha refreshes automatically after your Mac wakes. If Wi-Fi or location is still starting up, it retries after 8 seconds, then after 25 seconds, a minute, two minutes and every five minutes after that. Reconnecting to the network brings the next retry forward. A small clock marks a previous reading during recovery. The app keeps the conditions and their timestamp for up to two hours.

[IslandTools.swift](../IslandTools.swift) requests a one-time location fix roughly every 30 minutes and rounds coordinates to the nearest tenth of a degree before requesting the current conditions in Fahrenheit from [Open-Meteo](https://open-meteo.com/). The island does not save your device coordinates. Manual search sends the city or postal code to Open-Meteo and saves the selected place on this Mac. Right-click the temperature and choose **Turn Off Weather** to stop updates and forget the selection.

## ChatGPT in the island

Open **N → Set Up Features… → More features**. Scroll to **ChatGPT** at the bottom and click **Open**. You can also click the ChatGPT logo in the expanded island. Chat works independently of Margin Study and doesn’t require screen recording.

<img src="setup-more-features.png" width="460" alt="More features in Notcha Setup, with the Open button beside ChatGPT in the last row">

*This example uses sample settings. Your sign-in status may differ.*

1. If you’re signed out, choose **Continue with ChatGPT**. Finish sign-in in your browser and allow ChatGPT plan usage if available on your account. Return to the island and click the logo again if the panel closed.
2. Press Return or click the arrow to send a question. Replies appear here as they arrive. Use the stop button to cancel a reply. **Back** preserves this chat while Notcha runs.
3. Drag across part of a reply and press **⌘C** to copy the selection. For the entire answer, click **Copy reply**. **Copied** confirms success.
4. Click the model name beneath the message box or **…** to choose a model inside the island. Notcha remembers your choice while that model is available.
5. Click the pencil for a new chat. Use **…** to manage plan usage or sign out.

[Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) uses an eligible ChatGPT plan and its usage limits. You don’t need an API key. This conversation is separate from your existing ChatGPT history. [ChatLogin.swift](../ChatLogin.swift) uses browser sign-in, a temporary callback on this Mac and macOS Keychain for the sign-in credentials. To disconnect, choose **Sign Out** before uninstalling.

[IslandChat.swift](../IslandChat.swift) requests the models available to your account. When you send a question, it sends your text and up to four recent exchanges to OpenAI with response storage disabled. It does not attach files, music, location or clipboard contents. New chat, sign-out and quitting clear the conversation from memory.

## Full screen

In full screen, the island stays hidden until you rest the pointer at the very top center of the display for a moment (0.175 seconds). Move away to hide it again. This includes album art, time, timers, alerts, study answers and pinned pages. Music and timers keep running. You can still drag a file onto the notch to open the shelf.

The island follows its own display. A video in full screen on a different monitor leaves the island available on your desktop.

Click the cover to open full-screen lyrics. The blurred cover and its colors stay still as the song plays. The area behind the lyrics stays darker for readability. Use the center Play or Pause symbol to control the song, or press **Space**. Click the inward arrows in the top right or press **Escape** to return.

![Full-screen lyrics with a sample track and the inward arrows at the top right](fullscreen.png)

[See the compact layout](lyrics-compact.png) · [See the text while scrolling](lyrics-browsing.png)

## How it works

<img src="player.png" width="535" alt="Now Playing with Home on the right next to the camera">

- **Panel and pointer.** [main.swift](../main.swift) hosts SwiftUI in a transparent AppKit panel. In the collapsed music view, clicks pass through everywhere except the album cover. Mouse movement and drag tracking tell the panel when to expand. The trigger gets wider while you drag a file.
- **Now playing.** The app asks Spotify and Apple Music for playback state through AppleScript and uses the YouTube Music web app’s player controls through Accessibility. It prefers a playing track and reads the artwork when the track changes. Allow Automation access for the player if macOS asks. A separate countdown clock follows the track’s end time and updates the collapsed display at second boundaries between player samples.
- **Music lighting.** Home uses the current album colors during playback and fades back to graphite when you pause. Only the expanded Now Playing view uses a local audio connection to the selected player for beat effects. Full-screen lyrics don’t need audio analysis. For YouTube Music, it looks for the Safari web app’s own media process and checks again if that process restarts. If it can’t identify the source, the lighting stays quiet. The detector compares each bass attack with the preceding sound and the strongest recent accents. Light taps barely lift the wave. Strong kicks lift it farther and brighten the island rim. Higher frequencies shape the fine ripples, and sustained sound deepens the album colors. The wave clears when you adjust the timer or volume. Reduce Motion turns off audio analysis and keeps the lighting still.
- **Lyrics.** Notcha reads the lyrics field exposed by Music. If it lacks timing, Notcha searches [LRCLIB](https://lrclib.net/) by artist and title. It can also try alternate spellings, writing systems, a featured artist or the album name. Notcha checks recording length and artist credits locally. It can show plain text for a different-length music video without using the wrong timestamps. If there’s no matching text from either source, it tries [lyrics.ovh](https://github.com/NTag/lyrics.ovh) with the artist and title. A matching instrumental entry skips this extra lookup. Plain lyrics are scrollable. Word highlighting and click-to-seek need timed lyrics. Notcha uses word timestamps when available and estimates word starts from line timing otherwise. Manual corrections save only timing values under a local identifier for that recording and lyric version. Spotify artwork loads from the URL supplied by Spotify.
- **Timers and audio.** Each countdown has its own deadline. When one finishes, the island shows **Done** and plays the system alert sound. Core Audio controls the selected output device. A Bluetooth battery percentage appears only when macOS supplies a matching reading.

## Connect Margin Study

The built-in Margin Study runs in the background without a separate menu bar icon. In the Notcha menu, choose **Margin Study → Show Controls…** to open its controls. **Settings…** lets you check permissions, choose an answer provider or **Try sample**. **Start with Notcha** controls whether it starts automatically next time.

Press **Control–Option–R**, drag around the question and release. You can drag in any direction and keep Control held as you start. Press **Escape** to cancel. If you enabled Shift in Settings, use **Control–Option–Shift–R**. Only the area you select is captured. A click on its own captures nothing.

For a question you’ve already copied, open the study editor and choose **Practice → Explain Copied Question**.

To use the area shortcut, choose **Margin Study → Review Screen Recording Permission…** in the Notcha menu. Under **Privacy & Security → Screen & System Audio Recording**, macOS can list **Notcha** for the built-in version or **Margin Study** for a standalone copy. Enable the app macOS requests, then choose **Quit & Reopen** if prompted. The Notcha menu displays the active shortcut once ready. **Settings… → Try sample** works without screen access.

With **Show Answer Previews** enabled, new answers appear below the notch on the desktop. In full screen, hover over the notch to see the answer. The preview adjusts to the answer’s length. With the island open, the answer appears beneath the controls. The clock disappears while you read. Click the answer to open a larger view and scroll through longer explanations.

**Automatic** gives you 10–15 seconds depending on length. **Quick** gives you 10 seconds and **Extended** gives you 15. Hover to pause the countdown or use **×** to dismiss. If the island is hidden in full screen, another page is open or you’re dropping a file, the preview waits until the home view is visible.

Click the **book** to read the latest answer again. When idle, the weekday, date and time appear to the left of Play. The book icon sits on the right and fills with color when an answer is ready. During playback, the book sits beside Clipboard History at the top left. Battery alerts still appear briefly when needed. The next successful answer replaces it. Canceling a selection keeps the previous answer. Click a failure notice for details or open the book to reread the last answer.

For an area selection in Chrome, keep the question in front and select inside one window. Margin Study requests only the rectangle in the selected window. The shade closes on release, including when a trackpad release event arrives late. The app briefly retries an empty capture or a window that is still settling. These retries stay inside the original selection and happen before requesting an answer. An overlapping window, a moved window, lost permission and blocked sharing give separate messages. A change of application cancels the capture.

<img src="study-popup.png" width="535" alt="An answer preview that expands to fit the text below the camera cutout">

<img src="study.png" width="535" alt="Sample answer beneath the regular controls with buttons to read or dismiss it">

<img src="answer.png" width="535" alt="Latest answer with the original explanation, copy and close controls">

[StudyReader.swift](../StudyReader.swift) uses a verified local connection for answer updates. With previews on, Notcha keeps only the current result and explanation in memory. The connection carries no screen images or account credentials. Clearing the result in Margin Study clears the island too. The island clears its copy at sleep, session changes and disconnect. The helper releases captured image data after processing and clears questions and answers on lock, sleep or a user switch by default. In **Margin Study → Settings → Privacy**, turn off automatic clearing only if you want to keep the result in memory across those events. Explicitly clearing the session or signing out removes it. Study features pause in supported restricted exam browsers.

Margin Study uses the answer provider you choose. A cloud provider can receive the question and selected area when you request help. The built-in examples and basic arithmetic work offline.

### Reading chat replies

**Stop** keeps the partial answer under **Interrupted**. You can copy it or choose **Retry** without losing a newer draft. Scroll up to pause automatic scrolling, then click **Latest** to catch up. Chat closes on sleep, lock or user switching. The draft stays in memory. The session retains up to 32 exchanges or 384 KiB of text, whichever fills first. Only the last four completed exchanges are used for follow-ups. **New Chat** and sign-out clear chat history.

## Update or uninstall

Setup shows both versions. Opening an older installer requires a separate downgrade confirmation. A damaged app or missing login item can offer **Back Up and Repair**. The backup is in `~/Library/Application Support/NotchIsland/Repairs`. If Setup reports an unrecognized file, use **Show Applications**, back up that file and move it aside. The installer leaves it unchanged.

Keep a display connected while updating. Setup checks the visible island and both local services. If they don’t respond, it restores the previous installation. A restart still clears temporary session data.

- **Update** from **N → Check for Updates… → Update and Restart**. You can also open the latest Setup manually. Restarting clears timers, temporary shelf entries, chat and the built-in clipboard list.
- **Quit Notcha** in the Notcha menu stops this session and its built-in tools. Reopen the app in Applications or wait until your next login.
- **Uninstall** by opening Setup again, choosing **Uninstall…** and confirming. This removes the app, its built-in tools, compatibility link and login item. Preferences, original files, saved sign-ins and separate installations stay on the Mac.

## Build from source

Developers can build the app and its three helpers with Xcode and the macOS 26 SDK or later. The helper sources are in [Suite](../Suite). Both build paths sign the helpers inside `Notcha.app/Contents/Helpers` before signing the outer app.

```sh
git clone https://github.com/William168899/Notcha.git
cd Notcha
bash install.sh
```

Both installation methods install `~/Applications/Notcha.app` so macOS can associate the location prompt with the app. A compatibility link at `~/Applications/NotchIsland` preserves the executable path that existing versions of Margin Study check. The LaunchAgent at `~/Library/LaunchAgents/com.local.notchisland.plist` starts it at login and registers the local companion and study connections. Run `bash install.sh remove` to uninstall from the command line.

For an optional check with the Safari YT Music app open, run `bash Tests/run.sh --beat-route`. It checks which audio processes the island would use without starting audio capture.

To build the universal installer for local testing, run `bash packaging/build.sh` followed by `bash packaging/test.sh`. The tests cover AirPods readings, clipboard filtering, screenshot detection and pasting into a native editor, preview timing, light and heavy beat responses, scroll gestures, countdown timing, weather formatting, file drops, chat and installer recovery. The installer checks use a temporary home and a simulated login manager. The ZIP and SHA-256 checksum appear in `Release/local/2.1.1/`. Check both bundle versions with the packaging tests before sharing a build.

For an Apple-verified download, see [Signing and notarizing the Mac installer](../packaging/NOTARIZATION.md). The default installer uses ad hoc signing. The tag workflow rebuilds and tests the app on GitHub Actions. Publishing a notarized draft is a separate step.

### Keeping permissions across local rebuilds

When you frequently rebuild from source on your own Mac, you can opt into a consistent local signing identity. Run `bash packaging/local-signing.sh --create` once before building. This creates a code-signing certificate called **Notcha Local Development** with a non-exportable private key in your login Keychain. The script leaves trust settings unchanged. The key stays on your Mac.

Subsequent `bash install.sh` source builds use that identity for the player and its three helpers. For a personal installer, run `bash packaging/build.sh 2.1.1 --personal` and `bash packaging/test.sh Release/personal/2.1.1`. Keep the resulting `Release/personal/` archive for your Mac. Prebuilt installers preserve their original signatures. Switching signing identities can require fresh approvals in Privacy & Security. See [how macOS identifies an app across updates](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/).

### Running the tests

See the [release checklist](Release-testing.md) for coverage, device checks and a clean installation test. The [update guide](Updates.md) explains how the separate release signature is created and verified.

To check compilation and run the feature tests without installing or changing login items, run these commands from the repository folder.

```sh
bash packaging/check-swift.sh
bash Tests/run.sh
# Run the logged-in desktop checks together
bash Tests/desktop.sh --required
# Optional performance comparison with generated covers and paused readings
bash Tests/run.sh --player-performance
# Test full-screen hover, pinned pages and hidden previews separately
bash Tests/run.sh --fullscreen-window
# Optional menu bar switch and relaunch test
bash Tests/run.sh --menu-bar
# Check all three setup pages with sample data and no real permission requests
bash Tests/run.sh --guide-window
# Exercise the mirror and timers using an offscreen test feed
bash Tests/run.sh --mirror-window
# Selection gestures, OCR and local arithmetic on test-owned views
bash Tests/run.sh --study-view
# Optional macOS capture tests using only the test program's generated windows
bash Tests/run.sh --study-window
# Optional timeline test using a local web page and synthetic clicks
bash Tests/run.sh --youtube-window
# Optional local sign-in callback test with sample data
bash Tests/run.sh --loopback
```

## Troubleshooting

| What you see | What to try |
| --- | --- |
| **The island won’t open** | Move to the top edge, centered over the notch, and hold still. In Finder press **⇧⌘G** and enter `~/Applications/Notcha.app` to reopen the installed copy. Check **System Settings → General → Login Items & Extensions** if the background service is disabled. |
| **Finder says a tool can’t be opened (−47)** | macOS may still be using a temporary copy of an earlier version. Save your work and restart the Mac. Reopen **N → Set Up Features… → Built-in tools** and check each tool. If the error returns, note the app name and error number. |
| **Margin Study shows Needs access** | The helper is connected. For area selection, click **Allow** and check the upper list in [Screen & System Audio Recording](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac). If Notcha is missing, click **+** and select `~/Applications/Notcha.app`. Audio-only access doesn’t cover screen selection. Save temporary work before reopening if prompted. |
| **History says Offline** | Save any old clipboard list you need. Quit any separate Clipboard History app, then choose **Clipboard → History → Reconnect**. If you see **Enable**, click it. |
| **History opens but stays empty** | Select **All**, clear the search and resume recording if paused. Copy a new word after enabling the tool and allow pasting if asked. Wait a second between copies. Sensitive items marked by their source app and entries over 8 MiB are skipped. |
| **A screenshot pastes but isn’t in Images** | SnapPaste worked. Check that History is enabled. An image over 8 MiB can still be pasted directly. Look for the size notice, or try a smaller crop. |
| **A screenshot doesn’t paste** | Check **⇧⌘5 → Options → Save to**. Choose a folder, then open **Clipboard → SnapPaste → Setup**. Resume if paused and approve the same folder if requested. Try a new small capture, wait for the file to save and use **⌘V** in Notes before copying anything else. |
| **Both tools stay offline** | Save temporary work, choose **Quit Notcha** from the Notcha menu, then reopen the installed app. If needed, use the latest **Notcha Setup → Update and Restart**. Avoid opening a helper directly. |
| **No study answer** | Check **Margin Study → Show Controls…** and **Study answers → Check setup**. Confirm **Show Answer Previews** is on. Select a visible, uncovered question. The book shows the latest result or a reason the request failed. |
| **Weather stays on Waiting after wake** | Check Location Services. Right-click the badge, select **Weather Settings…** and try a city. To retry automatic location, choose **Use Open-Meteo at My Location**. |
| **No music or lyrics** | Start playback in a supported app and review **Set Up Features… → Music**. Online timed lyrics require a matching recording. You can also load an LRC file for the current song. |

To check area selection in Chrome, open [the sample page](../Tests/StudySample.html) locally. Press **⌃⌥R** and select only the equation. The expected answer is **24**.
