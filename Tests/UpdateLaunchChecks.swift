import AppKit

// Launch a disposable, independently named application through Launch Services.
// It can only claim a test receipt. It has no installer, job or helper payload.
@MainActor private final class Receiver: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        guard args.count == 3, args[1] == UpdateHandoff.flag, let token = UUID(uuidString: args[2]) else { exit(2) }
        let transfer = UpdateHandoff(id: token)
        guard let sender = Bundle.main.object(forInfoDictionaryKey: "TestSender") as? NSNumber,
              transfer.claim(setupURL: Bundle.main.bundleURL, from: "1.0.0", to: "1.0.1", owner: { $0 == sender.int32Value })
        else { exit(3) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
    }
}

@main struct UpdateLaunchChecks {
    @MainActor static func main() async throws {
        if CommandLine.arguments.count > 1 {
            let receiver = Receiver()
            let app = NSApplication.shared
            app.delegate = receiver
            app.setActivationPolicy(.prohibited)
            withExtendedLifetime(receiver) { app.run() }
            return
        }
        let transfer = UpdateHandoff()
        try transfer.create()
        defer { transfer.discard() }
        let binary = transfer.setup.appendingPathComponent("Contents/MacOS/ReceiptTest")
        let identifier = "org.example.NotchaReceiptTest." + transfer.id.uuidString
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Bundle.main.executableURL!, to: binary)
        let info: [String: Any] = [
            "CFBundleName": "Notcha Update Check", "CFBundleIdentifier": identifier,
            "CFBundleExecutable": "ReceiptTest", "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1.0.1", "CFBundleShortVersionString": "1.0.1",
            "LSUIElement": true, "TestSender": getpid()
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: transfer.setup.appendingPathComponent("Contents/Info.plist"))
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", transfer.setup.path]
        try sign.run()
        sign.waitUntilExit()
        precondition(sign.terminationStatus == 0)
        let approval = try transfer.approve(from: "1.0.0", to: "1.0.1")
        defer { try? approval.close() }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.addsToRecentItems = false
        options.arguments = [UpdateHandoff.flag, transfer.id.uuidString]
        let helper = try await NSWorkspace.shared.openApplication(at: transfer.setup, configuration: options)
        precondition(helper.bundleIdentifier == identifier && UpdateHandoff.sameApp(helper.bundleURL, as: transfer.setup))
        let end = ContinuousClock.now + .seconds(10)
        while !helper.isTerminated && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(50)) }
        precondition(helper.isTerminated && FileManager.default.fileExists(atPath: transfer.claimed.path))
        print("PASS Mac Launch Services started and finished the isolated receipt check with the expected version, owner and path.")
    }
}
