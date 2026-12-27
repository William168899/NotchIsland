import AppKit

// Local, versioned XPC. A peer must validate the other process before sending
// requests or accepting commands. The launch notification never carries data.
@objc(NotchCompanionHostV1) protocol NotchCompanionHost: NSObjectProtocol {
    func hello(_ reply: @escaping (Bool) -> Void)
    func ready()
    func changed()
}

@objc(NotchCompanionClientV1) protocol NotchCompanionClient: NSObjectProtocol {
    func request(_ action: String, argument: String, reply: @escaping (Data) -> Void)
}

enum CompanionWire {
    static let service = "com.local.notchisland.companions"
    static let started = Notification.Name(service + ".started.v1")
    static let ok = Data([1])
}

// This file is shared by the two independently built menu bar apps.
@MainActor
final class NotchLink: NSObject, NotchCompanionClient {
    private var connection: NSXPCConnection?
    private var joined = false
    private var generation = UUID()
    private var reconnect: DispatchWorkItem?
    private var retries = 0
    var disconnected: (() -> Void)?
    var respond: ((String, String) -> Data)?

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
            DispatchQueue.main.async { self?.end(ticket) }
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
        guard retries < 5 else { return }
        retries += 1
        reconnect?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.connect() }
        reconnect = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 * Double(retries), execute: work)
    }

    func changed() {
        guard joined else { return }
        (connection?.remoteObjectProxy as? NotchCompanionHost)?.changed()
    }

    nonisolated func request(_ action: String, argument: String, reply: @escaping (Data) -> Void) {
        // A request queued by an old or unauthenticated connection cannot use a new session.
        guard let sender = NSXPCConnection.current() else { reply(Data()); return }
        let identity = ObjectIdentifier(sender)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.joined, let link = self.connection, ObjectIdentifier(link) == identity,
                  argument.utf8.count <= 4096, self.verifiedIsland(link.processIdentifier) else {
                reply(Data()); return
            }
            reply(self.respond?(action, argument) ?? Data())
        }
    }
}
