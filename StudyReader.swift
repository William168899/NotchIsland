import AppKit
import SwiftUI
import OSLog

// The island and its study helper share this versioned, read-only interface.
@objc(NotchStudyDisplayV1) protocol NotchStudyDisplay: NSObjectProtocol {
    func accept(_ request: String, reply: @escaping (Bool) -> Void)
    func show(_ kind: String, title: String, detail: String)
}

enum StudyLink {
    static let service = "com.local.notchisland.study"
    static let request = Notification.Name("com.local.notchisland.requestStudyAnswer.v1")

    static func matches(_ pid: pid_t, executable: URL) -> Bool {
        guard pid > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        guard let target = realpath(executable.path, nil) else { return false }
        defer { free(target) }
        return String(cString: path) == String(cString: target)
    }

    static func restricted(_ identifier: String?, _ name: String?) -> Bool {
        let identifier = identifier?.lowercased() ?? ""
        let name = name?.lowercased().filter { $0.isLetter || $0.isNumber } ?? ""
        return identifier.hasPrefix("com.respondus.") || identifier.contains("lockdownbrowser") ||
            identifier.contains("safeexambrowser") || name.contains("lockdownbrowser") || name.contains("safeexambrowser")
    }

    @MainActor static var allowed: Bool {
        !NSWorkspace.shared.runningApplications.contains { restricted($0.bundleIdentifier, $0.localizedName) }
    }
}

// The listener hands off the suspended connection once. Only the main queue
// resumes, retains, or invalidates it after this transfer.
private struct PendingStudyChannel: @unchecked Sendable {
    let connection: NSXPCConnection
}

private final class StudyInbox: NSObject, NotchStudyDisplay {
    let id = UUID()
    weak var reader: IslandStudy?

    init(_ reader: IslandStudy) { self.reader = reader }

    func accept(_ request: String, reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let reader = self.reader else { reply(false); return }
            reply(reader.accept(request, id: self.id))
        }
    }

    func show(_ kind: String, title: String, detail: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let reader = self.reader else { return }
            reader.receive(kind, title: title, detail: detail, id: self.id)
        }
    }
}

// The popup, the inline strip and the explanation have different amounts
// of space around the text. Measure once per answer with the fonts they use.
private enum StudyMeasure {
    static func bounds(_ text: String, size: CGFloat, width: CGFloat = 1600,
                       detail: Bool = false) -> CGSize {
        let base = NSFont.systemFont(ofSize: size, weight: detail ? .regular : .semibold)
        let font = detail ? base : (base.fontDescriptor.withDesign(.rounded).flatMap {
            NSFont(descriptor: $0, size: size)
        } ?? base)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = detail ? 3 : 0
        let rect = (text as NSString).boundingRect(with: NSSize(width: width, height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font, .paragraphStyle: paragraph])
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    static func popup(title: String, font: CGFloat) -> CGSize {
        // Leading padding, book, gap, close target and trailing padding.
        let gutters: CGFloat = 21 + 39 + 13 + 8 + 30 + 16
        let width = min(500, max(248, gutters + bounds(title, size: font).width + 8))
        let text = bounds(title, size: font, width: width - gutters - 4)
        return CGSize(width: width, height: min(264, max(60, text.height + 37)))
    }

    static func inline(_ text: String, width: CGFloat, limit: CGFloat) -> CGFloat {
        min(limit, max(44, bounds(text, size: 14, width: width - 118).height + 20))
    }

    static func page(_ title: String, _ detail: String?, notice: Bool) -> CGSize {
        let font: CGFloat = title.count > 55 ? 16 : 22
        let titleWidth = bounds(title, size: font).width
        let detailWidth = detail.map { bounds($0, size: 13, detail: true).width } ?? 0
        let width = min(504, max(340, max(titleWidth, detailWidth) + 62))
        var height: CGFloat = 26 + 10 + 1 + 10 + 18 + 6
        height += bounds(title, size: font, width: width - 54).height
        if let detail, !detail.isEmpty {
            height += 7 + bounds(detail, size: 13, width: width - 54, detail: true).height
        }
        if notice { height += 28 }
        return CGSize(width: width, height: min(312, max(104, height)))
    }
}


// Informational pages use the same layout, without a copy-answer action.
struct StudyPage: Equatable {
    let title: String
    let detail: String?
    let bodySize: CGSize
    var waitingForBook: Bool { detail == nil }
    private(set) var isAnswer = true

    private init(notice title: String, detail: String) {
        self.title = title
        self.detail = detail
        bodySize = StudyMeasure.page(title, detail, notice: true)
        isAnswer = false
    }

    static func notice(_ title: String, _ detail: String) -> Self {
        Self(notice: title, detail: detail)
    }

    init?(kind: String, title: String, detail: String?) {
        guard kind == "answer", !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.title = title
        self.detail = detail
        bodySize = StudyMeasure.page(title, detail, notice: false)
    }
}

enum StudyPreviewTiming: String, CaseIterable {
    case quick = "Quick"
    case automatic = "Automatic"
    case extended = "Extended"

    var menuTitle: String {
        switch self {
        case .quick: return "Quick · 10 seconds"
        case .automatic: return "Automatic · 10–15 seconds"
        case .extended: return "Extended · 15 seconds"
        }
    }

    func interval(for count: Int) -> TimeInterval {
        switch self {
        case .quick: return 10
        case .automatic: return 10 + min(5, max(0, Double(count) - 10) / 14)
        case .extended: return 15
        }
    }
}

// Use a monotonic clock for dismissal, even when the wall clock changes.
// Pausing never holds a task or relies on a periodic timer in the app delegate.
struct StudyPreview: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let duration: TimeInterval
    let textSize: CGFloat
    let bodySize: CGSize
    let compactHeight: CGFloat
    let playerHeight: CGFloat
    private var remaining: TimeInterval
    private var started: TimeInterval?

    init(title: String, timing: StudyPreviewTiming = .automatic) {
        self.title = title
        duration = timing.interval(for: title.count)
        textSize = title.count > 22 ? 15 : title.count > 14 ? 19 : 23
        bodySize = StudyMeasure.popup(title: title, font: textSize)
        // Home leaves more room below its controls than the music player.
        compactHeight = StudyMeasure.inline(title, width: 350, limit: 246)
        playerHeight = StudyMeasure.inline(title, width: 504, limit: 130)
        remaining = duration
        started = ProcessInfo.processInfo.systemUptime
    }

    var paused: Bool { started == nil }
    var timeLeft: TimeInterval {
        guard let started else { return remaining }
        return max(0, remaining - (ProcessInfo.processInfo.systemUptime - started))
    }

    mutating func pause(_ hold: Bool) {
        guard hold != paused else { return }
        remaining = timeLeft
        started = hold ? nil : ProcessInfo.processInfo.systemUptime
    }
}

@MainActor
final class IslandStudy: NSObject, ObservableObject, NSXPCListenerDelegate {
    @Published private(set) var page: StudyPage?
    @Published private(set) var preview: StudyPreview?
    @Published private(set) var latest: StudyPage?
    @Published private(set) var lastNotice: StudyPage?
    @Published private(set) var available = true
    @Published private(set) var working = false
    var canPreview: () -> Bool = { false }
    var expandIsland: () -> Void = {}
    var showControls: () -> Void = {}
    var guidance: () -> String = { "Open the controls to review a question." }
    var timing: StudyPreviewTiming {
        get { StudyPreviewTiming(rawValue: UserDefaults.standard.string(forKey: "studyPreviewTiming") ?? "") ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "studyPreviewTiming") }
    }
    var previewsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "showStudyPreviews") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "showStudyPreviews")
            reset()
            if newValue { subscribe() }
        }
    }

    private var screensAwake = true
    private var sessionActive = true
    private var connected = false
    private var listener: NSXPCListener?
    private var request: String?
    private var channel: NSXPCConnection?
    private var channelID: UUID?
    private var accepted = false
    private var shortOnly = false
    private var pending: StudyPreview?
    private var timeout: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var attempts = 0
    private var awaitingInitial = false

    func start() {
        guard listener == nil else { return }
        let listener = NSXPCListener(machServiceName: StudyLink.service)
        listener.delegate = self
        self.listener = listener
        listener.resume()
        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            events.addObserver(self, selector: #selector(refreshAvailability), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            events.addObserver(self, selector: #selector(sessionChanged(_:)), name: name, object: nil)
        }
        refreshAvailability()
    }

    func connectionChanged(_ live: Bool) {
        guard live != connected else { return }
        connected = live
        reset()
        if live { subscribe() }
    }

    @objc private func sessionChanged(_ event: Notification) {
        switch event.name {
        case NSWorkspace.screensDidSleepNotification: screensAwake = false
        case NSWorkspace.screensDidWakeNotification: screensAwake = true
        case NSWorkspace.sessionDidResignActiveNotification: sessionActive = false
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionActive = true
        default: break
        }
        refreshAvailability()
    }

    @objc private func refreshAvailability() {
        let enabled = screensAwake && sessionActive && StudyLink.allowed
        guard available != enabled else { return }
        available = enabled
        if enabled { subscribe() } else { reset() }
    }

    // One read-only session mirrors the current result, including requests made
    // while another island page is in use. Never broadcast content or write it to disk.
    private func subscribe() {
        guard available, connected, StudyLink.allowed, previewsEnabled || page != nil,
              channel == nil, request == nil, attempts < 3 else { return }
        attempts += 1
        let token = "\(getpid())/\(UUID().uuidString)"
        request = token
        retry?.cancel()
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.request == token else { return }
            self.disconnect()
            self.subscribe()
        }
        DistributedNotificationCenter.default().postNotificationName(
            StudyLink.request, object: token, userInfo: nil, deliverImmediately: true
        )
    }

    func openPreview() {
        guard available, StudyLink.allowed else { return }
        if latest == nil && lastNotice == nil && preview != nil { close(); showControls(); return }
        openLatest()
    }

    func openLatest() {
        guard available, StudyLink.allowed else { return }
        dismissPreview()
        guard connected else { showControls(); return }
        page = lastNotice ?? latest ?? .notice(working ? "Reading your question…" : "No answer yet",
                                 guidance())
        expandIsland()
        if shortOnly { disconnect() }
        if channel == nil {
            attempts = 0
            subscribe()
        }
    }

    func hoverPreview(_ inside: Bool) {
        guard var current = preview, current.paused != inside else { return }
        current.pause(inside)
        preview = current
        scheduleDismissal(for: current)
    }

    private func scheduleDismissal(for current: StudyPreview) {
        timeout?.cancel()
        guard !current.paused else { return }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(current.timeLeft)) } catch { return }
            guard let self, self.preview == current else { return }
            self.dismissPreview()
        }
    }

    private func dismissPreview() {
        timeout?.cancel()
        timeout = nil
        pending = nil
        if preview != nil { preview = nil }
    }

    // Pause the countdown while another page or a file drop covers the answer.
    func refreshPresentation() {
        guard pending != nil || preview != nil else { return }
        guard available, previewsEnabled, page == nil, canPreview() else {
            if var current = preview {
                current.pause(true)
                pending = current
                timeout?.cancel()
                preview = nil
            }
            return
        }
        guard var current = pending else { return }
        pending = nil
        current.pause(false)
        preview = current
        scheduleDismissal(for: current)
    }

    func close() {
        dismissPreview()
        if page != nil { page = nil }
        if !previewsEnabled { reset() }
    }

    private func disconnect() {
        retry?.cancel()
        retry = nil
        request = nil
        accepted = false
        shortOnly = false
        channelID = nil
        let old = channel
        channel = nil
        old?.invalidate()
    }

    private func reset() {
        disconnect()
        dismissPreview()
        attempts = 0
        working = false
        page = nil
        latest = nil
        lastNotice = nil
    }

    func openApplication() {
        guard StudyLink.allowed else { close(); return }
        close()
        showControls()
    }

    nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection incoming: NSXPCConnection) -> Bool {
        guard incoming.effectiveUserIdentifier == getuid(),
              Companion.study.matches(incoming.processIdentifier) else { return false }
        let inbox = StudyInbox(self)
        let id = inbox.id
        incoming.exportedInterface = NSXPCInterface(with: NotchStudyDisplay.self)
        incoming.exportedObject = inbox
        let finished: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.channelID == id else { return }
                self.disconnect()
                self.subscribe()
            }
        }
        incoming.interruptionHandler = finished
        incoming.invalidationHandler = finished
        let pending = PendingStudyChannel(connection: incoming)
        DispatchQueue.main.async { [weak self] in
            let incoming = pending.connection
            guard let self, self.available, StudyLink.allowed,
                  self.request != nil || self.previewsEnabled else {
                incoming.invalidate()
                return
            }
            let old = self.channel
            self.accepted = false
            self.channelID = id
            self.channel = incoming
            old?.invalidate()
            incoming.resume()
        }
        return true
    }

    fileprivate func accept(_ token: String, id: UUID) -> Bool {
        guard id == channelID, !accepted, available, StudyLink.allowed else { return false }
        if request == token {
            shortOnly = false
        } else {
            guard previewsEnabled, token.hasPrefix("preview/"),
                  UUID(uuidString: String(token.dropFirst("preview/".count))) != nil else { return false }
            shortOnly = true
        }
        request = nil
        retry?.cancel()
        attempts = 0
        accepted = true
        awaitingInitial = !shortOnly
        if !shortOnly {
            Logger(subsystem: "com.local.notchisland", category: "Companions")
                .notice("Margin Study answer channel connected")
        }
        return true
    }

    fileprivate func receive(_ kind: String, title: String, detail: String, id: UUID) {
        guard id == channelID, accepted else { return }
        guard available, StudyLink.allowed else { refreshAvailability(); return }
        let announce = !awaitingInitial
        awaitingInitial = false
        updateResult(kind, title: title, detail: detail, announce: announce)
    }

    func updateResult(_ kind: String, title: String, detail: String, announce: Bool) {
        guard available, StudyLink.allowed else { return }
        working = kind == "working"
        lastNotice = nil
        if kind == "working" {
            latest = nil
            dismissPreview()
            if page != nil { page = .notice("Reading your question…", title) }
            return
        }
        if let answer = StudyPage(kind: kind, title: title, detail: shortOnly ? nil : detail) {
            latest = answer
            if page != nil { page = answer; return }
            guard announce, previewsEnabled else { return }
            dismissPreview()
            pending = StudyPreview(title: title, timing: timing)
            pending?.pause(true)
        } else {
            latest = nil
            dismissPreview()
            let review = kind == "review"
            if review, !title.isEmpty {
                lastNotice = .notice(String(title.prefix(100)), String(detail.prefix(380)))
            }
            if page != nil {
                page = lastNotice ?? (review ? .notice("Check Margin Study", "Open the controls for details or select a larger area.")
                    : .notice("No answer yet", guidance()))
            } else if review && announce && previewsEnabled {
                pending = StudyPreview(title: lastNotice?.title ?? "Check Margin Study", timing: timing)
                pending?.pause(true)
            }
        }
        refreshPresentation()
    }
}


private let studyMint = Color(red: 0.58, green: 0.89, blue: 0.77)
private typealias BookState<Value> = SwiftUI.State<Value>

extension Geo {
    func studySize(_ preview: StudyPreview) -> CGSize {
        CGSize(width: min(ow, max(notchW + 50, preview.bodySize.width)),
               height: notchH + preview.bodySize.height)
    }

    func bookSize(_ page: StudyPage) -> CGSize {
        CGSize(width: min(ow, max(notchW + 80, page.bodySize.width)),
               height: notchH + page.bodySize.height)
    }
}

struct InlineStudyAnswer: View {
    let preview: StudyPreview
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(studyMint)
                        .frame(width: 16)
                    Text(formatted(preview.title, size: 14))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .lineLimit(nil).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(studyMint)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .accessibilityLabel("Open Margin Study explanation for \(preview.title)")
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .frame(width: 27, height: 27).contentShape(Circle())
            }
            .foregroundStyle(.secondary).accessibilityLabel("Dismiss answer")
        }
        .buttonStyle(.plain).padding(.leading, 21).padding(.trailing, 14)
        .padding(.bottom, 3)
        .frame(maxHeight: .infinity)
        .background(studyMint.opacity(preview.paused ? 0.18 : 0.09))
    }
}

struct StudyPreviewRow: View {
    let preview: StudyPreview
    let open: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @BookState private var appeared = false
    @BookState private var overClose = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 13) {
                    emblem
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("Margin Study")
                                .font(.system(size: 11, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .offset(x: preview.paused && !overClose && !reduceMotion ? 2 : 0)
                        }
                        .foregroundStyle(studyMint)
                        answer
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Margin Study answer, \(preview.title)")
            .accessibilityHint("Open the full explanation")

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(overClose ? 1 : 0.64))
                    .frame(width: 23, height: 23)
                    .background(.white.opacity(overClose ? 0.22 : 0.09), in: Circle())
                    .frame(width: 30, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { overClose = $0 }
            .accessibilityLabel("Dismiss answer preview")
        }
        .padding(.leading, 21)
        .padding(.trailing, 16)
        .padding(.bottom, 10)
        .onAppear { appeared = true }
        .animation(.easeOut(duration: 0.16), value: preview.paused)
        .animation(.easeOut(duration: 0.12), value: overClose)
    }

    private var emblem: some View {
        ZStack {
            Circle().fill(studyMint.opacity(0.10))
            Image(systemName: preview.paused && !overClose ? "book.fill" : "book.closed.fill")
                .font(.system(size: 17, weight: .medium))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .foregroundStyle(studyMint)
                .scaleEffect(reduceMotion ? 1 : appeared ? (preview.paused && !overClose ? 1.06 : 1) : 0.76)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.73).delay(0.08),
                           value: appeared)
        }
        .frame(width: 39, height: 39)
        .accessibilityHidden(true)
    }

    private var answer: some View {
        let size = preview.textSize
        return Text(formatted(preview.title, size: size))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(11)
            .minimumScaleFactor(0.95)
            .multilineTextAlignment(.leading)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : -3)
            .animation(.easeOut(duration: 0.18).delay(reduceMotion ? 0 : 0.045), value: appeared)
    }
}

struct IslandStudyView: View {
    let page: StudyPage
    let open: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @BookState private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "book.fill").foregroundStyle(studyMint)
                Text("Margin Study").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if page.isAnswer && !page.waitingForBook {
                    Button {
                        guard StudyLink.allowed else { return }
                        let clipboard = NSPasteboard.general
                        clipboard.clearContents()
                        copied = clipboard.setString(page.title, forType: .string)
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(copied ? studyMint : .white)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .help(copied ? "Copied" : "Copy answer")
                    .accessibilityLabel(copied ? "Copied" : "Copy answer")
                    .task(id: copied) {
                        guard copied else { return }
                        do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
                        copied = false
                    }
                }
                Button(action: open) {
                    Image(systemName: "arrow.up.forward.square").frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .help("Show Margin Study controls").accessibilityLabel("Show Margin Study controls")
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22).background(.white.opacity(0.13), in: Circle())
                }
                .help("Close study view").accessibilityLabel("Close study view")
            }
            .buttonStyle(PressStyle())
            .foregroundStyle(.white)
            .font(.system(size: 14, weight: .semibold))
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .onChange(of: page) { _, _ in copied = false }
    }

    private var content: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 7) {
                let size: CGFloat = page.title.count > 55 ? 16 : 22
                Text(formatted(page.title, size: size))
                    .font(.system(size: size, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                if let detail = page.detail, !detail.isEmpty {
                    Text(formatted(detail, size: 13)).font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.82)).lineSpacing(3)
                        .transition(.opacity)
                }
                if !page.isAnswer {
                    Button("Show controls…", action: open)
                        .buttonStyle(.plain).foregroundStyle(studyMint)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page.waitingForBook)
        }
        .scrollBounceBehavior(.basedOnSize)
        .id(page.title)
    }
}

// Preserve the same math layout as Margin Study in both the preview and book.
private func formatted(_ value: String, size: CGFloat) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    var text = (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
    text.link = nil
    guard value.contains("^(") else { return text }
    let plain = String(text.characters)
    for match in plain.matches(of: #/\^\(([+−-]?\d+(?:\/\d+|\.\d+))\)/#).reversed() {
        guard let range = Range(match.range, in: text), text[range].inlinePresentationIntent?.contains(.code) != true else { continue }
        var exponent = AttributedString(String(match.1))
        exponent.swiftUI.font = Font.system(size: size * 0.68, weight: .medium)
        exponent.swiftUI.baselineOffset = size * 0.35
        text.replaceSubrange(range, with: exponent)
    }
    return text
}
