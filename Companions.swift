import AppKit
import SwiftUI
import OSLog

// Local, versioned XPC. A peer must validate the other process before sending
// requests or accepting commands. The launch notification never carries data.
@objc(NotchCompanionHostV1) protocol NotchCompanionHost: NSObjectProtocol {
    func hello(_ reply: @escaping (Bool) -> Void)
    func ready()
    func changed()
}

@objc(NotchCompanionClientV1) protocol NotchCompanionClient: NSObjectProtocol {
    func request(_ action: String, argument: String, reply: @escaping (Data) -> Void)
}

enum CompanionWire {
    static let service = "com.local.notchisland.companions"
    static let started = Notification.Name(service + ".started.v1")
    static let ok = Data([1])
}

// New launches always come from this copy of NotchIsland. An older standalone
// process can finish its session during an upgrade without a second watcher,
// second shortcut registration or loss of the existing clipboard list.
struct IslandTool {
    static let clipboard = Self(name: "Clipboard History", identifier: "com.local.clipboardhistory", executable: "ClipboardHistory")
    static let study = Self(name: "Margin Study", identifier: "com.local.marginstudy", executable: "MarginStudy")
    static let snapPaste = Self(name: "SnapPaste", identifier: "local.snappaste", executable: "SnapPaste")

    let name: String
    let identifier: String
    let executable: String

    private var embedded: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").appendingPathComponent(name + ".app")
    }

    var installed: URL? {
        let url = embedded
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier,
              bundle.executableURL?.lastPathComponent == executable,
              FileManager.default.isExecutableFile(atPath: binary(in: url).path) else { return nil }
        return url
    }

    private func binary(in url: URL) -> URL {
        url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
    }

    private func location(of pid: pid_t) -> URL? {
        if StudyLink.matches(pid, executable: binary(in: embedded)) ||
           RelocatedHelper.matches(pid, installed: embedded, executable: executable, name: name) { return embedded }
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let roots = identifier == Self.study.identifier ? [home] : [home, URL(fileURLWithPath: "/Applications")]
        for root in roots {
            let url = root.appendingPathComponent(name + ".app")
            if StudyLink.matches(pid, executable: binary(in: url)), Bundle(url: url)?.bundleIdentifier == identifier {
                return url
            }
        }
        return nil
    }

    func matches(_ pid: pid_t) -> Bool { location(of: pid) != nil }

    @MainActor var runningURL: URL? {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: identifier) where !app.isTerminated {
            if let url = location(of: app.processIdentifier) { return url }
        }
        return nil
    }

    @MainActor func stopEmbedded() {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            where !app.isTerminated && location(of: app.processIdentifier) == embedded {
            app.terminate()
        }
    }
}

enum Companion: Hashable, CaseIterable {
    case clipboard, study, snapPaste

    var tool: IslandTool {
        switch self {
        case .clipboard: .clipboard
        case .study: .study
        case .snapPaste: .snapPaste
        }
    }
    var name: String { tool.name }
    var identifier: String { tool.identifier }
    var installed: URL? { tool.installed }
    func matches(_ pid: pid_t) -> Bool { tool.matches(pid) }
    @MainActor var running: Bool { tool.runningURL != nil }
}

private final class CompanionInbox: NSObject, NotchCompanionHost {
    let id = UUID()
    let peer: Companion
    weak var hub: CompanionCenter?

    init(_ hub: CompanionCenter, peer: Companion) {
        self.hub = hub
        self.peer = peer
    }

    func hello(_ reply: @escaping (Bool) -> Void) { reply(true) }
    func ready() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hub?.ready(self.peer, id: self.id)
        }
    }
    func changed() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hub?.changed(self.peer, id: self.id)
        }
    }
}

private struct PendingPeer: @unchecked Sendable {
    let link: NSXPCConnection
}

// Log a fixed state only. A reply can contain shortcut labels, but never needs
// to be recorded verbatim. A disabled capture permission and a key conflict
// require different actions when the original menu bar button is hidden.
enum StudyReadiness: String {
    case ready, screenPermission, shortcutsOff, shortcutConflict, unavailable

    init(_ label: String) {
        switch label {
        case "Screen Recording permission needed": self = .screenPermission
        case "Shortcuts are off": self = .shortcutsOff
        case "Check keyboard shortcuts in Settings": self = .shortcutConflict
        default: self = label == "Ready" || label.hasPrefix("Ready  ·  ") ? .ready : .unavailable
        }
    }

    var actionTitle: String? {
        switch self {
        case .screenPermission: return "Review Screen Recording Permission…"
        case .shortcutsOff: return "Enable Area Selection in Settings…"
        case .shortcutConflict: return "Check Area Shortcut…"
        default: return nil
        }
    }
}

@MainActor
private final class CompanionReply {
    private var handler: ((Data?) -> Void)?
    init(_ handler: @escaping (Data?) -> Void) { self.handler = handler }
    func finish(_ value: Data?) {
        let callback = handler
        handler = nil
        callback?(value)
    }
}

@MainActor
final class CompanionCenter: NSObject, ObservableObject, NSXPCListenerDelegate {
    // Record connection health only. Never log requests, searches or results.
    private let log = Logger(subsystem: "com.local.notchisland", category: "Companions")
    var onStudyConnection: ((Bool) -> Void)?
    private var listener: NSXPCListener?
    private var peers: [Companion: (id: UUID, link: NSXPCConnection)] = [:]
    @Published private(set) var online: Set<Companion> = []
    // Launch Services completing a request does not mean a tool has connected.
    // Pending clicks share a single launch until the verified peer is ready.
    @Published private(set) var starting = Set<Companion>()
    private var launches: [Companion: UUID] = [:]
    private var waiters: [Companion: [(Bool) -> Void]] = [:]
    @Published private(set) var clipboardRevision = 0
    private weak var studyMenu: NSMenu?
    private weak var studyToggle: NSMenuItem?
    private weak var studyStatus: NSMenuItem?
    private weak var studySettings: NSMenuItem?
    var studyGuidance: String {
        switch studyReadiness {
        case .screenPermission:
            let study = IslandTool.study
            let owner = study.runningURL?.path == study.installed?.path ? "NotchIsland" : "Margin Study"
            return "Allow \(owner) in Privacy & Security → Screen & System Audio Recording."
        case .shortcutsOff, .shortcutConflict: return "Check the area shortcut in Margin Study settings."
        case .ready:
            let keys = studyStatus?.title.contains("⇧") == true ? "⌃⌥⇧" : "⌃⌥"
            return "Press \(keys)R, then drag around the question and release. Press Escape to cancel."
        case .unavailable: return "Show the controls to check your settings or try a sample."
        }
    }
    private var studyRevision = UUID()
    @Published private(set) var studyReadiness: StudyReadiness = .unavailable
    private var startupItems: [String: NSMenuItem] = [:]
    var startsClipboard: Bool {
        UserDefaults.standard.object(forKey: "startClipboard") as? Bool ?? true
    }
    private var studyHidden: Bool {
        get { UserDefaults.standard.object(forKey: "studyInBackground") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "studyInBackground") }
    }

    func start(menu: NSMenu, firstInstall: Bool = false) {
        guard listener == nil else { return }
        let listener = NSXPCListener(machServiceName: CompanionWire.service)
        listener.delegate = self
        self.listener = listener
        listener.resume()
        let options = NSMenu(title: "Margin Study")
        options.autoenablesItems = false
        studyMenu = options
        studyStatus = options.addItem(withTitle: "", action: #selector(reviewStudy), keyEquivalent: "")
        studyStatus?.target = self
        studyStatus?.isEnabled = false
        options.addItem(withTitle: "Show Controls…", action: #selector(showStudy), keyEquivalent: "").target = self
        studySettings = options.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: "")
        studySettings?.target = self
        studyToggle = options.addItem(withTitle: "Start with NotchIsland", action: #selector(toggleStudy), keyEquivalent: "")
        studyToggle?.target = self
        menu.addItem(withTitle: options.title, action: nil, keyEquivalent: "").submenu = options
        refreshStudy()
        if ProcessInfo.processInfo.environment["NOTCHISLAND_SUITE"] == "1" {
            let startup = NSMenu(title: "Start with NotchIsland")
            for (label, key) in [("Clipboard History", "startClipboard"), ("SnapPaste", "startSnapPaste")] {
                let item = startup.addItem(withTitle: label, action: #selector(toggleStartup(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = key
                startupItems[key] = item
                if firstInstall && UserDefaults.standard.object(forKey: key) == nil {
                    UserDefaults.standard.set(false, forKey: key)
                }
                item.state = UserDefaults.standard.object(forKey: key) as? Bool == false ? .off : .on
                if item.state == .on { startTool(key) }
            }
            menu.addItem(withTitle: startup.title, action: nil, keyEquivalent: "").submenu = startup
        }
        DistributedNotificationCenter.default().postNotificationName(CompanionWire.started, object: nil,
                                                                      userInfo: nil, deliverImmediately: true)
        // Never open the study editor on hover or restart an explicitly quit app.
        if studyHidden, StudyLink.allowed, !Companion.study.running,
           let url = Companion.study.installed,
           Bundle(url: url)?.object(forInfoDictionaryKey: "NotchBackgroundStudy") as? Bool == true {
            launch(.study)
        }
    }

    private func startTool(_ key: String) {
        if key == "startClipboard" {
            launch(.clipboard)
        } else if key == "startSnapPaste" {
            launch(.snapPaste)
        }
    }

    func enableForSetup(_ app: Companion, completion: @escaping (Bool) -> Void = { _ in }) {
        if app == .study {
            guard StudyLink.allowed else { completion(false); return }
            studyHidden = true
            refreshStudy()
        } else {
            let key = app == .clipboard ? "startClipboard" : "startSnapPaste"
            startupItems[key]?.state = .on
            UserDefaults.standard.set(true, forKey: key)
        }
        launch(app, completion: completion)
    }

    @objc private func toggleStartup(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        item.state = item.state == .on ? .off : .on
        UserDefaults.standard.set(item.state == .on, forKey: key)
        if item.state == .on { startTool(key) }
    }

    func launch(_ app: Companion, completion: @escaping (Bool) -> Void = { _ in }) {
        if online.contains(app) { completion(true); return }
        waiters[app, default: []].append(completion)
        guard launches[app] == nil else { return }
        let ticket = UUID()
        launches[app] = ticket
        starting.insert(app)
        for delay in [0.0, 0.45, 1.4, 3.5, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.launches[app] == ticket else { return }
                if delay == 6 {
                    self.finishLaunch(app, connected: self.online.contains(app))
                    return
                }
                DistributedNotificationCenter.default().postNotificationName(CompanionWire.started, object: nil,
                                                                              userInfo: nil, deliverImmediately: true)
            }
        }
        guard !app.running else { return }
        guard let url = app.installed else { finishLaunch(app, connected: false); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self, self.launches[app] == ticket else { return }
                self.finishLaunch(app, connected: false)
            }
        }
    }

    private func finishLaunch(_ app: Companion, connected: Bool) {
        launches.removeValue(forKey: app)
        starting.remove(app)
        let callbacks = waiters.removeValue(forKey: app) ?? []
        callbacks.forEach { $0(connected) }
    }

    nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection incoming: NSXPCConnection) -> Bool {
        let pid = incoming.processIdentifier
        guard incoming.effectiveUserIdentifier == getuid(),
              let peer = Companion.allCases.first(where: { $0.matches(pid) }) else { return false }
        let inbox = CompanionInbox(self, peer: peer)
        let id = inbox.id
        incoming.exportedInterface = NSXPCInterface(with: NotchCompanionHost.self)
        incoming.exportedObject = inbox
        incoming.remoteObjectInterface = NSXPCInterface(with: NotchCompanionClient.self)
        let end: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async { self?.remove(peer, id: id) }
        }
        incoming.invalidationHandler = end
        incoming.interruptionHandler = end
        let pending = PendingPeer(link: incoming)
        DispatchQueue.main.async { [weak self] in
            guard let self, let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier == peer.identifier, peer.matches(pid) else {
                pending.link.invalidate()
                return
            }
            if let old = self.peers[peer] { self.remove(peer, id: old.id) }
            self.peers[peer] = (id, pending.link)
            pending.link.resume()
        }
        return true
    }

    fileprivate func ready(_ peer: Companion, id: UUID) {
        guard peers[peer]?.id == id, !online.contains(peer) else { return }
        online.insert(peer)
        finishLaunch(peer, connected: true)
        log.notice("Connected to \(peer.name, privacy: .public)")
        if peer == .study { refreshStudy(); onStudyConnection?(true) }
        else {
            // A successful launch alone cannot tell us whether a reply can get
            // back to the island. Probe a content-free command, never a list.
            send(peer, "setupStatus") { [weak self] data in
                var status = ToolSetupStatus()
                status.update(peer, response: data)
                let valid = peer == .clipboard ? status.clipboard != nil : status.folder != nil
                self?.log.notice("Status reply from \(peer.name, privacy: .public) valid=\(valid, privacy: .public)")
            }
        }
    }

    fileprivate func changed(_ peer: Companion, id: UUID) {
        guard peers[peer]?.id == id, online.contains(peer) else { return }
        if peer == .clipboard { clipboardRevision &+= 1 }
        else if peer == .study { refreshStudy() }
    }

    private func remove(_ peer: Companion, id: UUID) {
        guard peers[peer]?.id == id else { return }
        let old = peers.removeValue(forKey: peer)
        online.remove(peer)
        log.notice("Disconnected from \(peer.name, privacy: .public)")
        old?.link.invalidate()
        if peer == .study { refreshStudy(); onStudyConnection?(false) }
    }

    func send(_ app: Companion, _ action: String, _ argument: String = "",
              done: @escaping (Data?) -> Void = { _ in }) {
        guard online.contains(app), let peer = peers[app], app.matches(peer.link.processIdentifier) else {
            done(nil)
            return
        }
        let reply = CompanionReply(done)
        let proxy = peer.link.remoteObjectProxyWithErrorHandler { _ in
            DispatchQueue.main.async { reply.finish(nil) }
        } as? NotchCompanionClient
        let ticket = peer.id
        proxy?.request(action, argument: argument) { [weak self] result in
            DispatchQueue.main.async {
                reply.finish(self?.peers[app]?.id == ticket ? result : nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { reply.finish(nil) }
    }

    private func refreshStudy() {
        let revision = UUID()
        studyRevision = revision
        let joined = online.contains(.study)
        studyMenu?.supermenu?.items.first { $0.submenu === studyMenu }?.isHidden = !joined && Companion.study.installed == nil
        studyToggle?.state = studyHidden ? .on : .off
        studySettings?.isEnabled = joined
        studyReadiness = .unavailable
        studyStatus?.isEnabled = false
        studyStatus?.image = nil
        studyStatus?.title = joined ? "Connected" : "Open Margin Study to connect"
        guard joined else { return }
        // A bundled helper never needs a separate icon. A legacy standalone
        // helper can still restore its own icon on disconnection.
        let hide = studyHidden || IslandTool.study.runningURL == Companion.study.installed
        send(.study, "background", hide ? "on" : "off") { [weak self] data in
            guard let self, self.online.contains(.study), self.studyRevision == revision else { return }
            guard let data, let label = String(data: data, encoding: .utf8), !label.isEmpty else {
                self.studyStatus?.title = "Reopen Margin Study to reconnect"
                return
            }
            let readiness = StudyReadiness(label)
            self.studyReadiness = readiness
            self.studyStatus?.title = readiness.actionTitle ?? label
            if readiness.actionTitle != nil {
                self.studyStatus?.isEnabled = true
                self.studyStatus?.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
            }
            let background = self.studyHidden
            self.log.notice("Study acknowledged background=\(background, privacy: .public) state=\(readiness.rawValue, privacy: .public)")
        }
    }

    @objc private func reviewStudy() {
        guard online.contains(.study), studyReadiness.actionTitle != nil else { return }
        if studyReadiness == .screenPermission { requestStudyPermission(); return }
        settings()
    }

    func requestStudyPermission() {
        guard online.contains(.study), StudyLink.allowed else { return }
        send(.study, "requestCapture") { [weak self] result in
            if result != CompanionWire.ok { self?.settings() }
        }
    }

    @objc private func toggleStudy() {
        studyHidden.toggle()
        refreshStudy()
        if studyHidden && !online.contains(.study) && StudyLink.allowed { launch(.study) }
    }

    @objc private func settings() { send(.study, "settings") }

    @objc func showStudy() {
        guard StudyLink.allowed else { return }
        if online.contains(.study) { send(.study, "controls"); return }
        guard let url = IslandTool.study.runningURL ?? Companion.study.installed else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--show-study-window"]
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}
