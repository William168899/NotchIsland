import AppKit
import CryptoKit
import Network
import Security

enum ChatGPTError: LocalizedError, Equatable {
    case signIn, denied, planPermission, browser, invalidIdentity, token, storage, connection
    case noModels, unsupported, restricted, usageLimit, unavailable, incomplete
    case rateLimited(until: Date?)

    var heading: String {
        switch self {
        case .usageLimit: "ChatGPT plan limit"
        case .rateLimited: "Requests are too close together"
        case .signIn, .token, .planPermission, .denied: "Connect ChatGPT"
        case .connection: "Connection interrupted"
        default: "Check ChatGPT"
        }
    }

    var errorDescription: String? {
        switch self {
        case .signIn: "Open Margin Study Settings and sign in with ChatGPT."
        case .denied: "ChatGPT sign-in was declined. Choose Continue with ChatGPT to try again."
        case .planPermission: "Choose Allow Plan Usage in Margin Study Settings and approve using your plan."
        case .browser: "Couldn’t finish sign-in in your browser. Start again in Margin Study Settings."
        case .invalidIdentity: "The ChatGPT sign-in response couldn’t be verified. Please sign in again."
        case .token: "ChatGPT couldn’t renew this session. Sign in again in Margin Study Settings."
        case .storage: "Couldn’t save or read the ChatGPT connection. Check that your Mac keychain is unlocked."
        case .connection: "Couldn’t reach ChatGPT. Check your connection and try again."
        case .noModels: "ChatGPT didn’t return any available models. Refresh models in Settings."
        case .unsupported: "This request isn’t supported by the selected model. Try another ChatGPT model in Settings."
        case .restricted: "Plan access is unavailable for this account or workspace. Check the account in Settings."
        case .usageLimit: "ChatGPT paused requests for this app. Check your usage, then choose Resume when access returns. Local math still works."
        case .rateLimited(let date): RetryWindow.message(service: "ChatGPT", until: date)
        case .unavailable: "ChatGPT plan usage is temporarily unavailable. Try again later."
        case .incomplete: "ChatGPT stopped before completing the answer. Try the question again."
        }
    }
}

enum RetryWindow {
    // Retry-After permits either seconds or a GMT HTTP date. An absent header
    // gives us no basis for predicting when access will return.
    static func deadline(_ raw: String?, now: Date = Date()) -> Date? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if let seconds = Int(value), (1...31_536_000).contains(seconds) {
            return now.addingTimeInterval(TimeInterval(seconds))
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss 'GMT'"
        guard let date = parser.date(from: value), date > now else { return nil }
        return date
    }

    static func message(service: String, until date: Date?) -> String {
        guard let date else {
            return "\(service) is limiting requests temporarily. Wait a little before asking again. Local math still works."
        }
        let time = date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
        return "\(service) is limiting requests temporarily. Try again after \(time). Local math still works."
    }
}

private extension Data {
    var urlBase64: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(urlBase64 value: String) throws {
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
        guard let decoded = Data(base64Encoded: base64 + padding), decoded.urlBase64 == value else {
            throw ChatGPTError.invalidIdentity
        }
        self = decoded
    }
}

struct ChatGPTSignIn {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let planScope = "chatgpt.tokens.use.direct"
    static let initialClient = "dynamic_agent_client"

    let state = randomValue()
    let nonce = randomValue()
    let verifier = randomValue()
    let clientID: String?
    let hostID: String
    let requestConsent: Bool
    var identityHint: String?

    struct Grant {
        let clientID: String
        let code: String
        let redirect: String
    }

    private static func randomValue() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).urlBase64 }
    }

    static func form(_ values: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return values.sorted { $0.key < $1.key }.map { key, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
    }

    func authorizationURL(redirect: String) throws -> URL {
        var parameters = [
            "client_id": clientID ?? Self.initialClient,
            "ext_agent_host_id": hostID,
            "response_type": "code",
            "redirect_uri": redirect,
            "resource": Self.resource,
            "scope": "openid profile email offline_access resource.invoke \(Self.planScope)",
            "state": state,
            "nonce": nonce,
            "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).urlBase64
        ]
        if clientID == nil {
            parameters["agent_name_hint"] = "Margin Study"
        } else if let identityHint {
            parameters["id_token_hint"] = identityHint
        }
        if requestConsent { parameters["prompt"] = "consent" }
        guard let url = URL(string: "\(Self.issuer)/api/accounts/authorize?\(Self.form(parameters))") else {
            throw ChatGPTError.browser
        }
        return url
    }

    func parseCallback(_ request: String, port: UInt16) throws -> Grant? {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/auth/callback?"),
              hosts.count == 1, hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(port)",
              let query = URLComponents(string: String(parts[1]))?.queryItems else { return nil }
        var values: [String: String] = [:]
        for item in query {
            guard values[item.name] == nil else { return nil }
            values[item.name] = item.value ?? ""
        }
        guard values["state"] == state else { return nil }
        if values["error"] == "access_denied" { throw ChatGPTError.denied }
        guard values["error"] == nil, let code = values["code"], !code.isEmpty,
              let issued = values["client_id"] ?? clientID, !issued.isEmpty, issued != Self.initialClient,
              clientID == nil || issued == clientID else { throw ChatGPTError.browser }
        return Grant(clientID: issued, code: code, redirect: Self.redirect(port))
    }

    static func redirect(_ port: UInt16) -> String { "http://127.0.0.1:\(port)/auth/callback" }
}

@MainActor
final class ChatGPTCallback {
    private let signIn: ChatGPTSignIn
    private var listener: NWListener?
    private var connections: [NWConnection] = []
    private var continuation: CheckedContinuation<ChatGPTSignIn.Grant, Error>?
    private var timeout: Task<Void, Never>?

    init(signIn: ChatGPTSignIn) {
        self.signIn = signIn
    }

    func authorize(open: @escaping @MainActor @Sendable (URL) -> Bool = { NSWorkspace.shared.open($0) }) async throws -> ChatGPTSignIn.Grant {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.requiredInterfaceType = .loopback
        let server = try NWListener(using: parameters)
        listener = server
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                server.stateUpdateHandler = { [weak self] state in
                    MainActor.assumeIsolated {
                        guard let self, self.continuation != nil else { return }
                        switch state {
                        case .ready:
                            guard let port = self.listener?.port?.rawValue,
                                  let url = try? self.signIn.authorizationURL(redirect: ChatGPTSignIn.redirect(port)),
                                  open(url) else {
                                self.finish(.failure(ChatGPTError.browser))
                                return
                            }
                        case .failed, .cancelled:
                            self.finish(.failure(ChatGPTError.browser))
                        default: break
                        }
                    }
                }
                server.newConnectionHandler = { [weak self] connection in
                    MainActor.assumeIsolated {
                        guard let self, self.continuation != nil, self.connections.count < 8 else {
                            connection.cancel()
                            return
                        }
                        self.connections.append(connection)
                        connection.start(queue: .main)
                        self.read(connection, buffered: Data())
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                            self?.close(connection)
                        }
                    }
                }
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(300))
                    if !Task.isCancelled { self?.finish(.failure(ChatGPTError.browser)) }
                }
                server.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func read(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, ended, error in
            MainActor.assumeIsolated {
                guard let self, let port = self.listener?.port?.rawValue else { return }
                guard let data, error == nil, buffered.count + data.count <= 16_384 else {
                    self.close(connection)
                    return
                }
                let request = buffered + data
                guard let end = request.range(of: Data("\r\n\r\n".utf8)) else {
                    if ended { self.close(connection) } else { self.read(connection, buffered: request) }
                    return
                }
                let header = String(decoding: request[..<end.lowerBound], as: UTF8.self)
                do {
                    guard let grant = try self.signIn.parseCallback(header, port: port) else {
                        self.reply(connection, accepted: false)
                        return
                    }
                    self.reply(connection, accepted: true)
                    self.finish(.success(grant))
                } catch {
                    self.reply(connection, accepted: false)
                    self.finish(.failure(error))
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, accepted: Bool) {
        connections.removeAll { $0 === connection }
        let status = accepted ? "200 OK" : "400 Bad Request"
        let text = accepted ? "Return to Margin Study to finish connecting. You can close this tab."
                            : "Sign-in incomplete. Return to Margin Study and try again."
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func close(_ connection: NWConnection) {
        connections.removeAll { $0 === connection }
        connection.cancel()
    }

    private func finish(_ result: Result<ChatGPTSignIn.Grant, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        listener?.cancel()
        listener = nil
        for connection in connections { connection.cancel() }
        connections.removeAll()
        continuation.resume(with: result)
    }
}

struct ChatGPTIdentity {
    let subject: String
    let email: String?

    private struct KeySet: Decodable {
        struct Key: Decodable {
            let kid: String
            let kty: String
            let alg: String?
            let use: String?
            let n: String?
            let e: String?
        }
        let keys: [Key]
    }

    static func verify(_ token: String, keys: Data, clientID: String, nonce: String?) throws -> Self {
        let parts = token.components(separatedBy: ".")
        guard parts.count == 3, token.utf8.count < 32_768,
              let header = try JSONSerialization.jsonObject(with: Data(urlBase64: parts[0])) as? [String: Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              let key = try JSONDecoder().decode(KeySet.self, from: keys).keys.first(where: {
                  $0.kid == kid && $0.kty == "RSA" && ($0.use == nil || $0.use == "sig") &&
                      ($0.alg == nil || $0.alg == "RS256")
              }), let n = key.n, let e = key.e else { throw ChatGPTError.invalidIdentity }
        let modulus = try Data(urlBase64: n)
        let exponent = try Data(urlBase64: e)
        guard (256...1024).contains(modulus.count), (1...8).contains(exponent.count) else {
            throw ChatGPTError.invalidIdentity
        }
        let rsa = der(0x30, der(0x02, modulus) + der(0x02, exponent))
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard let publicKey = SecKeyCreateWithData(rsa as CFData, attributes, nil),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData,
                                    try Data(urlBase64: parts[2]) as CFData, nil),
              let claims = try JSONSerialization.jsonObject(with: Data(urlBase64: parts[1])) as? [String: Any],
              claims["iss"] as? String == ChatGPTSignIn.issuer,
              let expires = claims["exp"] as? Double, expires > Date().timeIntervalSince1970,
              let subject = claims["sub"] as? String, !subject.isEmpty,
              nonce == nil || claims["nonce"] as? String == nonce else {
            throw ChatGPTError.invalidIdentity
        }
        let audiences = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard audiences.contains(clientID),
              (audiences.count == 1 && claims["azp"] == nil) || claims["azp"] as? String == clientID else {
            throw ChatGPTError.invalidIdentity
        }
        return Self(subject: subject, email: claims["email"] as? String)
    }

    private static func der(_ tag: UInt8, _ bytes: Data) -> Data {
        var content = bytes
        if tag == 0x02, let first = content.first, first >= 128 { content.insert(0, at: 0) }
        let count = content.count
        var result = Data([tag])
        if count < 128 {
            result.append(UInt8(count))
        } else if count < 256 {
            result.append(contentsOf: [0x81, UInt8(count)])
        } else {
            result.append(contentsOf: [0x82, UInt8(count >> 8), UInt8(count & 255)])
        }
        return result + content
    }
}
