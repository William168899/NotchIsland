import AppKit
import Combine
import CoreGraphics
import Foundation

@MainActor
final class PreviewPractice: ObservableObject {
    enum SettingsSection: String, CaseIterable {
        case general = "General"
        case answers = "Answers"
        case privacy = "Privacy"
    }

    @Published var settingsSection: SettingsSection = .general

    enum Stage {
        case locating
        case selecting
        case reading
        case answering

        var label: String {
            switch self {
            case .locating: "Finding the active window…"
            case .selecting: "Drag around the question and its choices. Press Escape to cancel."
            case .reading: "Reading the question…"
            case .answering: "Preparing an explanation…"
            }
        }
    }

    struct Result {
        let answer: PracticeAnswer
        let menu: MenuAnswer

        init(answer: PracticeAnswer) {
            self.answer = answer
            // Format once, after the provider has validated the original choices.
            self.menu = MenuAnswer(capture: answer)
        }
    }

    @Published private(set) var stage: Stage?
    @Published private(set) var latest: Result?
    @Published private(set) var issue: String?
    @Published private(set) var planIssue: ChatGPTError?
    @Published private(set) var permissionRequired = false
    @Published private(set) var hotkeyIssue: String?
    @Published private var showingCaptureResult = false
    // An in-progress drag temporarily owns the menu. Canceling it reveals
    // whichever result was visible, including an answer from the editor.
    var showsPreview: Bool { stage != nil || showingCaptureResult }
    @Published private(set) var canCaptureFromMenu = false
    @Published private(set) var hasPermission = CGPreflightScreenCaptureAccess()
    @Published var provider: PracticeProviderKind {
        didSet {
            guard provider != oldValue else { return }
            cancel()
            issue = nil
            planIssue = nil
            defaults.set(provider.rawValue, forKey: "practiceProvider")
        }
    }
    @Published private(set) var needsContext: String?
    @Published private(set) var savedKey: Bool?
    @Published var clearOnLock: Bool {
        didSet { defaults.set(clearOnLock, forKey: "clearStudyOnLock") }
    }
    var answerStatus: StudyAnswerStatus {
        switch provider {
        case .apple:
            if StudyTutor.aiUnavailableReason != nil { return .unavailable }
            return StudyTutor.canUseImages ? .appleVision : .appleText
        case .chatGPT: return plan.setupStatus
        case .openAI:
            guard let savedKey else { return .checkKey }
            return savedKey ? .keySaved : .addKey
        }
    }

    func keyStatus(_ present: Bool) { savedKey = present }

    @Published var model: String {
        didSet { defaults.set(model, forKey: "practiceModel") }
    }
    @Published var useAlternateShortcuts: Bool {
        didSet {
            defaults.set(useAlternateShortcuts, forKey: "practiceAlternateShortcuts")
            hotkeys?.setUseAlternate(useAlternateShortcuts)
        }
    }
    @Published var globalShortcutsEnabled: Bool {
        didSet {
            defaults.set(globalShortcutsEnabled, forKey: "practiceGlobalShortcuts")
            hotkeys?.setEnabled(globalShortcutsEnabled)
            if globalShortcutsEnabled { _ = QuestionImage.recognitionPreparation }
        }
    }
    @Published var opensAnswerPanel: Bool {
        didSet { defaults.set(opensAnswerPanel, forKey: "opensAnswerPanel") }
    }
    @Published var quickAnswers: Bool {
        didSet { defaults.set(quickAnswers, forKey: "quickAnswers") }
    }

    let plan = ChatGPTPlan()
    private let defaults: UserDefaults
    private let selection = PreviewSelection()
    private var lastSource: NSRunningApplication?
    private var openFallback: (() -> Void)?
    private var revealAnswer: (() -> Void)?
    private var hotkeys: PreviewHotkeys?
    private var task: Task<Void, Never>?
    private var requestID: UUID?
    private var shouldSetUpChatGPT = CommandLine.arguments.contains("--setup-chatgpt")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        clearOnLock = defaults.object(forKey: "clearStudyOnLock") as? Bool ?? true
        let providerName = defaults.string(forKey: "practiceProvider") ?? ""
        provider = PracticeProviderKind(rawValue: providerName) ?? .apple
        let savedModel = defaults.string(forKey: "practiceModel")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        model = savedModel.isEmpty || savedModel == "gpt-4.1-mini"
            ? PracticeProviderConfiguration.defaultModel
            : savedModel
        useAlternateShortcuts = defaults.bool(forKey: "practiceAlternateShortcuts")
        globalShortcutsEnabled = defaults.object(forKey: "practiceGlobalShortcuts") as? Bool ?? true
        opensAnswerPanel = defaults.bool(forKey: "opensAnswerPanel")
        quickAnswers = defaults.object(forKey: "quickAnswers") as? Bool ?? true
    }

    var configuration: PracticeProviderConfiguration {
        let selectedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return PracticeProviderConfiguration(kind: provider, model: selectedModel.isEmpty
                                             ? PracticeProviderConfiguration.defaultModel : selectedModel,
                                             plan: provider == .chatGPT ? plan : nil, quickAnswers: quickAnswers)
    }

    var regionShortcut: String { useAlternateShortcuts ? "⌃⌥⇧R" : "⌃⌥R" }

    func startShortcuts(openFallback: @escaping () -> Void, revealAnswer: @escaping () -> Void) {
        guard hotkeys == nil else { return }
        self.openFallback = openFallback
        self.revealAnswer = revealAnswer
        let controller = PreviewHotkeys(
            enabled: globalShortcutsEnabled,
            alternate: useAlternateShortcuts,
            region: { [weak self] in self?.routeShortcut() },
            onError: { [weak self] in self?.hotkeyIssue = $0 }
        )
        hotkeys = controller
        if globalShortcutsEnabled { _ = QuestionImage.recognitionPreparation }
    }

    func openSetupOnFirstLaunch() -> Bool {
        if shouldSetUpChatGPT {
            shouldSetUpChatGPT = false
            provider = .chatGPT
            settingsSection = .answers
            defaults.set(true, forKey: "practiceSetupSeen")
            return true
        }
        guard !defaults.bool(forKey: "practiceSetupSeen") else { return false }
        defaults.set(true, forKey: "practiceSetupSeen")
        return true
    }

    func refreshPermission() {
        let current = CGPreflightScreenCaptureAccess()
        if current != hasPermission { hasPermission = current }
        if current && permissionRequired {
            permissionRequired = false
            issue = nil
        }
    }

    func requestPermission() {
        if CGRequestScreenCaptureAccess() {
            refreshPermission()
        } else {
            openPermissionSettings()
        }
    }

    func openPermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func rememberForegroundApp() {
        if let application = NSWorkspace.shared.frontmostApplication,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastSource = application
        }
        canCaptureFromMenu = supportedMenuSource != nil
    }

    private var supportedMenuSource: NSRunningApplication? {
        guard let lastSource, PreviewCapture.supportsApplication(lastSource), StudyLink.allowed else { return nil }
        return lastSource
    }

    private func routeShortcut() {
        // A repeated shortcut must not replace the overlay mid-drag.
        guard stage != .selecting, stage != .locating, StudyLink.allowed, let source = NSWorkspace.shared.frontmostApplication,
              PreviewCapture.supportsApplication(source) else { return }
        let pointer = NSEvent.mouseLocation
        lastSource = source
        canCaptureFromMenu = true
        start(in: source, pointer: pointer)
    }

    func beginSelection() -> UUID {
        cancel()
        let id = UUID()
        requestID = id
        needsContext = nil
        issue = nil
        planIssue = nil
        permissionRequired = false
        stage = .locating
        return id
    }

    private func start(in source: NSRunningApplication, pointer: CGPoint? = nil) {
        let id = beginSelection()
        let configuration = self.configuration

        task = Task {
            var revealResult = false
            defer {
                if requestID == id {
                    requestID = nil
                    stage = nil
                    task = nil
                    if opensAnswerPanel, revealResult,
                       NSWorkspace.shared.frontmostApplication?.processIdentifier == source.processIdentifier {
                        revealAnswer?()
                    }
                }
            }
            do {
                let target = try await PreviewCapture.targetForSelection(in: source, pointer: pointer)
                try Task.checkCancellation()
                stage = .selecting
                guard let rect = await chooseRegion(in: target) else { return }
                try Task.checkCancellation()
                stage = .reading
                let image = try await PreviewCapture.region(rect, in: target)
                try Task.checkCancellation()
                guard StudyLink.allowed else { return }
                stage = .answering
                let answer = try await PracticeProvider.solve(image, configuration: configuration)
                try Task.checkCancellation()
                guard requestID == id, StudyLink.allowed else { return }
                complete(answer)
                revealResult = true
            } catch is CancellationError {
                return
            } catch {
                guard requestID == id, !Task.isCancelled else { return }
                if let captureError = error as? PreviewCaptureError, case .permissionRequired = captureError {
                    permissionRequired = true
                    refreshPermission()
                }
                planIssue = error as? ChatGPTError
                issue = error.localizedDescription
                showingCaptureResult = true
                revealResult = true
            }
        }
    }

    // Keep a completed answer independent of the selection in progress. Never
    // keep the captured pixels after the provider finishes.
    func complete(_ answer: PracticeAnswer) {
        showingCaptureResult = true
        if answer.status == .needsContext {
            needsContext = MenuAnswer(capture: answer).explanation
        } else {
            needsContext = nil
            latest = Result(answer: answer)
        }
    }

    func screenHidden() {
        if clearOnLock { clear() } else { cancel() }
    }

    func startFromMenu(close: () -> Void) {
        rememberForegroundApp()
        close()
        guard let source = supportedMenuSource else {
            showEditorAnswer()
            openFallback?()
            return
        }
        source.activate(options: [])
        start(in: source)
    }

    func showEditorAnswer() {
        cancel()
        showingCaptureResult = false
    }

    func cancel() {
        requestID = nil
        let pending = task
        task = nil
        pending?.cancel()
        if pending != nil { selection.cancel() }
        stage = nil
    }

    func clear() {
        cancel()
        latest = nil
        needsContext = nil
        issue = nil
        planIssue = nil
        permissionRequired = false
    }

    private func chooseRegion(in target: PreviewCaptureTarget) async -> CGRect? {
        await withCheckedContinuation { continuation in
            selection.select(in: target.frame, processID: target.processID) {
                continuation.resume(returning: $0)
            }
        }
    }
}
