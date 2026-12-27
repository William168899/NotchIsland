import AppKit

// AppKit handles the entire setup flow so Finder users never need a shell window.
@MainActor
final class Setup: NSObject, NSApplicationDelegate {
    let home = FileManager.default.homeDirectoryForCurrentUser
    var installed: Bool {
        ["NotchIsland.app", "NotchIsland"].contains { name in
            FileManager.default.fileExists(atPath: home.appendingPathComponent("Applications/" + name).path)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Allow AppKit to finish launching before starting the modal event loop.
        DispatchQueue.main.async { self.presentSetup() }
    }

    private func presentSetup() {
        NSApp.activate(ignoringOtherApps: true)
        let updating = installed
        let prompt = NSAlert()
        prompt.messageText = updating ? "Update NotchIsland?" : "Install NotchIsland?"
        prompt.informativeText = updating
            ? "Save anything you need from Clipboard History, the shelf or chat. Restarting clears these and stops timers. Original files and separate apps stay in place.\n\nmacOS may ask for permissions again. Review your tools after updating."
            : "One app includes Clipboard History, SnapPaste and Margin Study. It opens now and at login.\n\nAfter installing, use the guide to turn on each tool you want. To open the island, pause your pointer at the very top center of the screen."
        if updating {
            prompt.showsSuppressionButton = true
            prompt.suppressionButton?.title = "Open setup guide after updating"
            prompt.suppressionButton?.state = .on
        }
        prompt.addButton(withTitle: updating ? "Update and Restart" : "Install")
        prompt.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        if updating { prompt.addButton(withTitle: "Uninstall…") }
        let response = prompt.runModal()
        let removing = response == .alertThirdButtonReturn
        if removing {
            let confirm = NSAlert()
            confirm.messageText = "Remove NotchIsland?"
            confirm.informativeText = "This removes NotchIsland, its built-in tools and its login item. Temporary history, timers and the shelf will clear. Original files, preferences and standalone apps stay on this Mac. To sign out first, cancel and use the island."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: "Uninstall").hasDestructiveAction = true
            guard confirm.runModal() == .alertSecondButtonReturn else { return NSApp.terminate(nil) }
        } else if response != .alertFirstButtonReturn {
            return NSApp.terminate(nil)
        }
        let result = NSAlert()
        do {
            let review = updating && !removing && prompt.suppressionButton?.state == .on
            try runSetup(removing: removing, review: review)
            // The actual login app owns the guide and asks for permissions.
            if !removing && (!updating || review) { return NSApp.terminate(nil) }
            result.messageText = removing ? "NotchIsland removed" : "NotchIsland is updated"
            result.informativeText = removing ? "NotchIsland and its built-in tools have been removed. Your original files and preferences are unchanged." :
                "Choose Set Up Features from the menu bar capsule to check access after this update. If you hid the capsule, right-click the open island and choose Settings."
        } catch {
            result.alertStyle = .warning
            result.messageText = "Setup couldn’t finish"
            result.informativeText = error.localizedDescription
        }
        result.addButton(withTitle: "Done")
        result.runModal()
        NSApp.terminate(nil)
    }

    private func runSetup(removing: Bool, review: Bool) throws {
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let player = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NotchIsland.app")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path] + (removing ? ["remove"] : ["--prebuilt", player.path])
        task.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                            "NOTCHISLAND_UPDATE_FROM_SETUP": "1",
                            "NOTCHISLAND_REVIEW_AFTER_UPDATE": review ? "1" : "0"]
        let errors = Pipe()
        task.standardError = errors
        try task.run()
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus != 0 else { return }
        let reason = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw NSError(domain: "NotchIslandSetup", code: Int(task.terminationStatus),
                      userInfo: [NSLocalizedDescriptionKey: reason.isEmpty ? "Please download a fresh copy and try again." : reason])
    }
}

let app = NSApplication.shared
let setup = MainActor.assumeIsolated { Setup() }
app.delegate = setup
app.setActivationPolicy(.regular)
app.run()
