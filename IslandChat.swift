import AppKit
import SwiftUI

struct ChatModel: Decodable, Identifiable {
    let slug: String
    let display_name: String?
    let visibility: String?
    var id: String { slug }
    var label: String { display_name ?? slug }
}

struct ChatExchange: Identifiable {
    var id = UUID()
    let question: String
    let answer: String
    var interrupted = false
    var bytes: Int { question.utf8.count + answer.utf8.count }

    @MainActor static func copy(_ text: String, to pasteboard: NSPasteboard) -> Bool {
        guard !text.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

enum ChatAPI {
    static func request(_ path: String, _ session: ChatSession) throws -> URLRequest {
        guard session.allowsPlan else { throw ChatIssue.noPlan }
        var request = URLRequest(url: URL(string: LoginAttempt.resource + path)!)
        request.setValue("Bearer " + session.access, forHTTPHeaderField: "Authorization")
        return request
    }

    static func models(_ session: ChatSession, transport: URLSession = ChatTransport.session) async throws -> [ChatModel] {
        struct Catalog: Decodable { let models: [ChatModel] }
        let (data, response) = try await transport.data(for: request("/models", session))
        try ChatTransport.check(response)
        var seen = Set<String>()
        let models = try JSONDecoder().decode(Catalog.self, from: data).models.filter {
            $0.visibility == "list" && !$0.slug.isEmpty &&
                $0.slug == $0.slug.trimmingCharacters(in: .whitespacesAndNewlines) && seen.insert($0.slug).inserted
        }
        guard !models.isEmpty else { throw ChatIssue.noModels }
        return models
    }

    static func payload(_ question: String, history: [ChatExchange], model: String) throws -> Data {
        // The last few completed exchanges supply follow-up context. No other
        // island state (files, track names, location or clipboard) enters chat.
        var input = [[String: String]]()
        for item in history.filter({ !$0.interrupted }).suffix(4) {
            input.append(["role": "user", "content": String(item.question.prefix(4000))])
            input.append(["role": "assistant", "content": String(item.answer.prefix(6000))])
        }
        input.append(["role": "user", "content": question])
        return try JSONSerialization.data(withJSONObject: [
            "model": model, "input": input, "stream": true, "store": false,
            "instructions": "Reply concisely in plain text for a small Mac display unless asked for more detail."
        ])
    }

    struct Stream {
        static let byteLimit = 192 * 1024
        private(set) var text = ""

        mutating func consume(_ line: String) throws -> Bool {
            guard line.hasPrefix("data:") else { return false }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard data != "[DONE]", let event = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any],
                  let type = event["type"] as? String else { throw ChatIssue.badResponse }
            switch type {
            case "response.output_text.delta", "response.refusal.delta":
                if let chunk = event["delta"] as? String {
                    guard text.utf8.count + chunk.utf8.count <= Self.byteLimit else { throw ChatIssue.tooLong }
                    text += chunk
                }
            case "response.completed":
                if text.isEmpty, let response = event["response"] as? [String: Any],
                   let items = response["output"] as? [[String: Any]] {
                    text = items.flatMap { $0["content"] as? [[String: Any]] ?? [] }
                        .compactMap { $0["text"] as? String ?? $0["refusal"] as? String }.joined(separator: "\n")
                }
                guard text.utf8.count <= Self.byteLimit else { text = ""; throw ChatIssue.tooLong }
                guard !text.isEmpty else { throw ChatIssue.badResponse }
                return true
            case "error", "response.failed", "response.incomplete":
                let response = event["response"] as? [String: Any]
                let error = response?["error"] as? [String: Any] ?? event
                if ["rate_limit_exceeded", "usage_limit_reached"].contains(error["code"] as? String ?? "") {
                    throw ChatIssue.limit
                }
                throw ChatIssue.badResponse
            default: break
            }
            return false
        }
    }

    static func reply(_ question: String, history: [ChatExchange], model: String, session: ChatSession,
                      transport: URLSession = ChatTransport.session,
                      update: @escaping @MainActor @Sendable (String) -> Void) async throws -> String {
        var request = try request("/responses", session)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try payload(question, history: history, model: model)
        let (bytes, response) = try await transport.bytes(for: request)
        defer { bytes.task.cancel() }
        try ChatTransport.check(response)
        var stream = Stream()
        var lastUpdate = Date.distantPast
        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if try stream.consume(line) { return stream.text }
                if !stream.text.isEmpty && Date().timeIntervalSince(lastUpdate) >= 0.06 {
                    await update(stream.text)
                    lastUpdate = Date()
                }
            }
            throw ChatIssue.disconnected
        } catch {
            // Publish the throttled tail as well when the stream is interrupted.
            if !stream.text.isEmpty { await update(stream.text) }
            throw error
        }
    }
}

@MainActor
final class IslandChat: ObservableObject {
    enum Activity { case idle, authorizing, loading, answering, signingOut }
    @Published var draft = ""
    @Published private(set) var selection = ""
    @Published private(set) var models: [ChatModel] = []
    static let maxTurns = 32
    static let byteLimit = 384 * 1024
    static let promptLimit = 64 * 1024
    @Published private(set) var history: [ChatExchange] = []
    @Published private(set) var trimmed = false
    @Published var question = ""
    @Published var incoming = ""
    private var replyID = UUID()
    // Keep the text view and its selection alive as a stream becomes a saved reply.
    var visibleExchanges: [ChatExchange] {
        guard !question.isEmpty else { return history }
        return history + [ChatExchange(id: replyID, question: question, answer: incoming)]
    }
    @Published var activity = Activity.idle
    @Published private(set) var issue: ChatIssue?
    // A browser or network error can replace the message without replacing
    // the rejected session. Keep the reconnect action available in that case.
    @Published private(set) var needsSignIn = false
    @Published var welcome = false
    @Published var revokeFailed = false
    @Published private var session: ChatSession?
    private var loaded = false
    private var operation: Task<Void, Never>?
    private let preferences: UserDefaults

    init(preferences: UserDefaults = MusicPlayer.preferences) {
        self.preferences = preferences
    }

    var setupState: GuideRow.ChatState? {
        if activity == .authorizing || activity == .loading || activity == .signingOut { return .checking }
        if issue == .keychain { return .verify }
        if needsSignIn || issue == .noModels { return .reconnect }
        guard loaded else { return nil }
        guard connected else { return .signedOut }
        if issue == .limit { return .limit }
        return ready ? .connected : .verify
    }
    var connected: Bool { session != nil }
    var ready: Bool { connected && !models.isEmpty && !needsSignIn }
    var busy: Bool { activity != .idle }
    var canSend: Bool {
        ready && !busy && !selection.isEmpty && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func run(_ state: Activity, work: @escaping () async throws -> Void) {
        guard !busy else { return }
        activity = state
        let priorIssue = issue
        issue = nil
        operation = Task {
            defer {
                if !question.isEmpty { finishReply(interrupted: true) }
                operation = nil
                activity = .idle
            }
            do {
                try Task.checkCancellation()
                try await work()
            } catch {
                if Task.isCancelled {
                    // Canceling a reconnect does not make an expired session usable.
                    if state == .authorizing { issue = priorIssue }
                } else {
                    let failure = error as? ChatIssue ?? .disconnected
                    if failure == .expired || failure == .invalidLogin || failure == .noPlan {
                        needsSignIn = true
                        setModels([])
                    }
                    issue = failure
                }
            }
        }
    }

    func open() {
        guard !loaded, !busy else { return }
        do {
            session = try ChatVault.load()
            loaded = true
            if connected { reload() }
        } catch { issue = .keychain }
    }

    func retryKeychain() {
        loaded = false
        issue = nil
        open()
    }

    private func currentSession() async throws -> ChatSession {
        guard var value = session else { throw ChatIssue.expired }
        if value.expires.timeIntervalSinceNow < 90 {
            value = try await ChatLogin.renew(value)
            session = value
        }
        try Task.checkCancellation()
        return value
    }

    private func loadModels() async throws {
        let choices = try await ChatAPI.models(currentSession())
        try Task.checkCancellation()
        needsSignIn = false
        setModels(choices)
        welcome = !preferences.bool(forKey: "chat.welcomed")
    }

    func setModels(_ choices: [ChatModel]) {
        models = choices
        let saved = preferences.string(forKey: "chat.model")
        selection = choices.first { $0.id == saved }?.id ?? choices.first?.id ?? ""
    }

    func chooseModel(_ id: String) {
        guard !busy, models.contains(where: { $0.id == id }) else { return }
        selection = id
        preferences.set(id, forKey: "chat.model")
    }

    func acknowledge() {
        preferences.set(true, forKey: "chat.welcomed")
        welcome = false
    }

    func reload() { run(.loading) { try await self.loadModels() } }

    func connect(newAccount: Bool = false,
                 signIn: @escaping @MainActor (ChatSession?, Bool) async throws -> ChatSession = ChatLogin.connect) {
        run(.authorizing) {
            let login = try await signIn(self.session, newAccount)
            if self.session?.subject != login.subject {
                self.clear()
                self.preferences.removeObject(forKey: "chat.model")
            }
            self.session = login
            self.needsSignIn = false
            self.loaded = true
            self.activity = .loading
            self.models = []
            self.selection = ""
            try await self.loadModels()
        }
    }

    func clear() {
        history = []
        trimmed = false
        draft = ""
        issue = nil
    }

    func signOut(localOnly: Bool = false) {
        guard let account = session else { return }
        run(.signingOut) {
            if !localOnly {
                let revoked = await ChatLogin.revoke(account)
                if !revoked { self.revokeFailed = true; return }
            }
            try ChatVault.clear()
            self.preferences.removeObject(forKey: "chat.model")
            self.revokeFailed = false
            self.clear()
            self.models = []
            self.selection = ""
            self.welcome = false
            self.session = nil
            self.needsSignIn = false
        }
    }

    func send() {
        guard canSend else { return }
        submit(draft)
    }

    func retry(_ turn: ChatExchange) {
        guard turn.interrupted, ready, !busy, !selection.isEmpty else { return }
        submit(turn.question)
    }

    private func submit(_ text: String) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard prompt.utf8.count <= Self.promptLimit else { issue = .tooLong; return }
        if draft.trimmingCharacters(in: .whitespacesAndNewlines) == prompt { draft = "" }
        replyID = UUID()
        question = prompt
        run(.answering) {
            let session = try await self.currentSession()
            try Task.checkCancellation()
            let answer = try await ChatAPI.reply(prompt, history: self.history, model: self.selection,
                                                  session: session) { text in
                self.incoming = text
            }
            try Task.checkCancellation()
            self.incoming = answer
            self.finishReply(interrupted: false)
        }
    }

    // A stopped reply stays selectable. Do not send its partial text as context.
    func finishReply(interrupted: Bool) {
        guard !question.isEmpty else { return }
        if interrupted && draft.isEmpty { draft = question }
        var turns = history
        turns.append(ChatExchange(id: replyID, question: question, answer: incoming, interrupted: interrupted))
        var bytes = turns.reduce(0) { $0 + $1.bytes }
        while turns.count > Self.maxTurns || bytes > Self.byteLimit {
            bytes -= turns.removeFirst().bytes
            if !trimmed { trimmed = true }
        }
        history = turns
        replyID = UUID()
        question = ""
        incoming = ""
    }

    func stop() { operation?.cancel() }
}

// White mark from OpenAI's Sign in with ChatGPT button asset kit.
// https://developers.openai.com/assets/siwc/sign-in-buttons/chatgpt-logo-white.svg
struct ChatMark: View {
    private static let mark = NSImage(data: Data(#"""
<svg preserveAspectRatio="none" overflow="visible" style="display: block;" width="21" height="21" viewBox="0 0 21 21" fill="none" xmlns="http://www.w3.org/2000/svg">
<g id="ChatGPT logo &#226;&#128;&#148; original vector">
<path id="Vector" d="M11.8102 19.1625C11.2327 19.1625 10.6841 19.0528 10.1643 18.8334C9.64459 18.6139 9.18259 18.3078 8.77834 17.9151C8.33944 18.0653 7.88322 18.1404 7.40967 18.1404C6.63582 18.1404 5.91972 17.9498 5.26137 17.5686C4.60302 17.1875 4.07172 16.6677 3.66747 16.0094C3.27477 15.351 3.07842 14.6176 3.07842 13.8091C3.07842 13.4742 3.12462 13.1103 3.21702 12.7176C2.75502 12.2903 2.39697 11.7994 2.14287 11.245C1.88877 10.679 1.76172 10.09 1.76172 9.47785C1.76172 8.85415 1.89454 8.25355 2.16019 7.67605C2.42584 7.09855 2.79544 6.6019 3.26899 6.1861C3.75409 5.75875 4.31427 5.46422 4.94952 5.30252C5.07657 4.64417 5.34222 4.05512 5.74647 3.53537C6.16227 3.00407 6.67047 2.58827 7.27107 2.28797C7.87167 1.98767 8.51269 1.83752 9.19414 1.83752C9.77164 1.83752 10.3203 1.94725 10.84 2.1667C11.3598 2.38615 11.8218 2.69222 12.226 3.08492C12.6649 2.93477 13.1211 2.8597 13.5947 2.8597C14.3685 2.8597 15.0846 3.05027 15.743 3.43142C16.4013 3.81257 16.9269 4.33232 17.3196 4.99067C17.7238 5.64902 17.9259 6.38245 17.9259 7.19095C17.9259 7.5259 17.8797 7.88973 17.7873 8.28242C18.2493 8.70977 18.6074 9.20643 18.8615 9.77238C19.1156 10.3268 19.2426 10.91 19.2426 11.5222C19.2426 12.1459 19.1098 12.7465 18.8442 13.324C18.5785 13.9015 18.2031 14.4039 17.718 14.8313C17.2445 15.2471 16.6901 15.5358 16.0548 15.6975C15.9278 16.3559 15.6564 16.9449 15.2406 17.4647C14.8363 17.996 14.3339 18.4118 13.7333 18.7121C13.1327 19.0124 12.4917 19.1625 11.8102 19.1625ZM7.53094 16.9969C8.10844 16.9969 8.61087 16.8756 9.03822 16.6331L12.2953 14.762C12.4108 14.6811 12.4686 14.5714 12.4686 14.4328V12.9429L8.27592 15.351C8.02182 15.5012 7.76772 15.5012 7.51362 15.351L4.23919 13.4626C4.23919 13.4973 4.23342 13.5377 4.22187 13.5839C4.22187 13.6301 4.22187 13.6994 4.22187 13.7918C4.22187 14.3808 4.36047 14.9237 4.63767 15.4203C4.92642 15.9054 5.32489 16.2866 5.83309 16.5638C6.34129 16.8525 6.90724 16.9969 7.53094 16.9969ZM7.70419 14.1729C7.77349 14.2076 7.83702 14.2249 7.89477 14.2249C7.95252 14.2249 8.01027 14.2076 8.06802 14.1729L9.36739 13.4279L5.19207 11.0024C4.93797 10.8523 4.81092 10.6271 4.81092 10.3268V6.56725C4.23342 6.82135 3.77142 7.21405 3.42492 7.74535C3.07842 8.2651 2.90517 8.8426 2.90517 9.47785C2.90517 10.0438 3.04954 10.5866 3.33829 11.1064C3.62704 11.6261 4.00242 12.0189 4.46442 12.2845L7.70419 14.1729ZM11.8102 18.0191C12.4224 18.0191 12.9768 17.8805 13.4734 17.6033C13.9701 17.3261 14.3628 16.9449 14.6515 16.4598C14.9403 15.9747 15.0846 15.4319 15.0846 14.8313V11.0891C15.0846 10.9505 15.0269 10.8465 14.9114 10.7772L13.5947 10.0149V14.8486C13.5947 15.1489 13.4676 15.3741 13.2135 15.5243L9.93912 17.4127C10.5051 17.817 11.1288 18.0191 11.8102 18.0191ZM12.4686 11.6781V9.32192L10.5108 8.21312L8.53579 9.32192V11.6781L10.5108 12.7869L12.4686 11.6781ZM7.40967 6.15145C7.40967 5.85115 7.53672 5.62592 7.79082 5.47577L11.0652 3.58735C10.4993 3.1831 9.87559 2.98097 9.19414 2.98097C8.58199 2.98097 8.02759 3.11957 7.53094 3.39677C7.03429 3.67397 6.64159 4.05512 6.35284 4.54022C6.07564 5.02532 5.93704 5.56817 5.93704 6.16878V9.89365C5.93704 10.0323 5.99479 10.142 6.11029 10.2228L7.40967 10.9851V6.15145ZM16.2108 14.4328C16.7883 14.1787 17.2445 13.786 17.5794 13.2547C17.9259 12.7234 18.0992 12.1459 18.0992 11.5222C18.0992 10.9562 17.9548 10.4134 17.6661 9.89365C17.3773 9.3739 17.0019 8.9812 16.5399 8.71555L13.3002 6.84445C13.2309 6.79825 13.1673 6.78092 13.1096 6.79248C13.0518 6.79248 12.9941 6.8098 12.9363 6.84445L11.637 7.5721L15.8296 10.0149C15.9567 10.0842 16.0491 10.1766 16.1068 10.2921C16.1761 10.3961 16.2108 10.5231 16.2108 10.6733V14.4328ZM12.7284 5.6317C12.9825 5.47 13.2366 5.47 13.4907 5.6317L16.7825 7.55477C16.7825 7.47393 16.7825 7.36997 16.7825 7.24292C16.7825 6.68852 16.6439 6.163 16.3667 5.66635C16.101 5.15815 15.7141 4.7539 15.2059 4.4536C14.7093 4.1533 14.1318 4.00315 13.4734 4.00315C12.8959 4.00315 12.3935 4.12442 11.9661 4.36697L8.70904 6.23808C8.59354 6.31892 8.53579 6.42865 8.53579 6.56725V8.0572L12.7284 5.6317Z" fill="white"/>
</g>
</svg>

"""#.utf8))

    var body: some View {
        if let mark = Self.mark { Image(nsImage: mark).resizable().scaledToFit() }
        else { Image(systemName: "sparkles").resizable().scaledToFit() }
    }
}

// A nonactivating panel has no standard Edit menu. Give selection to the same
// native first-responder chain used by the prompt field and its shortcut handler.
final class ReplyTextView: NSTextView {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    func display(_ text: String) {
        guard string != text, let storage = textStorage else { return }
        let range = selectedRange()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style
        ]
        // Streaming adds text to the end. Do not replace already selected words.
        let appending = text.utf8.starts(with: string.utf8)
        let start = appending ? storage.length : 0
        let tail = (text as NSString).substring(from: start)
        storage.replaceCharacters(in: NSRange(location: start, length: storage.length - start),
                                  with: NSAttributedString(string: tail, attributes: attributes))
        if appending, range.length > 0 { setSelectedRange(range) }
        invalidateIntrinsicContentSize()
    }
}

struct SelectableReply: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> ReplyTextView {
        let view = ReplyTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.setAccessibilityLabel("ChatGPT reply")
        return view
    }

    func updateNSView(_ view: ReplyTextView, context: Context) {
        view.display(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ReplyTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let size = CGSize(width: width, height: .greatestFiniteMagnitude)
        if container.size != size { container.size = size }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }
}

private struct ChatReply: View {
    let text: String
    @LyricState private var copied: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SelectableReply(text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                copied = ChatExchange.copy(text, to: .general)
            } label: {
                Label(copied == true ? "Copied" : copied == false ? "Retry copy" : "Copy reply",
                      systemImage: copied == true ? "checkmark" : "doc.on.doc")
                    .font(.caption)
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .foregroundStyle(copied == true ? Color.mint : .white.opacity(0.78))
            .task(id: copied) {
                guard copied != nil else { return }
                do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
                copied = nil
            }
            .onChange(of: text) { _, _ in copied = nil }
        }
    }
}

// Track actual scroll movement separately from an increase in reply height.
struct ChatScroll: Equatable {
    struct Position: Equatable {
        let offset: CGFloat
        let height: CGFloat
        let distanceToBottom: CGFloat
    }
    var following = true
    var interacting = false
    mutating func moved(away: CGFloat, by delta: CGFloat, growth: CGFloat) {
        if away <= 20 { following = true }
        else if interacting || (delta < -0.5 && abs(growth) < 0.5) { following = false }
    }
    mutating func shouldFollow(selected: Bool) -> Bool {
        if selected { following = false }
        return following && !interacting
    }
}

struct ChatPage: View {
    @ObservedObject var chat: IslandChat
    let back: () -> Void
    @FocusState private var typing: Bool
    @LyricState private var settingsOpen = false
    @LyricState private var follow = ChatScroll()

    var body: some View {
        VStack(spacing: 10) {
            header
            if chat.activity == .authorizing || chat.activity == .signingOut || chat.activity == .loading {
                waiting
            } else if settingsOpen && chat.connected {
                settings
            } else if chat.revokeFailed {
                VStack(spacing: 12) {
                    Text("Couldn’t revoke this session online.").bold()
                    Text("If you sign out locally, remove access in ChatGPT settings too.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try Again") { chat.signOut() }.bold()
                    Button("Sign Out on This Mac") { chat.signOut(localOnly: true) }
                    Button("Cancel") { chat.revokeFailed = false }
                }.frame(maxHeight: .infinity)
            } else if !chat.ready {
                signIn
            } else if chat.welcome {
                VStack(spacing: 13) {
                    ChatMark().frame(width: 32, height: 32)
                    Text("You’re connected").font(.title3.bold())
                    Text("Questions you send here use your ChatGPT plan.")
                    usageLink
                    Button("Got It") { chat.acknowledge() }
                        .bold().padding(.horizontal, 20).padding(.vertical, 9)
                        .background(IslandInset(shape: Capsule(), highlighted: true))
                }.frame(maxHeight: .infinity)
            } else {
                conversation
                if let issue = chat.issue {
                    Text(issue.message).foregroundStyle(.orange).font(.callout)
                }
                composer
            }
        }
        .font(.system(size: 13, weight: .medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 22).padding(.bottom, 16)
        .onAppear { chat.open() }
    }

    private var header: some View {
        HStack {
            Button {
                if settingsOpen { settingsOpen = false } else { back() }
            } label: {
                Label("Back", systemImage: "chevron.left").frame(height: 28)
            }
            Spacer()
            if chat.connected && !settingsOpen {
                if chat.ready && !chat.welcome {
                    Button { chat.clear(); typing = true } label: { Image(systemName: "square.and.pencil") }
                        .help("New chat").accessibilityLabel("New chat").disabled(chat.busy)
                }
                Button { settingsOpen = true } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                    .help("ChatGPT settings").accessibilityLabel("ChatGPT settings").disabled(chat.busy)
            }
        }
        .buttonStyle(PressStyle())
        .overlay {
            HStack(spacing: 6) {
                ChatMark().frame(width: 18, height: 18)
                Text(settingsOpen ? "ChatGPT settings" : "ChatGPT").fontWeight(.bold)
            }.allowsHitTesting(false)
        }
    }

    // Native submenus can extend beyond the panel's outside-click boundary.
    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            if chat.ready {
                Text("Model").font(.caption.bold()).foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(chat.models) { model in
                            let selected = model.id == chat.selection
                            Button {
                                chat.chooseModel(model.id)
                                settingsOpen = false
                            } label: {
                                HStack {
                                    Text(model.label).lineLimit(1)
                                    Spacer()
                                    if selected { Image(systemName: "checkmark") }
                                }
                                .padding(.horizontal, 10).frame(height: 32)
                                .background {
                                    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    if selected { IslandInset(shape: shape, highlighted: true) }
                                    else { shape.fill(.white.opacity(0.045)) }
                                }
                                .contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            } else { Spacer() }
            Divider()
            HStack {
                usageLink
                Spacer()
                Button("Sign Out") { settingsOpen = false; chat.signOut() }
            }.frame(height: 26)
        }
    }

    private var waiting: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.small)
            switch chat.activity {
            case .authorizing:
                Text("Finish signing in with your browser.")
                Button("Cancel") { chat.stop() }.foregroundStyle(.secondary)
            case .signingOut: Text("Signing out…")
            default: Text("Loading models…")
            }
        }.frame(maxHeight: .infinity)
    }

    private var signIn: some View {
        VStack(spacing: 13) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(.secondary)
            Text("Ask from the island").font(.system(size: 20, weight: .semibold))
            Text(chat.issue?.message ?? "Use your ChatGPT plan. This chat stays separate\nfrom your ChatGPT history.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if chat.connected && !chat.needsSignIn {
                Button("Reload Models") { chat.reload() }.bold()
            } else if chat.issue == .keychain {
                Button("Try Again") { chat.retryKeychain() }.bold()
            } else {
                Button { chat.connect() } label: {
                    HStack(spacing: 8) {
                        ChatMark().frame(width: 21, height: 21)
                        Text("Continue with ChatGPT").font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.horizontal, 18).frame(height: 42)
                    .background(.black, in: Capsule()).overlay(Capsule().stroke(.white.opacity(0.36)))
                }
                if ChatLogin.client != nil && !chat.connected {
                    Button("Use another account") { chat.connect(newAccount: true) }.foregroundStyle(.secondary)
                }
            }
            if chat.issue == .limit || chat.issue == .noPlan { usageLink }
        }.frame(maxHeight: .infinity)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.trimmed {
                        Text("Older messages were cleared to limit memory use.").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(chat.visibleExchanges) { item in
                        prompt(item.question)
                        if item.answer.isEmpty && !item.interrupted {
                            HStack {
                                ProgressView().controlSize(.mini)
                                Text("Thinking…").foregroundStyle(.secondary)
                            }
                        } else if !item.answer.isEmpty {
                            ChatReply(text: item.answer)
                        }
                        if item.interrupted {
                            HStack {
                                Label("Interrupted", systemImage: "pause.circle").foregroundStyle(.secondary)
                                Button("Retry") { chat.retry(item) }.disabled(chat.busy)
                            }.font(.caption)
                        }
                    }
                    Color.clear.frame(height: 1).id("last")
                }.padding(.horizontal, 2).padding(.top, 2)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .alignment)
            .defaultScrollAnchor(.top, for: .sizeChanges)
            .onScrollPhaseChange { _, phase in
                follow.interacting = phase == .interacting || phase == .decelerating || phase == .tracking
            }
            .onScrollGeometryChange(for: ChatScroll.Position.self) { g in
                ChatScroll.Position(offset: g.contentOffset.y, height: g.contentSize.height,
                                    distanceToBottom: g.contentSize.height - g.visibleRect.maxY)
            } action: { old, new in
                follow.moved(away: new.distanceToBottom, by: new.offset - old.offset, growth: new.height - old.height)
            }
            .overlay(alignment: .bottom) {
                if !follow.following && !chat.visibleExchanges.isEmpty {
                    Button {
                        follow = ChatScroll()
                        proxy.scrollTo("last", anchor: .bottom)
                    } label: {
                        Label("Latest", systemImage: "arrow.down").font(.caption.bold())
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain).padding(.bottom, 4)
                }
            }
            .overlay {
                if chat.history.isEmpty && chat.question.isEmpty {
                    Text("What’s on your mind?").font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: chat.history.last?.id) { _, _ in
                if chat.history.isEmpty { follow = ChatScroll() }
                followReply(proxy)
            }
            .onChange(of: chat.incoming) { _, _ in followReply(proxy) }
            .onChange(of: chat.question) { _, _ in followReply(proxy) }
        }
    }

    private func followReply(_ proxy: ScrollViewProxy) {
        let selected = (NSApp.keyWindow?.firstResponder as? ReplyTextView)?.selectedRange().length ?? 0
        guard follow.shouldFollow(selected: selected > 0) else { return }
        proxy.scrollTo("last", anchor: .bottom)
    }

    private func prompt(_ text: String) -> some View {
        Text(verbatim: text).textSelection(.enabled)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(IslandInset(shape: RoundedRectangle(cornerRadius: 14, style: .continuous),
                                    highlighted: true))
            .frame(maxWidth: 380, alignment: .trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var usageLink: some View {
        Link("Manage usage", destination: ChatLogin.settings).foregroundStyle(.white).underline()
    }

    private var composer: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                TextField("Ask ChatGPT", text: $chat.draft)
                    .textFieldStyle(.plain).focused($typing).onSubmit { chat.send() }
                Button {
                    if chat.busy { chat.stop() } else { chat.send() }
                    typing = true
                } label: {
                    Image(systemName: chat.busy ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.system(size: 25)).opacity(chat.busy || chat.canSend ? 1 : 0.38)
                }
                .disabled(!chat.busy && !chat.canSend)
                .accessibilityLabel(chat.busy ? "Stop" : "Send")
            }
            .padding(.leading, 14).padding(.trailing, 7).padding(.vertical, 7)
            .background(IslandInset(shape: Capsule()))
            HStack(spacing: 8) {
                Text("Using ChatGPT plan").foregroundStyle(.white.opacity(0.70))
                usageLink
                Spacer()
                Button { settingsOpen = true } label: {
                    HStack(spacing: 4) {
                        Text(chat.models.first { $0.id == chat.selection }?.label ?? "Model").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                    }
                    .frame(minHeight: 22).contentShape(Rectangle())
                }
                .help("Change model")
                .buttonStyle(PressStyle())
                .disabled(chat.busy)
            }.font(.system(size: 11)).padding(.horizontal, 5)
        }
        .onAppear { typing = true }
    }
}
