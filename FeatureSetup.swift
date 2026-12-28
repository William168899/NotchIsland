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
        case clipboard, screenshots, study, answers
        case music, spotify, youtube, lighting
        case weather, camera, events, downloads, chat
    }
    enum Action: Equatable {
        case none, start(Companion), manageClipboard, snap, capture, study, answers
        case player(MusicPlayer), youtube, seek, testAudio, weather, weatherPage, camera, calendar, downloads, chat
        case privacy(String)
    }
    let id: Feature
    let symbol: String
    let title: String
    let detail: String
    let button: String
    let action: Action
    enum Status: String {
        case ready = "Ready", enabled = "Enabled", allowed = "Allowed", saved = "Saved"
        case connected = "Connected", verified = "Tested"
        case checking = "Checking…", waiting = "Waiting", off = "Off", paused = "Paused"
        case setup = "Not set up", review = "Needs attention", permission = "Needs access"
        case blocked = "Blocked", closed = "App closed", missing = "Not installed"
        case test = "Not tested", partial = "Playback only", unavailable = "Unavailable"
        case verify = "Check setup", limit = "Usage limit"
        var confirmed: Bool {
            switch self {
            case .ready, .enabled, .allowed, .saved, .connected, .verified: true
            default: false
            }
        }
        var attention: Bool {
            switch self {
            case .paused, .review, .blocked, .permission, .limit, .unavailable, .partial: true
            default: false
            }
        }
    }
    let status: Status
    var ready: Bool { status.confirmed }

    init(_ id: Feature, _ symbol: String, _ title: String, _ detail: String,
         _ button: String, _ action: Action = .none, status: Status = .setup) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.button = button
        self.action = action
        self.status = status
    }
}

// Accept fixed status values only. Never show a path, clipboard entry, account
// identifier or answer returned by a companion in the permission guide.
struct ToolSetupStatus {
    enum Clipboard: String { case running, paused, firstCopy, ask, denied }
    enum Folder: String { case ready, folder, destination, starting, paused }
    var answers: StudyAnswerStatus?
    var copyFailed = false
    var clipboard: Clipboard?
    var folder: Folder?

    mutating func update(_ app: Companion, response: Data?) {
        let label = response.flatMap { $0.count <= 64 ? String(data: $0, encoding: .utf8) : nil } ?? ""
        if app == .study { answers = StudyAnswerStatus(rawValue: label) }
        if app == .clipboard { clipboard = Clipboard(rawValue: label) }
        if app == .snapPaste {
            let parts = label.components(separatedBy: "|")
            folder = nil
            copyFailed = false
            // Older v2 helpers can report a shortcut status in field 2. Validate
            // its format, but only folder access and copy results affect setup.
            guard parts.count == 2 || (parts.count == 3 && parts[2] == "failed"),
                  ["off", "allowed", "conflict", "permission", "waiting"].contains(parts[1]),
                  let state = Folder(rawValue: parts[0]) else { return }
            folder = state
            copyFailed = parts.count == 3
        }
    }

    func rows(online: Set<Companion>, study: StudyReadiness, guidance: String,
              starting: Set<Companion> = []) -> [GuideRow] {
        var rows: [GuideRow] = []
        let clip = "doc.on.clipboard"
        let history = "Clipboard History"
        if !online.contains(.clipboard) {
            rows.append(.init(.clipboard, clip, history,
                "Keep up to 50 new copies in memory. Starts with the island and clears when you quit.", "Enable", .start(.clipboard)))
        } else {
            switch clipboard {
            case .running:
                rows.append(.init(.clipboard, clip, history, "Copy text with ⌘C, then open History and pick the new entry.", "Open", .manageClipboard, status: .ready))
            case .firstCopy:
                rows.append(.init(.clipboard, clip, history, "Copy a word and allow pasting if asked. Check History for the new word.", "Open", .manageClipboard, status: .enabled))
            case .paused:
                rows.append(.init(.clipboard, clip, history, "Click Open, then click ▶ in History to resume copying.", "Open", .manageClipboard, status: .paused))
            case .ask:
                rows.append(.init(.clipboard, clip, history, "macOS may ask about pasting when you copy. Review access for Clipboard History in Settings.", "Settings", .privacy(""), status: .permission))
            case .denied:
                rows.append(.init(.clipboard, clip, history, "Paste access is off. Check Clipboard History in Privacy & Security.", "Settings", .privacy(""), status: .blocked))
            case nil:
                rows.append(.init(.clipboard, clip, history, "Checking the connection. Open History to see your list.", "Open", .manageClipboard, status: .checking))
            }
        }
        let snap = "camera.viewfinder"
        let snapInfo = "Copy new screenshots and keep the files. Allow the save folder if asked."
        let active = online.contains(.snapPaste)
        if !active {
            rows.append(.init(.screenshots, snap, "SnapPaste", snapInfo, "Enable", .start(.snapPaste)))
        } else {
            switch folder {
            case .ready where copyFailed:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Last copy failed. Click Setup to retry or take another screenshot.", "Setup", .snap, status: .review))
            case .ready:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Press ⇧⌘4 and drag. Paste with ⌘V once it saves.", "Manage", .snap, status: .ready))
            case .folder:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Click Set Up → Choose Folder. Select the folder where screenshots are saved.", "Set Up", .snap))
            case .destination:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Press ⇧⌘5. Choose Options → Save to → Desktop or another folder, then press Escape.", "Set Up", .snap))
            case .paused:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Click Set Up → Resume to copy new screenshots again.", "Set Up", .snap, status: .paused))
            case .starting:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Allow access to the screenshot folder if macOS asks.", "Checking…", status: .checking))
            case nil:
                rows.append(.init(.screenshots, snap, "SnapPaste", "Check the screenshot folder in SnapPaste.", "Set Up", .snap, status: .checking))
            }
        }
        let book = "book.closed"
        let studyName = "Margin Study"
        if !online.contains(.study) {
            rows.append(.init(.study, book, studyName, "Select a question with ⌃⌥R and see the answer in the island.", "Start", .start(.study)))
        } else if study == .ready {
            rows.append(.init(.study, book, "Study capture", guidance, "Ready", status: .ready))
        } else if study == .screenPermission {
            rows.append(.init(.study, book, studyName, guidance, "Allow", .capture, status: .permission))
        } else {
            rows.append(.init(.study, book, studyName, guidance, "Set Up", .study, status: .review))
        }
        if online.contains(.study) {
            let button: String
            let status: GuideRow.Status
            switch answers {
            case .signIn: (button, status) = ("Sign In", .setup)
            case .addKey: (button, status) = ("Add Key", .setup)
            case .appleText, .appleVision, .planReady: (button, status) = ("Review", .ready)
            case .keySaved: (button, status) = ("Review", .saved)
            case .planPaused: (button, status) = ("Review", .paused)
            case .unavailable: (button, status) = ("Choose", .unavailable)
            case .checkPlan, .checkKey: (button, status) = ("Check", .verify)
            case nil: (button, status) = ("Check", .checking)
            }
            rows.append(.init(.answers, "text.bubble", "Study answers",
                answers?.explanation ?? "Check your provider or try an offline sample. No screen content is needed.",
                button, .answers, status: status))
        }
        return rows.map { row in
            guard case .start(let app) = row.action, starting.contains(app) else { return row }
            return .init(row.id, row.symbol, row.title, "Waiting for a reply from the built-in tool.", "Connecting…", status: .checking)
        }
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
        case .missing: return .init(id, icon, player.label, "Install the desktop app if you use this player.", "Optional", status: .missing)
        case .closed: return .init(id, icon, player.label, "Open the player so Notcha can check its Automation permission.", "Open", .player(player), status: .closed)
        case .granted: return .init(id, icon, player.label, "Play a song and hover at the top center to see the controls.", "Allowed", status: .allowed)
        case .denied: return .init(id, icon, player.label, "In Automation, allow Notcha to control \(player.label).", "Settings", .privacy("Automation"), status: .blocked)
        case .unavailable: return .init(id, icon, player.label, "Wait for the player to open, then check access again.", "Retry", .player(player), status: .verify)
        case .ask: return .init(id, icon, player.label, "Allow Automation for track info and playback controls.", "Allow", .player(player), status: .permission)
        }
    }
}

extension GuideRow {
    static func musicRows(players: [MusicPlayer: MusicAuthorization], requesting: MusicPlayer?,
                          youtubeInstalled: Bool, hasAccess: Bool, canSeek: Bool,
                          testing: Bool, audioWorked: Bool, audioFailed: Bool = false) -> [GuideRow] {
        var result = [MusicPlayer.music, .spotify].map { player -> GuideRow in
            if requesting == player || players[player] == nil {
                return .init(player == .music ? .music : .spotify, "music.note", player.label,
                             requesting == player ? "Respond to the macOS prompt." : "Checking Automation access…", "Checking", status: .checking)
            }
            return (players[player] ?? .unavailable).row(player)
        }
        let youtube = "YouTube Music"
        if !youtubeInstalled {
            result.append(.init(.youtube, "play.rectangle", youtube, "In Safari, open music.youtube.com and choose File → Add to Dock.", "Optional", status: .missing))
        } else if !hasAccess {
            result.append(.init(.youtube, "play.rectangle", youtube, "Allow Notcha to read and control the Safari web app. Choose just YouTube Music if prompted.", "Allow", .youtube, status: .permission))
        } else if !canSeek {
            result.append(.init(.youtube, "play.rectangle", youtube, "To jump to lyrics, allow Notcha to click the YouTube Music timeline.", "Allow", .seek, status: .partial))
        } else {
            result.append(.init(.youtube, "play.rectangle", youtube, "The Safari web app can connect automatically.", "Allowed", status: .allowed))
        }
        let audio = "Beat lighting"
        if testing {
            result.append(.init(.lighting, "waveform.path", audio, "Allow system audio if prompted. Keep your music playing.", "Listening", status: .checking))
        } else if audioWorked {
            result.append(.init(.lighting, "waveform.path", audio, "Notcha detected music from a player in this session.", "Retest", .testAudio, status: .verified))
        } else if audioFailed {
            result.append(.init(.lighting, "waveform.path", audio, "No music detected. Check system audio access and play a song.", "Retest", .testAudio, status: .review))
        } else {
            result.append(.init(.lighting, "waveform.path", audio, "Play a song, then test system audio for a few seconds. Nothing is saved.", "Test", .testAudio, status: .test))
        }
        return result
    }

    enum ChatState {
        case signedOut, saved, connected, checking, limit, reconnect, verify
        var row: GuideRow {
            let status: Status
            let detail: String
            switch self {
            case .signedOut: (status, detail) = (.setup, "Open ChatGPT in the island and sign in with your account.")
            case .saved: (status, detail) = (.saved, "Sign-in saved on this Mac. Open chat to verify access.")
            case .connected: (status, detail) = (.connected, "Signed in with models available. Plan usage limits apply.")
            case .checking: (status, detail) = (.checking, "Checking your sign-in. No message is sent.")
            case .limit: (status, detail) = (.limit, "Signed in. Check your plan usage before asking again.")
            case .reconnect: (status, detail) = (.review, "Open chat to reconnect your account or review access.")
            case .verify: (status, detail) = (.verify, "Open chat to check your saved sign-in and available models.")
            }
            return .init(.chat, "bubble.left.and.bubble.right", "ChatGPT", detail, "Open", .chat, status: status)
        }
    }

    static func extras(location: CLAuthorizationStatus, local: Bool, askingLocation: Bool,
                       camera: AVAuthorizationStatus, checkingCamera: Bool, events: EKAuthorizationStatus,
                       enabled: Bool, waiting: Bool, downloads: Bool, reading: Date? = nil,
                       updating: Bool = false, weatherProblem: String? = nil,
                       alternateWeather: String? = nil, chat: ChatState = .signedOut) -> [GuideRow] {
        var result = [GuideRow]()
        let blocked = location == .denied || location == .restricted
        let usesLocation = local && location == .authorizedAlways
        let fresh = usesLocation && weatherProblem == nil && reading.map {
            (0...1800).contains(Date().timeIntervalSince($0))
        } == true
        let stamp = reading.map { "Last reading " + $0.formatted(date: .omitted, time: .shortened) + "." }
        if let alternateWeather {
            let detail = weatherProblem ?? (updating ? "Updating weather…" : stamp ?? "Waiting for the first reading.")
            result.append(.init(.weather, "cloud.sun", "Weather", alternateWeather + " · " + detail,
                                "Open", .weatherPage, status: weatherProblem != nil ? .review : .enabled))
        } else {
            let description = blocked ? "Enable Location Services for Notcha or choose a city in Weather." :
                usesLocation ? (weatherProblem ?? (updating ? "Updating weather…" : stamp ?? "Location allowed. Retry to get a reading.")) :
                "Use your location for weather. Open-Meteo receives rounded coordinates."
            let pending = askingLocation || (usesLocation && updating)
            let status: Status = blocked ? .blocked : fresh ? .ready : weatherProblem != nil ? .review :
                usesLocation ? .allowed : pending ? .waiting : .setup
            result.append(.init(.weather, "cloud.sun", "Local weather", description,
                blocked ? "Settings" : pending ? "Waiting" : fresh ? "Current" : usesLocation ? "Retry" : "Use Location",
                pending || fresh ? .none : blocked ? .privacy("LocationServices") : .weather, status: status))
        }
        let approved = camera == .authorized
        let cameraStatus: Status = approved ? .allowed : checkingCamera ? .waiting : camera == .notDetermined ? .permission : .blocked
        result.append(.init(.camera, "camera", "Camera mirror",
                            approved ? "Click the camera for a live mirror. Press Escape to close it." :
                            "Allow the camera for a live mirror. No photos or video are saved.",
                            approved ? "Allowed" : checkingCamera ? "Waiting" : camera == .notDetermined ? "Allow" : "Settings",
                            approved || checkingCamera ? .none : camera == .notDetermined ? .camera : .privacy("Camera"), status: cameraStatus))
        let manage = events == .denied || events == .restricted
        let active = enabled && events == .fullAccess
        let detail = active ? "Event titles and start times appear before meetings." :
            events == .fullAccess ? "Calendar access is allowed. Enable event previews in the island." :
            "Allow full calendar access to show upcoming event titles and times."
        result.append(.init(.events, "calendar", "Upcoming events", detail,
                            active ? "Ready" : waiting ? "Waiting" : manage ? "Settings" : "Enable",
                            active || waiting ? .none : manage ? .privacy("Calendars") : .calendar,
                            status: active ? .enabled : waiting ? .waiting : manage ? .blocked : .off))
        result.append(.init(.downloads, "arrow.down.circle", "Download progress",
                            downloads ? "Watching your chosen folder for new downloads." : "Choose the folder where your browser saves downloads.",
                            downloads ? "Ready" : "Choose", downloads ? .none : .downloads, status: downloads ? .enabled : .setup))
        result.append(chat.row)
        return result
    }
}

@MainActor
final class InstallGuide: NSObject, ObservableObject, NSWindowDelegate {
    nonisolated static func installID(_ environment: [String: String]) -> String? {
        guard environment["NOTCHISLAND_SUITE"] == "1",
              let id = environment["NOTCHISLAND_SETUP_ID"] ?? environment["NOTCHISLAND_REVIEW_ID"],
              UUID(uuidString: id) != nil else { return nil }
        return id
    }

    nonisolated static func pending(environment: [String: String] = ProcessInfo.processInfo.environment,
                                    prefs: UserDefaults = .standard) -> Bool {
        guard let id = installID(environment) else { return false }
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
    private var failedAudioTest: Date?
    private var savedChat: GuideRow.ChatState?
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
            tools = ToolSetupStatus()
            savedChat = nil
            players.removeAll()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 550, height: 592),
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Set Up Notcha"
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
            if let id = Self.installID(ProcessInfo.processInfo.environment),
               UserDefaults.standard.string(forKey: "deferredInstallGuide") == id {
                page = GuidePage(rawValue: UserDefaults.standard.integer(forKey: "deferredGuidePage")) ?? .tools
            }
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
        if let id = Self.installID(ProcessInfo.processInfo.environment), Self.pending() {
            UserDefaults.standard.set(id, forKey: "deferredInstallGuide")
            UserDefaults.standard.set(page.rawValue, forKey: "deferredGuidePage")
        }
        if model.settingUp {
            model.settingUp = false
            model.readMusic()
        }
    }

    func finish() {
        // Only Done on the last page completes onboarding. Closing the
        // window or choosing Finish Later preserves the current page.
        if page == .extras, let id = Self.installID(ProcessInfo.processInfo.environment) {
            UserDefaults.standard.set(id, forKey: "completedInstallGuide")
            UserDefaults.standard.removeObject(forKey: "deferredInstallGuide")
            UserDefaults.standard.removeObject(forKey: "deferredGuidePage")
        }
        window?.close()
    }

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
        } else if page == .extras, model.chat.setupState == nil, savedChat == nil {
            // Check only whether a sign-in exists. Never start chat, send a request
            // or prompt for a Keychain secret when reviewing other features.
            savedChat = .checking
            Task { [weak self] in
                let state = await Task.detached { ChatVault.savedState() }.value
                guard let self, ticket == self.generation else { return }
                self.savedChat = state
                if self.page == .extras { self.updateRows() }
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
            next = tools.rows(online: companions.online, study: companions.studyReadiness,
                              guidance: companions.studyGuidance, starting: companions.starting)
        case .music:
            let access = youtubeInstalled && AXIsProcessTrusted()
            let seek = access && CGPreflightPostEventAccess()
            if seek && noticeAction == .privacy(YouTubeMusicApp.privacyPane) { message = nil }
            let detected = model.lastAudioSignal > (failedAudioTest ?? .distantPast)
            if detected && noticeAction == .privacy("ScreenCapture") { message = nil }
            next = GuideRow.musicRows(players: players, requesting: requesting, youtubeInstalled: youtubeInstalled,
                                      hasAccess: access, canSeek: seek,
                                      testing: audioCheck != nil, audioWorked: audioWorked || detected,
                                      audioFailed: failedAudioTest != nil)
        case .extras:
            next = GuideRow.extras(location: weather.locationAccess, local: weather.automatic && !weather.apple,
                                   askingLocation: weather.phase == .asking,
                                   camera: AVCaptureDevice.authorizationStatus(for: .video), checkingCamera: checkingCamera,
                                   events: EKEventStore.authorizationStatus(for: .event), enabled: activities.calendarEnabled,
                                   waiting: activities.requestingCalendar, downloads: activities.watchingDownloads,
                                   reading: weather.lastReading, updating: weather.phase.busy,
                                   weatherProblem: [.locationFailed, .networkFailed].contains(weather.phase) ? weather.status : nil,
                                   alternateWeather: weather.apple || weather.city != nil ? weather.label : nil,
                                   chat: model.chat.setupState ?? savedChat ?? .checking)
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

    private func showIslandPage(_ page: IslandPage) {
        guard !model.overlayHidden else {
            message = "The island is hidden in full screen. Exit full screen and click Open again."
            return
        }
        openPage(page)
    }

    func perform(_ action: GuideRow.Action) {
        message = nil
        switch action {
        case .none: break
        case .start(let app):
            let ticket = generation
            companions.enableForSetup(app) { [weak self] connected in
                guard let self, ticket == self.generation, self.page == .tools else { return }
                if !connected {
                    let advice = self.companions.problems[app] ?? "Try again or run Notcha Setup to repair the installation."
                    self.message = "\(app.name) didn’t connect. \(advice)"
                }
                self.refresh()
            }
        case .manageClipboard: showIslandPage(.clipboard)
        case .snap: askHelper(.snapPaste, "setup")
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
                    DispatchQueue.main.async { [weak self] in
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
        case .weatherPage: showIslandPage(.weather)
        case .weather:
            if weather.automatic && !weather.apple { weather.refresh(force: true) }
            else { weather.select(nil) }
        case .camera:
            checkingCamera = true
            Task { [weak self] in
                _ = await AVCaptureDevice.requestAccess(for: .video)
                self?.checkingCamera = false
                self?.refresh()
            }
        case .calendar: activities.setUpCalendar()
        case .downloads: activities.setUpDownloads()
        case .chat: showIslandPage(.chat)
        }
        refresh()
    }

    private func explainPlayerAccess() {
        let section: String
        if #available(macOS 27.3, *) { section = "System & App Protection Override" }
        else { section = "Accessibility" }
        message = "In Privacy & Security → \(section), select Notcha. Choose YouTube Music if asked."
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
            var heard = false
            if let player {
                let check = BeatMeter()
                check.configure(player)
                defer { check.configure(nil) }
                for _ in 0..<50 {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    if check.levels(at: Date()).glow > 0.002 { heard = true; break }
                }
            }
            self.audioCheck = nil
            self.audioWorked = heard
            self.failedAudioTest = heard ? nil : Date()
            if !heard {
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

private typealias GuideState<Value> = SwiftUI.State<Value>

struct GuideContent: View {
    let page: GuidePage
    let rows: [GuideRow]
    let message: String?
    let noticeAction: GuideRow.Action
    let select: (GuidePage) -> Void
    let perform: (GuideRow.Action) -> Void
    let finish: () -> Void
    @GuideState private var showHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 48, height: 48)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Set up Notcha").font(.system(size: 23, weight: .bold, design: .rounded))
                    Text(page.subtitle).foregroundStyle(.secondary).font(.callout)
                }
                Spacer(minLength: 2)
                Button(showHelp ? "Back to setup" : "How to use") {
                    showHelp.toggle()
                }
                .accessibilityIdentifier("setup.instructions")
            }
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 18)
            Picker("Setup section", selection: Binding(get: { page }, set: { select($0) })) {
                ForEach(GuidePage.allCases) { option in Text(option.title).tag(option) }
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22).padding(.bottom, 14)
            ScrollView {
                VStack(spacing: 0) {
                    if showHelp {
                        SetupInstructions(page: page)
                    } else {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { Divider().padding(.leading, 56) }
                            rowView(row)
                        }
                    }
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.06)))
                .padding(.horizontal, 22).padding(.bottom, 8)
            }
            .id(showHelp ? 10 + page.rawValue : page.rawValue)
            .onChange(of: page) { _, _ in showHelp = false }
            if let message, !showHelp {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if case .privacy = noticeAction {
                        Spacer(minLength: 0)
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
                HStack(spacing: 7) {
                    Text(row.title).font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 3) {
                        Image(systemName: row.ready ? "checkmark.circle.fill" :
                              row.status.attention ? "exclamationmark.circle.fill" :
                              row.status == .checking || row.status == .waiting ? "clock" : "circle")
                            .accessibilityHidden(true)
                        Text(row.status.rawValue)
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(row.ready ? Color.green : row.status.attention ? .orange : .secondary)
                    .fixedSize()
                    .accessibilityIdentifier("setup.status." + row.id.rawValue)
                }
                Text(row.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if row.action != .none {
                Button(row.button) { perform(row.action) }
                    .buttonStyle(.bordered).controlSize(.regular)
                    .accessibilityLabel(row.button + " " + row.title)
                    .accessibilityIdentifier("setup." + row.id.rawValue)
            }
        }
        .frame(minHeight: 50).padding(.vertical, 11).padding(.horizontal, 14)
    }
}

extension GuidePage {
    var subtitle: String {
        switch self {
        case .tools: "Choose your tools. Each one is optional."
        case .music: "Connect the players you use, then try a song."
        case .extras: "Choose what else to show in the island."
        }
    }

    var instructions: [(String, String)] {
        switch self {
        case .tools:
            [
                ("Open the island", "Move your pointer all the way to the top center and pause. A running timer shows its time under the timer icon. Hover over the icon for controls."),
                ("Try Clipboard History", "Click Enable. Copy a word with ⌘C and allow pasting if asked. Open History, click the word, then paste with ⌘V in another app."),
                ("Try SnapPaste", "Click Enable. Press ⇧⌘5 and choose a folder under Options → Save to. Press Escape. Take a screenshot with ⇧⌘4, wait for it to save, then press ⌘V in Notes."),
                ("Try Margin Study", "Choose an answer provider. To select a question, allow Screen Recording for the app macOS names. Press ⌃⌥R and drag over a question. Click the book to see the answer again.")
            ]
        case .music:
            [
                ("Apple Music or Spotify", "Click Open. Return here and choose Allow. If you see Settings, open Automation and turn on your player under Notcha."),
                ("YouTube Music", "In Safari, visit music.youtube.com and choose File → Add to Dock. Open the new web app, then allow Notcha to control it. A normal browser tab won’t connect."),
                ("Try a song", "Start a song, then pause your pointer at the top center. Use the triangle to open Now Playing. Choose your preferred player in the N menu → Default Music App."),
                ("Test beat lighting", "Keep music playing and click Test. Allow system audio if asked. The test listens for up to ten seconds and saves nothing.")
            ]
        case .extras:
            [
                ("Weather and camera", "Use Location sends rounded coordinates to Open-Meteo. You can also choose a city in Weather. Click the camera to open the mirror. Press Escape to close it."),
                ("Events and downloads", "Enable calendar access for upcoming events. Choose the folder where your browser saves files to see download progress."),
                ("ChatGPT", "Click Open and sign in with your own account. Margin Study has a separate choice of answer provider."),
                ("Return to setup", "Click the N in the menu bar → Set Up Features. If it’s hidden, right-click the open island → Settings → Set Up Features.")
            ]
        }
    }
}

struct SetupInstructions: View {
    let page: GuidePage
    var body: some View {
        let steps = page.instructions
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps.indices, id: \.self) { index in
                if index != 0 { Divider().padding(.leading, 40) }
                HStack(alignment: .top, spacing: 12) {
                    Text(String(index + 1))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .frame(width: 28, height: 28).foregroundStyle(Color.accentColor)
                        .background(Color.accentColor.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(steps[index].0).font(.headline)
                        Text(steps[index].1).foregroundStyle(.secondary).lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 13)
            }
        }.padding(.horizontal, 16)
    }
}
