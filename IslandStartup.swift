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
        let binary = home.appendingPathComponent("Applications/NotchIsland.app/Contents/MacOS/NotchIsland")
        guard job["Label"] as? String == identifier,
              let args = job["ProgramArguments"] as? [String], args == [binary.path],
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
        let binary = home.appendingPathComponent("Applications/NotchIsland.app/Contents/MacOS/NotchIsland")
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

    @MainActor static func handleLaunch() {
        guard route(bundleID: Bundle.main.bundleIdentifier,
                    environment: ProcessInfo.processInfo.environment) == .handoff else { return }
        if startOwner() { exit(0) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "NotchIsland needs its background service"
        alert.informativeText = "In System Settings → General → Login Items & Extensions, allow NotchIsland in the background. Open NotchIsland again. If it isn’t listed, run NotchIsland Setup and choose Install or Update and Restart."
        alert.addButton(withTitle: "Login Items")
        alert.addButton(withTitle: "Close")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
        exit(1)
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
        return tail == expected || tail == ["NotchIsland.app", "Contents", "Helpers"] + expected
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
