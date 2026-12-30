import AppKit

// install.sh revalidates paths, versions and signatures under its lock.
struct SetupPlan: Sendable {
    let current: String?
    let incoming: String
    let updating: Bool
    let repair: Bool

    static func version(_ string: String) -> [Int]? {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({
            (1...8).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber }
        }) else { return nil }
        return parts.compactMap { Int($0) } + Array(repeating: 0, count: 3 - parts.count)
    }

    var downgrade: Bool {
        guard let current, let old = Self.version(current), let new = Self.version(incoming) else { return false }
        return new.lexicographicallyPrecedes(old)
    }

    var action: String {
        if downgrade { return repair ? "Repair and Downgrade…" : "Downgrade…" }
        if repair { return "Back Up and Repair" }
        return updating ? "Update and Restart" : "Install"
    }

    static func inspect(home: URL, player: URL, version: String) throws -> SetupPlan {
        let fm = FileManager.default
        func readVersion(_ app: URL) -> String? {
            guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  info["CFBundleIdentifier"] as? String == "com.local.notchisland",
                  info["CFBundleExecutable"] as? String == "NotchIsland",
                  let text = info["CFBundleShortVersionString"] as? String, Self.version(text) != nil else { return nil }
            return text
        }
        guard readVersion(player) == version else {
            throw NSError(domain: "NotchIslandSetup", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Setup and the included island have different versions. Download a fresh copy."])
        }
        let destination = home.appendingPathComponent("Applications/Notcha.app")
        let old = home.appendingPathComponent("Applications/NotchIsland.app")
        let app = fm.fileExists(atPath: destination.path) ? destination : old
        let job = home.appendingPathComponent("Library/LaunchAgents/com.local.notchisland.plist")
        let hasJob = fm.fileExists(atPath: job.path)
        let hasApp = fm.fileExists(atPath: app.path)
        let legacy = fm.fileExists(atPath: home.appendingPathComponent("Applications/NotchIsland").path)
        let current = readVersion(app)
        let executable = fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/NotchIsland").path)
        let repair = hasApp ? (!hasJob || !executable) : (hasJob && !legacy)
        if (hasApp && current == nil) || (!hasJob && legacy && !hasApp) {
            throw NSError(domain: "NotchIslandSetup", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "An unrecognized item is in your Applications folder. Back it up and move it aside in Finder. Setup left it unchanged."])
        }
        return SetupPlan(current: current, incoming: version, updating: hasApp || hasJob || legacy, repair: repair)
    }
}

// Only inspect standard Finder/browser copy names in the selected locations.
// Run after install.sh has committed the new bundle and verified its live services.
struct SetupCleanup {
    let home: URL
    let installer: URL
    let version: String

    func run(running: Set<String>, sharedOnly: URL? = nil, move: (URL) throws -> Void) -> Int {
        let fm = FileManager.default
        let applications = home.appendingPathComponent("Applications")
        let downloads = home.appendingPathComponent("Downloads")
        let installed = applications.appendingPathComponent("Notcha.app")
        func metadata(_ url: URL) -> [String: String]? {
            let plist = url.appendingPathComponent("Contents/Info.plist")
            guard let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            return info.compactMapValues { $0 as? String }
        }
        guard let limit = SetupPlan.version(version),
              let current = metadata(installed),
              current["CFBundleIdentifier"] == "com.local.notchisland",
              current["CFBundleShortVersionString"] == version else { return 0 }

        // FileManager may return /private/var paths for apps launched via /var.
        let active = Set(running.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        let source = installer.resolvingSymlinksInPath()
        let folders = sharedOnly.map { [$0] } ?? [applications, downloads]
        var failed = 0
        for folder in folders {
            guard (try? fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType) == .typeDirectory,
                  let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                           options: .skipsHiddenFiles) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                guard name.range(of: #"^(?:NotchIsland|Notcha)( Setup)?( [0-9]+| \([0-9]+\)| copy( [0-9]+)?)?\.app$"#,
                                 options: .regularExpression) != nil,
                      entry.resolvingSymlinksInPath().path != installed.resolvingSymlinksInPath().path,
                      let attrs = try? fm.attributesOfItem(atPath: entry.path),
                      attrs[.type] as? FileAttributeType == .typeDirectory,
                      attrs[.ownerAccountID] as? UInt32 == getuid(),
                      !active.contains(entry.resolvingSymlinksInPath().path) || entry.resolvingSymlinksInPath().path == source.path,
                      let info = metadata(entry),
                      let text = info["CFBundleShortVersionString"], let candidate = SetupPlan.version(text),
                      !limit.lexicographicallyPrecedes(candidate) else { continue }
                let setup = name.hasPrefix("NotchIsland Setup") || name.hasPrefix("Notcha Setup")
                let binary = setup ? "Setup" : "NotchIsland"
                guard info["CFBundleIdentifier"] == (setup ? "com.local.notchisland.setup" : "com.local.notchisland"),
                      info["CFBundlePackageType"] == "APPL", info["CFBundleExecutable"] == binary,
                      fm.isExecutableFile(atPath: entry.appendingPathComponent("Contents/MacOS/" + binary).path)
                else { continue }
                var code: SecStaticCode?
                guard SecStaticCodeCreateWithPath(entry as CFURL, [], &code) == errSecSuccess,
                      let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess,
                      let now = try? fm.attributesOfItem(atPath: entry.path),
                      now[.systemFileNumber] as? NSNumber == attrs[.systemFileNumber] as? NSNumber
                else { continue }
                do { try move(entry) } catch { failed += 1 }
            }
        }
        return failed
    }
}

struct SetupJob: Sendable {
    let script: URL
    let player: URL
    let home: URL
    let removing: Bool
    let review: Bool
    let repair: Bool
    let downgradeFrom: String?
    var expectedCurrent: String? = nil
    var expectedTarget: String? = nil

    func run() throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path] + (removing ? ["remove"] : ["--prebuilt", player.path])
        task.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                            "NOTCHISLAND_REVIEW_AFTER_UPDATE": review ? "1" : "0",
                            "NOTCHISLAND_REPAIR": repair ? "1" : "0",
                            "NOTCHISLAND_DOWNGRADE_FROM": downgradeFrom ?? ""]
        if let expectedCurrent, let expectedTarget {
            task.environment?["NOTCHA_UPDATE_FROM"] = expectedCurrent
            task.environment?["NOTCHA_UPDATE_TO"] = expectedTarget
        }
        let errors = Pipe()
        task.standardError = errors
        task.standardOutput = FileHandle.nullDevice
        try task.run()
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus != 0 else { return }
        let reason = String(decoding: output.suffix(4096), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw NSError(domain: "NotchIslandSetup", code: Int(task.terminationStatus),
                      userInfo: [NSLocalizedDescriptionKey: reason.isEmpty ? "Download a fresh copy and try again." : reason])
    }
}

@MainActor
final class Setup: NSObject, NSApplicationDelegate {
    let home = FileManager.default.homeDirectoryForCurrentUser
    private var progress: NSPanel?
    private var busy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.presentSetup() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        busy ? .terminateCancel : .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        progress?.makeKeyAndOrderFront(nil)
        return true
    }

    private func showProgress(_ action: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 112),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Notcha Setup"
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.controlSize = .regular
        spinner.sizeToFit()
        let label = NSTextField(wrappingLabelWithString: action)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let row = NSStackView(views: [spinner, label])
        row.spacing = 14
        row.frame = NSRect(x: 24, y: 24, width: 312, height: 64)
        panel.contentView?.addSubview(row)
        panel.center()
        progress = panel
        panel.makeKeyAndOrderFront(nil)
        spinner.startAnimation(nil)
    }

    private func presentSetup() {
        guard !busy else { return }
        NSApp.activate(ignoringOtherApps: true)
        let player = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Notcha.app")
        guard let script = Bundle.main.url(forResource: "install", withExtension: "sh"),
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            showError(CocoaError(.fileNoSuchFile))
            return
        }
        let plan: SetupPlan
        do { plan = try SetupPlan.inspect(home: home, player: player, version: version) }
        catch { showError(error); return }
        if let current = plan.current, plan.updating, !plan.repair, !plan.downgrade,
           let review = UpdateHandoff.manualReview(arguments: CommandLine.arguments, bundle: Bundle.main.bundleURL,
                                                   from: current, to: version) {
            let alert = NSAlert()
            alert.messageText = "Update Notcha to \(version)?"
            alert.informativeText = "Notcha \(current) is installed. Save temporary clipboard items, shelf entries and chat first. Restarting stops timers. macOS may ask for access again."
            alert.addButton(withTitle: "Update and Restart")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return NSApp.terminate(nil) }
            let job = SetupJob(script: script, player: player, home: home, removing: false, review: false,
                               repair: false, downgradeFrom: nil, expectedCurrent: current, expectedTarget: version)
            apply(job, plan: plan, handoff: review)
            return
        }
        if CommandLine.arguments.dropFirst().first == UpdateHandoff.flag {
            guard plan.updating, !plan.repair, !plan.downgrade,
                  let current = plan.current, let old = SetupPlan.version(current),
                  let new = SetupPlan.version(version), old.lexicographicallyPrecedes(new),
                  let handoff = UpdateHandoff.accept(arguments: CommandLine.arguments, installed: current,
                                                       target: version, home: home, bundle: Bundle.main.bundleURL) else {
                NSApp.terminate(nil)
                return
            }
            let job = SetupJob(script: script, player: player, home: home, removing: false, review: false,
                               repair: false, downgradeFrom: nil, expectedCurrent: current, expectedTarget: version)
            apply(job, plan: plan, handoff: handoff)
            return
        }
        let prompt = NSAlert()
        prompt.messageText = plan.downgrade ? "Open an older version?" : plan.repair ? "Repair Notcha?" :
            plan.updating ? "Update Notcha?" : "Install Notcha?"
        var notes = [plan.updating ? "Installed \(plan.current ?? "legacy")  →  Setup \(version)" : "Notcha \(version)"]
        if plan.repair {
            notes.append("The app or login item is incomplete. Setup will back up the remaining files in ~/Library/Application Support/NotchIsland/Repairs before replacing them.")
        }
        notes.append(plan.updating
            ? "Save temporary clipboard entries, shelf items and chat first. A restart also stops timers. macOS may ask for permissions again."
            : "Includes Clipboard History, SnapPaste and Margin Study. The island opens now and at login. Its guide lets you choose which tools to enable.")
        if !plan.downgrade {
            notes.append("After the app starts, Setup moves duplicate and older copies from your Applications folder to the Trash. It also checks Downloads for old copies and installers, including this one. You can review shared copies separately.")
        }
        prompt.informativeText = notes.joined(separator: "\n\n")
        if plan.updating && !plan.repair {
            prompt.showsSuppressionButton = true
            prompt.suppressionButton?.title = "Open setup guide after updating"
            prompt.suppressionButton?.state = .off
        }
        prompt.addButton(withTitle: plan.action)
        prompt.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        if plan.updating && !plan.repair { prompt.addButton(withTitle: "Uninstall…") }
        let response = prompt.runModal()
        let removing = response == .alertThirdButtonReturn
        if removing || (plan.downgrade && response == .alertFirstButtonReturn) {
            let confirm = NSAlert()
            confirm.messageText = removing ? "Remove Notcha?" : "Replace \(plan.current ?? "") with \(version)?"
            confirm.informativeText = removing
                ? "This removes the island, built-in tools and login item. Original files, preferences and standalone apps stay on this Mac. To sign out first, cancel and use the island."
                : "The older version may lose features and require fresh permissions. Cancel to keep your newer version."
            confirm.addButton(withTitle: "Cancel")
            confirm.addButton(withTitle: removing ? "Uninstall" : "Downgrade and Restart").hasDestructiveAction = true
            guard confirm.runModal() == .alertSecondButtonReturn else { return NSApp.terminate(nil) }
        } else if response != .alertFirstButtonReturn { return NSApp.terminate(nil) }
        let review = !removing && (!plan.updating || plan.repair || prompt.suppressionButton?.state == .on)
        let job = SetupJob(script: script, player: player, home: home, removing: removing, review: review,
                           repair: plan.repair, downgradeFrom: plan.downgrade ? plan.current : nil)
        apply(job, plan: plan)
    }

    private func apply(_ job: SetupJob, plan: SetupPlan, handoff: UpdateHandoff? = nil) {
        let version = plan.incoming
        let removing = job.removing
        let review = job.review
        busy = true
        showProgress(removing ? "Removing Notcha…" : plan.repair ? "Backing up and repairing the island…" :
                     "Installing and checking the island and its built-in services…")
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { try job.run() }.result
            // An in-app update owns only its private staging directory.
            // Never scan Downloads, change preferences or force setup again.
            if let handoff {
                self.busy = false
                self.progress?.orderOut(nil)
                self.progress = nil
                if case .failure(let error) = result {
                    handoff.discard()
                    self.showError(error)
                } else {
                    handoff.discard()
                    NSApp.terminate(nil)
                }
                return
            }
            var cleanupFailures = 0
            if case .success = result, !removing, !plan.downgrade {
                let cleanup = SetupCleanup(home: home, installer: Bundle.main.bundleURL, version: version)
                let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
                let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
                let candidates = await Task.detached {
                    var found = Set<URL>()
                    _ = cleanup.run(running: running, sharedOnly: shared) { found.insert($0) }
                    return found
                }.value
                var approved = Set<URL>()
                if !candidates.isEmpty {
                    self.progress?.orderOut(nil)
                    let alert = NSAlert()
                    alert.messageText = "Move extra shared copies to the Trash?"
                    alert.informativeText = "Notcha is running from your personal Applications folder. Keep the following copies if another account needs them.\n\n" + candidates.map(\.path).sorted().joined(separator: "\n")
                    alert.addButton(withTitle: "Keep Shared Copies")
                    alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
                    if alert.runModal() == .alertSecondButtonReturn { approved = candidates }
                }
                let selected = approved
                let live = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
                cleanupFailures = await Task.detached {
                    var failures = 0
                    if !selected.isEmpty {
                        failures += cleanup.run(running: live, sharedOnly: shared) { url in
                            if selected.contains(url) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                        }
                    }
                    return failures + cleanup.run(running: live) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
                }.value

            }
            self.busy = false
            self.progress?.orderOut(nil)
            self.progress = nil
            if case .failure(let error) = result { self.showError(error); return }
            if !review || cleanupFailures > 0 {
                let done = NSAlert()
                done.messageText = removing ? "Notcha removed" : "Notcha \(version) is running"
                done.informativeText = removing ? "Your original files and preferences are unchanged." :
                    "Choose Set Up Features from the N in the menu bar. If the icon is hidden, right-click the open island and choose Settings."
                if cleanupFailures > 0 {
                    done.informativeText += "\n\nSome extra copies couldn’t be moved to the Trash. Keep ~/Applications/Notcha.app and review the others in Finder."
                }
                done.addButton(withTitle: "Done")
                done.runModal()
            }
            NSApp.terminate(nil)
        }
    }

    private func showError(_ error: Error) {
        let result = NSAlert()
        result.alertStyle = .warning
        result.messageText = "Setup couldn’t finish"
        result.informativeText = error.localizedDescription
        result.addButton(withTitle: "Done")
        result.addButton(withTitle: "Show Applications")
        if result.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(home.appendingPathComponent("Applications"))
        }
        NSApp.terminate(nil)
    }
}

#if !SETUP_CHECKS
@main
struct SetupApplication {
    @MainActor static func main() {
        let app = NSApplication.shared
        let setup = Setup()
        app.delegate = setup
        app.setActivationPolicy(.regular)
        withExtendedLifetime(setup) { app.run() }
    }
}
#endif
