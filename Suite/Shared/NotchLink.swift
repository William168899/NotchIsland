import AppKit

// All three embedded tools authenticate their host through this link.
@MainActor
final class NotchLink: NSObject, NotchCompanionClient {
    private var connection: NSXPCConnection?
    private var joined = false
    private var generation = UUID()
    private var reconnect: DispatchWorkItem?
    private var retries = 0
    var disconnected: (() -> Void)?
    var respond: ((String, String) -> Data)?
    var list: ((String, @escaping @Sendable (Data) -> Void) -> Void)?

    func start() {
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(wake),
            name: CompanionWire.started, object: nil)
        wake()
    }

    @objc private func wake() {
        guard connection == nil else { return }
        reconnect?.cancel()
        retries = 0
        connect()
    }

    private func verifiedIsland(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        let expected = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/NotchIsland.app/Contents/MacOS/NotchIsland")
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
              let resolved = realpath(expected.path, nil) else { return false }
        defer { free(resolved) }
        return String(cString: path) == String(cString: resolved)
    }

    private func connect() {
        guard connection == nil else { return }
        guard let peer = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.local.notchisland"
        ).first(where: { !$0.isTerminated && verifiedIsland($0.processIdentifier) }) else {
            // Finder can finish handing off to the login job after we launch.
            scheduleRetry()
            return
        }
        reconnect?.cancel()
        let pid = peer.processIdentifier
        let ticket = UUID()
        generation = ticket
        let link = NSXPCConnection(machServiceName: CompanionWire.service)
        connection = link
        link.remoteObjectInterface = NSXPCInterface(with: NotchCompanionHost.self)
        link.exportedInterface = NSXPCInterface(with: NotchCompanionClient.self)
        link.exportedObject = self
        let finished: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.end(ticket) }
        }
        link.invalidationHandler = finished
        link.interruptionHandler = finished
        link.resume()
        guard let host = link.remoteObjectProxyWithErrorHandler({ _ in finished() }) as? NotchCompanionHost
        else { end(ticket); return }
        host.hello { [weak self] accepted in
            DispatchQueue.main.async {
                guard let self, self.generation == ticket, let active = self.connection else { return }
                guard accepted, active.processIdentifier == pid, active.effectiveUserIdentifier == getuid(),
                      self.verifiedIsland(pid) else { self.end(ticket); return }
                self.joined = true
                self.retries = 0
                (active.remoteObjectProxy as? NotchCompanionHost)?.ready()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.generation == ticket, !self.joined else { return }
            self.end(ticket)
        }
    }

    private func end(_ ticket: UUID) {
        guard generation == ticket else { return }
        generation = UUID()
        let old = connection
        connection = nil
        if joined { joined = false; disconnected?() }
        old?.invalidate()
        scheduleRetry()
    }

    private func scheduleRetry() {
        retries = min(retries + 1, 6)
        reconnect?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        reconnect = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (retries == 6 ? 30 : 0.6 * Double(retries)), execute: work)
    }

    func changed() {
        guard joined else { return }
        (connection?.remoteObjectProxy as? NotchCompanionHost)?.changed()
    }

    nonisolated func request(_ action: String, argument: String, reply: @escaping @Sendable (Data) -> Void) {
        // A request queued by an old or unauthenticated connection cannot use a new session.
        guard let sender = NSXPCConnection.current() else { reply(Data()); return }
        let identity = ObjectIdentifier(sender)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.joined, let link = self.connection, ObjectIdentifier(link) == identity,
                  argument.utf8.count <= 4096, self.verifiedIsland(link.processIdentifier) else {
                reply(Data()); return
            }
            if action == "protocol" { reply(CompanionWire.version); return }
            if action == "list", let list = self.list { list(argument, reply); return }
            reply(self.respond?(action, argument) ?? Data())
        }
    }
}
