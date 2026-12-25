# NotchIsland

## [Download NotchIsland for Mac ↓](https://github.com/William168899/NotchIsland/releases/latest/download/NotchIsland-Setup.zip)

macOS 15 or later · Apple silicon and Intel · [Releases](https://github.com/William168899/NotchIsland/releases)

Pause at the very top center of your screen to control music, check the weather, ask ChatGPT or start a timer. Drag files there to save them for later or send them with AirDrop.

<p align="center">
  <img src="docs/idle.png" width="400" alt="Idle island with ChatGPT at the upper left, local weather at the upper right and Play in the lower center">
</p>

## Install

1. **[Download NotchIsland Setup](https://github.com/William168899/NotchIsland/releases/latest/download/NotchIsland-Setup.zip)** and double-click the ZIP if your browser hasn’t opened it.
2. Open **NotchIsland Setup** and click **Install**. It starts now and at login for your account. After installation, you can move **NotchIsland Setup** to the Trash to keep it out of Spotlight. Download Setup again to update or uninstall.
3. Look for the capsule in the menu bar. Move your pointer all the way to the top center of your screen and pause briefly to open the island.

No Terminal or Xcode required. Setup installs for the current user.

**If macOS can’t verify the developer**

This build is ad-hoc signed and hasn’t been notarized by Apple. Only if you trust this download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **System Settings → Privacy & Security → Open Anyway** after the first attempt. Stop if macOS reports malware or a damaged file.

**Try it without a music player.** Scroll over the timer icon to change the minutes, then press play. Move away to see the countdown.

## Resume music

Click the capsule in the menu bar and choose **Default Music App → Apple Music** or **Spotify**. Apple Music is the initial default. With both players closed, hover at the top center for 0.175 seconds and click **Play**. A paused track in an open player can resume directly.

NotchIsland stores the player preference and the latest track identifier and position for each player in local preferences. It tries the player’s current queue first and only restores a saved position for the matching track. Availability depends on the player, library and sign-in state.

## Controls

| To do this | Use these controls |
| --- | --- |
| Play music | Click Play in the bottom center when idle. With the player open, previous, play/pause and next sit to the right of the song title. Use the seek bar below the track title. |
| Follow lyrics | Click the album cover at either size or choose **Full-screen Lyrics** from the capsule menu. Click a line to jump to its timestamp. Scroll to browse, then click **Follow lyrics** or wait five seconds. Exit with **Escape** or **Close**. |
| Use the camera | Click the camera beside the weather for a live mirror. Allow camera access on first use. Click **×**, press **Escape**, or click outside to stop the preview. It uses video only and never saves or sends images. |
| Fix a held word | While playing in full-screen lyrics, tap **T** as each word of a line starts, beginning with the first. Wait while the singer holds a note. Completing the line saves your timing locally. **Escape** cancels an unfinished take. Right-click the line and choose **Reset Word Timing** to undo a saved take. |
| Run several timers | Scroll over the timer icon to set minutes, even while a timer is running or paused. Scroll over seconds for finer control. Use **+** for another countdown, the arrows to switch timers and **×** to remove the selected one. Backing out of the duration picker resets it to one minute and keeps existing timers. |
| Change the volume | Scroll over the speaker to adjust volume or hover for audio controls. Click the speaker or timer icon to keep that row open while using the panel. |
| Check local weather | Click the location arrow at the top right and approve the macOS prompt. The current weather symbol and °F appear there. Click the reading to refresh. Right-click for **Weather Settings…** or to turn weather off. |
| Ask ChatGPT | Click the ChatGPT logo at the top left, then **Continue with ChatGPT**. After signing in, type a question and press Return. **Back** or Escape returns to the island. |
| AirDrop files | Drag one or more files to the island and drop on the blue **AirDrop** target. Pick a recipient in the macOS window. You can also click **AirDrop** on the shelf or right-click one item. |
| Hold a file | Drag a file from Finder to the top center, even if the tray is hidden. Drop it, then hover over the tray to open the file or drag it to another app. Right-click to remove one item or choose **Clear**. |

The shelf holds references to the original files in memory. Removing an item leaves the file on disk. Moving the original can break its reference. Quitting clears the shelf and timers.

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

In full-screen apps, the cover, countdown and answer previews disappear. Hover at the very top center to open the island. Move away to hide it again. Timers continue running.

![Full-screen lyrics with sample music and an album-colored background](docs/fullscreen.png)

## How it works

- **Panel and pointer.** [main.swift](main.swift) hosts SwiftUI in a transparent AppKit panel. In the collapsed music view, clicks pass through everywhere except the album cover. Mouse movement and drag tracking tell the panel when to expand. The trigger gets wider while you drag a file.
- **Now playing.** The app asks running Spotify and Music instances for playback state through AppleScript. It prefers a playing track and reads the artwork when the track changes. Allow Automation access for the player if macOS asks. A separate countdown clock follows the track’s end time and updates the collapsed display at second boundaries between player samples.
- **Music lighting.** While music plays in the expanded player, NotchIsland analyzes the player’s audio locally. Bass hits lift the wave and light the rim, higher frequencies shape the fine ripples, and sustained sound deepens the album colors. The wave clears when you adjust the timer or volume. Reduce Motion turns off audio analysis and keeps the lighting still.
- **Synced lyrics.** On track changes, NotchIsland reads the lyrics field Music exposes locally. It uses timestamped lyrics directly and displays plain text in a scrollable view when available. If local timing is unavailable, the app sends the artist and title to [LRCLIB](https://lrclib.net/) and compares duration, title, artist, album and word cues. For recordings without word timestamps it estimates the vocal pace from denser lines. Manual corrections save only timing values under a local identifier for the track and lyric version. It uses word timestamps when available and estimates timing for lyrics with only line timestamps. Spotify artwork also loads from the URL supplied by Spotify. Some songs have no matching lyrics. If the usual lookup misses, a broader title search accepts only a strong match. When no synced match is found, matching plain LRCLIB lyrics can be shown without timing.
- **Timers and audio.** Each countdown has its own deadline. When one finishes, the island shows **Done** and plays the system alert sound. Core Audio controls the selected output device. A Bluetooth battery percentage appears only when macOS supplies a matching reading.

## Connect Margin Study

[Margin Study](https://github.com/William168899/Margin-Study) is optional. Install it as `~/Applications/Margin Study.app` and run both apps. In Margin Study, choose **Settings → Try it → Open Sample Question** with the pointer away from the island.

With **Show Answer Previews** enabled and the panel collapsed outside full screen, a short answer appears below the notch. Hover to pause the countdown, click the answer to see its explanation, or use **×** to dismiss it.

[StudyReader.swift](StudyReader.swift) and [IslandLink.swift](https://github.com/William168899/Margin-Study/blob/main/Sources/IslandLink.swift) use a local XPC connection. Both sides check the user and executable paths. A preview carries only the short answer. Opening the answer requests more detail. The connection closes with the view. The link excludes screenshots, the original question and account credentials. Study features pause when a supported restricted exam browser is open.

## Update or uninstall

- **Update** by downloading the latest Setup and selecting **Update and Restart**. Restarting clears timers, temporary shelf entries and the open island chat.
- **Quit NotchIsland** in the capsule menu stops this session. It will start at the next login. Run Setup again to restart it sooner.
- **Uninstall** by opening Setup again, choosing **Uninstall…** and confirming. This removes the app, compatibility link and login item. Preferences, your original files, any saved ChatGPT sign-in and Margin Study stay on the Mac.

## Build from source

Developers can build with Apple’s Command Line Tools and the macOS 26 SDK or later.

```sh
git clone https://github.com/William168899/NotchIsland.git
cd NotchIsland
bash install.sh
```

Both installation methods install `~/Applications/NotchIsland.app` so macOS can associate the location prompt with the app. A compatibility link at `~/Applications/NotchIsland` preserves the executable path that existing versions of Margin Study check. The LaunchAgent at `~/Library/LaunchAgents/com.local.notchisland.plist` starts it at login and registers the local Margin Study connection. Run `bash install.sh remove` to uninstall from the command line.

To build the universal installer, run `bash packaging/build.sh` followed by `bash packaging/test.sh`. The tests cover scroll gestures, countdown timing, weather formatting, file drops, chat and installer recovery. The installer checks use a temporary home and a simulated login manager. The ZIP and SHA-256 checksum appear in `Release/`.


To check compilation and run the feature tests without installing or changing login items, run these commands from the repository folder.

```sh
swiftc -typecheck main.swift StudyReader.swift IslandTools.swift IslandCamera.swift IslandChat.swift ChatLogin.swift
bash Tests/run.sh
# Optional local sign-in callback test with sample data
bash Tests/run.sh --loopback
```

## Troubleshooting

- **Panel seems missing?** With no player open the idle target is narrow. Move to the very top center. Check the login job with `launchctl print "gui/$(id -u)/com.local.notchisland"`.
- **No music or lyrics?** Start playback in a supported desktop app and check its Automation permission. Lyrics also need a network connection and a timed match.
- **No study preview?** Use the installed copies in your home Applications folder. Leave the island collapsed, exit full-screen lyrics and check **Show Answer Previews**. Hints and errors don’t trigger a preview.
