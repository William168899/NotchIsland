import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// A menu-bar agent owns the session and shortcuts. Both windows are optional
// and opening or closing them never creates a second status item.
#if !STUDY_CAPTURE_CHECKS
@main
#endif
@MainActor
final class MarginStudyApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let session = StudySession()
    private let menuBar = StudyMenuBar()
    private let practice = PreviewPractice()
    private let loginItem = LoginItem()
    private var studyWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var providerChange: AnyCancellable?
    private var keyChange: AnyCancellable?

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        // Finder normally reopens an existing app. A second launch from a
        // different build path must not take over the shortcuts or login item.
        if let id = Bundle.main.bundleIdentifier {
            let current = NSRunningApplication.current
            let older = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { other in
                guard other.processIdentifier != current.processIdentifier, !other.isTerminated else { return false }
                let a = other.launchDate ?? .distantPast
                let b = current.launchDate ?? .distantPast
                return a == b ? other.processIdentifier < current.processIdentifier : a < b
            }
            if older { return }
        }
        let delegate = MarginStudyApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installCommands()
        // The menu can stay hidden while the user approves screen access.
        // Recheck when leaving Settings, even if the helper never gets focus.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(settingsClosed(_:)),
            name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenHidden), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenHidden),
            name: .init("com.apple.screenIsLocked"), object: nil)
        practice.plan.onSignOut = { [weak self] in self?.resetSession() }
        menuBar.configure(session: session, practice: practice,
                          openStudyWindow: { [weak self] in self?.openStudyWindow() },
                          openSettings: { [weak self] in self?.openSettings() })
        session.onAsk = { [weak practice] in practice?.showEditorAnswer() }
        practice.plan.onResume = { [weak practice, weak session] in
            if practice?.planIssue == .usageLimit { practice?.clear() }
            if session?.planIssue == .usageLimit { session?.invalidateReply() }
        }
        providerChange = practice.$provider.dropFirst().removeDuplicates()
            .sink { [weak session] _ in session?.providerChanged() }
        practice.startShortcuts(openFallback: { [weak self] in
            guard let self else { return }
            openStudyWindow()
            DispatchQueue.main.async { [weak session = self.session] in session?.showingImporter = true }
        }, revealAnswer: { [weak menuBar] in menuBar?.show(focus: false) })

        #if NOTCHISLAND_EMBEDDED
        if CommandLine.arguments.contains("--show-study-window") { openStudyWindow() }
        #else
        if practice.openSetupOnFirstLaunch() {
            openSettings()
        } else if CommandLine.arguments.contains("--show-study-window") {
            openStudyWindow()
        }
        #endif
        Task {
            guard await loginItem.applyLaunchRequest() else { return }
            practice.refreshPermission()
            let startup = loginItem.isEnabled ? "enabled" : loginItem.message ?? "disabled"
            let capture = practice.hasPermission ? "allowed" : "permission needed"
            let shortcuts = practice.hotkeyIssue ?? (practice.globalShortcutsEnabled ? "enabled" : "disabled")
            let status = "Open at Login: \(startup)\nScreen Recording: \(capture)\nShortcuts: \(shortcuts)\n"
            FileHandle.standardOutput.write(Data(status.utf8))
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openStudyWindow()
        return false
    }

    private func resetSession() {
        practice.clear()
        session.clear()
    }

    @objc private func screenHidden() {
        practice.screenHidden()
        if practice.clearOnLock { session.clear() } else { session.cancel() }
        studyWindow?.orderOut(nil)
        settingsWindow?.orderOut(nil)
        menuBar.conceal()
    }

    @objc private func settingsClosed(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.systempreferences" else { return }
        practice.refreshPermission()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        practice.refreshPermission()
        loginItem.refresh()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindow { settingsWindow = nil }
        if window === studyWindow { studyWindow = nil }
    }

    private func makeWindow<Content: View>(_ title: String, size: NSSize, content: Content) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.setContentSize(size)
        window.center()
        window.setFrameAutosaveName(title)
        return window
    }

    private func show(_ window: NSWindow?) {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func openStudyWindow() {
        if studyWindow == nil {
            let content = StudyWindow(session: session, practice: practice, openSettings: { [weak self] in
                self?.openSettings()
            })
            studyWindow = makeWindow("Margin Study", size: .init(width: 930, height: 590), content: content)
        }
        show(studyWindow)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let content = PracticeSettings(practice: practice, loginItem: loginItem, clearSession: { [weak self] in
                self?.practice.clear()
                self?.session.clear()
            }, trySample: { [weak self] in self?.trySample() })
            let height = min(660, (NSScreen.main?.visibleFrame.height ?? 720) - 60)
            settingsWindow = makeWindow("Margin Study Settings", size: .init(width: 550, height: height), content: content)
        }
        show(settingsWindow)
    }

    private func trySample() {
        if session.hasQuestion || session.image != nil || session.activity != nil {
            let alert = NSAlert()
            alert.messageText = "Replace the editor question with a sample?"
            alert.informativeText = "This clears the current draft, attached image and reply."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Use Sample")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        session.use(StudyExample.examples[1])
        session.ask(.explain, configuration: practice.configuration)
        openStudyWindow()
    }

    private func installCommands() {
        // Keep standard text editing shortcuts available in accessory windows.
        let menu = NSMenu()
        let app = NSMenu(title: "Margin Study")
        menu.addItem(withTitle: "Margin Study", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Margin Study", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"),
                                     ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                     ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let actions = NSMenu(title: "Practice")
        menu.addItem(withTitle: "Practice", action: nil, keyEquivalent: "").submenu = actions
        let ask = actions.addItem(withTitle: "Explain Question", action: #selector(explain), keyEquivalent: "")
        actions.addItem(withTitle: "Explain Copied Question", action: #selector(explainCopied), keyEquivalent: "").target = self
        let image = actions.addItem(withTitle: "Import Image…", action: #selector(importPicture), keyEquivalent: "r")
        ask.target = self
        image.target = self
        keyChange = practice.$useAlternateShortcuts.sink { alternate in
            let modifiers: NSEvent.ModifierFlags = alternate ? [.control, .option, .shift] : [.control, .option]
            image.keyEquivalentModifierMask = modifiers
        }
        NSApp.mainMenu = menu
    }

    @objc private func explain() {
        guard let studyWindow, studyWindow.isKeyWindow, !session.showingImporter,
              session.canAsk(configuration: practice.configuration) else { return }
        session.ask(.explain, configuration: practice.configuration)
        if practice.opensAnswerPanel { menuBar.show() }
    }

    @objc private func importPicture() {
        guard let studyWindow, studyWindow.isKeyWindow, !session.showingImporter else { return }
        session.showingImporter = true
    }

    @objc private func explainCopied() {
        guard let studyWindow, studyWindow.isKeyWindow, !session.showingImporter else { return }
        session.explainCopiedQuestion(configuration: practice.configuration)
    }
}

@MainActor
private final class StudyMenuBar: NSObject, ObservableObject, NSPopoverDelegate {
    #if NOTCHISLAND_EMBEDDED
    private var controls: NSPanel?
    #else
    private var statusItem: NSStatusItem?
    private var showTicket = UUID()
    private let popover = NSPopover()
    private var lastStatus: MenuStatus?
    #endif
    private let island = IslandLink()
    private let notch = NotchLink()
    private var background = false
    private var lastReadiness = ""
    private var statusSubscription: AnyCancellable?
    private var answerSubscription: AnyCancellable?
    private weak var session: StudySession?
    private weak var practice: PreviewPractice?

    func configure(
        session: StudySession, practice: PreviewPractice,
        openStudyWindow: @escaping () -> Void, openSettings: @escaping () -> Void
    ) {
        guard self.session == nil else { return }
        self.session = session
        self.practice = practice
        #if !NOTCHISLAND_EMBEDDED
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(toggle)
        #endif

        let content = MenuBarStudyNotes(session: session, practice: practice,
            openStudyWindow: { [weak self] in
                self?.dismissControls()
                openStudyWindow()
            }, openSettings: { [weak self] in
                self?.dismissControls()
                openSettings()
            }, captureFromMenu: { [weak self, weak practice] in
                practice?.startFromMenu() { self?.dismissControls() }
            }
        )
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.intrinsicContentSize, .preferredContentSize]
        #if NOTCHISLAND_EMBEDDED
        // A hidden status item still registers the helper in Menu Bar Controls.
        // Keep the original controls in an independent panel with no status item.
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 370, height: 240),
                            styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Margin Study"
        panel.contentViewController = hosting
        panel.setContentSize(hosting.view.fittingSize)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.center()
        controls = panel
        #else
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        #endif
        // Standalone builds can hide their icon after a verified connection.
        // Both variants retain the same shortcut controller and answer link.
        notch.disconnected = { [weak self] in self?.setBackground(false) }
        notch.respond = { [weak self] action, argument in
            guard let self else { return Data() }
            switch action {
            case "background":
                self.setBackground(argument == "on")
                self.practice?.refreshPermission()
                return Data(self.readiness.utf8)
            case "requestCapture":
                guard StudyLink.allowed, let practice = self.practice else { return Data() }
                DispatchQueue.main.async { practice.requestPermission() }
            case "setupStatus":
                guard let practice = self.practice else { return Data() }
                practice.refreshPermission()
                return Data(practice.answerStatus.rawValue.utf8)
            case "answers":
                self.practice?.settingsSection = .answers
                openSettings()
            case "controls":
                guard StudyLink.allowed else { return Data() }
                self.revealControls(openStudyWindow)
            case "settings":
                openSettings()
            default: return Data()
            }
            return CompanionWire.ok
        }
        notch.start()
        island.observe { [weak session, weak practice] in
            guard let session, let practice else { return .idle }
            return session.menuState(practice)
        }
        // Observe actual completions, not menu redraws or switching back to an
        // old reply. Read after the publishing method has cleared its busy state.
        answerSubscription = practice.$latest.dropFirst().compactMap { $0?.menu.id }
            .merge(with: session.$reply.dropFirst().compactMap { $0?.menu.id })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in self?.island.answerReady(id) }
        #if !NOTCHISLAND_EMBEDDED
        updateIcon(session: session, practice: practice)
        #endif
        statusSubscription = practice.objectWillChange
            .merge(with: session.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak session, weak practice] _ in
                guard let session, let practice else { return }
                self?.island.refresh()
                if let self, self.readiness != self.lastReadiness {
                    self.lastReadiness = self.readiness
                    self.notch.changed()
                }
                #if !NOTCHISLAND_EMBEDDED
                self?.updateIcon(session: session, practice: practice)
                #endif
            }
    }

    func conceal() { dismissControls() }

    private var readiness: String {
        guard let practice else { return "Not connected" }
        if !practice.globalShortcutsEnabled { return "Shortcuts are off" }
        if practice.hotkeyIssue != nil { return "Check keyboard shortcuts in Settings" }
        if !practice.hasPermission { return "Screen Recording permission needed" }
        return "Ready  ·  \(practice.regionShortcut)"
    }

    #if NOTCHISLAND_EMBEDDED
    private func dismissControls() { controls?.orderOut(nil) }

    private func setBackground(_ enabled: Bool) { background = enabled }

    private func revealControls(_ fallback: @escaping () -> Void) {
        guard controls != nil else { fallback(); return }
        show(fromNotch: true)
    }

    func show(focus: Bool = true, fromNotch: Bool = false) {
        guard fromNotch, let controls else { return }
        practice?.rememberForegroundApp()
        practice?.refreshPermission()
        controls.makeKeyAndOrderFront(nil)
    }
    #else
    private func dismissControls() { popover.performClose(nil) }

    private func setBackground(_ enabled: Bool) {
        guard background != enabled else { return }
        background = enabled
        if !popover.isShown { statusItem?.isVisible = !enabled }
    }

    private func revealControls(_ fallback: @escaping () -> Void) {
        guard !popover.isShown else { return }
        let ticket = UUID()
        showTicket = ticket
        statusItem?.isVisible = true
        // Let the status bar lay out the restored anchor after the island menu closes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, ticket == self.showTicket else { return }
            self.show(fromNotch: true)
            if !self.popover.isShown {
                self.statusItem?.isVisible = !self.background
                fallback()
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if background { statusItem?.isVisible = false }
    }

    func show(focus: Bool = true, fromNotch: Bool = false) {
        guard !background || fromNotch else { return }
        guard !popover.isShown, let button = statusItem?.button, button.window != nil else { return }
        practice?.refreshPermission()
        practice?.rememberForegroundApp()
        if let session, let practice { updateIcon(session: session, practice: practice) }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if focus { popover.contentViewController?.view.window?.makeKey() }
    }

    @objc private func toggle() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            show()
        }
    }

    private func updateIcon(session: StudySession, practice: PreviewPractice) {
        let status = session.menuState(practice).status
        guard status != lastStatus, let button = statusItem?.button else { return }
        lastStatus = status
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let title = status.title(font: font)
        let icon = NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil)
        icon?.isTemplate = true
        button.font = font
        button.image = icon
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        let displayed = title.isEmpty ? "" : " " + title
        if let styled = MathNotation.statusText(displayed, font: font) {
            button.attributedTitle = styled
        } else {
            button.title = displayed
        }
        let label = status.description == "Margin Study" ? status.description : "Margin Study · " + status.description
        button.setAccessibilityLabel(label)
        button.toolTip = label
    }
    #endif
}

private extension StudySession {
    func menuState(_ practice: PreviewPractice) -> StudyMenuState {
        if practice.showsPreview {
            if let stage = practice.stage {
                return .working(stage.label, selecting: stage == .selecting)
            }
            if let issue = practice.issue {
                return .failure(issue, permission: practice.permissionRequired, plan: practice.planIssue)
            }
            if let detail = practice.needsContext { return .needsContext(detail, nil) }
            guard let result = practice.latest else { return .idle }
            return .result(result.menu, crop: nil)
        }
        if let activity { return .working(activity.label, selecting: false) }
        if let issue { return .failure(issue, permission: false, plan: planIssue) }
        if let reply { return .result(reply.menu, crop: nil) }
        return .idle
    }
}

private struct MenuBarStudyNotes: View {
    @ObservedObject var session: StudySession
    @ObservedObject var practice: PreviewPractice
    let openStudyWindow: () -> Void
    let openSettings: () -> Void
    let captureFromMenu: () -> Void

    var body: some View {
        StudyMenu(practice: practice, state: session.menuState(practice),
                  openStudyWindow: openStudyWindow, openSettings: openSettings, captureFromMenu: captureFromMenu,
                  clear: { practice.showsPreview ? practice.clear() : session.invalidateReply() },
                  cancel: { practice.showsPreview ? practice.cancel() : session.cancel() },
                  quit: { NSApp.terminate(nil) })
    }
}

private struct StudyExample: Identifiable {
    let id: String
    let question: String
    let hint: String
    let explanation: String

    static let examples = [
        StudyExample(
            id: "Order of operations",
            question: "What is 18 + 6 × (4 − 1)?",
            hint: "Start inside the parentheses. What do you get when you subtract 1 from 4?",
            explanation: "The answer is **36**.\n\n1. Subtract 1 from 4 to get 3.\n2. Multiply 6 by 3 to get 18.\n3. Add 18 and 18 to get 36."
        ),
        StudyExample(
            id: "Multiple choice",
            question: "Which of these is a renewable energy source?\n\nA. Natural gas\nB. Coal\nC. Wind\nD. Oil",
            hint: "Think about which source is replenished naturally as it’s used.",
            explanation: "**C. Wind.** Wind forms naturally as uneven heating of Earth's surface causes air to move. Wind turbines draw energy from that moving air. Coal, oil, and natural gas take millions of years to form."
        ),
        StudyExample(
            id: "Select all that apply",
            question: "Which of these numbers are prime? Select all that apply.\n\nA. 7\nB. 9\nC. 13\nD. 21",
            hint: "A prime number has exactly two positive factors: 1 and itself. Try dividing each number by 2 and 3.",
            explanation: "**A and C.** Both 7 and 13 have only two positive factors. The other numbers can be factored as 9 = 3 × 3 and 21 = 3 × 7."
        ),
        StudyExample(
            id: "Matching",
            question: "Match each planet to its feature.\n\n1. Mars\n2. Jupiter\n3. Saturn\n\nA. Great Red Spot\nB. Most prominent rings\nC. Red, iron-rich surface",
            hint: "Start with the feature you recognize most easily. Which planet is often called the Red Planet?",
            explanation: "**1 → C, 2 → A, 3 → B.** Iron oxide in Mars’s surface gives that planet its red color. Jupiter's Great Red Spot is a storm. Saturn is famous for its bright rings, which contain ice and rock."
        ),
        StudyExample(
            id: "Short answer",
            question: "Why does a metal spoon feel colder than a wooden spoon at the same room temperature?",
            hint: "Compare how quickly heat can move from your hand into each spoon.",
            explanation: "**Metal conducts heat faster than wood.** Both spoons begin at the same temperature. When you touch the metal spoon, heat leaves your hand faster, so your skin cools more quickly and the metal feels colder."
        )
    ]
}

@MainActor
private final class StudySession: ObservableObject {
    enum Activity {
        case readingImage
        case preparing(TutorMode)

        var label: String {
            switch self {
            case .readingImage: "Reading the image…"
            case .preparing(.hint): "Preparing a hint…"
            case .preparing(.explain): "Preparing an explanation…"
            }
        }
    }

    struct Reply {
        let mode: TutorMode
        let text: String
        let menu: MenuAnswer

        init(mode: TutorMode, text: String) {
            self.mode = mode
            self.text = MathNotation.format(text)
            self.menu = MenuAnswer(formattedEditor: self.text, mode: mode)
        }

        var title: String { mode == .hint ? "Hint" : "Explanation" }
    }

    @Published private(set) var question = ""
    @Published private(set) var reply: Reply?
    @Published private(set) var activity: Activity?
    @Published private(set) var issue: String?
    @Published private(set) var planIssue: ChatGPTError?
    @Published private(set) var image: ImportedQuestionImage?
    @Published private(set) var includeImage = false
    @Published var showingImporter = false
    @Published var dropTargeted = false
    var onAsk: (() -> Void)?
    private var example: StudyExample?
    private var task: Task<Void, Never>?

    var isReadingImage: Bool {
        if case .readingImage = activity { return true }
        return false
    }

    var hasQuestion: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func canAsk(configuration: PracticeProviderConfiguration) -> Bool {
        !isReadingImage && (hasQuestion || (includeImage && configuration.canUseEditorImages))
    }

    func edit(_ text: String) {
        guard text != question else { return }
        invalidateReply()
        question = text
        example = nil
    }

    func use(_ sample: StudyExample) {
        clear()
        example = sample
        question = sample.question
    }

    func removeImage() {
        invalidateReply()
        image = nil
        includeImage = false
    }

    func setIncludeImage(_ include: Bool) {
        invalidateReply()
        includeImage = include
    }

    func clear() {
        invalidateReply()
        example = nil
        image = nil
        includeImage = false
        question = ""
    }

    func loadImage(_ url: URL) {
        importImage { try await QuestionImage.read(at: url) }
    }

    func pasteImage() {
        let pasteboard = NSPasteboard.general
        let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, .init(UTType.jpeg.identifier)]
        guard let type = pasteboard.availableType(from: imageTypes), let data = pasteboard.data(forType: type) else {
            invalidateReply()
            issue = "Copy an image first, then choose Paste Image."
            return
        }
        importImage { try await QuestionImage.read(data: data) }
    }

    private func importImage(_ read: @escaping () async throws -> ImportedQuestionImage) {
        start(.readingImage) {
            let imported = try await read()
            try Task.checkCancellation()
            self.image = imported
            self.includeImage = !imported.uncertainMath && imported.text.isEmpty
            self.example = nil
            self.question = imported.uncertainMath ? "" : imported.text
            if imported.uncertainMath {
                self.issue = "A math symbol was unclear. Zoom in and select just the expression, or type it here."
            }
        }
    }

    func showImportError(_ error: Error) {
        invalidateReply()
        issue = error.localizedDescription
    }

    func explainCopiedQuestion(configuration: PracticeProviderConfiguration) {
        guard reviewCopiedQuestion() else { return }
        ask(.explain, configuration: configuration)
    }

    @discardableResult
    func reviewCopiedQuestion() -> Bool {
        onAsk?()
        let pasteboard = NSPasteboard.general
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        guard pasteboard.types?.contains(concealed) != true,
              let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            invalidateReply()
            issue = "Copy the practice question first, or paste it directly into the Question field."
            return false
        }
        let link = URL(string: text)
        let isWebLink = link?.host != nil && ["http", "https"].contains(link?.scheme?.lowercased() ?? "")
        let looksLikeKey = text.hasPrefix("sk-") && !text.contains(where: \.isWhitespace)
        guard !isWebLink && !looksLikeKey else {
            invalidateReply()
            issue = "Copy the text of the question and any answer choices."
            return false
        }
        clear()
        question = text
        return true
    }

    func ask(_ mode: TutorMode, configuration: PracticeProviderConfiguration) {
        guard canAsk(configuration: configuration) else { return }
        onAsk?()
        if let example {
            invalidateReply()
            reply = Reply(mode: mode, text: mode == .hint ? example.hint : example.explanation)
            return
        }
        let prompt = question
        let attachment = includeImage && configuration.canUseEditorImages ? image?.jpeg : nil
        start(.preparing(mode)) {
            let text = try await PracticeProvider.respond(to: prompt, mode: mode, image: attachment,
                                                          configuration: configuration)
            try Task.checkCancellation()
            self.reply = Reply(mode: mode, text: text)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        activity = nil
    }

    func providerChanged() {
        if case .preparing = activity { cancel() }
        issue = nil
        planIssue = nil
    }

    func invalidateReply() {
        cancel()
        reply = nil
        issue = nil
        planIssue = nil
    }

    private func start(_ progress: Activity, work: @escaping @MainActor () async throws -> Void) {
        invalidateReply()
        activity = progress
        task = Task {
            defer {
                if !Task.isCancelled {
                    activity = nil
                    task = nil
                }
            }
            do {
                try await work()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                planIssue = error as? ChatGPTError
                issue = error.localizedDescription
            }
        }
    }
}

private struct StudyWindow: View {
    @ObservedObject var session: StudySession
    @ObservedObject var practice: PreviewPractice

    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header

            HStack(spacing: 16) {
                questionPanel
                StudyNotes(session: session, practice: practice, openSettings: openSettings)
            }
        }
        .padding(24)
        .frame(minWidth: 730, minHeight: 505)
        .background(StudyColor.desk)
        .tint(StudyColor.accent)
        .fileImporter(isPresented: $session.showingImporter, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): session.loadImage(url)
            case .failure(let error): session.showImportError(error)
            }
        }

    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(StudyColor.brand, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Text("Margin Study")
                .font(.system(size: 33, weight: .medium, design: .serif))
                .foregroundStyle(StudyColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Label(practice.provider.title, systemImage: practice.provider == .apple ? "lock.shield" : "cloud")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StudyColor.muted)
                .help(practice.provider == .apple
                      ? "Questions and images stay on this Mac."
                      : "When you ask, the question and any included image are sent to OpenAI.")
        }
    }

    private var questionPanel: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PanelTitle(title: "Question", symbol: "text.alignleft")
                Spacer()
                Button {
                    session.showingImporter = true
                } label: {
                    Label("Import Image…", systemImage: "photo")
                }
                .keyboardShortcut("o", modifiers: .command)
                .help("Choose a picture with a practice question. You can also drop one here.")
                Button {
                    session.pasteImage()
                } label: {
                    Image(systemName: "clipboard")
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .accessibilityLabel("Paste Image")
                .help("Paste a copied image.")
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { session.question }, set: { session.edit($0) }))
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(9)
                    .disabled(session.isReadingImage)
                    .accessibilityLabel("Practice question")
                if session.question.isEmpty {
                    Text("Type or paste a practice question, or drop an image here.")
                        .font(.system(size: 15))
                        .foregroundStyle(StudyColor.muted)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxHeight: .infinity)
            .background(StudyColor.editor, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(StudyColor.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            if let imported = session.image {
                attachmentRow(imported)
            }

            HStack(spacing: 8) {
                Menu {
                    ForEach(StudyExample.examples) { item in
                        Button(item.id) { session.use(item) }
                    }
                    Divider()
                    Button("Clear Question") { session.clear() }
                        .disabled(session.question.isEmpty && session.image == nil && session.issue == nil)
                } label: {
                    Label("Examples", systemImage: "square.stack")
                }
                .fixedSize()
                Spacer(minLength: 2)
                Button {
                    session.ask(.hint, configuration: practice.configuration)
                } label: {
                    Label("Hint", systemImage: "lightbulb")
                }
                .disabled(!session.canAsk(configuration: practice.configuration))
                Button {
                    session.ask(.explain, configuration: practice.configuration)
                } label: {
                    Text("Explain")
                        .padding(.horizontal, 7)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canAsk(configuration: practice.configuration))
                .keyboardShortcut(.return, modifiers: .command)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyColor.paper, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(session.dropTargeted ? StudyColor.accent : StudyColor.line, lineWidth: session.dropTargeted ? 2 : 1)
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            session.loadImage(url)
            return true
        } isTargeted: {
            session.dropTargeted = $0
        }
    }

    private func attachmentRow(_ imported: ImportedQuestionImage) -> some View {
        HStack(spacing: 9) {
            if let preview = NSImage(data: imported.jpeg) {
                Image(nsImage: preview)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 30)
                    .background(StudyColor.paper, in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Imported image")
                    .font(.system(size: 12, weight: .semibold))
                Text(attachmentInstruction(imported))
                    .font(.caption)
                    .foregroundStyle(StudyColor.muted)
            }
            Spacer()
            if practice.configuration.canUseEditorImages {
                Toggle("Include image", isOn: Binding(get: { session.includeImage }, set: { session.setIncludeImage($0) }))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Include visual details from the image when asking about a graph or diagram.")
            }
            Button {
                session.removeImage()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(StudyColor.muted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove image")
        }
    }

    private func attachmentInstruction(_ imported: ImportedQuestionImage) -> String {
        if practice.configuration.canUseEditorImages {
            return imported.text.isEmpty ? "Type a question about it or ask directly." : "Check the extracted text."
        }
        if imported.text.isEmpty { return "No text found. Type the question to continue." }
        return "Check the text. Describe any diagram it refers to."
    }
}

private struct StudyNotes: View {
    @ObservedObject var session: StudySession
    @ObservedObject var practice: PreviewPractice
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            PanelTitle(title: "Study notes", symbol: "text.book.closed")
            Rectangle()
                .fill(StudyColor.line)
                .frame(height: 1)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyColor.notes, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .strokeBorder(StudyColor.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let activity = session.activity {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text(activity.label)
                    .font(.callout)
                    .foregroundStyle(StudyColor.muted)
                Button("Cancel") { session.cancel() }
                    .controlSize(.small)
            }
        } else if let issue = session.issue {
            VStack(spacing: 12) {
                noteMessage(session.planIssue?.heading ?? "Couldn’t complete that", detail: issue, symbol: "exclamationmark.circle")
                if let error = session.planIssue {
                    PlanRecovery(error: error, plan: practice.plan) {
                        practice.settingsSection = .answers
                        openSettings()
                    }
                } else if practice.provider == .openAI {
                    Button("Answer settings…") {
                        practice.settingsSection = .answers
                        openSettings()
                    }
                }
            }
        } else if let reply = session.reply {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Label(reply.title,
                          systemImage: reply.mode == .hint ? "lightbulb" : "checkmark.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudyColor.accent)
                    Text(MathNotation.richText(reply.text, size: 15))
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .foregroundStyle(StudyColor.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
        } else {
            noteMessage(
                "Start with a hint",
                detail: "Try it yourself first, then choose Explain to check your thinking.",
                symbol: "lightbulb"
            )
        }
    }

    private func noteMessage(_ title: String, detail: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(StudyColor.accent)
                .frame(width: 52, height: 52)
                .background(StudyColor.iconWell, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 23, weight: .medium, design: .serif))
                .foregroundStyle(StudyColor.ink)
            Text(detail)
                .font(.callout)
                .foregroundStyle(StudyColor.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
    }

}

private struct PanelTitle: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(StudyColor.accent)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(StudyColor.ink)
                .accessibilityAddTraits(.isHeader)
        }
        .font(.system(size: 15, weight: .semibold))
    }
}

enum StudyColor {
    static let brand = Color(red: 0.14, green: 0.30, blue: 0.26)
    static let desk = adaptive(0xEFEEE7, 0x1A2321)
    static let paper = adaptive(0xFCFBF8, 0x232D2A)
    static let editor = adaptive(0xFFFFFF, 0x1D2724)
    static let notes = adaptive(0xF5F4EC, 0x26322E)
    static let ink = adaptive(0x202D28, 0xEFF4ED)
    static let muted = adaptive(0x586861, 0xB6C4BB)
    static let accent = adaptive(0x315E50, 0x9DD1BA)
    static let warning = adaptive(0x994418, 0xFFBD86)
    static let iconWell = adaptive(0xE4EBE1, 0x35463C)
    static let line = adaptive(0xDADFD6, 0x3D4C44)

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let mode = appearance.bestMatch(from: [.darkAqua, .aqua])
            let rgb = mode == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        })
    }
}
