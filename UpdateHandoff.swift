import AppKit
import Darwin
import Security

// Setup runs as its own Launch Services application. The login job can stop
// and restart without killing the installer. A command-line flag by itself
// never authorizes an install. Require a one-shot file lock owned by the
// installed Notcha process for this exact build and private staging directory.
struct UpdateHandoff: Sendable {
    static let flag = "--notcha-confirmed-update"
    let id: UUID
    let directory: URL
    var setup: URL { directory.appendingPathComponent("Notcha Setup.app") }
    private var receipt: URL { directory.appendingPathComponent("approval") }
    var claimed: URL { directory.appendingPathComponent("claimed") }

    init(id: UUID = UUID(), root: URL = FileManager.default.temporaryDirectory) {
        self.id = id
        directory = root.resolvingSymlinksInPath()
            .appendingPathComponent(".Notcha-Update-\(id.uuidString).noindex", isDirectory: true)
    }

    func create() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    func discard() {
        guard directory.lastPathComponent == ".Notcha-Update-\(id.uuidString).noindex",
              directory.resolvingSymlinksInPath().path == directory.path else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    // Keep this handle open until Setup has accepted the transfer. The OS
    // releases the lock on cancellation, exit or crash, including stale folders.
    func approve(from current: String, to target: String) throws -> FileHandle {
        let fd = open(receipt.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: approval(from: current, to: target))
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(fd, F_SETLK, &lock) == 0 else { throw CocoaError(.fileLocking) }
        return handle
    }

    private func approval(from current: String, to target: String) -> Data {
        Data("\(id.uuidString)\n\(current)\n\(target)\n".utf8)
    }

    static func identity(_ app: URL) -> Data? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let data = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data, !data.isEmpty else { return nil }
        return data
    }

    // Gatekeeper's review belongs to this specific download. Keep its path
    // and quarantine intact, but revoke the one-shot installation request.
    private var review: URL { directory.appendingPathComponent("review") }

    func keepForReview() throws {
        guard setup.resolvingSymlinksInPath().path == setup.path,
              FileManager.default.fileExists(atPath: setup.path)
        else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.moveItem(at: receipt, to: review)
    }

    // Reopening via Finder may drop the arguments. macOS can also replay
    // them. A review marker only selects a prompt, never an install.
    static func manualReview(arguments: [String], bundle: URL, from current: String, to target: String) -> Self? {
        let name = bundle.deletingLastPathComponent().lastPathComponent
        let prefix = ".Notcha-Update-", suffix = ".noindex"
        let token: String
        if arguments.count == 3, arguments[1] == flag {
            token = arguments[2]
        } else if name.hasPrefix(prefix), name.hasSuffix(suffix) {
            token = String(name.dropFirst(prefix.count).dropLast(suffix.count))
        } else { return nil }
        guard let id = UUID(uuidString: token) else { return nil }
        let staged = Self(id: id)
        let expected = staged.approval(from: current, to: target)
        guard staged.setup.resolvingSymlinksInPath().path == staged.setup.path,
              staged.review.resolvingSymlinksInPath().path == staged.review.path,
              let info = try? staged.review.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, info.fileSize == expected.count,
              (try? Data(contentsOf: staged.review)) == expected,
              sameApp(bundle, as: staged.setup) else { return nil }
        return staged
    }

    // Launch Services may run a downloaded app from a read-only
    // AppTranslocation path. Accept only an identical, valid signed bundle.
    static func sameApp(_ launched: URL?, as staged: URL) -> Bool {
        guard let launched else { return false }
        let actual = launched.resolvingSymlinksInPath()
        if actual.path == staged.resolvingSymlinksInPath().path { return true }
        guard actual.pathComponents.contains("AppTranslocation"), actual.lastPathComponent == staged.lastPathComponent
        else { return false }
        guard let expected = identity(staged) else { return false }
        return identity(actual) == expected
    }

    func claim(setupURL: URL, from current: String, to target: String, owner: (pid_t) -> Bool) -> Bool {
        guard Self.sameApp(setupURL, as: setup), setup.resolvingSymlinksInPath().path == setup.path,
              directory.resolvingSymlinksInPath().path == directory.path else { return false }
        let fd = open(receipt.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let expected = approval(from: current, to: target)
        var info = stat()
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_size == expected.count,
              fcntl(fd, F_GETLK, &lock) == 0, lock.l_type == F_WRLCK, lock.l_pid > 0,
              owner(lock.l_pid),
              (try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: expected.count)) == expected
        else { return false }
        do {
            try FileManager.default.moveItem(at: receipt, to: claimed)
            return true
        } catch { return false }
    }

    @MainActor static func accept(arguments: [String], installed: String, target: String,
                                  home: URL, bundle: URL) -> Self? {
        guard arguments.count == 3, arguments[1] == flag, let id = UUID(uuidString: arguments[2]) else { return nil }
        let approved = Self(id: id)
        let player = home.appendingPathComponent("Applications/Notcha.app")
        let accepted = approved.claim(setupURL: bundle, from: installed, to: target) { pid in
            guard let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
                  running.bundleIdentifier == "com.local.notchisland",
                  running.executableURL?.lastPathComponent == "NotchIsland", sameApp(running.bundleURL, as: player)
            else { return false }
            return true
        }
        return accepted ? approved : nil
    }
}
