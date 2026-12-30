import AppKit
import SwiftUI

@MainActor final class UpdateWindow: NSObject, ObservableObject, NSWindowDelegate {
    enum Phase: Equatable {
        case checking, current, ready(String, Int), downloading(Double), verifying, restarting, review(String), failed(String)
        var busy: Bool {
            switch self {
            case .downloading, .verifying, .restarting: true
            default: false
            }
        }
    }

    @Published private(set) var phase = Phase.checking
    let installed: String
    private let cancelCheck: () -> Void
    private let retry: () -> Void
    private var window: NSWindow?
    private var candidate: UpdatePackage?
    private struct Review {
        let handoff: UpdateHandoff
        let version: String
        let digest: String
        let identity: Data

        var intact: Bool {
            let url = handoff.setup
            return url.resolvingSymlinksInPath().path == url.path && UpdateHandoff.identity(url) == identity
        }
    }
    private var review: Review?
    private var transfer: Task<Void, Never>?
    private var session: URLSession?
    private var generation = UUID()

    init(installed: String, cancelCheck: @escaping () -> Void = {}, retry: @escaping () -> Void) {
        self.installed = installed
        self.cancelCheck = cancelCheck
        self.retry = retry
    }

    // Background checks never create a window or fetch release assets.
    func begin() -> Bool {
        if phase.busy {
            if let window, window.isVisible { window.makeKeyAndOrderFront(nil) }
            return false
        }
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 286),
                                styleMask: [.titled, .closable, .fullSizeContentView],
                                backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.titlebarAppearsTransparent = true
            panel.titleVisibility = .hidden
            panel.title = "Notcha Updates"
            panel.delegate = self
            let host = NSHostingView(rootView: UpdateCard(controller: self))
            host.sizingOptions = []
            panel.contentView = host
            panel.center()
            window = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
        candidate = nil
        phase = .checking
        return true
    }

    func receive(_ release: IslandRelease?) {
        guard let release else { phase = .current; return }
        do {
            let package = try UpdatePackage(release: release, installed: installed)
            if let review, review.version == package.version, review.digest == package.archive.digest, review.intact {
                candidate = nil
                phase = .review(package.version)
                return
            }
            candidate = package
            phase = .ready(package.version, package.archive.size)
        } catch { failed(error) }
    }

    func failed(_ error: Error) {
        candidate = nil
        phase = .failed((error as? UpdateFailure)?.errorDescription
                        ?? "Check your connection and try again. Your installed copy is unchanged.")
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { phase != .restarting }

    func windowWillClose(_ notification: Notification) {
        generation = UUID()
        if phase == .checking { cancelCheck() }
        transfer?.cancel()
        session?.invalidateAndCancel()
        session = nil
        transfer = nil
        candidate = nil
        window?.contentView = nil
        window = nil
        // A cancelled transfer cannot clear its own phase after the ticket
        // changes. A later Check for Updates must be able to open a new panel.
        phase = .checking
    }

    func dismiss() {
        if phase != .restarting { window?.close() }
    }

    func act() {
        switch phase {
        case .ready: install()
        case .review:
            guard let review, review.intact else { failed(UpdateFailure.integrity); return }
            NSWorkspace.shared.activateFileViewerSelecting([review.handoff.setup])
        case .failed: retry()
        case .current: dismiss()
        default: break
        }
    }

    private func install() {
        guard let package = candidate, transfer == nil else { return }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let current = home.appendingPathComponent("Applications/Notcha.app")
        let job = home.appendingPathComponent("Library/LaunchAgents/com.local.notchisland.plist")
        guard UpdateHandoff.sameApp(Bundle.main.bundleURL, as: current),
              let data = try? Data(contentsOf: job),
              let owner = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              IslandStartup.validJob(owner, home: home) else { failed(UpdateFailure.owner); return }
        let session = UpdatePackage.session()
        let ticket = UUID()
        self.session = session
        generation = ticket
        phase = .downloading(0)
        transfer = Task { [weak self] in
            guard let self else { return }
            defer {
                session.invalidateAndCancel()
                if self.generation == ticket {
                    self.transfer = nil
                    self.session = nil
                }
            }
            do {
                let pending = try await package.prepare(current: current, session: session) { [weak self] fraction in
                    await self?.updateProgress(fraction, ticket: ticket)
                }
                var accepted = false
                defer {
                    if !accepted && self.review?.handoff.id != pending.id &&
                       !fm.fileExists(atPath: pending.claimed.path) { pending.discard() }
                }
                try Task.checkCancellation()
                guard self.generation == ticket else { return }
                guard let identity = UpdateHandoff.identity(pending.setup) else { throw UpdateFailure.integrity }
                self.phase = .restarting
                let handle = try pending.approve(from: self.installed, to: package.version)
                defer { try? handle.close() }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.arguments = [UpdateHandoff.flag, pending.id.uuidString]
                configuration.activates = true
                // Keep macOS launch and security checks in the normal path.
                let installer: NSRunningApplication
                do { installer = try await NSWorkspace.shared.openApplication(at: pending.setup, configuration: configuration) }
                catch {
                    self.recover(pending, package: package, identity: identity)
                    return
                }
                guard installer.bundleIdentifier == "com.local.notchisland.setup",
                      UpdateHandoff.sameApp(installer.bundleURL, as: pending.setup) else {
                    self.recover(pending, package: package, identity: identity)
                    return
                }
                let deadline = ContinuousClock.now + .seconds(30)
                while !installer.isTerminated {
                    if !accepted && fm.fileExists(atPath: pending.claimed.path) {
                        accepted = true
                        self.window?.orderOut(nil)
                    }
                    if !accepted && ContinuousClock.now > deadline {
                        self.recover(pending, package: package, identity: identity)
                        return
                    }
                    try await Task.sleep(for: .milliseconds(150))
                }
                // Normally the old owner exits during the install. If Setup
                // exits first, it reported any post-handoff error itself.
                if accepted || fm.fileExists(atPath: pending.claimed.path) {
                    accepted = true
                    self.phase = .checking
                    self.dismiss()
                } else {
                    self.recover(pending, package: package, identity: identity)
                }
            } catch {
                guard self.generation == ticket, !Task.isCancelled else { return }
                self.failed(error)
            }
        }
    }

    // Launch Services can either refuse the request or end the process
    // before Setup starts. Retain only the original validated installer.
    private func recover(_ pending: UpdateHandoff, package: UpdatePackage, identity: Data) {
        let item = Review(handoff: pending, version: package.version, digest: package.archive.digest, identity: identity)
        guard item.intact, (try? pending.keepForReview()) != nil else {
            failed(UpdateFailure.handoff)
            return
        }
        review = item
        candidate = nil
        phase = .review(package.version)
    }

    private func updateProgress(_ progress: Double, ticket: UUID) {
        guard generation == ticket else { return }
        phase = progress >= 1 ? .verifying : .downloading(progress)
    }

    #if ISLAND_CHECKS
    func refusedLaunchForChecks(_ pending: UpdateHandoff, identity: Data) {
        recover(pending, package: candidate!, identity: identity)
    }
    func displayForChecks(_ phase: Phase) { self.phase = phase }
    #endif
}

struct UpdateCard: View {
    @ObservedObject var controller: UpdateWindow
    private var phase: UpdateWindow.Phase { controller.phase }

    private var heading: String {
        switch phase {
        case .checking: "Checking for updates…"
        case .current: "You’re up to date"
        case .ready(let version, _): "Notcha \(version) is available"
        case .downloading: "Downloading update…"
        case .verifying: "Verifying update…"
        case .restarting: "Opening Notcha Setup…"
        case .review: "Setup didn’t open"
        case .failed: "Update unavailable"
        }
    }

    private var details: String {
        switch phase {
        case .checking: "Looking for a newer release of Notcha."
        case .current: "You have the latest version available to this Mac."
        case .ready: "Your settings carry over. Restarting clears timers, clipboard history, shelf items and chat. macOS may ask for access again."
        case .downloading: "You can cancel until the installation starts."
        case .verifying: "Checking the app and its built-in tools."
        case .restarting: "Keep Notcha open while macOS checks Setup."
        case .review(let version): "Notcha kept the verified \(version) installer. If macOS blocked it, review Apple’s guide. Stop if macOS reports malware or damage."
        case .failed(let reason): reason
        }
    }

    private var primary: String? {
        switch phase {
        case .ready: "Update and Restart"
        case .review: "Show in Finder"
        case .failed: "Try Again"
        case .current: "Done"
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 58, height: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Notcha").font(.system(size: 16, weight: .semibold))
                    HStack(spacing: 6) {
                        Text("Installed \(controller.installed)")
                        if case .ready(_, let bytes) = phase {
                            Text("•")
                            Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
                        }
                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 24)
            Text(heading).font(.system(size: 22, weight: .semibold)).padding(.top, 15)
                .lineLimit(1).minimumScaleFactor(0.78)
            Text(details).foregroundStyle(.secondary).font(.system(size: 13)).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 7)
            Spacer(minLength: 8)
            if case .downloading(let progress) = phase {
                HStack {
                    ProgressView(value: progress).progressViewStyle(.linear)
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().font(.caption).frame(width: 39, alignment: .trailing)
                }.padding(.bottom, 12)
            }
            HStack(spacing: 10) {
                if case .review = phase {
                    Link("Apple’s guide", destination: URL(string: "https://support.apple.com/en-us/102445")!)
                        .font(.system(size: 13))
                }
                if phase == .checking || phase == .verifying || phase == .restarting {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                if phase != .current && phase != .restarting {
                    Button(phase.busy || phase == .checking ? "Cancel" : "Later", action: controller.dismiss)
                        .keyboardShortcut(.cancelAction)
                }
                if let primary {
                    Button(primary, action: controller.act)
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                }
            }
            .controlSize(.large)
            .padding(.bottom, 23)
        }
        .padding(.horizontal, 28)
        .frame(width: 430, height: 286)
        .background(.regularMaterial)
    }
}
