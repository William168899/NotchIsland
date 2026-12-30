<div align="center">
  <img src="Notcha-Titanium.png" width="92" alt="Notcha Titanium icon">
  <h1>Notcha</h1>
  <p>Music, downloads and everyday tools at the top of your Mac screen.</p>
  <h2><a href="https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip">Download Notcha for Mac ↓</a></h2>
</div>

**Version 2.1.1** · macOS 15 or later · Apple silicon and Intel · [Release notes](https://github.com/William168899/Notcha/releases/tag/v2.1.1)

![Notcha playing First Light over a sunrise, with playback controls, a timed lyric and a weather reading](docs/notcha.png)

Move your pointer to the **top center** of the display and pause. Change a song, check a timer or find something you copied. Drag a file there to hold it for later or share it with AirDrop. Notcha also works on displays without a notch.

[Install](#install) · [What’s new](#new-in-211) · [Built-in tools](#built-in-tools) · [User guide](docs/Guide.md) · [Troubleshooting](#troubleshooting)

## Install

1. [Download the ZIP](https://github.com/William168899/Notcha/releases/latest/download/Notcha-Setup.zip). Double-click **Notcha-Setup.zip** if your browser hasn’t opened it.
2. Open **Notcha Setup** and choose **Install** or **Update and Restart**. Setup puts Notcha in your personal Applications folder and starts it at login.
3. Choose the features you want, or click **Finish Later**. To return, click the **N** in the menu bar and choose **Set Up Features…**.

**Already using Notcha?** Save temporary clipboard items, shelf entries and chat before restarting. Restarting stops timers. Your preferences carry over.

- **2.0.x** opens the release page on GitHub. Use the ZIP above once.
- **2.1.0** can install updates, but it may lose the installer if macOS blocks it. If that happens, use the ZIP above once to get the fix.

> [!IMPORTANT]
> macOS may block this download. The app is ad hoc signed and has no Apple notarization. Review [Apple’s guidance on opening downloaded apps](https://support.apple.com/en-us/102445). Stop if macOS reports malware or damage.

**Try it right away.** Hover at the top center, scroll up over the timer icon to set a minute and press play. You can do this without granting permissions.

## New in 2.1.1

If macOS blocks **Notcha Setup** during an update, Notcha keeps the verified installer in place when it’s still available. Click **Show in Finder** to locate it. The update window links to Apple’s guide to help you review the warning.

This fix applies to updates **started from 2.1.1**. [See the steps for your version](docs/Updates.md#which-version-are-you-updating).

## New in 2.1.0

### Swipe through music

Play a track in **Apple Music**, **Spotify** or the [YouTube Music web app](docs/Guide.md#youtube-music). Swipe right with two fingers for the next track or left for the previous one. Start on the progress bar to preview a new position, then lift your fingers to jump there.

<img src="docs/fullscreen.png" alt="Full-screen player with original sample artwork and the current words highlighted" width="910">

Click the cover for full-screen lyrics. Scroll to read ahead, click a timed line to jump or tap **T** as each word starts to correct the timing. Notcha saves corrections locally. [Music controls and shortcuts](docs/Guide.md#controls)

### Follow a download

Choose **N → Live Activities → Downloads…** and select your browser’s download folder. The filename appears briefly, then a blue line under the notch shows progress. Hover for details. Click **Show** when the file is ready.

| In progress | Ready in Finder |
| --- | --- |
| <img src="docs/download-start.png" width="422" alt="Field Notes.zip downloading at 40 percent"> | <img src="docs/download-finished.png" width="422" alt="Field Notes.zip completed with a Show button"> |

[Live Activities](docs/Guide.md#live-activities) also show timer countdowns, calendar reminders, battery alerts and [AirPods charge levels](docs/Guide.md#airpods) when available.

### Update from the N menu

Starting with 2.1.0, choose **N → Check for Updates…** for future releases. Notcha verifies the download with its release key before installation. Automatic checks only look for an update. You decide when to download and restart. [How updates work](docs/Updates.md)

## Built-in tools

Choose **N → Set Up Features… → Built-in tools** to enable Clipboard History, SnapPaste and Margin Study individually.

**Looking for ChatGPT?** Choose **More features → ChatGPT → Open**. It’s the last row on page 3. [See the setup screen](docs/Guide.md#chatgpt-in-the-island). Margin Study has a separate **Study answers** setting that appears once the tool connects.

| Clipboard History | SnapPaste |
| --- | --- |
| <img src="docs/clipboard.png" width="422" alt="Pinned clipboard history showing sample text and files"> | <img src="docs/snappaste.png" width="422" alt="SnapPaste with Screenshot, Images and Setup controls"> |
| Search recent copies and pin the list while you paste across apps. [Try copying two items](docs/Guide.md#check-clipboard-history). | Take a screenshot with **⇧⌘4**, wait for it to save, then paste with **⌘V**. The file stays in its folder. [Set up the folder](docs/Guide.md#check-snappaste). |

**Margin Study** lets you select a question with **Control–Option–R** and reopen the explanation from the book icon. Try the offline sample first. Screen selection requires screen recording access. If you choose a cloud provider, it receives the selected area when you ask. [Set up Margin Study](docs/Guide.md#check-margin-study)

<details>
<summary>See the setup screens and permission checks</summary>

| Built-in tools | How to use |
| --- | --- |
| <img src="docs/setup.png" width="410" alt="Example of enabled tools and study access in Setup"> | <img src="docs/setup-help.png" width="410" alt="How to use each tool from the setup guide"> |

The screenshots use sample data. Your status labels reflect the tools and permissions you’ve enabled.

</details>

## Troubleshooting

- **Can’t see the N?** Right-click the open island and choose **Notcha Menu…**. [Restore the menu bar icon](docs/Guide.md#menu-bar).
- **Finder shows error −47 for several tools?** Save your work and restart the Mac before retrying. [Check the three connections](docs/Guide.md#troubleshooting).
- **A tool needs access after updating?** Open **N → Set Up Features…** and review the affected permission. Save temporary work before quitting and reopening.
- **Found an older copy?** Keep `~/Applications/Notcha.app`. Manual Setup checks Downloads and your Applications folder after startup and asks before moving shared copies. [Repair or uninstall](docs/Guide.md#update-or-uninstall).

[All troubleshooting steps](docs/Guide.md#troubleshooting) · [Weather](docs/Guide.md#local-weather) · [ChatGPT setup](docs/Guide.md#chatgpt-in-the-island) · [How Notcha works](docs/Guide.md#how-it-works)

## Build from source

The [build guide](docs/Guide.md#build-from-source) covers Swift, Xcode, signing and the [test suite](docs/Guide.md#running-the-tests). For a regular installation, use the ZIP at the top of this page.
