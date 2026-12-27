import Foundation

struct ChatGPTModel: Decodable, Identifiable {
    let slug: String
    private let name: String?
    let visibility: String?
    var id: String { slug }
    var displayName: String {
        guard let name, !name.isEmpty else { return slug }
        return name
    }

    enum CodingKeys: String, CodingKey {
        case slug, visibility
        case name = "display_name"
    }
}

struct ChatGPTGrant: Codable {
    let access: String
    let refresh: String?
    let identity: String
    let expires: Date
    let scopes: [String]

    var permitsPlan: Bool { scopes.contains(ChatGPTSignIn.planScope) }
}

struct ChatGPTService {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: PracticeProvider.NoRedirects(), delegateQueue: nil)
    }

    func exchange(_ grant: ChatGPTSignIn.Grant, signIn: ChatGPTSignIn) async throws -> (ChatGPTGrant, ChatGPTIdentity) {
        let parameters = [
            "grant_type": "authorization_code", "code": grant.code, "redirect_uri": grant.redirect,
            "client_id": grant.clientID, "resource": ChatGPTSignIn.resource, "code_verifier": signIn.verifier
        ]
        let tokens = try await tokenRequest(parameters, previous: nil)
        let identity = try await verify(tokens.identity, clientID: grant.clientID, nonce: signIn.nonce)
        return (tokens, identity)
    }

    func refresh(_ grant: ChatGPTGrant, clientID: String, subject: String) async throws -> ChatGPTGrant {
        guard let refresh = grant.refresh else { throw ChatGPTError.token }
        let parameters = [
            "grant_type": "refresh_token", "refresh_token": refresh,
            "client_id": clientID, "resource": ChatGPTSignIn.resource
        ]
        let tokens = try await tokenRequest(parameters, previous: grant)
        if tokens.identity != grant.identity {
            let identity = try await verify(tokens.identity, clientID: clientID, nonce: nil)
            guard identity.subject == subject else { throw ChatGPTError.invalidIdentity }
        }
        return tokens
    }

    private func verify(_ token: String, clientID: String, nonce: String?) async throws -> ChatGPTIdentity {
        let url = URL(string: "\(ChatGPTSignIn.issuer)/.well-known/jwks.json")!
        let keys = try await data(for: URLRequest(url: url, timeoutInterval: 20))
        do {
            return try ChatGPTIdentity.verify(token, keys: keys, clientID: clientID, nonce: nonce)
        } catch {
            throw ChatGPTError.invalidIdentity
        }
    }

    func revoke(_ refresh: String, clientID: String) async -> Bool {
        let request = formRequest("revoke", parameters: [
            "token": refresh, "token_type_hint": "refresh_token", "client_id": clientID
        ])
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(900)) }
            if let (_, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse {
                if http.statusCode == 200 { return true }
                if http.statusCode < 500 { return false }
            }
        }
        return false
    }

    private func formRequest(_ action: String, parameters: [String: String]) -> URLRequest {
        let url = URL(string: "\(ChatGPTSignIn.issuer)/api/accounts/oauth/\(action)")!
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(ChatGPTSignIn.form(parameters).utf8)
        return request
    }

    private func tokenRequest(_ parameters: [String: String], previous: ChatGPTGrant?) async throws -> ChatGPTGrant {
        struct Tokens: Decodable {
            let access_token: String?
            let refresh_token: String?
            let id_token: String?
            let token_type: String?
            let expires_in: Double?
            let scope: String?
        }
        let data = try await data(for: formRequest("token", parameters: parameters))
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: data),
              let identity = tokens.id_token ?? previous?.identity, !identity.isEmpty,
              let lifetime = tokens.expires_in, lifetime > 0,
              tokens.token_type?.lowercased() == "bearer" else { throw ChatGPTError.token }
        let scopes = tokens.scope?.split(separator: " ").map(String.init) ?? previous?.scopes ?? []
        let access = tokens.access_token ?? ""
        if scopes.contains(ChatGPTSignIn.planScope) && access.isEmpty { throw ChatGPTError.token }
        return ChatGPTGrant(access: access, refresh: tokens.refresh_token ?? previous?.refresh,
                            identity: identity, expires: Date().addingTimeInterval(lifetime), scopes: scopes)
    }

    func models(token: String) async throws -> [ChatGPTModel] {
        struct Catalog: Decodable { let models: [ChatGPTModel] }
        var request = URLRequest(url: URL(string: "\(ChatGPTSignIn.resource)/models")!, timeoutInterval: 25)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await data(for: request)
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { throw ChatGPTError.noModels }
        var seen = Set<String>()
        let options = catalog.models.filter {
            $0.visibility == "list" && !$0.slug.isEmpty && seen.insert($0.slug).inserted
        }
        guard !options.isEmpty else { throw ChatGPTError.noModels }
        return options
    }

    private func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatGPTError.connection }
        guard (200...299).contains(http.statusCode) else {
            throw Self.failure(data, status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        return data
    }

    func answer(_ request: URLRequest) async throws -> String {
        let (stream, response) = try await session.bytes(for: request)
        defer { stream.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw ChatGPTError.connection }
        guard (200...299).contains(http.statusCode) else {
            var data = Data()
            for try await byte in stream.prefix(65_536) { data.append(byte) }
            throw Self.failure(data, status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        }
        var events = AnswerStream()
        for try await line in stream.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            if let answer = try events.consume(Data(payload.utf8)) { return answer }
        }
        throw ChatGPTError.incomplete
    }

    struct AnswerStream {
        private var text = ""
        private var refused = false

        mutating func consume(_ data: Data) throws -> String? {
            guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = event["type"] as? String else { throw ChatGPTError.incomplete }
            switch type {
            case "response.output_text.delta":
                guard let delta = event["delta"] as? String, text.utf8.count + delta.utf8.count <= 25_000 else {
                    throw ChatGPTError.incomplete
                }
                text.append(delta)
            case "response.refusal.delta", "response.refusal.done":
                refused = true
            case "response.completed":
                guard let response = event["response"] as? [String: Any] else { throw ChatGPTError.incomplete }
                return try PracticeProvider.decodeOpenAI(JSONSerialization.data(withJSONObject: response),
                                                         status: 200, retryAfter: nil,
                                                         streamedText: refused ? nil : text)
            case "response.failed", "error":
                throw ChatGPTService.failure(data, status: 0)
            case "response.incomplete", "response.cancelled":
                throw ChatGPTError.incomplete
            default:
                break
            }
            return nil
        }
    }

    static func failure(_ data: Data, status: Int, retryAfter: String? = nil) -> ChatGPTError {
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let response = object?["response"] as? [String: Any] ?? object
        let failure = response?["error"] as? [String: Any] ?? response
        let code = failure?["code"] as? String ?? response?["error"] as? String ?? failure?["type"] as? String
        switch code {
        case "subscription_sharing_usage_limit_exceeded", "usage_limit_exceeded", "insufficient_quota": return .usageLimit
        case "rate_limit_exceeded", "rate_limit_error": return .rateLimited(until: RetryWindow.deadline(retryAfter))
        case "subscription_sharing_user_not_eligible", "subscription_sharing_route_not_supported": return .restricted
        case "subscription_sharing_unsupported_capability", "model_not_found": return .unsupported
        case "subscription_sharing_user_unavailable", "subscription_sharing_usage_unavailable": return .unavailable
        case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context": return .restricted
        case "subscription_sharing_invalid_user": return .signIn
        case "access_denied": return .denied
        case "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
             "refresh_token_invalidated", "refresh_token_reused": return .token
        default:
            switch status {
            case 429: return .rateLimited(until: RetryWindow.deadline(retryAfter))
            case 401: return .signIn
            case 403: return .restricted
            case 400, 404: return .unsupported
            default: return .unavailable
            }
        }
    }
}
