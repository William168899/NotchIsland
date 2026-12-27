import AppKit
import ApplicationServices
import AVFoundation
import CoreLocation
import EventKit
import SwiftUI

// Setup belongs to the installed process. The installer and the nested helpers
// have separate macOS identities and cannot grant access on each other's behalf.
enum GuidePage: Int, CaseIterable, Identifiable {
    case tools, music, extras
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .tools: "Built-in tools"
        case .music: "Music"
        case .extras: "More features"
        }
    }
}

struct GuideRow: Identifiable, Equatable {
    enum Feature: String {
        case clipboard, screenshots, paste, study, answers
        case music, spotify, youtube, lighting
        case weather, camera, events, downloads, chat
    }
    enum Action: Equatable {
        case none, start(Companion), manageClipboard, snap, paste, capture, study, answers
        case player(MusicPlayer), youtube, seek, testAudio, weather, camera, calendar, downloads, chat
        case privacy(String), revealSnap
    }
    let id: Feature
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let action: Action
    let ready: Bool

    init(_ id: Feature, _ symbol: String, _ title: String, _ detail: String,
         _ button: String, _ action: Action = .none, ready: Bool = false) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.button = button
        self.action = action
        self.ready = ready
    }
}

// Accept fixed status values only. Never show a path, clipboard entry, account
// identifier or answer returned by a companion in the permission guide.
struct ToolSetupStatus {
    enum Clipboard: String { case running, paused, firstCopy, ask, denied }
    enum Folder: String { case ready, folder, destination, starting, paused }
    enum Shortcut: String { case allowed, off, conflict, permission }
    var clipboard: Clipboard?
    var folder: Folder?
    var shortcut: Shortcut?

    mutating func update(_ app: Companion, response: Data?) {
        let label = response.flatMap { $0.count <= 64 ? String(data: $0, encoding: .utf8) : nil } ?? ""
        if app == .clipboard { clipboard = Clipboard(rawValue: label) }
        if app == .snapPaste {
            let parts = label.components(separatedBy: "|")
            folder = nil
            shortcut = nil
            if parts.count == 2, let f = Folder(rawValue: parts[0]), let s = Shortcut(rawValue: parts[1]) {
                folder = f
                shortcut = s
            }
        }
    }

    func rows(online: Set<Companion>, study: StudyReadiness, guidance: String) -> [GuideRow] {
        var rows: [GuideRow] = []
        let clip = "doc.on.clipboard"
        let history = "Clipboard History"
        if !online.contains(.clipboard) {
            rows.append(.init(.clipboard, clip, history,
                "Keep up to 50 recent copies in memory until you quit. Start at login with the island.", "Enable", .start(.clipboard)))
        } else {
            switch clipboard {
            case .running:
                rows.append(.init(.clipboard, clip, history, "Open the clipboard in the island to search, pause or clear your history.", "Running", ready: true))
            case .firstCopy:
                rows.append(.init(.clipboard, clip, history, "Copy some text to try it. If prompted, allow Clipboard History to remember new copies.", "Running", ready: true))
            case .paused:
                rows.append(.init(.clipboard, clip, history, "Collection is paused. Resume from the clipboard page.", "Open", .manageClipboard))
            case .ask:
                rows.append(.init(.clipboard, clip, history, "macOS may ask about pasting when you copy. Review access for Clipboard History in Settings.", "Settings", .privacy("")))
            case .denied:
                rows.append(.init(.clipboard, clip, history, "Paste access is off. Check Clipboard History in Privacy & Security.", "Settings", .privacy("")))
            case nil:
                rows.append(.init(.clipboard, clip, history, "Connected. Use the clipboard page to check your history.", "Open", .manageClipboard))
            }
        }
        let snap = "camera.viewfinder"
        let snapInfo = "Copy new screenshots and keep the originals. Allow the save folder if asked."
        let active = online.contains(.snapPaste)
        if !active {
            rows.append(.init(.screenshots, snap, "SnapPaste", snapInfo, "Enable", .start(.snapPaste)))
        } else {
            switch folder {
            case .ready:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Watching your screenshot folder. Use ⌘V to paste.", "Ready", ready: true))
            case .folder:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Choose your screenshot save folder to give SnapPaste access.", "Set Up", .snap))
            case .destination:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Press ⇧⌘5 and choose a folder in Options → Save to.", "Set Up", .snap))
            case .paused:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Screenshot copying is paused.", "Set Up", .snap))
            case .starting, nil:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Check the screenshot folder and shortcut in SnapPaste.", "Set Up", .snap))
            }
        }
        let paste = "Paste with ⌃V"
        if !active || folder == .paused {
            rows.append(.init(.paste, "keyboard", paste, "Enable SnapPaste first. Standard ⌘V works without extra access.", "Optional"))
        } else if shortcut == .allowed {
            rows.append(.init(.paste, "keyboard", paste, "SnapPaste can send the paste command to the active app.", "Allowed", ready: true))
        } else if shortcut == .permission {
            let pane: String
            if #available(macOS 27.3, *) { pane = "System & App Protection Override" }
            else { pane = "Accessibility" }
            rows.append(.init(.paste, "keyboard", paste, "In \(pane), allow SnapPaste for the apps where you paste.", "Allow", .paste))
        } else {
            rows.append(.init(.paste, "keyboard", paste, "Check the shortcut in SnapPaste → Controls → Control-V.", "Set Up", .snap))
        }
        let book = "book.closed"
        let studyName = "Margin Study"
        if !online.contains(.study) {
            rows.append(.init(.study, book, studyName, "Start area selection and show answers in your island.", "Start", .start(.study)))
        } else if study == .ready {
            rows.append(.init(.study, book, studyName, guidance, "Ready", ready: true))
        } else if study == .screenPermission {
            rows.append(.init(.study, book, studyName, "Allow Screen Recording so Margin Study can read the area you select.", "Allow", .capture))
        } else {
            rows.append(.init(.study, book, studyName, guidance, "Set Up", .study))
        }
        if online.contains(.study) {
            rows.append(.init(.answers, "text.bubble", "Study answers", "Choose a provider. If you use ChatGPT for study, sign in here too.", "Choose", .answers))
        }
        return rows
    }
}

enum MusicAuthorization: Equatable {
    case missing, closed, ask, granted, denied, unavailable

    static func check(_ player: MusicPlayer, prompt: Bool) -> Self {
        guard player != .youtube else { return .unavailable }
        let id = player.bundleID
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { !$0.isTerminated }) else {
            return player.applicationURL == nil ? .missing : .closed
        }
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        switch AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt) {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .ask
        default: return .unavailable
        }
    }

    func row(_ player: MusicPlayer) -> GuideRow {
        let id: GuideRow.Feature = player == .music ? .music : .spotify
        let icon = player == .music ? "music.note" : "waveform"
        switch self {
        case .missing: return .init(id, icon, player.label, "Install the desktop app if you use this player.", "Optional")
        case .closed: return .init(id, icon, player.label, "Open the player to allow track info and playback controls.", "Open", .player(player))
        case .granted: return .init(id, icon, player.label, "Track info and playback controls are allowed.", "Allowed", ready: true)
        case .denied: return .init(id, icon, player.label, "In Automation, allow NotchIsland to control \(player.label).", "Settings", .privacy("Automation"))
        case .ask, .unavailable: return .init(id, icon, player.label, "Allow Automation for track info and playback controls.", "Allow", .player(player))
        }
    }
}

extension GuideRow {
    static func musicRows(players: [MusicPlayer: MusicAuthorization], requesting: MusicPlayer?,
                          youtubeInstalled: Bool, hasAccess: Bool, canSeek: Bool,
                          testing: Bool, audioWorked: Bool) -> [GuideRow] {
        var result = [MusicPlayer.music, .spotify].map { player -> GuideRow in
            if requesting == player || players[player] == nil {
                return .init(player == .music ? .music : .spotify, "music.note", player.label,
                             requesting == player ? "Respond to the macOS prompt." : "Checking Automation access…", "Checking")
            }
            return (players[player] ?? .unavailable).row(player)
        }
        let youtube = "YouTube Music"
        if !youtubeInstalled {
            result.append(.init(.youtube, "play.rectangle", youtube, "In Safari, open music.youtube.com and choose File → Add to Dock.", "Optional"))
        } else if !hasAccess {
            result.append(.init(.youtube, "play.rectangle", youtube, "Allow NotchIsland to read and control the Safari web app. Choose just YouTube Music if prompted.", "Allow", .youtube))
        } else if !canSeek {
            result.append(.init(.youtube, "play.rectangle", youtube, "To jump to lyrics, allow NotchIsland to click the YouTube Music timeline.", "Allow", .seek))
        } else {
            result.append(.init(.youtube, "play.rectangle", youtube, "The Safari web app can connect automatically.", "Allowed", ready: true))
        }
        let audio = "Beat lighting"
        if testing {
            result.append(.init(.lighting, "waveform.path", audio, "Allow system audio if prompted. Keep your music playing.", "Listening"))
        } else if audioWorked {
            result.append(.init(.lighting, "waveform.path", audio, "Detected audio from your player. The test has stopped.", "Ready", ready: true))
        } else {
            result.append(.init(.lighting, "waveform.path", audio, "Play a song, then test system audio for a few seconds. Nothing is saved.", "Test", .testAudio))
        }
        return result
    }

    static func extras(location: CLAuthorizationStatus, local: Bool, askingLocation: Bool,
                       camera: AVAuthorizationStatus, checkingCamera: Bool, events: EKAuthorizationStatus,
                       enabled: Bool, waiting: Bool, downloads: Bool) -> [GuideRow] {
        var result = [GuideRow]()
        let blocked = location == .denied || location == .restricted
        let usesLocation = local && location == .authorizedAlways
        let description = blocked ? "Enable Location Services for NotchIsland, or choose a city in Weather Settings." :
            usesLocation ? "Location is allowed. The weather updates every 30 minutes." :
            "Use your location for weather. Open-Meteo receives rounded coordinates."
        result.append(.init(.weather, "cloud.sun", "Local weather", description,
            usesLocation ? "Allowed" : blocked ? "Settings" : askingLocation ? "Waiting" : "Use Location",
            usesLocation || askingLocation ? .none : blocked ? .privacy("LocationServices") : .weather,
            ready: usesLocation))
        let approved = camera == .authorized
        result.append(.init(.camera, "camera", "Camera mirror", "Preview your camera in the island. No photos or video are saved.",
                            approved ? "Allowed" : checkingCamera ? "Waiting" : camera == .notDetermined ? "Allow" : "Settings",
                            approved || checkingCamera ? .none : camera == .notDetermined ? .camera : .privacy("Camera"), ready: approved))
        let manage = events == .denied || events == .restricted
        result.append(.init(.events, "calendar", "Upcoming events", "Show event titles and times. macOS requires full calendar access to read them.",
                            enabled ? "Ready" : waiting ? "Waiting" : manage ? "Settings" : "Enable",
                            enabled || waiting ? .none : manage ? .privacy("Calendars") : .calendar, ready: enabled))
        result.append(.init(.downloads, "arrow.down.circle", "Download progress",
                            "Watch a folder you choose for new downloads.", downloads ? "Ready" : "Choose",
                            downloads ? .none : .downloads, ready: downloads))
        result.append(.init(.chat, "bubble.left.and.bubble.right", "ChatGPT",
                            "Open the chat in your island and sign in with your own account.", "Open", .chat))
        return result
    }
}

@MainActor
final class InstallGuide: NSObject, ObservableObject, NSWindowDelegate {
    nonisolated static func pending(environment: [String: String] = ProcessInfo.processInfo.environment,
                                    prefs: UserDefaults = .standard) -> Bool {
        guard environment["NOTCHISLAND_SUITE"] == "1",
              let id = environment["NOTCHISLAND_SETUP_ID"], UUID(uuidString: id) != nil else { return false }
        return prefs.string(forKey: "completedInstallGuide") != id
    }

    private let model: Model
    private let companions: CompanionCenter
    private let activities: IslandActivities
    private let weather: IslandWeather
    private let openPage: (IslandPage) -> Void
    private var window: NSWindow?
    private var timer: Timer?
    private var pendingChecks = Set<Companion>()
    private var tools = ToolSetupStatus()
    private var players: [MusicPlayer: MusicAuthorization] = [:]
    private var checking = [MusicPlayer: UUID]()
    private var youtubeInstalled = false
    private var checkedYouTubeAt = Date.distantPast
    private var requesting: MusicPlayer?
    private var checkingCamera = false
    private var audioCheck: Task<Void, Never>?
    private var audioWorked = false
    private var generation = UUID()
    @Published private(set) var rows = [GuideRow]()
    @Published private(set) var message: String? {
        didSet { noticeAction = .none }
    }
    @Published private(set) var noticeAction: GuideRow.Action = .none
    @Published private(set) var page = GuidePage.tools

    init(model: Model, companions: CompanionCenter, activities: IslandActivities,
         weather: IslandWeather, openPage: @escaping (IslandPage) -> Void) {
        self.model = model
        self.companions = companions
        self.activities = activities
        self.weather = weather
        self.openPage = openPage
    }

    func open() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 592),
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Set Up NotchIsland"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.delegate = self
            self.window = window
            let content = NSHostingView(rootView: GuideWindow(guide: self))
            content.sizingOptions = []
            window.contentView = content
            let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 800, height: 700)
            window.setContentSize(NSSize(width: min(550, available.width - 18), height: min(600, available.height - 22)))
            window.center()
            page = .tools
            message = nil
            refresh()
            let timer = Timer(timeInterval: 1.6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 0.2
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        NSApp.activate()
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        checkedYouTubeAt = .distantPast
        refresh()
    }
    func windowWillClose(_ notification: Notification) {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        pendingChecks.removeAll()
        checking.removeAll()
        requesting = nil
        checkingCamera = false
        audioCheck?.cancel()
        audioCheck = nil
        window?.contentView = nil
        window = nil
        if model.settingUp {
            if let id = ProcessInfo.processInfo.environment["NOTCHISLAND_SETUP_ID"] {
                UserDefaults.standard.set(id, forKey: "completedInstallGuide")
            }
            model.settingUp = false
            model.readMusic()
        }
    }

    func finish() { window?.close() }

    func select(_ page: GuidePage) {
        guard self.page != page else { return }
        self.page = page
        message = nil
        checkedYouTubeAt = .distantPast
        if page != .music { audioCheck?.cancel(); audioCheck = nil }
        refresh()
    }

    private func refresh() {
        guard window != nil else { return }
        let ticket = generation
        if page == .tools {
            for app in Companion.allCases {
                guard companions.online.contains(app) else { tools.update(app, response: nil); continue }
                guard pendingChecks.insert(app).inserted else { continue }
                companions.send(app, "setupStatus") { [weak self] data in
                    guard let self, ticket == self.generation else { return }
                    self.pendingChecks.remove(app)
                    self.tools.update(app, response: data)
                    if self.noticeAction == .revealSnap && self.tools.shortcut == .allowed { self.message = nil }
                    if app == .study && self.noticeAction == .privacy("ScreenCapture") &&
                        self.companions.studyReadiness == .ready { self.message = nil }
                    if self.page == .tools { self.updateRows() }
                }
            }
        } else if page == .music {
            for player in [MusicPlayer.music, .spotify] where requesting != player && checking[player] == nil {
                checkMusic(player)
            }
            if Date().timeIntervalSince(checkedYouTubeAt) >= 10 {
                checkedYouTubeAt = Date()
                let started = checkedYouTubeAt
                Task { [weak self] in
                    let found = await Task.detached { YouTubeMusicApp.installed != nil }.value
                    guard let self, ticket == self.generation, self.checkedYouTubeAt == started else { return }
                    self.youtubeInstalled = found
                    if self.page == .music { self.updateRows() }
                }
            }
        }
        updateRows()
    }

    private func checkMusic(_ player: MusicPlayer, prompt: Bool = false) {
        // Automation checks may wait for the target or a system dialog.
        // Never run them on the main thread or as part of a rendering pass.
        let ticket = UUID()
        checking[player] = ticket
        if prompt { requesting = player }
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                MusicAuthorization.check(player, prompt: prompt)
            }.value
            guard let self, self.checking[player] == ticket else { return }
            self.checking.removeValue(forKey: player)
            if prompt {
                self.requesting = nil
                if self.page == .music && (result == .unavailable || result == .closed) {
                    self.message = "Wait for \(player.label) to finish opening, then try again."
                }
            }
            self.players[player] = result
            if self.page == .music { self.updateRows() }
        }
    }

    private func updateRows() {
        let next: [GuideRow]
        switch page {
        case .tools:
            next = tools.rows(online: companions.online, study: companions.studyReadiness, guidance: companions.studyGuidance)
        case .music:
            let access = youtubeInstalled && AXIsProcessTrusted()
            let seek = access && CGPreflightPostEventAccess()
            if seek && noticeAction == .privacy(YouTubeMusicApp.privacyPane) { message = nil }
            next = GuideRow.musicRows(players: players, requesting: requesting, youtubeInstalled: youtubeInstalled,
                                      hasAccess: access, canSeek: seek,
                                      testing: audioCheck != nil, audioWorked: audioWorked)
        case .extras:
            next = GuideRow.extras(location: weather.locationAccess, local: weather.automatic && !weather.apple,
                                   askingLocation: weather.phase == .asking,
                                   camera: AVCaptureDevice.authorizationStatus(for: .video), checkingCamera: checkingCamera,
                                   events: EKEventStore.authorizationStatus(for: .event), enabled: activities.calendarEnabled,
                                   waiting: activities.requestingCalendar, downloads: activities.watchingDownloads)
        }
        if next != rows { rows = next }
    }

    private func privacy(_ pane: String) {
        let suffix = pane.isEmpty ? "" : "?Privacy_" + pane
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + suffix),
           NSWorkspace.shared.open(url) { return }
        message = "Open System Settings → Privacy & Security to review access."
    }

    private func askHelper(_ helper: Companion, _ command: String) {
        let ticket = generation
        companions.send(helper, command) { [weak self] response in
            guard let self, self.generation == ticket else { return }
            if response != CompanionWire.ok {
                if helper == .snapPaste { SnapPasteTool.open(background: false) }
                else { self.companions.send(.study, "settings") }
            }
        }
    }

    func perform(_ action: GuideRow.Action) {
        message = nil
        switch action {
        case .none: break
        case .start(let app):
            companions.enableForSetup(app)
            let ticket = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, ticket == self.generation, self.page == .tools,
                      !self.companions.online.contains(app) else { return }
                self.message = "Couldn’t connect to \(app.name). Close any standalone copy, then try again."
            }
        case .manageClipboard: openPage(.clipboard)
        case .snap: askHelper(.snapPaste, "setup")
        case .paste:
            askHelper(.snapPaste, "allowPaste")
            message = "If SnapPaste is missing, click Show App and drag SnapPaste into the permission list."
            noticeAction = .revealSnap
        case .revealSnap:
            if let url = IslandTool.snapPaste.installed { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .capture:
            companions.requestStudyPermission()
            message = companions.studyGuidance
            noticeAction = .privacy("ScreenCapture")
        case .study: askHelper(.study, "settings")
        case .answers: askHelper(.study, "answers")
        case .privacy(let pane): privacy(pane)
        case .player(let player):
            guard requesting == nil else { return }
            if players[player] == .closed, let url = player.applicationURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                config.addsToRecentItems = false
                NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
                    DispatchQueue.main.async {
                        if error != nil { self?.message = "Open \(player.label) and try again." }
                        self?.refresh()
                    }
                }
            } else { checkMusic(player, prompt: true) }
        case .youtube:
            YouTubeMusicApp.requestAccess()
            explainPlayerAccess()
        case .seek:
            if !CGRequestPostEventAccess() {
                privacy(YouTubeMusicApp.privacyPane)
                explainPlayerAccess()
            }
        case .testAudio: tryLighting()
        case .weather: weather.select(nil)
        case .camera:
            checkingCamera = true
            Task { [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .video)
                self?.checkingCamera = false
                self?.refresh()
            }
        case .calendar: activities.setUpCalendar()
        case .downloads: activities.setUpDownloads()
        case .chat: openPage(.chat)
        }
        refresh()
    }

    private func explainPlayerAccess() {
        let section: String
        if #available(macOS 27.3, *) { section = "System & App Protection Override" }
        else { section = "Accessibility" }
        message = "In Privacy & Security → \(section), select NotchIsland. Choose YouTube Music if asked."
        noticeAction = .privacy(YouTubeMusicApp.privacyPane)
    }

    private func tryLighting() {
        guard audioCheck == nil else { return }
        let order = [model.defaultPlayer] + MusicPlayer.allCases.filter { $0 != model.defaultPlayer }
        audioCheck = Task { [weak self] in
            let player = await Task.detached(priority: .userInitiated) {
                let routes = order.compactMap(BeatRoute.resolve)
                return (routes.first { $0.hasOutput } ?? routes.first)?.player
            }.value
            guard !Task.isCancelled, let self else { return }
            if let player {
                let check = BeatMeter()
                check.configure(player)
                defer { check.configure(nil) }
                for _ in 0..<50 {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    if check.levels(at: Date()).glow > 0.002 { self.audioWorked = true; break }
                }
            }
            self.audioCheck = nil
            if !self.audioWorked {
                self.message = "No music detected. Play a song and check Screen & System Audio Recording, then test again."
                self.noticeAction = .privacy("ScreenCapture")
            }
            self.updateRows()
        }
    }
}

private struct GuideWindow: View {
    @ObservedObject var guide: InstallGuide
    var body: some View {
        GuideContent(page: guide.page, rows: guide.rows, message: guide.message, noticeAction: guide.noticeAction,
                     select: guide.select, perform: guide.perform, finish: guide.finish)
    }
}

struct GuideContent: View {
    let page: GuidePage
    let rows: [GuideRow]
    let message: String?
    let noticeAction: GuideRow.Action
    let select: (GuidePage) -> Void
    let perform: (GuideRow.Action) -> Void
    let finish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .topTrailing, endPoint: .bottomLeading))
                    Image(systemName: "waveform").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.cyan).frame(width: 37, height: 22).background(.black, in: Capsule())
                }
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Set up NotchIsland").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text("Hover at the top center to open the island. All steps are optional.").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 18)
            Picker("Setup section", selection: Binding(get: { page }, set: select)) {
                ForEach(GuidePage.allCases) { option in Text(option.title).tag(option) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22).padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().padding(.leading, 56) }
                        rowView(row)
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.06)))
                .padding(.horizontal, 22).padding(.bottom, 8)
            }
            .id(page)
            if let message {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if noticeAction == .revealSnap {
                        Button("Show App") { perform(.revealSnap) }
                    } else if case .privacy = noticeAction {
                        Button("Settings") { perform(noticeAction) }
                    }
                }.padding(.horizontal, 24).padding(.vertical, 8)
            }
            Divider()
            HStack(spacing: 10) {
                if page == .tools {
                    Button("Finish Later", action: finish)
                } else {
                    Button("Back") { select(GuidePage(rawValue: page.rawValue - 1) ?? .tools) }
                }
                Spacer()
                Text("\(page.rawValue + 1) of \(GuidePage.allCases.count)")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Button(page == .extras ? "Done" : "Continue") {
                    if let next = GuidePage(rawValue: page.rawValue + 1) { select(next) }
                    else { finish() }
                }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }

    private func rowView(_ row: GuideRow) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: row.symbol).font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.system(size: 13, weight: .semibold))
                Text(row.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if row.action == .none {
                HStack(spacing: 4) {
                    if row.ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    Text(row.button).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
            } else {
                Button(row.button) { perform(row.action) }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .accessibilityLabel(row.button + " " + row.title)
                    .accessibilityIdentifier("setup." + row.id.rawValue)
            }
        }
        .frame(minHeight: 50).padding(.vertical, 11).padding(.horizontal, 14)
    }
}
