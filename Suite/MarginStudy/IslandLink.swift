import AppKit
import Foundation

// Both standalone targets use this same versioned, read-only interface.
@objc(NotchStudyDisplayV1) protocol NotchStudyDisplay: NSObjectProtocol {
    func accept(_ request: String, reply: @escaping (Bool) -> Void)
    func show(_ kind: String, title: String, detail: String)
}

enum StudyLink {
    static let service = "com.local.notchisland.study"
    static let request = Notification.Name("com.local.notchisland.requestStudyAnswer.v1")

    static func matches(_ pid: pid_t, executable: URL) -> Bool {
        guard pid > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        guard let target = realpath(executable.path, nil) else { return false }
        defer { free(target) }
        return String(cString: path) == String(cString: target)
    }

    static func restricted(_ identifier: String?, _ name: String?) -> Bool {
        let identifier = identifier?.lowercased() ?? ""
        let name = name?.lowercased().filter { $0.isLetter || $0.isNumber } ?? ""
        return identifier.hasPrefix("com.respondus.") || identifier.contains("lockdownbrowser") ||
            identifier.contains("safeexambrowser") || name.contains("lockdownbrowser") || name.contains("safeexambrowser")
    }

    @MainActor static var allowed: Bool {
        !NSWorkspace.shared.runningApplications.contains { restricted($0.bundleIdentifier, $0.localizedName) }
    }
}

/// The notification carries just a process ID and a one-use request ID.
/// The current reply travels only on the connection to the installed NotchIsland.
@MainActor
final class IslandLink {
    private let island = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/NotchIsland")
    private var observation: NSObjectProtocol?
    private var connection: NSXPCConnection?
    private var generation = UUID()
    private var active = false
    private var previewID: UUID?
    private var previous: [String]?
    private var read: (() -> StudyMenuState)?

    func observe(_ read: @escaping () -> StudyMenuState) {
        guard observation == nil else { return }
        self.read = read
        observation = DistributedNotificationCenter.default().addObserver(
            forName: StudyLink.request, object: nil, queue: .main
        ) { [weak self] notification in
            guard let request = notification.object as? String else { return }
            Task { @MainActor in self?.connect(request) }
        }
    }

    private func connect(_ request: String) {
        let parts = request.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let pid = pid_t(parts[0]), UUID(uuidString: String(parts[1])) != nil,
              StudyLink.matches(pid, executable: island), StudyLink.allowed else { return }
        connect(pid: pid, request: request, preview: nil)
    }

    func answerReady(_ id: UUID) {
        // Leave an open book or a pending click in control of its live session.
        guard connection == nil || previewID != nil, previewID != id,
              read?().previewTitle(for: id) != nil, StudyLink.allowed else { return }
        // Don't launch a stopped island. The channel verifies the peer again
        // before sending any text, even if the process changed in the meantime.
        guard let peer = NSWorkspace.shared.runningApplications.first(where: {
            $0.executableURL?.lastPathComponent == island.lastPathComponent &&
                StudyLink.matches($0.processIdentifier, executable: island)
        }) else { return }
        connect(pid: peer.processIdentifier, request: "preview/\(id.uuidString)", preview: id)
    }

    private func connect(pid: pid_t, request: String, preview: UUID?) {
        disconnect()
        previewID = preview
        let channel = NSXPCConnection(machServiceName: StudyLink.service)
        connection = channel
        channel.remoteObjectInterface = NSXPCInterface(with: NotchStudyDisplay.self)
        let ticket = generation
        let finished: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.disconnect()
            }
        }
        channel.interruptionHandler = finished
        channel.invalidationHandler = finished
        channel.resume()
        guard let remote = channel.remoteObjectProxyWithErrorHandler({ _ in finished() }) as? NotchStudyDisplay else {
            disconnect()
            return
        }
        remote.accept(request) { [weak self] accepted in
            Task { @MainActor in
                guard let self, self.generation == ticket, let channel = self.connection else { return }
                guard accepted, channel.effectiveUserIdentifier == getuid(), channel.processIdentifier == pid,
                      StudyLink.matches(pid, executable: self.island) else { self.disconnect(); return }
                self.active = true
                self.refresh()
            }
        }
    }

    func refresh() {
        guard active, let channel = connection, let read else { return }
        guard StudyLink.allowed else { disconnect(); return }
        let kind: String, title: String, detail: String
        let state = read()
        if let previewID {
            guard let summary = state.previewTitle(for: previewID) else { disconnect(); return }
            (kind, title, detail) = ("answer", summary, "")
        } else {
            switch state {
            case .result(let answer, _):
                kind = answer.isHint ? "hint" : "answer"
                title = answer.headline
                detail = answer.explanation
            case .working(let label, _):
                (kind, title, detail) = ("working", label, "")
            case .idle:
                (kind, title, detail) = ("empty", "", "")
            case .needsContext:
                (kind, title, detail) = ("review", "Select the full question",
                    "Include the question, every answer choice and any diagram. Zoom in if the text is small.")
            case .failure(let message, let permission, let plan):
                // Only send known guidance. A provider's raw error can contain
                // account details, a URL or part of the selected question.
                kind = "review"
                if let capture = permission ? PreviewCaptureError.permissionRequired :
                    PreviewCaptureError.allCases.first(where: { $0.localizedDescription == message }) {
                    title = capture.heading
                    detail = capture.localizedDescription
                } else if let plan {
                    title = plan.heading
                    detail = plan.localizedDescription
                } else {
                    title = "Couldn’t answer this question"
                    detail = "Open Margin Study controls to check the answer provider, then try again."
                }
            }
        }
        let snapshot = [kind, title, detail]
        guard snapshot != previous else { return }
        previous = snapshot
        let ticket = generation
        let remote = channel.remoteObjectProxyWithErrorHandler { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.disconnect()
            }
        } as? NotchStudyDisplay
        remote?.show(kind, title: title, detail: detail)
    }

    private func disconnect() {
        let old = connection
        generation = UUID()
        connection = nil
        active = false
        previewID = nil
        previous = nil
        old?.invalidate()
    }
}
