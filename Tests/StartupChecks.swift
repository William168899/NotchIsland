import AppKit

// Use the same listener and client code with isolated, process-local endpoints.
private final class FixtureListener: NSObject, NSXPCListenerDelegate {
    let listener = NSXPCListener.anonymous()
    let name: String
    init(_ name: String) {
        self.name = name
        super.init()
        listener.delegate = self
        listener.resume()
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection client: NSXPCConnection) -> Bool {
        StartupResponder.accept(client, service: name)
    }
    deinit { listener.invalidate() }
}

// A real NSXPC interface in the test process. The fixture exports only
// version and status replies. No installed helpers are launched or inspected.
private final class ProbeFixture: NSObject, NSXPCListenerDelegate, NotchCompanionClient {
    let listener = NSXPCListener.anonymous()
    let version: Data
    let status: Data
    let delayed: Bool
    init(version: Data, status: String, delayed: Bool) {
        self.version = version
        self.status = Data(status.utf8)
        self.delayed = delayed
        super.init()
        listener.delegate = self
        listener.resume()
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection client: NSXPCConnection) -> Bool {
        guard client.processIdentifier == getpid(), client.effectiveUserIdentifier == getuid() else { return false }
        client.exportedInterface = NSXPCInterface(with: NotchCompanionClient.self)
        client.exportedObject = self
        client.resume()
        return true
    }
    func request(_ action: String, argument: String, reply: @escaping @Sendable (Data) -> Void) {
        precondition(argument.isEmpty && ["protocol", "setupStatus"].contains(action))
        let data = action == "protocol" ? version : status
        if delayed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { reply(data) } }
        else { reply(data) }
    }
    deinit { listener.invalidate() }
}

@MainActor private func checkHandshake() {
    func verify(_ app: Companion, _ label: String, _ expected: CompanionProbe.Outcome,
                version: Data = CompanionWire.version, delayed: Bool = false, current: Bool = true) {
        let fixture = ProbeFixture(version: version, status: label, delayed: delayed)
        let link = NSXPCConnection(listenerEndpoint: fixture.listener.endpoint)
        link.remoteObjectInterface = NSXPCInterface(with: NotchCompanionClient.self)
        link.resume()
        defer { link.invalidate(); withExtendedLifetime(fixture) {} }
        var actions = [String]()
        var outcomes = [CompanionProbe.Outcome]()
        CompanionProbe.check(app, query: { action, reply in
            actions.append(action)
            CompanionReply.request(link, action: action, argument: "", timeout: delayed ? 0.04 : 1,
                                   current: { current }, done: reply)
        }) { result in outcomes.append(result) }
        let deadline = Date().addingTimeInterval(1.5)
        while outcomes.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        if delayed { RunLoop.main.run(until: Date().addingTimeInterval(0.20)) }
        precondition(outcomes == [expected])
        let checksStatus = expected == .connected || expected == .invalidStatus
        precondition(actions == (checksStatus ? ["protocol", "setupStatus"] : ["protocol"]))
        precondition((expected.message == nil) == (expected == .connected))
    }
    verify(.clipboard, "firstCopy", .connected)
    verify(.snapPaste, "ready|off", .connected)
    verify(.snapPaste, "ready|off|failed", .connected)
    verify(.snapPaste, "ready|permission|failed", .connected)
    verify(.study, "signIn", .connected)
    verify(.clipboard, "running", .incompatible, version: Data("1".utf8))
    verify(.snapPaste, "ready|unknown", .invalidStatus)
    verify(.study, String(repeating: "A", count: 65), .invalidStatus)
    verify(.clipboard, "running", .timedOut, delayed: true)
    verify(.study, "planReady", .timedOut, current: false)
    print("PASS actual XPC handshake for all helpers, older version, unknown status, timeout, stale peer and single completion")
}

// No real login job is loaded or stopped. The fixture invokes the production
// handoff with a recorder in place of launchctl.
@MainActor func checkStartup() throws {
    checkHandshake()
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
    let binary = home.appendingPathComponent("Applications/Notcha.app/Contents/MacOS/NotchIsland")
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
    invalid = fixture
    invalid["Program"] = "/somewhere/else"
    try save(invalid)
    precondition(!IslandStartup.startOwner(home: home, run: record))
    invalid["Program"] = binary.path
    precondition(IslandStartup.validJob(invalid, home: home))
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
        precondition(candidate(folder + "Notcha.app/Contents/Helpers/" + suffix))
        precondition(candidate(folder + "NotchIsland.app/Contents/Helpers/" + suffix))
        precondition(!candidate("/Users/example/Downloads/" + suffix))
        precondition(!candidate(folder + "Another.app/Contents/Helpers/" + suffix))
        precondition(!candidate(folder + suffix + ".other"))
        precondition(!RelocatedHelper.matches(getpid(), installed: home, executable: exe, name: name))
    }
    let token = UUID().uuidString
    let staging = home.appendingPathComponent("Applications/.notchisland." + token)
    precondition(IslandReadiness.destination("../outside", home: home) == nil)
    precondition(IslandReadiness.destination(token, home: home) == nil)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    let result = IslandReadiness.destination(token, home: home)!
    let service = FixtureListener(CompanionWire.service)
    let study = FixtureListener(StudyLink.service)
    let probe = IslandReadiness()
    let connection: (String) -> NSXPCConnection = { name in
        NSXPCConnection(listenerEndpoint: (name == StudyLink.service ? study : service).listener.endpoint)
    }
    let until = { (delay: TimeInterval) in RunLoop.main.run(until: Date().addingTimeInterval(delay)) }
    probe.check(destination: result, visible: { true }, connect: { _ in connection(StudyLink.service) })
    until(0.05)
    precondition(!fm.fileExists(atPath: result.path))
    probe.check(destination: result, visible: { false }, connect: connection)
    until(0.05)
    precondition(!fm.fileExists(atPath: result.path))
    probe.check(destination: result, visible: { true }, connect: connection)
    let deadline = Date().addingTimeInterval(1.5)
    repeat { until(0.01) } while !fm.fileExists(atPath: result.path) && Date() < deadline
    let ready = try? String(contentsOf: result, encoding: .utf8)
    precondition(ready == String(getpid()))
    print("PASS both XPC services, unmounted panel, mismatched service and startup proof")
    print("PASS single login service on Finder and translocated reopen, invalid jobs refused, no duplicate launch or forced restart.")
}
