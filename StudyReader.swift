import AppKit
import SwiftUI

// Both standalone targets use this same versioned, read-only interface.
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

private let studyApplication = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Applications/Margin Study.app")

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

// The reader is only entered from an answer. Keep its headline visible while
// the explanation loads; all other messages return to the normal island.
struct StudyPage: Equatable {
    let title: String
    let detail: String?
    var waitingForBook: Bool { detail == nil }

    init?(kind: String, title: String, detail: String?) {
        guard kind == "answer", !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.title = title
        self.detail = detail
    }
}

enum StudyPreviewTiming: String, CaseIterable {
    case quick = "Quick"
    case automatic = "Automatic"
    case extended = "Extended"

    func interval(for count: Int) -> TimeInterval {
        let normal = min(8.0, 3.6 + Double(max(0, count - 15)) * 0.055)
        switch self {
        case .quick: return 2.5
        case .automatic: return normal
        case .extended: return max(8.0, normal + 3)
        }
    }
}

// Use the same monotonic clock for the progress indicator and the timeout.
// Pausing never holds a task or relies on a periodic timer in the app delegate.
struct StudyPreview: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let duration: TimeInterval
    let textSize: CGFloat
    let lineCount: Int
    var extraHeight: CGFloat { CGFloat(max(0, lineCount - 2)) * 20 }
    private var remaining: TimeInterval
    private var started: TimeInterval?

    init(title: String, timing: StudyPreviewTiming = .automatic) {
        self.title = title
        duration = timing.interval(for: title.count)
        textSize = title.count > 22 ? 15 : title.count > 14 ? 19 : 23
        // Measure once at the minimum available width. Keep the compact width
        // fixed and add only the height needed for the next line or two.
        let system = NSFont.systemFont(ofSize: textSize, weight: .semibold)
        let font = system.fontDescriptor.withDesign(.rounded).flatMap {
            NSFont(descriptor: $0, size: system.pointSize)
        } ?? system
        let rect = (title as NSString).boundingRect(with: NSSize(width: 218, height: 180),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let height = ceil(font.ascender - font.descender + font.leading)
        lineCount = min(4, max(1, Int((rect.height / height).rounded())))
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
    @Published private(set) var available = true
    var canPreview: () -> Bool = { false }
    var expandIsland: () -> Void = {}
    var timing: StudyPreviewTiming {
        get { StudyPreviewTiming(rawValue: UserDefaults.standard.string(forKey: "studyPreviewTiming") ?? "") ?? .automatic }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "studyPreviewTiming") }
    }
    var previewsEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "showStudyPreviews") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "showStudyPreviews")
            if !newValue && page == nil { close() }
        }
    }
    private var acceptsPreview: Bool {
        page == nil && available && previewsEnabled && canPreview()
    }
    private var screensAwake = true
    private var sessionActive = true
    private var listener: NSXPCListener?
    private var request: String?
    private var channel: NSXPCConnection?
    private var channelID: UUID?
    private var accepted = false
    private var timeout: Task<Void, Never>?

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
        if available != enabled { available = enabled }
        if !enabled { close() }
    }

    private var running: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.local.marginstudy").contains {
            !$0.isTerminated && $0.bundleURL?.standardizedFileURL.path == studyApplication.standardizedFileURL.path
        }
    }

    func openPreview() {
        guard let preview, acceptsPreview, StudyLink.allowed,
              let answer = StudyPage(kind: "answer", title: preview.title, detail: nil) else { return }
        close()
        refreshAvailability()
        guard available, running else { return }
        page = answer
        expandIsland()
        let token = "\(getpid())/\(UUID().uuidString)"
        request = token
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.page?.waitingForBook == true else { return }
            self.close()
        }
        // Only a one-use ID is distributed. No question, reply or screenshot is broadcast.
        DistributedNotificationCenter.default().postNotificationName(
            StudyLink.request, object: token, userInfo: nil, deliverImmediately: true
        )
    }

    func hoverPreview(_ inside: Bool) {
        guard var current = preview, current.paused != inside else { return }
        current.pause(inside)
        preview = current
        scheduleDismissal(for: current)
    }

    private func scheduleDismissal(for current: StudyPreview) {
        timeout?.cancel()
        timeout = nil
        guard !current.paused else { return }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(current.timeLeft)) } catch { return }
            guard let self, self.preview == current else { return }
            self.close()
        }
    }

    func close() {
        timeout?.cancel()
        timeout = nil
        request = nil
        accepted = false
        channelID = nil
        let old = channel
        channel = nil
        if page != nil { page = nil }
        if preview != nil { preview = nil }
        old?.invalidate()
    }

    func openApplication() {
        guard StudyLink.allowed else { close(); return }
        guard Bundle(url: studyApplication)?.bundleIdentifier == "com.local.marginstudy" else {
            close()
            return
        }
        close()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--show-study-window"]
        NSWorkspace.shared.openApplication(at: studyApplication, configuration: configuration) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    nonisolated func listener(_ listener: NSXPCListener, shouldAcceptNewConnection incoming: NSXPCConnection) -> Bool {
        let executable = studyApplication.appendingPathComponent("Contents/MacOS/MarginStudy")
        guard incoming.effectiveUserIdentifier == getuid(),
              StudyLink.matches(incoming.processIdentifier, executable: executable) else { return false }
        let inbox = StudyInbox(self)
        let id = inbox.id
        incoming.exportedInterface = NSXPCInterface(with: NotchStudyDisplay.self)
        incoming.exportedObject = inbox
        let finished: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.channelID == id else { return }
                self.close()
            }
        }
        incoming.interruptionHandler = finished
        incoming.invalidationHandler = finished
        let pending = PendingStudyChannel(connection: incoming)
        DispatchQueue.main.async { [weak self] in
            let incoming = pending.connection
            guard let self, self.available, StudyLink.allowed,
                  (self.page?.waitingForBook == true && self.request != nil) || self.acceptsPreview else {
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
        if page?.waitingForBook == true, request == token {
            request = nil
        } else {
            guard acceptsPreview, token.hasPrefix("preview/"),
                  UUID(uuidString: String(token.dropFirst("preview/".count))) != nil else { return false }
        }
        accepted = true
        return true
    }

    fileprivate func receive(_ kind: String, title: String, detail: String, id: UUID) {
        guard id == channelID, accepted else { return }
        guard available, StudyLink.allowed else { refreshAvailability(); return }
        timeout?.cancel()
        timeout = nil
        guard let answer = StudyPage(kind: kind, title: title, detail: detail) else { close(); return }
        if page == nil {
            guard acceptsPreview, detail.isEmpty else { close(); return }
            let current = StudyPreview(title: answer.title, timing: timing)
            preview = current
            scheduleDismissal(for: current)
        } else {
            page = answer
        }
    }
}

private let studyMint = Color(red: 0.58, green: 0.89, blue: 0.77)
private typealias BookState<Value> = SwiftUI.State<Value>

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
            Circle().stroke(studyMint.opacity(0.17), lineWidth: 2)
            if !reduceMotion {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: preview.paused)) { _ in
                    Circle()
                        .trim(from: 0, to: preview.timeLeft / preview.duration)
                        .stroke(studyMint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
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
            .lineLimit(max(2, preview.lineCount))
            .minimumScaleFactor(0.90)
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
                if !page.waitingForBook {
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
                .help("Open Margin Study").accessibilityLabel("Open Margin Study")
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
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 6)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page.waitingForBook)
        }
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
