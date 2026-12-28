import AppKit
import Combine
import Foundation

protocol PlanStorage {
    func read() throws -> Data?
    func save(_ data: Data) throws
}

extension StudySecret: PlanStorage {}

@MainActor
final class ChatGPTPlan: ObservableObject {
    static let usageURL = URL(string: "https://chatgpt.com/settings/usage")!

    private struct Account: Codable {
        let clientID: String
        var subject: String?
        var email: String?
        var grant: ChatGPTGrant?
        var preferredModel: String?
    }

    private struct Accounts: Codable {
        var hostID = "urn:uuid:\(UUID().uuidString.lowercased())"
        var selectedID: String?
        var registrations: [Account] = []
        var showedWelcome = false
    }

    struct Choice: Identifiable {
        let id: String
        let label: String
    }

    private let secret: any PlanStorage
    private let service: ChatGPTService
    @Published private var accounts = Accounts()
    @Published private(set) var models: [ChatGPTModel] = []
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private(set) var waitingForBrowser = false
    // Only a confirmed plan limit pauses that account. Calculations happen
    // before this client is used, so they remain available while paused.
    @Published private var pausedAccounts = Set<String>()
    var usagePaused: Bool { authorized && pausedAccounts.contains(selectedID) }
    private var retryDates: [String: Date] = [:]
    var onResume: (() -> Void)?
    var onSignOut: (() -> Void)?
    var setupStatus: StudyAnswerStatus {
        guard restored else { return .checkPlan }
        guard authorized else { return .signIn }
        if usagePaused { return .planPaused }
        return modelID.isEmpty ? .checkPlan : .planReady
    }

    func resumeUsage() {
        guard pausedAccounts.remove(selectedID) != nil else { return }
        if message == ChatGPTError.usageLimit.localizedDescription { message = nil }
        onResume?()
    }

    private func remember(_ error: ChatGPTError) {
        if authorized {
            if error == .usageLimit { pausedAccounts.insert(selectedID) }
            if case .rateLimited(let until) = error { retryDates[selectedID] = until }
        }
        message = error.localizedDescription
    }
    @Published var showWelcome = false
    private var restored = false
    private var browser: Task<ChatGPTSignIn.Grant, Error>?
    private var renewal: Task<ChatGPTGrant, Error>?
    private var requests: [UUID: Task<String, Error>] = [:]
    private var sessionID = UUID()

    init(secret: any PlanStorage = StudySecret(service: "chatgpt", account: "Plan connections"),
         service: ChatGPTService = ChatGPTService()) {
        self.secret = secret
        self.service = service
    }

    private var selected: Account? {
        accounts.registrations.first { $0.clientID == accounts.selectedID }
    }

    var selectedID: String { accounts.selectedID ?? "" }
    var signedIn: Bool { selected?.grant != nil }
    var authorized: Bool { selected?.grant?.permitsPlan == true }
    var modelID: String {
        if let preferred = selected?.preferredModel, models.contains(where: { $0.slug == preferred }) {
            return preferred
        }
        return models.first?.slug ?? ""
    }

    var choices: [Choice] {
        accounts.registrations.enumerated().map { index, account in
            let label = account.email ?? "ChatGPT account"
            return Choice(id: account.clientID, label: "\(label) · \(index + 1)")
        }
    }

    private func restore() throws {
        guard !restored else { return }
        do {
            if let data = try secret.read() {
                accounts = try JSONDecoder().decode(Accounts.self, from: data)
            }
            restored = true
        } catch {
            throw ChatGPTError.storage
        }
    }

    private func save(_ change: (inout Accounts) -> Void = { _ in }) throws {
        var next = accounts
        change(&next)
        do {
            try secret.save(JSONEncoder().encode(next))
            accounts = next
        } catch {
            throw ChatGPTError.storage
        }
    }

    private func update(_ account: Account) throws {
        guard let index = accounts.registrations.firstIndex(where: { $0.clientID == account.clientID }) else {
            throw ChatGPTError.storage
        }
        try save { $0.registrations[index] = account }
    }

    private func stopRequests() {
        sessionID = UUID()
        for task in requests.values { task.cancel() }
        models = []
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try restore()
            if let renewal { _ = await renewal.result }
            try await operation()
        } catch is CancellationError {
            return
        } catch {
            remember(error as? ChatGPTError ?? .connection)
        }
    }

    func load(refresh: Bool = false) async {
        await perform {
            if authorized && !usagePaused && (refresh || models.isEmpty) { try await fetchModels() }
        }
    }

    func selectAccount(_ clientID: String) async {
        await perform {
            guard accounts.registrations.contains(where: { $0.clientID == clientID }) else { return }
            stopRequests()
            try save { $0.selectedID = clientID }
            if authorized && !usagePaused { try await fetchModels() }
        }
    }

    func selectModel(_ slug: String) {
        guard !busy, renewal == nil, var account = selected,
              models.contains(where: { $0.slug == slug }) else { return }
        account.preferredModel = slug
        do { try update(account) } catch { message = error.localizedDescription }
    }

    func connect(newAccount: Bool = false, open: @escaping @MainActor @Sendable (URL) -> Bool = { NSWorkspace.shared.open($0) }) async {
        await perform {
            let current = newAccount ? nil : selected
            if accounts.registrations.isEmpty { try save() }
            let signIn = ChatGPTSignIn(clientID: current?.clientID, hostID: accounts.hostID,
                                       requestConsent: current?.grant?.permitsPlan == false,
                                       identityHint: current?.grant?.identity)
            let result = try await authorize(signIn, open: open)
            try Task.checkCancellation()
            var account = current ?? Account(clientID: result.clientID)
            if current == nil {
                guard !accounts.registrations.contains(where: { $0.clientID == result.clientID }) else {
                    throw ChatGPTError.invalidIdentity
                }
                try save {
                    $0.registrations.append(account)
                    if $0.selectedID == nil { $0.selectedID = result.clientID }
                }
            }
            let (grant, identity) = try await service.exchange(result, signIn: signIn)
            guard account.subject == nil || account.subject == identity.subject else {
                throw ChatGPTError.invalidIdentity
            }
            account.grant = grant
            account.subject = identity.subject
            account.email = identity.email
            let firstConnection = grant.permitsPlan && !accounts.showedWelcome
            stopRequests()
            try save { state in
                state.selectedID = account.clientID
                state.registrations = state.registrations.map { $0.clientID == account.clientID ? account : $0 }
                if firstConnection { state.showedWelcome = true }
            }
            showWelcome = firstConnection
            guard authorized else { throw ChatGPTError.planPermission }
            try await fetchModels()
        }
    }

    private func authorize(_ signIn: ChatGPTSignIn, open: @escaping @MainActor @Sendable (URL) -> Bool) async throws -> ChatGPTSignIn.Grant {
        waitingForBrowser = true
        defer {
            browser = nil
            waitingForBrowser = false
        }
        let task = Task { try await ChatGPTCallback(signIn: signIn).authorize(open: open) }
        browser = task
        return try await task.value
    }

    func cancelSignIn() { browser?.cancel() }

    func disconnect() async {
        await perform {
            guard var account = selected else { return }
            stopRequests()
            var confirmed = true
            if let refresh = account.grant?.refresh {
                confirmed = await service.revoke(refresh, clientID: account.clientID)
            }
            account.grant = nil
            try update(account)
            onSignOut?()
            pausedAccounts.remove(account.clientID)
            retryDates[account.clientID] = nil
            if !confirmed {
                message = "Signed out on this Mac. To confirm disconnection, check Login connections in ChatGPT settings."
            }
        }
    }

    private func access() async throws -> String {
        guard var account = selected, let grant = account.grant, let subject = account.subject else {
            throw ChatGPTError.signIn
        }
        guard grant.permitsPlan else { throw ChatGPTError.planPermission }
        if grant.expires.timeIntervalSinceNow > 90 { return grant.access }
        if let renewal { return try await renewal.value.access }
        let task = Task<ChatGPTGrant, Error> {
            do {
                let renewed = try await service.refresh(grant, clientID: account.clientID, subject: subject)
                account.grant = renewed
                try update(account)
                guard renewed.permitsPlan else { throw ChatGPTError.planPermission }
                return renewed
            } catch ChatGPTError.token {
                account.grant = nil
                try update(account)
                throw ChatGPTError.signIn
            }
        }
        renewal = task
        defer { renewal = nil }
        return try await task.value.access
    }

    private func fetchModels() async throws {
        if usagePaused { throw ChatGPTError.usageLimit }
        if let date = retryDates[selectedID], date > Date() { throw ChatGPTError.rateLimited(until: date) }
        let session = sessionID
        let options = try await service.models(token: access())
        try Task.checkCancellation()
        guard sessionID == session, authorized else { throw CancellationError() }
        models = options
    }

    func complete(_ makeRequest: @Sendable (String, String) throws -> URLRequest) async throws -> String {
        try restore()
        if usagePaused { throw ChatGPTError.usageLimit }
        if let until = retryDates[selectedID], until > Date() { throw ChatGPTError.rateLimited(until: until) }
        guard !busy else { throw ChatGPTError.unavailable }
        let session = sessionID
        do {
            if models.isEmpty { try await fetchModels() }
            let token = try await access()
            try Task.checkCancellation()
            guard session == sessionID else { throw CancellationError() }
            guard !busy else { throw ChatGPTError.unavailable }
            let request = try makeRequest(modelID, token)
            let id = UUID()
            let task = Task { try await service.answer(request) }
            requests[id] = task
            defer { requests[id] = nil }
            let answer = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            guard session == sessionID else { throw CancellationError() }
            message = nil
            return answer
        } catch let error as ChatGPTError {
            guard session == sessionID else { throw CancellationError() }
            remember(error)
            throw error
        } catch is URLError {
            try Task.checkCancellation()
            guard session == sessionID else { throw CancellationError() }
            throw ChatGPTError.connection
        }
    }
}
