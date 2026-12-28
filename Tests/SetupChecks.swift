import Foundation

@main struct SetupChecks {
    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Notch Setup " + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let demo = root.appendingPathComponent("Extracted/Notcha.app")
        let app = root.appendingPathComponent("Applications/NotchIsland.app")
        let job = root.appendingPathComponent("Library/LaunchAgents/com.local.notchisland.plist")
        func bundle(_ path: URL, version: String) throws {
            let info = ["CFBundleIdentifier": "com.local.notchisland", "CFBundleExecutable": "NotchIsland",
                        "CFBundleShortVersionString": version]
            try fm.createDirectory(at: path.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: path.appendingPathComponent("Contents/Info.plist"))
        }
        func plan() throws -> SetupPlan { try SetupPlan.inspect(home: root, player: demo, version: "2.0.2") }
        try bundle(demo, version: "2.0.1")
        precondition((try? plan()) == nil)
        try bundle(demo, version: "2.0.2")
        let fresh = try plan()
        precondition(!fresh.updating && !fresh.repair && fresh.action == "Install")
        try bundle(app, version: "2.0.10")
        let damaged = try plan()
        precondition(damaged.repair && damaged.downgrade && damaged.action.contains("Downgrade"))
        let path = app.appendingPathComponent("Contents/MacOS/NotchIsland")
        try Data().write(to: path)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        try bundle(app, version: "2.0.1")
        let noJob = try plan()
        precondition(noJob.repair && !noJob.downgrade && noJob.action == "Back Up and Repair")
        try fm.createDirectory(at: job.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: job)
        let upgrade = try plan()
        precondition(upgrade.updating && !upgrade.repair && !upgrade.downgrade)
        let renamed = root.appendingPathComponent("Applications/Notcha.app")
        try fm.moveItem(at: app, to: renamed)
        let updated = try plan()
        precondition(updated.updating && !updated.repair && updated.current == upgrade.current)
        try fm.removeItem(at: renamed.appendingPathComponent("Contents/MacOS/NotchIsland"))
        let noBinary = try plan()
        precondition(noBinary.repair)
        precondition(SetupPlan.version("2.0") == SetupPlan.version("2.0.0"))
        for invalid in ["", "2.a", "v2", "2..0", "99999999999999999999999.0.0"] {
            precondition(SetupPlan.version(invalid) == nil)
        }
        try checkCleanup(root: root, installed: renamed)
        let check = root.appendingPathComponent("dummy.sh")
        try Data("""
            [[ "$HOME" == "$PWD" ]] && exit 80
            [[ "$NOTCHISLAND_REPAIR" == 1 && "$NOTCHISLAND_DOWNGRADE_FROM" == 2.0.10 ]] || exit 81
            sleep 0.1
            """.utf8).write(to: check)
        let fake = SetupJob(script: check, player: demo, home: root, removing: false, review: false,
                            repair: true, downgradeFrom: "2.0.10")
        let task = Task.detached { try fake.run() }
        try await task.value
        print("PASS Setup version ordering, refusal of mismatches, repair plans and asynchronous job environment")
    }

    static func checkCleanup(root: URL, installed: URL) throws {
        let fm = FileManager.default
        let downloads = root.appendingPathComponent("Downloads")
        let applications = installed.deletingLastPathComponent()
        let trash = root.appendingPathComponent("Test Trash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        func fixture(_ folder: URL, _ name: String, _ version: String, setup: Bool = false) throws -> URL {
            let url = folder.appendingPathComponent(name + ".app")
            let executable = setup ? "Setup" : "NotchIsland"
            let info = ["CFBundleIdentifier": setup ? "com.local.notchisland.setup" : "com.local.notchisland",
                        "CFBundleExecutable": executable, "CFBundlePackageType": "APPL",
                        "CFBundleShortVersionString": version]
            let contents = url.appendingPathComponent("Contents")
            try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"),
                            to: contents.appendingPathComponent("MacOS/" + executable))
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--sign", "-", url.path]
            sign.standardError = FileHandle.nullDevice
            try sign.run()
            sign.waitUntilExit()
            precondition(sign.terminationStatus == 0)
            return url
        }
        try fm.removeItem(at: installed)
        _ = try fixture(applications, "Notcha", "2.0.1")
        let installer = try fixture(downloads, "NotchIsland Setup 2", "2.0.1", setup: true)
        let old = try fixture(applications, "NotchIsland copy", "1.2.1")
        let duplicate = try fixture(downloads, "NotchIsland (1)", "2.0.1")
        let newer = try fixture(applications, "NotchIsland 2", "2.0.10")
        let running = try fixture(applications, "NotchIsland 3", "2.0")
        let invalid = try fixture(downloads, "NotchIsland 4", "2.0")
        try Data("changed".utf8).write(to: invalid.appendingPathComponent("Contents/extra"))
        let link = applications.appendingPathComponent("NotchIsland 5.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: running)
        let cleanup = SetupCleanup(home: root, installer: installer, version: "2.0.1")
        let active = Set([installer.path, running.path])
        let mismatch = SetupCleanup(home: root, installer: installer, version: "2.0.2")
        _ = mismatch.run(running: active) { _ in preconditionFailure("Uncommitted install") }
        let external = SetupCleanup(home: root, installer: root.appendingPathComponent("Setup.app"), version: "2.0.1")
        let shared = root.appendingPathComponent("Shared Applications")
        let extra = try fixture(shared, "Notcha", "2.0.0")
        let busy = try fixture(shared, "Notcha 2", "2.0.1")
        let future = try fixture(shared, "Notcha 3", "2.0.5")
        var proposed = Set<URL>()
        _ = external.run(running: [busy.path], sharedOnly: shared) { proposed.insert($0) }
        precondition(proposed.count == 1 && proposed.first?.resolvingSymlinksInPath().path == extra.resolvingSymlinksInPath().path && fm.fileExists(atPath: extra.path))
        let failed = external.run(running: [busy.path], sharedOnly: shared) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        precondition(failed == 1)
        _ = external.run(running: [busy.path, extra.path], sharedOnly: shared) { _ in
            preconditionFailure("Shared app started after review")
        }
        let count = external.run(running: [running.path]) {
            try fm.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent))
        }
        precondition(count == 0 && fm.fileExists(atPath: extra.path))
        _ = external.run(running: [busy.path], sharedOnly: shared) { item in
            precondition(proposed.contains(item))
            try fm.moveItem(at: item, to: trash.appendingPathComponent(item.lastPathComponent))
        }
        precondition(!fm.fileExists(atPath: extra.path) && fm.fileExists(atPath: busy.path) && fm.fileExists(atPath: future.path))
        print("PASS shared copy review, active and newer exclusions, and Downloads cleanup from outside Downloads")
        for item in [old, duplicate, installer] {
            precondition(fm.fileExists(atPath: trash.appendingPathComponent(item.lastPathComponent).path))
        }
        for item in [installed, newer, running, invalid, link] {
            precondition(fm.fileExists(atPath: item.path))
        }
        _ = cleanup.run(running: active) { _ in preconditionFailure("Repeated cleanup") }
        print("PASS automatic installer and app cleanup, newer versions, running apps, symlinks and repeat updates")
    }
}
