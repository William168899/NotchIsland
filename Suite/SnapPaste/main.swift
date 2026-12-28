import AppKit
import ServiceManagement
import CoreGraphics
import OSLog

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let prefs = UserDefaults.standard
    private let log = Logger(subsystem: "local.snappaste", category: "state")
    private let menu = NSMenu()
    #if !NOTCHISLAND_EMBEDDED
    private var statusItem: NSStatusItem!
    private var flash: DispatchWorkItem?
    private var flashing = false
    #else
    private var island: NotchLink?
    #endif
    private lazy var window = SetupWindow(controls: menu)
    private lazy var session = PasteSession(board: .general)
    private lazy var key = PasteKey { [weak self] in self?.handleShortcut() }
    private var scope: PasteScope = .screenshots
    private var permitted = false
    private var paused = false
    private var ready = false
    private var folderError: Int32?
    private var watch: ScreenshotWatcher?
    private var location = CaptureSettings.current()
    private var lastCheck = Date()
    private var lastShot: Capture?
    private var lastCopy: Date?
    private var failedShot: Capture?
    private var manualCopy: UUID?
    private var failure: String?
    private var pulse: Timer?
    private var ownershipTimer: Timer?
    private var needsFirstSetup = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appID = Bundle.main.bundleIdentifier!
        if NSRunningApplication.runningApplications(withBundleIdentifier: appID).contains(where: {
            $0.processIdentifier != getpid() && $0.isFinishedLaunching
        }) {
            NSApp.terminate(nil)
            return
        }
        #if !NOTCHISLAND_EMBEDDED
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.setAccessibilityLabel("SnapPaste")
        statusItem.menu = menu
        #endif
        menu.delegate = self
        menu.autoenablesItems = false
        paused = prefs.bool(forKey: "paused")
        scope = PasteScope(rawValue: prefs.integer(forKey: "pasteScope")) ?? .screenshots
        permitted = PasteKey.allowed
        #if NOTCHISLAND_EMBEDDED
        // The host presents first-run instructions. Only this process can
        // report its folder and Control-V access. Never send paths or images.
        let island = NotchLink()
        self.island = island
        island.respond = { [weak self] action, _ in
            guard let self else { return Data() }
            switch action {
            case "setupStatus":
                self.recheckPermission()
                let folder = self.setupStatus.rawValue
                let shortcut = self.scope == .off ? "off" : !self.permitted ? "permission" :
                    self.key.error != noErr ? "conflict" : self.key.registered ? "allowed" : "waiting"
                let outcome = self.failedShot == nil ? "" : "|failed"
                return Data("\(folder)|\(shortcut)\(outcome)".utf8)
            case "retry":
                guard let shot = self.failedShot, self.setupStatus == .ready else { return Data() }
                self.copy(shot)
            case "setup":
                self.presentSetup()
            case "allowPaste":
                guard !self.paused, self.scope != .off, !PasteKey.allowed else {
                    self.presentSetup()
                    return CompanionWire.ok
                }
                DispatchQueue.main.async { self.requestPermission() }
            default: return Data()
            }
            return CompanionWire.ok
        }
        island.start()
        #else
        needsFirstSetup = !prefs.bool(forKey: "opened")
        #endif
        prefs.set(true, forKey: "opened")
        if CommandLine.arguments.contains("--install"), !prefs.bool(forKey: "loginConfigured") {
            if [.notRegistered, .notFound].contains(SMAppService.mainApp.status) {
                do { try SMAppService.mainApp.register() }
                catch { log.error("Could not register at login: \(error.localizedDescription, privacy: .public)") }
            }
            if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
                prefs.set(true, forKey: "loginConfigured")
            }
        }
        log.info("Started. Login status \(SMAppService.mainApp.status.rawValue), paste access \(self.permitted)")
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(recheckPermission), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        pulse = Timer.scheduledTimer(timeInterval: 2.5, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        pulse?.tolerance = 0.35
        startWatcher(since: Date())
        updateKey()
        render()
        if paused { needsFirstSetup = false }
        if CommandLine.arguments.contains("--show-setup") {
            needsFirstSetup = false
            presentSetup()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentSetup()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        pulse?.invalidate()
        ownershipTimer?.invalidate()
        watch?.stop()
        key.setEnabled(false)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        #if !NOTCHISLAND_EMBEDDED
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        #endif
    }

    private func startWatcher(since: Date) {
        watch?.stop()
        watch = nil
        session.cancel()
        manualCopy = nil
        ready = false
        folderError = nil
        if failedShot == nil { failure = nil }
        guard !paused, location.target == "file" else { return }
        let watcher = ScreenshotWatcher(directory: location.directory, since: since) { [weak self] event in
            self?.accept(event)
        }
        watch = watcher
        watcher.start()
    }

    private func accept(_ event: ScreenshotWatcher.Event) {
        switch event {
        case .watching:
            ready = true
            folderError = nil
            log.info("Screenshot folder ready")
        case .unavailable(let code):
            ready = false
            folderError = code
            log.error("Screenshot folder unavailable (\(code))")
        case .discovered(let shot): session.discovered(shot); return
        case .expired(let id): session.expire(id); return
        case .began(let shot):
            manualCopy = nil
            session.begin(shot)
            return
        case .finished(let shot, let payload):
            finish(shot, payload)
            return
        }
        render()
        if needsFirstSetup {
            needsFirstSetup = false
            if !ready || !permitted { presentSetup() }
        }
    }

    private func finish(_ shot: Capture, _ payload: ImagePayload?) {
        switch session.finish(shot, payload) {
        case .copied:
            failure = nil
            failedShot = nil
            lastShot = shot
            lastCopy = Date()
            #if !NOTCHISLAND_EMBEDDED
            showCheckmark()
            #endif
            updateKey()
            log.info("Screenshot copied")
        case .superseded:
            log.info("Kept newer clipboard")
        case .failed:
            failedShot = shot
            failure = "Couldn’t copy the screenshot"
            log.error("Screenshot could not be read or copied")
        }
        render()
    }

    @objc private func refresh() {
        let current = CaptureSettings.current()
        let now = Date()
        if current != location {
            location = current
            lastShot = nil
            failedShot = nil
            lastCopy = nil
            startWatcher(since: lastCheck)
        } else {
            location = current
            watch?.check()
        }
        lastCheck = now
        recheckPermission()
        if !permitted || key.error != 0 { updateKey() }
        if windowIfVisible { configureWindow() }
    }

    @objc private func recheckPermission() {
        let allowed = PasteKey.allowed
        if permitted != allowed {
            permitted = allowed
            log.info("Paste access changed: \(allowed)")
            updateKey()
            render()
        }
    }

    private func updateKey() {
        let canPaste = !paused && permitted && scope != .off
        let listen = canPaste && scope.wantsShortcut(current: session.screenshotIsCurrent)
        key.setEnabled(listen)
        if listen && scope == .screenshots && ownershipTimer == nil {
            let timer = Timer(timeInterval: 0.15, target: self, selector: #selector(checkOwnership), userInfo: nil, repeats: true)
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            ownershipTimer = timer
        } else if !listen || scope != .screenshots {
            ownershipTimer?.invalidate()
            ownershipTimer = nil
        }
    }

    @objc private func checkOwnership() {
        if !session.screenshotIsCurrent { updateKey(); render() }
    }

    private func handleShortcut() {
        guard !paused, scope.wantsShortcut(current: session.screenshotIsCurrent) else {
            updateKey()
            return
        }
        if !PasteKey.paste() {
            recheckPermission()
            failure = "Use ⌘V to paste"
            render()
        }
    }

    #if !NOTCHISLAND_EMBEDDED
    private func showCheckmark() {
        flash?.cancel()
        flashing = true
        let done = DispatchWorkItem { [weak self] in
            self?.flashing = false
            self?.render()
        }
        flash = done
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.15, execute: done)
    }
    #endif

    private var setupStatus: ScreenshotSetup {
        ScreenshotSetup(paused: paused, target: location.target, folderError: folderError, watching: ready)
    }

    private var summary: (String, NSColor) {
        if paused { return ("Paused", .systemOrange) }
        if location.target != "file" { return ("Choose a save folder in ⇧⌘5", .systemOrange) }
        if let folderError {
            if folderError == EACCES || folderError == EPERM { return ("Folder access needed", .systemOrange) }
            return ("Waiting for screenshot folder", .systemOrange)
        }
        if let failure { return (failure, .systemOrange) }
        if !ready { return ("Checking screenshot folder…", .secondaryLabelColor) }
        if key.error != noErr { return ("Control-V is unavailable", .systemOrange) }
        if let lastCopy, session.screenshotIsCurrent {
            return ("Copied at " + lastCopy.formatted(date: .omitted, time: .shortened), .systemGreen)
        }
        return ("Watching for screenshots", .systemGreen)
    }

    private var windowIfVisible: Bool { window.isWindowLoaded && window.window?.isVisible == true }

    private func render() {
        #if NOTCHISLAND_EMBEDDED
        island?.changed()
        #else
        let symbol: String
        if paused { symbol = "pause.circle" }
        else if failure != nil || folderError != nil || key.error != noErr { symbol = "exclamationmark.triangle" }
        else if flashing { symbol = "checkmark.circle.fill" }
        else { symbol = "camera.viewfinder" }
        statusItem.button?.image = Interface.symbol(symbol)
        statusItem.button?.toolTip = "SnapPaste · " + summary.0
        #endif
        if windowIfVisible { configureWindow() }
    }

    @discardableResult private func item(_ title: String, _ selector: Selector, symbol: String? = nil,
                                         in parent: NSMenu? = nil, key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        row.target = self
        if let symbol { row.image = Interface.symbol(symbol) }
        (parent ?? menu).addItem(row)
        return row
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        recheckPermission()
        menu.removeAllItems()
        let (message, color) = summary
        menu.addItem(Interface.header("SnapPaste", detail: message, color: color))
        menu.addItem(.separator())
        if !paused {
            if folderError != nil {
                item("Choose Screenshot Folder…", #selector(allowDirectory), symbol: "folder.badge.plus")
            } else if scope != .off && !permitted {
                item("Enable Control-V…", #selector(presentSetup), symbol: "keyboard")
            }
            if lastShot != nil {
                item("Copy Last Screenshot", #selector(copyLast), symbol: "doc.on.doc")
            }
        }
        item("Open Screenshot Folder", #selector(openFolder), symbol: "folder")
            .isEnabled = folderError == nil
        item(paused ? "Resume SnapPaste" : "Pause SnapPaste",
             #selector(togglePause), symbol: paused ? "play" : "pause")
        menu.addItem(.separator())
        let chooser = NSMenuItem(title: "Control-V", action: nil, keyEquivalent: "")
        chooser.image = Interface.symbol("command")
        let modes = NSMenu()
        for mode in PasteScope.allCases {
            let row = item(mode.title, #selector(setScope(_:)), in: modes)
            row.tag = mode.rawValue
            row.state = mode == scope ? .on : .off
        }
        chooser.submenu = modes
        menu.addItem(chooser)
        #if !NOTCHISLAND_EMBEDDED
        let login = SMAppService.mainApp.status
        let boot = item(login == .requiresApproval ? "Approve Open at Login…" : "Open at Login", #selector(toggleLogin))
        boot.state = login == .enabled ? .on : (login == .requiresApproval ? .mixed : .off)
        item("How to Use SnapPaste…", #selector(presentSetup), symbol: "questionmark.circle")
        #endif
        menu.addItem(.separator())
        item("Quit SnapPaste", #selector(quit), key: "q")
    }

    @objc private func openFolder() { NSWorkspace.shared.open(location.directory) }

    @objc private func togglePause() {
        paused.toggle()
        prefs.set(paused, forKey: "paused")
        lastCheck = Date()
        startWatcher(since: lastCheck)
        updateKey()
        render()
    }

    @objc private func copyLast() {
        guard let shot = lastShot else { return }
        copy(shot)
    }

    private func copy(_ shot: Capture) {
        guard !paused, ready else { return }
        let request = UUID()
        manualCopy = request
        session.begin(shot)
        DispatchQueue.global(qos: .userInitiated).async {
            let payload = shot.isScreenshot ? ImagePayload.read(shot) : nil
            DispatchQueue.main.async {
                guard self.manualCopy == request else { return }
                self.manualCopy = nil
                self.finish(shot, payload)
            }
        }
    }

    @objc private func setScope(_ sender: NSMenuItem) {
        guard let mode = PasteScope(rawValue: sender.tag) else { return }
        scope = mode
        prefs.set(mode.rawValue, forKey: "pasteScope")
        updateKey()
        render()
        if scope != .off && !permitted && !paused { presentSetup() }
    }

    @objc private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled: try SMAppService.mainApp.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try SMAppService.mainApp.register()
            }
            prefs.set(true, forKey: "loginConfigured")
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func allowDirectory() {
        let chooser = NSOpenPanel()
        chooser.canChooseFiles = false
        chooser.canChooseDirectories = true
        chooser.allowsMultipleSelection = false
        chooser.canCreateDirectories = false
        chooser.directoryURL = location.directory
        chooser.message = "Select the folder where macOS saves your screenshots."
        chooser.prompt = "Allow Access"
        NSApp.activate(ignoringOtherApps: true)
        if chooser.runModal() == .OK, let url = chooser.url {
            guard url.resolvingSymlinksInPath().path == location.directory.resolvingSymlinksInPath().path else {
                let alert = NSAlert()
                alert.messageText = "Choose your Mac’s screenshot folder"
                alert.informativeText = "To use a different folder, press ⇧⌘5 and change Save to in Options."
                alert.runModal()
                return
            }
            watch?.check()
        }
    }

    @objc private func presentSetup() {
        refresh()
        configureWindow()
        window.present()
    }

    private func configureWindow() {
        let (detail, color) = summary
        if setupStatus == .paused {
            window.configure(title: "SnapPaste is paused",
                body: "Resume to copy new screenshots when your Mac saves them. Existing files stay untouched.",
                detail: detail, color: color, main: "Resume") { [weak self] in self?.togglePause() }
        } else if setupStatus == .destination {
            window.configure(title: "Save screenshots to a folder",
                body: "Press ⇧⌘5, choose Options → Save to, then select Desktop or another folder. Press Escape. SnapPaste will check again automatically.",
                detail: detail, color: color, main: "Check Again") { [weak self] in self?.refresh() }
        } else if setupStatus == .folder {
            window.configure(title: "Allow folder access",
                body: "Choose “\(location.directory.lastPathComponent)” so SnapPaste can copy new screenshots. Your Mac keeps the originals in this folder.",
                detail: detail, color: color, main: "Choose Folder…") { [weak self] in self?.allowDirectory() }
        } else if setupStatus == .starting {
            window.configure(title: "Checking screenshot folder",
                body: "Allow access to your screenshot folder if macOS asks. SnapPaste will keep the original files.",
                detail: detail, color: color, main: "Check Again") { [weak self] in self?.refresh() }
        } else if let failedShot {
            window.configure(title: "Last screenshot didn’t copy",
                body: "The folder is connected. Retry when the file finishes saving or take a new screenshot. Retrying replaces the clipboard.",
                detail: detail, color: color, main: "Retry Copy") { [weak self] in self?.copy(failedShot) }
        } else if scope != .off && !permitted {
            let pane: String
            if #available(macOS 27.3, *) { pane = "System & App Protection Override" }
            else { pane = "Accessibility" }
            window.configure(title: "SnapPaste is ready",
                body: "Press ⇧⌘4, drag, then paste with ⌘V. For optional ⌃V, allow SnapPaste in Privacy & Security → \(pane).",
                detail: detail, color: color, main: "Enable Control-V…", secondary: "Use ⌘V") { [weak self] in self?.requestPermission() }
        } else if key.error != noErr {
            window.configure(title: "Control-V is in use",
                body: "Free this shortcut in the other app to try again. You can use Command-V to paste the screenshot in the meantime.",
                detail: detail, color: color, main: "Try Again") { [weak self] in self?.updateKey(); self?.render() }
        } else {
            let shortcut = scope == .off ? "Command-V" : "Control-V or Command-V"
            let message = "Press ⇧⌘4 to select an area or ⇧⌘3 for the full screen. After the screenshot saves, paste it with \(shortcut) in an app that accepts images."
            window.configure(title: "Ready for screenshots", body: message, detail: detail, color: color,
                             main: "Done", secondary: nil) { [weak self] in self?.window.close() }
        }
    }

    private func requestPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let suffix: String
        if #available(macOS 27.3, *) { suffix = "" }
        else { suffix = "?Privacy_Accessibility" }
        if !PasteKey.allowed && !CGRequestPostEventAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security" + suffix) {
            NSWorkspace.shared.open(url)
        }
        recheckPermission()
    }
}

// The installer calls this in the installed bundle before moving it to Trash.
if CommandLine.arguments.contains("--unregister-login") {
    do {
        if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
            try SMAppService.mainApp.unregister()
        }
        UserDefaults.standard.removeObject(forKey: "loginConfigured")
        exit(0)
    } catch {
        fputs("Turn off Open at Login in SnapPaste, then try uninstalling again.\n", stderr)
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
