import Foundation
import CryptoKit

// A private URLProtocol and ephemeral signer exercise the production network
// path. No GitHub account, actual releases, real jobs or release keys involved.
private final class UpdateServer: URLProtocol {
    static let key = P256.Signing.PrivateKey()
    static let archive = Data(repeating: 0x58, count: 280_000)
    static let signature = try! key.signature(for: UpdateTrust.message(version: "2.0.6",
                                               digest: UpdateTrust.digest(archive))).derRepresentation
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "github.com")
        precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "Authorization") == nil)
        let mode = request.value(forHTTPHeaderField: "Fixture")
        var body = url.lastPathComponent == UpdateTrust.signature ? Self.signature : Self.archive
        if url.lastPathComponent == UpdateTrust.archive {
            if mode == "damaged" { body[27] ^= 1 }
            if mode == "short" { body.removeLast() }
            if mode == "oversized" { body.append(33) }
            if mode == "bad-key" { preconditionFailure("Never request the installer after a bad signature") }
        }
        let response = HTTPURLResponse(url: url, statusCode: mode == "unavailable" ? 503 : 200,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct UpdateChecks {
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count == 5 && args[1] == "--claim" {
            let handoff = UpdateHandoff(id: UUID(uuidString: args[2])!)
            let result = handoff.claim(setupURL: handoff.setup, from: args[3], to: "2.0.6") { $0 == pid_t(args[4]) }
            exit(result ? 0 : 2)
        }
        if args.count == 4 && args[1] == "--package" {
            try validateBundle(zip: URL(fileURLWithPath: args[2]), version: args[3])
            return
        }
        try await checkDownload()
        try checkTransfer()
    }

    private static func validateBundle(zip: URL, version: String) throws {
        let bytes = try Data(contentsOf: zip)
        let trusted = UpdateHandoff()
        try trusted.create()
        defer { trusted.discard() }
        let extract = Process()
        extract.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        extract.arguments = ["-x", "-k", zip.path, trusted.directory.path]
        try extract.run()
        extract.waitUntilExit()
        precondition(extract.terminationStatus == 0)
        let current = trusted.setup.appendingPathComponent("Contents/Helpers/Notcha.app")
        let handoff = try UpdatePackage.stage(verified: bytes, version: version, current: current,
                                              source: URL(string: "https://github.com/William168899/Notcha/")!)
        defer { handoff.discard() }
        let origin = try handoff.setup.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
        precondition(origin != nil)
        // A blocked launch leaves this quarantined copy available for review,
        // while the original request must no longer authorize installation.
        let initialIdentity = UpdateHandoff.identity(handoff.setup)
        let old = "1.0.0"
        let receipt = try handoff.approve(from: old, to: version)
        defer { try? receipt.close() }
        let replay = ["Setup", UpdateHandoff.flag, handoff.id.uuidString]
        func manual(_ args: [String], _ prior: String) -> UUID? {
            UpdateHandoff.manualReview(arguments: args, bundle: handoff.setup, from: prior, to: version)?.id
        }
        precondition(initialIdentity != nil && manual(replay, old) == nil)
        try handoff.keepForReview()
        let retainedOrigin = try handoff.setup.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
        precondition(retainedOrigin != nil && UpdateHandoff.identity(handoff.setup) == initialIdentity)
        precondition(manual(["Setup"], old) == handoff.id && manual(replay, old) == handoff.id)
        precondition(manual(replay, "1.0.1") == nil)
        precondition(!handoff.claim(setupURL: handoff.setup, from: old, to: version) { _ in true })
        precondition(!FileManager.default.fileExists(atPath: handoff.directory.appendingPathComponent("approval").path))
        print("PASS blocked launch preserves Setup, identity and quarantine, revokes approval and requires manual review")
        precondition((try? UpdatePackage.validate(setup: handoff.setup, version: "0.0.0", current: current)) == nil)
        let path = handoff.setup.appendingPathComponent("Contents/Helpers/Notcha.app/Contents/Resources/Notcha.icns")
        try Data("changed".utf8).write(to: path)
        precondition(UpdateHandoff.identity(handoff.setup) == nil)
        precondition((try? UpdatePackage.validate(setup: handoff.setup, version: version, current: current)) == nil)
        print("PASS extracted Setup, player and helper identities and signatures, wrong version and modified resource")
    }

    private static func checkDownload() async throws {
        let tag = "v2.0.6"
        let location = "https://github.com/William168899/Notcha/releases/download/\(tag)/"
        func asset(_ name: String, _ bytes: Data, size: Int? = nil, url: String? = nil) -> ReleaseAsset {
            ReleaseAsset(name: name, size: size ?? bytes.count, state: "uploaded", browser_download_url: url ?? location + name,
                         digest: "sha256:" + UpdateTrust.digest(bytes))
        }
        let zip = asset(UpdateTrust.archive, UpdateServer.archive)
        let sig = asset(UpdateTrust.signature, UpdateServer.signature)
        func package(_ list: [ReleaseAsset], old: String = "2.0.5", draft: Bool = false, beta: Bool = false) throws -> UpdatePackage {
            let release = IslandRelease(assets: list, tag_name: tag, draft: draft, prerelease: beta)
            return try UpdatePackage(release: release, installed: old)
        }
        let plan = try package([zip, sig])
        precondition(plan.version == "2.0.6")
        for files in [[zip], [zip, zip, sig], [zip, sig, sig],
                      [asset(UpdateTrust.archive, Data(), size: 999_999_999), sig],
                      [asset(UpdateTrust.archive, Data([0]), url: "https://example.com/Notcha-Setup.zip"), sig]] {
            precondition((try? package(files)) == nil)
        }
        precondition((try? package([zip, sig], draft: true)) == nil)
        precondition((try? package([zip, sig], beta: true)) == nil)
        for old in ["2.0.6", "3.1.0", "bad"] { precondition((try? package([zip, sig], old: old)) == nil) }
        for url in ["http://release-assets.githubusercontent.com/1", "https://github.com/other/repo",
                    "https://objects.githubusercontent.com.example.com/1", "https://u@objects.githubusercontent.com/1"] {
            precondition(!UpdatePackage.permitted(URL(string: url)!, original: plan.archive.url))
        }
        precondition(UpdatePackage.permitted(URL(string: "https://release-assets.githubusercontent.com/1")!, original: plan.archive.url))
        let signer = UpdateServer.key.publicKey.x963Representation.base64EncodedString()
        precondition(!UpdateTrust.verify(signature: UpdateServer.signature, version: "2.0.7", digest: plan.archive.digest, key: signer))
        for mode in ["ok", "damaged", "short", "oversized", "bad-key", "unavailable", "cancelled"] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [UpdateServer.self]
            configuration.httpAdditionalHeaders = ["Fixture": mode]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let task = Task {
                try await plan.verifiedBytes(session: session, publicKey: mode == "bad-key" ? UpdateTrust.publicKey : signer) {
                    fraction in
                    precondition(fraction > 0 && fraction <= 1)
                    if mode == "cancelled" { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do {
                let bytes = try await task.value
                precondition(mode == "ok" && bytes == UpdateServer.archive, "Accepted \(mode) download")
            } catch {
                precondition(mode != "ok", "Rejected correct download \(error)")
            }
        }
        print("PASS signed update, cancellation, damaged/truncated/oversized download, bad key, changed tag, redirect, rollback and missing assets")
    }

    private static func checkTransfer() throws {
        let handoff = UpdateHandoff()
        try handoff.create()
        defer { handoff.discard() }
        let handle = try handoff.approve(from: "2.0.5", to: "2.0.6")
        defer { try? handle.close() }
        func attempt(_ current: String, _ pid: pid_t) throws -> Bool {
            let task = Process()
            task.executableURL = Bundle.main.executableURL!
            task.arguments = ["--claim", handoff.id.uuidString, current, String(pid)]
            try task.run()
            task.waitUntilExit()
            precondition([0, 2].contains(task.terminationStatus))
            return task.terminationStatus == 0
        }
        let wrongVersion = try attempt("2.0.4", getpid())
        let wrongProcess = try attempt("2.0.5", 0)
        let matching = try attempt("2.0.5", getpid())
        let replay = try attempt("2.0.5", getpid())
        precondition(!wrongVersion && !wrongProcess && matching && !replay)
        print("PASS one-use update confirmation between processes, wrong owner, version race and replay")
    }
}
