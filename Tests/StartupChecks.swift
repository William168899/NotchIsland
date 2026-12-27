import AppKit

// No real login job is loaded or stopped. The fixture invokes the production
// handoff with a recorder in place of launchctl.
@MainActor func checkStartup() throws {
    let id = IslandStartup.identifier
    let env = ["NOTCHISLAND_AGENT": "1", "NOTCHISLAND_SUITE": "1"]
    precondition(IslandStartup.route(bundleID: id, environment: env) == .owner)
    precondition(IslandStartup.route(bundleID: id, environment: [:]) == .handoff)
    precondition(IslandStartup.route(bundleID: id, environment: ["NOTCHISLAND_SUITE": "1"]) == .handoff)
    precondition(IslandStartup.route(bundleID: nil, environment: env) == .development)
    let fm = FileManager.default
    let home = fm.temporaryDirectory.appendingPathComponent("Notch test \(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: home) }
    let plist = home.appendingPathComponent("Library/LaunchAgents/\(id).plist")
    let binary = home.appendingPathComponent("Applications/NotchIsland.app/Contents/MacOS/NotchIsland")
    for url in [binary, plist] {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
    let fixture: [String: Any] = ["Label": id, "ProgramArguments": [binary.path], "EnvironmentVariables": env,
                                  "MachServices": [CompanionWire.service: true, StudyLink.service: true]]
    func save(_ job: [String: Any]) throws {
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: plist)
    }
    var calls = [[String]]()
    var accepted = true
    func record(_ args: [String]) -> Bool { calls.append(args); return accepted }
    try save(fixture)
    precondition(!IslandStartup.startOwner(home: home, run: record))
    try Data("#!/bin/sh\nexit 1\n".utf8).write(to: binary)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    for key in fixture.keys {
        var invalid = fixture
        invalid.removeValue(forKey: key)
        try save(invalid)
        precondition(!IslandStartup.startOwner(home: home, run: record))
    }
    var invalid = fixture
    invalid["MachServices"] = [CompanionWire.service: true]
    precondition(!IslandStartup.validJob(invalid, home: home))
    invalid = fixture
    invalid["ProgramArguments"] = ["/somewhere/else"]
    precondition(!IslandStartup.validJob(invalid, home: home))
    precondition(calls.isEmpty)
    try save(fixture)
    precondition(IslandStartup.startOwner(home: home, run: record))
    precondition(calls == [["kickstart", "gui/\(getuid())/\(id)"]])
    accepted = false
    precondition(!IslandStartup.startOwner(home: home, run: record))
    let folder = "/private/var/folders/XX/T/AppTranslocation/\(UUID().uuidString)/d/"
    for tool in [IslandTool.study, .snapPaste, .clipboard] {
        let name = tool.name
        let exe = tool.executable
        let suffix = name + ".app/Contents/MacOS/" + exe
        func candidate(_ path: String) -> Bool { RelocatedHelper.isCandidate(path, executable: exe, name: name) }
        precondition(candidate(folder + suffix))
        precondition(candidate(folder + "NotchIsland.app/Contents/Helpers/" + suffix))
        precondition(!candidate("/Users/example/Downloads/" + suffix))
        precondition(!candidate(folder + "Another.app/Contents/Helpers/" + suffix))
        precondition(!candidate(folder + suffix + ".other"))
        precondition(!RelocatedHelper.matches(getpid(), installed: home, executable: exe, name: name))
    }
    print("PASS single login service on Finder and translocated reopen, invalid jobs refused, no duplicate launch or forced restart.")
}
