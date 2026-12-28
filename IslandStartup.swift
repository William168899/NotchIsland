import AppKit
import Security

// Both Mach services belong to the login job. A Finder launch, a login after
// an update, and a reopen from a macOS privacy dialog must have the same owner.
// Finder can use a temporary app URL even for the copy in ~/Applications.
enum IslandStartup {
    static let identifier = "com.local.notchisland"
    enum Route: Equatable { case owner, handoff, development }

    static func route(bundleID: String?, environment: [String: String]) -> Route {
        guard bundleID == identifier else { return .development }
        return environment["NOTCHISLAND_AGENT"] == "1" && environment["NOTCHISLAND_SUITE"] == "1"
            ? .owner : .handoff
    }

    static func validJob(_ job: [String: Any], home: URL) -> Bool {
        let binary = home.appendingPathComponent("Applications/Notcha.app/Contents/MacOS/NotchIsland")
        guard job["Label"] as? String == identifier,
              let args = job["ProgramArguments"] as? [String], args == [binary.path],
              // An explicit Program selects the executable even when argv[0] looks right.
              job["Program"] == nil || job["Program"] as? String == binary.path,
              let environment = job["EnvironmentVariables"] as? [String: String],
              route(bundleID: identifier, environment: environment) == .owner,
              let services = job["MachServices"] as? [String: Bool],
              services[CompanionWire.service] == true, services[StudyLink.service] == true
        else { return false }
        return true
    }

    static func startOwner(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                           run: ([String]) -> Bool = kickstart) -> Bool {
        let job = home.appendingPathComponent("Library/LaunchAgents/\(identifier).plist")
        let binary = home.appendingPathComponent("Applications/Notcha.app/Contents/MacOS/NotchIsland")
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              let data = try? Data(contentsOf: job),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              validJob(plist, home: home) else { return false }
        // No -k. Reopening an already running island preserves its session.
        return run(["kickstart", "gui/\(getuid())/\(identifier)"])
    }

    private static func kickstart(_ arguments: [String]) -> Bool {
        let start = Process()
        start.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        start.arguments = arguments
        start.standardOutput = FileHandle.nullDevice
        start.standardError = FileHandle.nullDevice
        do { try start.run(); start.waitUntilExit() } catch { return false }
        return start.terminationStatus == 0
    }

    // Called only by the validated staged installer. Ask the owner to quit
    // normally first, allowing it to stop its exact embedded helper builds.
    @MainActor static func requestQuitForSetup(home: URL) {
        guard home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path,
              Bundle.main.bundleIdentifier == identifier else { return }
        // The very first update runs while the previous release still owns
        // the NotchIsland.app path. Target only the installed owner.
        let destination = home.appendingPathComponent("Applications/Notcha.app/Contents/MacOS/NotchIsland")
        let binary = FileManager.default.isExecutableFile(atPath: destination.path) ? destination :
            home.appendingPathComponent("Applications/NotchIsland.app/Contents/MacOS/NotchIsland")
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .filter { !$0.isTerminated && $0.processIdentifier != getpid() && StudyLink.matches($0.processIdentifier, executable: binary) }
        for owner in instances { owner.terminate() }
        let deadline = Date().addingTimeInterval(2.5)
        while instances.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    @MainActor static func handleLaunch() {
        guard route(bundleID: Bundle.main.bundleIdentifier,
                    environment: ProcessInfo.processInfo.environment) == .handoff else { return }
        if startOwner() { exit(0) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Notcha needs its background service"
        alert.informativeText = "In System Settings → General → Login Items & Extensions, allow Notcha in the background. Open Notcha again. If it isn’t listed, run Notcha Setup and choose Install or Update and Restart."
        alert.addButton(withTitle: "Login Items")
        alert.addButton(withTitle: "Close")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
        exit(1)
    }
}

// During installation, ask the two services to reply to this process. This
// interface is available only to self-connections and carries no user data.
@objc(NotchStartupPing) protocol StartupPing: NSObjectProtocol {
    func ping(_ reply: @escaping @Sendable (String) -> Void)
}

final class StartupResponder: NSObject, StartupPing {
    let service: String
    init(_ service: String) { self.service = service }
    func ping(_ reply: @escaping @Sendable (String) -> Void) { reply(service) }

    static func accept(_ incoming: NSXPCConnection, service: String) -> Bool {
        guard incoming.processIdentifier == getpid(), incoming.effectiveUserIdentifier == getuid() else { return false }
        incoming.exportedInterface = NSXPCInterface(with: StartupPing.self)
        incoming.exportedObject = StartupResponder(service)
        incoming.resume()
        return true
    }
}

@MainActor final class IslandReadiness {
    private var active = [String: NSXPCConnection]()
    private var timeout: Task<Void, Never>?
    private var generation = UUID()

    static func destination(_ token: String?, home: URL) -> URL? {
        guard let token, let id = UUID(uuidString: token), token == id.uuidString else { return nil }
        let folder = home.appendingPathComponent("Applications/.notchisland." + token, isDirectory: true)
        guard let status = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              status.isDirectory == true, status.isSymbolicLink == false else { return nil }
        return folder.appendingPathComponent("ready")
    }

    func announce(panel: NSPanel) {
        guard let destination = Self.destination(ProcessInfo.processInfo.environment["NOTCHISLAND_READY_ID"],
                                                  home: FileManager.default.homeDirectoryForCurrentUser) else { return }
        check(destination: destination, visible: { [weak panel] in
            guard let panel else { return false }
            return panel.isVisible && panel.contentView != nil && panel.screen != nil
        })
    }

    func check(destination: URL, visible: @escaping @MainActor @Sendable () -> Bool,
               connect: (String) -> NSXPCConnection = { NSXPCConnection(machServiceName: $0) }) {
        cancel()
        let token = generation
        for service in [CompanionWire.service, StudyLink.service] {
            let connection = connect(service)
            active[service] = connection
            connection.remoteObjectInterface = NSXPCInterface(with: StartupPing.self)
            connection.resume()
            guard let probe = connection.remoteObjectProxyWithErrorHandler({ _ in }) as? StartupPing else {
                cancel()
                return
            }
            probe.ping { [weak self] name in
                Task { @MainActor in
                    guard let self, self.generation == token, name == service,
                          let verified = self.active[service], verified.processIdentifier == getpid(),
                          verified.effectiveUserIdentifier == getuid() else { return }
                    self.active.removeValue(forKey: service)?.invalidate()
                    guard self.active.isEmpty else { return }
                    self.cancel()
                    guard visible() else { return }
                    try? Data(String(getpid()).utf8).write(to: destination, options: [.atomic])
                }
            }
        }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.cancel()
        }
    }

    func cancel() {
        generation = UUID()
        timeout?.cancel()
        timeout = nil
        for connection in active.values { connection.invalidate() }
        active.removeAll()
    }
}

// An embedded helper opened by Launch Services may itself be translocated.
// Accept only the signed executable from this installation. A name or bundle
// identifier alone never authorizes a clipboard, study or setup connection.
enum RelocatedHelper {
    static func isCandidate(_ path: String, executable: String, name: String) -> Bool {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard let index = parts.lastIndex(of: "AppTranslocation"),
              parts.count > index + 3, UUID(uuidString: parts[index + 1]) != nil,
              parts[index + 2] == "d" else { return false }
        let tail = Array(parts.dropFirst(index + 3))
        let expected = [name + ".app", "Contents", "MacOS", executable]
        return tail == expected || tail == ["Notcha.app", "Contents", "Helpers"] + expected ||
            tail == ["NotchIsland.app", "Contents", "Helpers"] + expected
    }

    static func matches(_ pid: pid_t, installed: URL, executable: String, name: String) -> Bool {
        guard pid > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              isCandidate(String(cString: path), executable: executable, name: name) else { return false }
        let flags = SecCSFlags(rawValue: 0)
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var live: SecCode?
        var running: SecStaticCode?
        var original: SecStaticCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, flags, &live) == errSecSuccess,
              let live, SecCodeCheckValidity(live, flags, nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, flags, &running) == errSecSuccess, let running,
              SecStaticCodeCreateWithPath(installed as CFURL, flags, &original) == errSecSuccess,
              let original, let expected = signature(original), !expected.isEmpty else { return false }
        return signature(running) == expected
    }

    private static func signature(_ code: SecStaticCode) -> Data? {
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
}
