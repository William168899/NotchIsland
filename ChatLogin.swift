import AppKit
import CryptoKit
import Network
import Security

// OpenAI's native public-client flow. No API key, developer account or relay server.
// https://developers.openai.com/siwc/token-sharing-open-source/sign-in
enum ChatIssue: Error {
    case unavailable, invalidLogin, noPlan, expired, disconnected, keychain, limit, badResponse, noModels, busy, tooLong
    var message: String {
        switch self {
        case .unavailable: return "Couldn’t start sign-in. Try again."
        case .invalidLogin: return "Couldn’t verify this sign-in. Please try again."
        case .noPlan: return "ChatGPT plan access wasn’t granted. Check your account and permissions."
        case .expired: return "Your session expired. Please reconnect."
        case .disconnected: return "Connection interrupted. Please try again."
        case .keychain: return "Can’t access your login in Keychain. Unlock it and try again."
        case .limit: return "Usage limit reached. Check your ChatGPT usage."
        case .badResponse: return "ChatGPT couldn’t finish this reply. Try again."
        case .noModels: return "No supported models available for this account."
        case .tooLong: return "This message is too long. Try a shorter question or reply."
        case .busy: return "ChatGPT is busy. Try again in a moment."
        }
    }
}

private extension Data {
    var url64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(url64: String) {
        let encoded = url64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: encoded + String(repeating: "=", count: (4 - encoded.count % 4) % 4))
    }
}

struct ChatSession: Codable {
    let client: String
    let subject: String
    var access: String
    var refresh: String
    var identity: String
    var expires: Date
    var scope: String
    var allowsPlan: Bool { scope.split(separator: " ").contains("chatgpt.tokens.use.direct") }
}

// Store only this app's own OAuth grant in the user's local Keychain.
enum ChatVault {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.local.notchisland.chat",
         kSecAttrAccount as String: "ChatGPT"]
    }
    static func savedState() -> GuideRow.ChatState {
        // Match by service/account only, without requesting attributes or data.
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess: return .saved
        case errSecItemNotFound: return .signedOut
        default: return .verify
        }
    }
    static func load() throws -> ChatSession? {
        var item: CFTypeRef?
        var request = query
        request[kSecReturnData as String] = true
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw ChatIssue.keychain }
        return try JSONDecoder().decode(ChatSession.self, from: data)
    }

    static func save(_ session: ChatSession) throws {
        let data = try JSONEncoder().encode(session)
        let fields = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "NotchIsland · ChatGPT"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw ChatIssue.keychain }
    }

    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ChatIssue.keychain }
    }
}

final class ChatTransport: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config, delegate: ChatTransport(), delegateQueue: nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    static func check(_ response: URLResponse) throws {
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return
        case 401: throw ChatIssue.expired
        case 403: throw ChatIssue.noPlan
        case 429: throw ChatIssue.limit
        case 500, 502, 503, 504: throw ChatIssue.busy
        default: throw ChatIssue.badResponse
        }
    }
}

struct LoginAttempt {
    let state: String
    let nonce: String
    let verifier: String
    let host: String
    let client: String?
    let hint: String?
    static let resource = "https://api.openai.com/v1"
    static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    init(host: String, client: String?, hint: String?) throws {
        func random() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw ChatIssue.unavailable
            }
            return Data(bytes).url64
        }
        self.host = host
        self.client = client
        self.hint = hint
        state = try random()
        nonce = try random()
        verifier = try random()
    }

    func authorizeURL(redirect: String) -> URL {
        var url = URLComponents(string: "https://auth.openai.com/api/accounts/authorize")!
        var fields = ["response_type": "code", "client_id": client ?? "dynamic_agent_client",
                      "ext_agent_host_id": host, "redirect_uri": redirect, "scope": Self.scope,
                      "resource": Self.resource, "state": state, "nonce": nonce,
                      "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).url64,
                      "code_challenge_method": "S256"]
        if client == nil { fields["agent_name_hint"] = "NotchIsland" }
        else if let hint { fields["id_token_hint"] = hint }
        url.percentEncodedQuery = ChatLogin.form(fields)
        return url.url!
    }

    struct Return {
        let code: String
        let client: String
        let redirect: String
    }

    func parse(_ request: String, port: UInt16) throws -> Return? {
        let lines = request.components(separatedBy: "\r\n")
        let line = lines[0].split(separator: " ")
        guard line.count == 3, line[0] == "GET", line[1].hasPrefix("/auth/callback?"),
              lines.dropFirst().contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port)" }),
              let parts = URLComponents(string: String(line[1])), parts.path == "/auth/callback" else { return nil }
        var fields = [String: String]()
        for item in parts.queryItems ?? [] {
            guard fields[item.name] == nil else { return nil }
            fields[item.name] = item.value ?? ""
        }
        guard fields["state"] == state else { return nil }
        if fields["error"] != nil { throw ChatIssue.noPlan }
        guard let id = fields["client_id"] ?? client, !id.isEmpty, id != "dynamic_agent_client",
              client == nil || client == id, let code = fields["code"], !code.isEmpty else {
            throw ChatIssue.invalidLogin
        }
        return Return(code: code, client: id, redirect: "http://127.0.0.1:\(port)/auth/callback")
    }
}

// One short-lived listener, bound only to this Mac. Ignore unrelated browser
// requests and never echo the code, state or OAuth query to the response.
@MainActor
final class LoginListener {
    let attempt: LoginAttempt
    let listener: NWListener
    private let channel = AsyncThrowingStream<LoginAttempt.Return, Error>.makeStream()
    private var sockets: [ObjectIdentifier: NWConnection] = [:]
    private var opened = false

    init(_ attempt: LoginAttempt) throws {
        self.attempt = attempt
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func authorize(openBrowser: @escaping @MainActor @Sendable (URL) -> Bool = { NSWorkspace.shared.open($0) }) async throws -> LoginAttempt.Return {
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready:
                    guard !self.opened, let port = self.listener.port?.rawValue else { return }
                    self.opened = true
                    let redirect = "http://127.0.0.1:\(port)/auth/callback"
                    if !openBrowser(self.attempt.authorizeURL(redirect: redirect)) {
                        self.channel.continuation.finish(throwing: ChatIssue.unavailable)
                    }
                case .failed: self.channel.continuation.finish(throwing: ChatIssue.unavailable)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] socket in
            MainActor.assumeIsolated {
                guard let self, self.sockets.count < 8 else { socket.cancel(); return }
                let key = ObjectIdentifier(socket)
                self.sockets[key] = socket
                socket.start(queue: .main)
                self.read(socket, buffer: Data())
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    self?.sockets.removeValue(forKey: key)?.cancel()
                }
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(300))
            channel.continuation.finish(throwing: ChatIssue.expired)
        }
        listener.start(queue: .main)
        defer {
            timeout.cancel()
            listener.cancel()
            sockets.values.forEach { $0.cancel() }
            channel.continuation.finish()
        }
        for try await value in channel.stream { return value }
        throw CancellationError()
    }

    private func read(_ socket: NWConnection, buffer: Data) {
        socket.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, done, error in
            MainActor.assumeIsolated {
                let key = ObjectIdentifier(socket)
                guard let self, let port = self.listener.port?.rawValue, let chunk, error == nil,
                      buffer.count + chunk.count <= 32768 else {
                    self?.sockets.removeValue(forKey: key)
                    socket.cancel()
                    return
                }
                let bytes = buffer + chunk
                let request = String(decoding: bytes, as: UTF8.self)
                guard request.contains("\r\n\r\n") else {
                    if !done { self.read(socket, buffer: bytes) } else { socket.cancel() }
                    return
                }
                let result = Result { try self.attempt.parse(request, port: port) }
                let accepted: Bool
                switch result { case .success(.some): accepted = true; default: accepted = false }
                let text = accepted ? "Return to Notcha to finish signing in. You can close this tab." :
                    "No sign-in completed. Return to Notcha."
                let header = "HTTP/1.1 \(accepted ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
                self.sockets.removeValue(forKey: key)
                socket.send(content: Data((header + text).utf8), completion: .contentProcessed { _ in socket.cancel() })
                switch result {
                case .success(let value?): self.channel.continuation.yield(value)
                case .failure(let error): self.channel.continuation.finish(throwing: error)
                default: break
                }
            }
        }
    }
}

enum ChatLogin {
    static let issuer = "https://auth.openai.com"
    static let settings = URL(string: "https://chatgpt.com/settings/usage")!
    private static var defaults: UserDefaults { MusicPlayer.preferences }
    static var client: String? { defaults.string(forKey: "chat.client") }

    static func form(_ values: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return values.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    private struct Tokens: Decodable {
        let access_token: String
        let expires_in: Double
        let id_token: String?
        let refresh_token: String?
        let scope: String?
    }

    private static func request(_ endpoint: String, _ values: [String: String]) -> URLRequest {
        var req = URLRequest(url: URL(string: issuer + "/api/accounts/oauth/" + endpoint)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(form(values).utf8)
        req.timeoutInterval = 20
        return req
    }

    private static func exchange(_ values: [String: String]) async throws -> Tokens {
        let (data, response) = try await ChatTransport.session.data(for: request("token", values))
        if (response as? HTTPURLResponse)?.statusCode == 400 { throw ChatIssue.expired }
        try ChatTransport.check(response)
        let tokens = try JSONDecoder().decode(Tokens.self, from: data)
        guard !tokens.access_token.isEmpty, tokens.expires_in > 0 else { throw ChatIssue.invalidLogin }
        return tokens
    }

    // Convert the issuer's JWK public components to the PKCS#1 format expected by Security.
    private static func rsaKey(_ jwk: [String: Any]) throws -> SecKey {
        func der(_ tag: UInt8, _ value: Data) -> Data {
            let count = value.count
            let length: [UInt8] = count < 128 ? [UInt8(count)] :
                count < 256 ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 255)]
            return Data([tag] + length) + value
        }
        func integer(_ key: String) throws -> Data {
            guard let field = jwk[key] as? String, let value = Data(url64: field),
                  let first = value.first, value.count <= 1024 else { throw ChatIssue.invalidLogin }
            return der(2, first >= 128 ? Data([0]) + value : value)
        }
        let data = try der(0x30, integer("n") + integer("e"))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let key = SecKeyCreateWithData(data as CFData, attributes, nil) else { throw ChatIssue.invalidLogin }
        return key
    }

    static func verify(_ token: String, jwks: Data, client: String, nonce: String?) throws -> String {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = Data(url64: parts[0]), let body = Data(url64: parts[1]),
              let signature = Data(url64: parts[2]),
              let header = try JSONSerialization.jsonObject(with: head) as? [String: Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              let published = try JSONSerialization.jsonObject(with: jwks) as? [String: Any],
              let keys = published["keys"] as? [[String: Any]],
              let jwk = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              SecKeyVerifySignature(try rsaKey(jwk), .rsaSignatureMessagePKCS1v15SHA256,
                                    Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              claims["iss"] as? String == issuer,
              let exp = claims["exp"] as? Double, exp > Date().timeIntervalSince1970,
              let sub = claims["sub"] as? String, !sub.isEmpty,
              nonce == nil || claims["nonce"] as? String == nonce else { throw ChatIssue.invalidLogin }
        let audience = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard audience.contains(client), (audience.count == 1 && claims["azp"] == nil) ||
                claims["azp"] as? String == client else { throw ChatIssue.invalidLogin }
        return sub
    }

    private static func subject(_ token: String, client: String, nonce: String?) async throws -> String {
        let (keys, response) = try await ChatTransport.session.data(from: URL(string: issuer + "/.well-known/jwks.json")!)
        try ChatTransport.check(response)
        return try verify(token, jwks: keys, client: client, nonce: nonce)
    }

    @MainActor static func connect(previous: ChatSession?, newAccount: Bool) async throws -> ChatSession {
        let host = defaults.string(forKey: "chat.host") ?? "urn:uuid:" + UUID().uuidString.lowercased()
        defaults.set(host, forKey: "chat.host")
        let registered = newAccount ? nil : previous?.client ?? client
        let attempt = try LoginAttempt(host: host, client: registered, hint: newAccount ? nil : previous?.identity)
        let result = try await LoginListener(attempt).authorize()
        try Task.checkCancellation()
        let tokens = try await exchange(["client_id": result.client, "code": result.code,
            "grant_type": "authorization_code", "redirect_uri": result.redirect,
            "resource": LoginAttempt.resource, "code_verifier": attempt.verifier])
        guard let identity = tokens.id_token, let refresh = tokens.refresh_token, !refresh.isEmpty,
              let scope = tokens.scope else { throw ChatIssue.invalidLogin }
        let sub = try await subject(identity, client: result.client, nonce: attempt.nonce)
        let fingerprint = Data(SHA256.hash(data: Data(sub.utf8))).url64
        if registered != nil {
            if let previous, sub != previous.subject { throw ChatIssue.invalidLogin }
            if let prior = defaults.string(forKey: "chat.subject"), prior != fingerprint { throw ChatIssue.invalidLogin }
        }
        let session = ChatSession(client: result.client, subject: sub, access: tokens.access_token,
                                  refresh: refresh, identity: identity, expires: Date().addingTimeInterval(tokens.expires_in),
                                  scope: scope)
        guard session.allowsPlan else { throw ChatIssue.noPlan }
        try Task.checkCancellation()
        try ChatVault.save(session)
        defaults.set(result.client, forKey: "chat.client")
        defaults.set(fingerprint, forKey: "chat.subject")
        return session
    }

    static func renew(_ session: ChatSession) async throws -> ChatSession {
        let tokens = try await exchange(["grant_type": "refresh_token", "client_id": session.client,
                                        "refresh_token": session.refresh, "resource": LoginAttempt.resource])
        var next = session
        if let id = tokens.id_token {
            guard try await subject(id, client: session.client, nonce: nil) == session.subject else {
                throw ChatIssue.invalidLogin
            }
            next.identity = id
        }
        next.access = tokens.access_token
        next.refresh = tokens.refresh_token ?? session.refresh
        next.scope = tokens.scope ?? session.scope
        next.expires = Date().addingTimeInterval(tokens.expires_in)
        guard next.allowsPlan else { throw ChatIssue.noPlan }
        try Task.checkCancellation()
        try ChatVault.save(next)
        return next
    }

    static func revoke(_ session: ChatSession) async -> Bool {
        let req = request("revoke", ["client_id": session.client, "token": session.refresh,
                                      "token_type_hint": "refresh_token"])
        for pass in 0...1 {
            if let (_, response) = try? await ChatTransport.session.data(for: req),
               (response as? HTTPURLResponse)?.statusCode == 200 { return true }
            if pass == 0 { try? await Task.sleep(for: .seconds(1)) }
        }
        return false
    }
}
