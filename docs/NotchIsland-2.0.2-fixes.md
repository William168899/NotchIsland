# NotchIsland 2.0.2 changes and test results

**51 changes implemented. Apple notarization remains open under item 49.** The local build targets macOS 15 and later and includes Clipboard History, SnapPaste and Margin Study. The numbers below match the [2.0.1 review](NotchIsland-2.0.1-review.md).

Use the [illustrated setup guide](../README.md#install) to get started. Save temporary clipboard entries, shelf items and chat before updating. Restarting stops active timers. The installer can also trigger new permission prompts.

## What was checked

- **Installer** — The extracted ZIP passed its checksum, signature, version and architecture checks. Setup, NotchIsland and all three embedded tools contain arm64 and x86_64 code. The installer and source build were exercised in a temporary home with a simulated login manager. The tests leave the installed copy in place.
- **Desktop** — The guide and menu tests passed. A generated web player passed 16 near and long seeks without a playback or focus change. Margin Study passed 80 selection gestures and used ScreenCaptureKit on two self-owned windows, one native and one displaying a local web page. Recognition and local arithmetic returned 24 for both.
- **Local data** — The clipboard checks used private pasteboards, generated images and sample text. Sign-in used a local callback, and streaming used offline responses. No genuine study question or account was needed.
- **Open checks** — A real clean-account install, login after a reboot, user approvals, physical Intel hardware, live players, external devices, Chrome with real permission prompts and paid provider access require separate checks. See the [release checklist](Release-testing.md).

## Findings and changes

### Clipboard History and SnapPaste

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 01 | SnapPaste records the clipboard sequence on first discovery and checks it again immediately before writing. A newer copy wins. | Delayed screenshot metadata, partially written files and a newer text copy |
| 02 | History stores PNG once and generates TIFF only if requested. It explains the 8 MiB cutoff. | Small, 3024 × 1964 and 3840 × 2160 synthetic screenshots, both paste formats and an oversized item |
| 03 | Folder access, the last copy failure and shortcut availability have separate states. Setup offers Retry Copy until recovery. | Malformed image, failed status and recovery controls |
| 04 | Listing and copying first check pending changes. An obsolete row or Return action cannot silently replace a new copy. | Copy between list and selection, stale clear and search changes |
| 05 | Polling runs in common run-loop modes every 120 ms while idle and 35 ms during a burst. macOS exposes only the current copy, so several changes inside one interval can still overwrite one another. | Polling configuration and consecutive-copy checks |
| 06 | Pending screenshots follow file identity through renames, and handled images stay handled. | Rename before the screenshot marker arrives |
| 07 | History gives HTML, PDF and styled documents generic previews while keeping original data. SnapPaste renders a PDF page. | HTML-only, PDF-only and PDF screenshot input |
| 08 | Pending changes survive denied or delayed reads. Access changes reset bounded retries. Setup waits for an actual copy before confirming capture. | Simulated denial, Ask mode, a delayed provider and approval of the same pending copy |
| 09 | SnapPaste uses ⌘V. A working screenshot folder is ready without keyboard permissions. | Native rich text paste, legacy status handling and checks for keyboard access in both binaries |
| 10 | Only a matching helper protocol and a valid status make the tool online. Failed connections give recovery instructions without quitting an older standalone app. | Real local XPC with test endpoints for all three helpers, old versions, stale replies and a timeout |

### Installation, startup and setup

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 11 | Setup requests normal shutdown and verifies installed or matching relocated app paths before stopping embedded processes. | Two temporary path layouts for every helper, altered binaries and standalone exclusions |
| 12 | Missing startup settings default to off on both new installs and updates. Explicit choices are carried forward. | Fresh and existing preferences with individual tools enabled |
| 13 | Setup runs the installation off the UI thread with a progress indicator and rejects concurrent installs. | Asynchronous test job and a held installation lock |
| 14 | Back Up and Repair verifies a recovery ZIP before replacing recognized remnants. Unknown files and unrelated login jobs remain intact. | Lost job, missing executable, failing repair, backups, collisions and similar job names |
| 15 | Setup displays both versions and requires an explicit downgrade confirmation for the installed version. | Numeric comparison including 2.0.10, rejected downgrade and confirmed downgrade |
| 16 | The running app acknowledges its mounted panel and both local services. It waits for a display when launched without one. An unconfirmed update rolls back. | Local XPC check with missing panel and wrong service, slow launch, changing PID and missing acknowledgement |
| 17 | Finish Later and the close button preserve the current page. Done completes the last page. | Guide launch, defer on Music, return, finish and reopen |

### Weather

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 18 | Wake clears a finished location prompt and rechecks authorization before restarting the lookup. | Simulated permission change during sleep and one new lookup on wake |
| 19 | Setup reports the most recent local reading and only confirms a successful reading from the last 30 minutes. Failures expose Retry. | Missing, stale, pending and failed forecasts |

### Music, lyrics and YouTube Music

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 20 | An unchanged rounded playback time leaves a YouTube seek pending until the slider or clock confirms movement. Failed seeks clear quietly. | Paused 23 to 23.94 seconds, delayed responses, retries and background window jumps |
| 21 | Track keys use native or video IDs when available, then fall back to title, artist, album and duration. | Different albums, persistent identifiers and metadata arriving late |
| 22 | Every lyric search path checks title tokens, artist, version and duration before ranking candidates. | Similar title, wrong artist and alternate recording fixtures |
| 23 | The parser removes a byte order mark, expands multiple timestamps, groups simultaneous lines and rejects invalid times. | Imported LRC samples with repeated, identical and malformed timestamps |
| 24 | YouTube control matching uses stable cues and localized label fallbacks. | Italian, Portuguese, Korean, Dutch and standard player fixtures |
| 25 | The player briefly holds the last native reading through a transient miss while its app is open. A newly playing source takes priority. | Timed grace period, expiry and 324 player-selection combinations |
| 26 | Artwork retries are bounded and tied to the current recording. Music artwork also checks the response identity. | Retry schedule, changing metadata, superseded artwork and player closure |
| 27 | Pausing freezes the displayed lyric time including the intentional lead. Seeking clears that frozen position. | Pause near a word boundary and reposition while paused |

### Timers, events and downloads

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 28 | Pausing preserves the fractional time remaining. Only the displayed label rounds up. | Four short runs separated by pause and resume |
| 29 | Timer completions queue separately. The compact view and editor choose the same finished timer. | Two timers finishing simultaneously |
| 30 | Each eligible event gets its own reminder, with reconciliation when an event changes or is canceled. | Overlapping events and priority changes |
| 31 | A temporarily unavailable download folder remains selected and retries on a bounded schedule and wake. | Temporary folder removed and recreated, wake retry |
| 32 | Queued activity lifetimes start when selected for display. Duplicate items coalesce and stale entries are discarded. | Higher-priority alert covering queued events and timer completions |

### Margin Study

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 33 | Study capture and the answer provider have separate readiness states. Check setup sends no question. Local arithmetic works offline. | Provider state matrix, account status updates and the local arithmetic sample |
| 34 | The previous answer remains available during a new drag and survives a cancellation or failed attempt. | Canceled selection, incomplete question and explicit clear |
| 35 | Completed results contain the answer without the captured image. Lock clearing defaults to on. Sign-out and Clear reset the session. | Retention preference, lock reset, result structure and explicit clear |

### ChatGPT

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 36 | Private views close on lock, sleep or switching users. The draft remains available for reopening. | Chat visibility and draft-preservation checks |
| 37 | Stopped replies keep their text and original question with Copy and Retry. Incomplete turns stay out of later prompts. | Stop with a new draft, stop before first token and prompt-history checks |
| 38 | Manual scrolling or text selection suspends following. Latest returns to the stream. | Selection, scroll distance, content growth and return to the bottom |
| 39 | Chat retains at most 32 exchanges and 384 KiB of text. It sends at most four completed exchanges as context. | Count and size limits, context selection and New Chat |

### Audio, AirPods and camera

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 40 | The beat effect retries with a delay capped at 60 seconds while visible and resets on route or session changes. | Repeated tap failures, route reset, pause, full-screen handoff and Reduce Motion |
| 41 | Disabling AirPods alerts stops monitoring and cancels in-flight battery work. | Monitor start and stop counts, disabled wake and reconnection |
| 42 | A camera that supports preview without tracking keeps the mirror usable and disables the tracking button. | Camera capability and unavailable-output fixtures |

### File shelf and AirDrop

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 43 | A drop reports unreadable files, finishes after a bounded wait and preserves valid items in order. Partial AirDrop requires confirmation. | One success, one failure, one stalled provider and a late callback |

### Performance and responsiveness

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 44 | Clipboard search runs off the main thread against a snapshot. Newer requests cancel old work and changed entries trigger a fresh lookup. | 28 MB of generated text, a concurrent copy and a superseded query |
| 45 | The player prepares thumbnails and palette colors off the main thread and checks for superseded work. | 3000 × 3000 PNG, 640 and 840 pixel output, cache reuse, late and canceled loads |
| 46 | Identical paused and empty readings skip redundant work. Metadata, cover and clock changes still get processed. | Observed notification counts, timing comparison, late artwork, edited artist and a seek |

### Distribution, documentation and tests

| Review | Change in 2.0.2 | Evidence or limit |
| --- | --- | --- |
| 47 | Builds use versioned folders by signing mode. Both bundle versions must match the tag. Older local installers were archived separately. | ZIP extraction, embedded version and architecture checks, invalid tag rejection and SHA-256 verification |
| 48 | The illustrated setup guide now has separate examples, and release notes use the selected tag for the download URL. | Version, destination, distinct image and local link checks |
| 49 | **Open for Apple verification.** The local ZIP is ad hoc signed. The public release workflow requires a verified, notarized draft and explicit publication. | Missing identity and ad hoc test build are rejected. Completing this step needs an authorized Developer ID Application certificate and a notary profile |
| 50 | Tests now include cross-tool clipboard transfers, temporary paths, desktop interactions, installation failures and a clean-account checklist. | Local suite, desktop run and isolated installer. Clean-account and hardware checks remain on the release checklist |
| 51 | The five production targets use complete Swift concurrency checks with warnings treated as errors in Swift 5 language mode. | Compiler code generation and universal builds. A full Swift 6 language migration is outside these checks |
| 52 | Source builds, packaged builds and tests share one file manifest. Embedded helpers use a shared link implementation and protocol definitions. | Versioned installer, source installation into a temporary home and both test runners |

## Player measurements

Both model builds used the same optimized test and generated samples. CPU times are medians of five batches of 10,000 calls on one Mac. Notifications are model change signals. A screen can combine several signals into a single frame.

| Scenario | 2.0.1 CPU | 2.0.2 CPU | Model notifications per 10 samples |
| --- | ---: | ---: | ---: |
| No player | 28.05 ms | 4.38 ms | 110 → 0 |
| Unchanged paused recording | 19.95 ms | 0.24 ms | 60 → 0 |

The [player comparison](../Tests/PlayerPerformance.swift) switched between eight generated 3000-pixel covers. The longest interval between main-thread timer callbacks was 84.85 ms with synchronous decoding, 19.47 ms with background preparation and 19.10 ms with cached images. The test measures scheduling delays in one run. It does not predict battery life or frame rate in a live player.

## Reproducing the checks

Start with the [test commands](Release-testing.md#automated-checks). The [main runner](../Tests/run.sh) drives the [player and chat](../Tests/Checks.swift), [setup](../Tests/GuideChecks.swift), [companion](../Tests/CompanionChecks.swift), [startup](../Tests/StartupChecks.swift), [activity](../Tests/ActivityChecks.swift), [SnapPaste](../Tests/SnapPaste/main.swift), [Clipboard History](../Suite/ClipboardHistory/main.swift) and [study](../Tests/StudyCaptureChecks.swift) checks. [Desktop tests](../Tests/desktop.sh) and [installer tests](../packaging/test.sh) cover interactions that unit tests cannot.

Local builds are ad hoc signed and can produce a macOS verification warning. The [release workflow](../.github/workflows/release.yml) tests a tag and requires an explicit publication step with a notarized draft. Follow the [distribution instructions](../packaging/NOTARIZATION.md) on an authorized release Mac.
