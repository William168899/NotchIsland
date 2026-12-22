# NotchIsland

Move the pointer to the top center of your Mac to control music, follow synced lyrics, set timers or drop a file for later. Move away and the controls fold back into the menu bar.

<p align="center">
  <img src="docs/island.png" width="570" alt="NotchIsland expanded around a sample track, with a playback slider, two lines of lyrics, timer and volume controls">
</p>

## Install

Use a Mac with macOS 15 or later and Apple’s Command Line Tools with the macOS 26 SDK or newer. Run `xcode-select --install` if the tools are missing. The panel prefers a display with a notch and falls back to the main display.

```sh
git clone https://github.com/William168899/NotchIsland.git
cd NotchIsland
bash install.sh
```

The [installer](install.sh) compiles the Swift files, places the executable at `~/Applications/NotchIsland` and starts it. A LaunchAgent at `~/Library/LaunchAgents/com.local.notchisland.plist` starts it again at login and registers the local connection for Margin Study.

**Try it without a music player.** Find the capsule icon in the menu bar, then move the pointer all the way to the top center of the screen. Hover over the timer, scroll the minutes and seconds, and press play. Move away to see the countdown.

## Resume music

Click the capsule in the menu bar and choose **Default Music App → Apple Music** or **Spotify**. Apple Music is the initial default. With both players closed, hover at the top center for 0.175 seconds and click **Play**. A paused track in an open player can resume directly.

NotchIsland stores the player preference and the latest track identifier and position for each player in local preferences. It tries the player’s current queue first and only restores a saved position for the matching track. Availability depends on the player, library and sign-in state.

## Controls

| To do this | Use these controls |
| --- | --- |
| Play music | Hover over the island for previous, play/pause, next and the seek bar. |
| Follow lyrics | Click a line to jump to its timestamp. Choose **Full-screen Lyrics** from the capsule menu or click the expand icon. Scroll to browse, then click **Follow lyrics** or wait five seconds. Exit with **Escape** or **Close**. |
| Run several timers | Hover over the timer to adjust the duration. Use **+** for another countdown, the arrows to switch timers and **×** to remove the selected one. Backing out of the duration picker resets it to one minute and keeps existing timers. |
| Change the volume | Scroll over the speaker to adjust volume or hover for audio controls. Click the speaker or timer icon to keep that row open while using the panel. |
| Hold a file | Drag a file from Finder to the top center, even if the tray is hidden. Drop it, then hover over the tray to open the file or drag it to another app. Right-click to remove one item or choose **Clear**. |

The shelf holds references to the original files in memory. Removing an item leaves the file on disk. Moving the original can break its reference. Quitting clears the shelf and timers.

## Full screen

In full-screen apps, the cover, countdown and answer previews disappear. Hover at the very top center to open the island. Move away to hide it again. Timers continue running.

![Full-screen lyrics with sample music and an album-colored background](docs/fullscreen.png)

## How it works

- **Panel and pointer.** [main.swift](main.swift) hosts SwiftUI in a transparent AppKit panel. The collapsed panel lets clicks pass through. Mouse movement and drag tracking tell it when to expand. The trigger gets wider while you drag a file.
- **Now playing.** The app asks running Spotify and Music instances for playback state through AppleScript. It prefers a playing track and reads the artwork when the track changes. Allow Automation access for the player if macOS asks.
- **Synced lyrics.** On a track change, the app sends the artist and title to [LRCLIB](https://lrclib.net/) and picks the timed result closest to the track’s duration. It uses word timestamps when available and estimates timing for lyrics with only line timestamps. Spotify artwork also loads from the URL supplied by Spotify. Some songs have no matching lyrics.
- **Timers and audio.** Each countdown has its own deadline. When one finishes, the island shows **Done** and plays the system alert sound. Core Audio controls the selected output device. A Bluetooth battery percentage appears only when macOS supplies a matching reading.

## Connect Margin Study

[Margin Study](https://github.com/William168899/Margin-Study) is optional. Install it as `~/Applications/Margin Study.app` and run both apps. In Margin Study, choose **Settings → Try it → Open Sample Question** with the pointer away from the island.

With **Show Answer Previews** enabled and the panel collapsed outside full screen, a short answer appears below the notch. Hover to pause the countdown, click the answer to see its explanation, or use **×** to dismiss it.

[StudyReader.swift](StudyReader.swift) and [IslandLink.swift](https://github.com/William168899/Margin-Study/blob/main/Sources/IslandLink.swift) use a local XPC connection. Both sides check the user and executable paths. A preview carries only the short answer. Opening the answer requests more detail. The connection closes with the view. The link excludes screenshots, the original question and account credentials. Study features pause when a supported restricted exam browser is open.

## Build and troubleshoot

To check compilation without installing or changing login items, run the following from the repository folder.

```sh
mkdir -p build
swiftc -O main.swift StudyReader.swift -o build/NotchIsland
```

- **Panel seems missing?** With no player open the idle target is narrow. Move to the very top center. Check the login job with `launchctl print "gui/$(id -u)/com.local.notchisland"`.
- **No music or lyrics?** Start playback in a supported desktop app and check its Automation permission. Lyrics also need a network connection and a timed match.
- **No study preview?** Use the installed copies in your home Applications folder. Leave the island collapsed, exit full-screen lyrics and check **Show Answer Previews**. Hints and errors don’t trigger a preview.

## Quit or uninstall

**Quit NotchIsland** stops the current session and leaves login startup enabled. Run `bash install.sh remove` from this repository to stop the job and remove both the LaunchAgent and executable. This leaves Margin Study and your files in place.
