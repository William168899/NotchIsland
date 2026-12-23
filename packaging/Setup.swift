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
        prompt.informativeText = "NotchIsland starts now and at login for your account. It lives in your Applications folder and adds a capsule to the menu bar."
            + (updating ? "\n\nRestarting clears timers, temporary shelf entries and the current island chat." : "")
        prompt.addButton(withTitle: updating ? "Update and Restart" : "Install")
        prompt.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        if updating { prompt.addButton(withTitle: "Uninstall…") }
        let response = prompt.runModal()
        let removing = response == .alertThirdButtonReturn
        if removing {
            let confirm = NSAlert()
            confirm.messageText = "Remove NotchIsland?"
            confirm.informativeText = "This stops the app, clears timers and the shelf, and removes its login item. Your original files, preferences and any saved ChatGPT sign-in stay on this Mac. To revoke access first, cancel and sign out from the island."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: "Uninstall").hasDestructiveAction = true
            guard confirm.runModal() == .alertSecondButtonReturn else { return NSApp.terminate(nil) }
        } else if response != .alertFirstButtonReturn {
            return NSApp.terminate(nil)
        }
        let result = NSAlert()
        do {
            try runSetup(removing: removing)
            result.messageText = removing ? "NotchIsland removed" : "NotchIsland is installed"
            result.informativeText = removing ? "It will no longer start at login." :
                "Move your pointer to the very top center of the screen and pause briefly. Click the capsule in the menu bar to choose a music app.\n\nOpen this setup app again to restart or uninstall NotchIsland."
        } catch {
            result.alertStyle = .warning
            result.messageText = "Setup couldn’t finish"
            result.informativeText = error.localizedDescription
        }
        result.addButton(withTitle: "Done")
        result.runModal()
        NSApp.terminate(nil)
    }

    private func runSetup(removing: Bool) throws {
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let player = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NotchIsland.app")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path] + (removing ? ["remove"] : ["--prebuilt", player.path])
        task.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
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
