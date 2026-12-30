import AppKit
import Security
import CoreServices

// MARK: - Stable GitHub releases

struct IslandVersion: Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ text: String) {
        let value = text.hasPrefix("v") ? text.dropFirst() : text[...]
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({
            (1...8).contains($0.count) && $0.utf8.allSatisfy { (48...57).contains($0) } &&
                ($0.count == 1 || $0.first != "0")
        }), let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        major = a; minor = b; patch = c
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

struct IslandRelease: Decodable, Sendable {
    let assets: [ReleaseAsset]?
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    static let endpoint = URL(string: "https://api.github.com/repos/William168899/Notcha/releases/latest")!

    static func newer(_ tag: String, than installed: String) -> Bool {
        guard let version = IslandVersion(tag), let local = IslandVersion(installed) else { return false }
        return version > local
    }

    static func latest(installed: String, session: URLSession) async throws -> Self? {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Notcha", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == endpoint, data.count <= 2_000_000 else { throw URLError(.badServerResponse) }
        let release = try JSONDecoder().decode(Self.self, from: data)
        guard !release.draft, !release.prerelease, IslandVersion(release.tag_name) != nil,
              IslandVersion(installed) != nil else { throw URLError(.cannotParseResponse) }
        return newer(release.tag_name, than: installed) ? release : nil
    }
}

enum UpdateFailure: LocalizedError {
    case missing, integrity, incompatible, owner, handoff, timeout

    var errorDescription: String? {
        switch self {
        case .missing: return "This release doesn’t have a complete signed installer yet. Try again later."
        case .integrity: return "Notcha couldn’t verify this download. Your installed copy is unchanged."
        case .incompatible: return "This update requires a newer macOS version or a different app signing identity."
        case .owner: return "Open your installed copy from Applications to update. If it needs repair, use Notcha Setup."
        case .handoff: return "Setup couldn’t start the update. Your installed copy is unchanged."
        case .timeout: return "Setup didn’t respond. Close any other Notcha Setup windows and try again."
        }
    }
}

struct ReleaseAsset: Decodable, Sendable {
    let name: String
    let size: Int
    let state: String
    let browser_download_url: String
    let digest: String?
}

struct UpdatePackage: Sendable {
    struct Asset: Sendable {
        let url: URL
        let size: Int
        let digest: String
    }
    let version: String
    let archive: Asset
    let signature: Asset

    init(release: IslandRelease, installed: String) throws {
        let tag = release.tag_name
        guard !release.draft, !release.prerelease, IslandRelease.newer(tag, than: installed) else {
            throw UpdateFailure.integrity
        }
        version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        func asset(_ name: String, maximum: Int) throws -> Asset {
            let candidates = (release.assets ?? []).filter { $0.name == name }
            guard candidates.count == 1, let value = candidates.first, value.state == "uploaded",
                  let digest = value.digest else { throw UpdateFailure.missing }
            let expected = "https://github.com/William168899/Notcha/releases/download/\(tag)/\(name)"
            guard value.browser_download_url == expected, let url = URL(string: expected),
                  (1...maximum).contains(value.size), digest.count == 71, digest.hasPrefix("sha256:"),
                  digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw UpdateFailure.integrity }
            return Asset(url: url, size: value.size, digest: String(digest.dropFirst(7)).lowercased())
        }
        archive = try asset(UpdateTrust.archive, maximum: 80 * 1024 * 1024)
        signature = try asset(UpdateTrust.signature, maximum: 128)
    }

    // Never resolve an arbitrary link in a release description. GitHub serves
    // public binary downloads through a short-lived redirect to its asset CDN.
    static func permitted(_ url: URL, original: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, url.fragment == nil else { return false }
        return url == original || ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host)
    }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 150
        return URLSession(configuration: config)
    }

    private final class AssetRedirect: NSObject, URLSessionTaskDelegate {
        let original: URL
        init(_ original: URL) { self.original = original }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard let url = request.url, UpdatePackage.permitted(url, original: original) else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private func download(_ asset: Asset, session: URLSession,
                          progress: @Sendable (Double) async -> Void) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: asset.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Notcha", forHTTPHeaderField: "User-Agent")
        let (stream, response) = try await session.bytes(for: request, delegate: AssetRedirect(asset.url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let url = http.url, Self.permitted(url, original: asset.url),
              http.expectedContentLength == -1 || http.expectedContentLength == asset.size else {
            throw UpdateFailure.integrity
        }
        var bytes = Data()
        bytes.reserveCapacity(asset.size)
        for try await byte in stream {
            guard bytes.count < asset.size else { throw UpdateFailure.integrity }
            bytes.append(byte)
            if bytes.count % 131_072 == 0 {
                try Task.checkCancellation()
                await progress(Double(bytes.count) / Double(asset.size))
            }
        }
        try Task.checkCancellation()
        guard bytes.count == asset.size, UpdateTrust.digest(bytes) == asset.digest else { throw UpdateFailure.integrity }
        return bytes
    }

    func verifiedBytes(session: URLSession, publicKey: String = UpdateTrust.publicKey,
                       progress: @Sendable (Double) async -> Void) async throws -> Data {
        // Authenticate the expected archive hash *before* downloading the ZIP.
        let signed = try await download(signature, session: session) { _ in }
        guard UpdateTrust.verify(signature: signed, version: version, digest: archive.digest, key: publicKey)
        else { throw UpdateFailure.integrity }
        return try await download(archive, session: session, progress: progress)
    }

    func prepare(current: URL, session: URLSession,
                 progress: @Sendable (Double) async -> Void) async throws -> UpdateHandoff {
        let bytes = try await verifiedBytes(session: session, progress: progress)
        try Task.checkCancellation()
        await progress(1)
        return try Self.stage(verified: bytes, version: version, current: current, source: archive.url)
    }

    // Only the authenticated archive reaches the extractor. Keep it away from
    // Applications until Setup has rechecked the installed version under lock.
    static func stage(verified bytes: Data, version: String, current: URL, source: URL) throws -> UpdateHandoff {
        let handoff = UpdateHandoff()
        try handoff.create()
        do {
            let zip = handoff.directory.appendingPathComponent(UpdateTrust.archive)
            try bytes.write(to: zip, options: .withoutOverwriting)
            // Keep web origin information for normal macOS Gatekeeper checks,
            // including when URLSession delivered data rather than a file.
            func markDownload(_ file: URL) throws {
                var destination = file
                var values = URLResourceValues()
                values.quarantineProperties = [
                    kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
                    kLSQuarantineDataURLKey as String: source,
                    kLSQuarantineAgentNameKey as String: "Notcha"
                ]
                try destination.setResourceValues(values)
            }
            try markDownload(zip)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            task.arguments = ["-x", "-k", zip.path, handoff.directory.path]
            task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw UpdateFailure.integrity }
            try FileManager.default.removeItem(at: zip)
            try Task.checkCancellation()
            try validate(setup: handoff.setup, version: version, current: current)
            if try handoff.setup.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties == nil {
                try markDownload(handoff.setup)
            }
            try Task.checkCancellation()
            return handoff
        } catch {
            handoff.discard()
            throw error
        }
    }

    static func validate(setup: URL, version: String, current: URL) throws {
        let fm = FileManager.default
        let player = setup.appendingPathComponent("Contents/Helpers/Notcha.app")
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        func check(_ url: URL, _ identifier: String, _ executable: String, old: URL?, matchVersion: Bool) throws {
            let binary = url.appendingPathComponent("Contents/MacOS/" + executable)
            let infoURL = url.appendingPathComponent("Contents/Info.plist")
            var code: SecStaticCode?
            guard infoURL.resolvingSymlinksInPath().path == infoURL.path,
                  binary.resolvingSymlinksInPath().path == binary.path,
                  fm.isExecutableFile(atPath: binary.path),
                  let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), format: nil) as? [String: Any],
                  info["CFBundleIdentifier"] as? String == identifier, info["CFBundlePackageType"] as? String == "APPL",
                  info["CFBundleExecutable"] as? String == executable,
                  !matchVersion || (info["CFBundleShortVersionString"] as? String == version && info["CFBundleVersion"] as? String == version),
                  SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw UpdateFailure.integrity }
            if let min = info["LSMinimumSystemVersion"] as? String {
                guard let target = IslandVersion(min.split(separator: ".").count == 2 ? min + ".0" : min),
                      ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: target.major, minorVersion: target.minor,
                                                                            patchVersion: target.patch)) else { throw UpdateFailure.incompatible }
            }
            if let old {
                // A Developer ID installation may only update to the same
                // signing identity. Reject a downgrade to ad-hoc signatures.
                var prior: SecStaticCode?
                var description: CFDictionary?
                guard SecStaticCodeCreateWithPath(old as CFURL, [], &prior) == errSecSuccess, let prior,
                      SecCodeCopySigningInformation(prior, SecCSFlags(rawValue: kSecCSSigningInformation), &description) == errSecSuccess
                else { throw UpdateFailure.owner }
                if (description as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] is String {
                    var requirement: SecRequirement?
                    guard SecCodeCopyDesignatedRequirement(prior, [], &requirement) == errSecSuccess, let requirement,
                          SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw UpdateFailure.incompatible }
                }
            }
        }
        try check(setup, "com.local.notchisland.setup", "Setup", old: nil, matchVersion: true)
        try check(player, "com.local.notchisland", "NotchIsland", old: current, matchVersion: true)
        for (folder, identifier, binary) in [("Clipboard History", "com.local.clipboardhistory", "ClipboardHistory"),
                                             ("Margin Study", "com.local.marginstudy", "MarginStudy"),
                                             ("SnapPaste", "local.snappaste", "SnapPaste")] {
            let relative = "Contents/Helpers/\(folder).app"
            try check(player.appendingPathComponent(relative), identifier, binary,
                      old: current.appendingPathComponent(relative), matchVersion: false)
        }
    }
}
