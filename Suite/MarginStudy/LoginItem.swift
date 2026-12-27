import Combine
import ServiceManagement

@MainActor
final class LoginItem: ObservableObject {
    @Published private var status = SMAppService.mainApp.status
    @Published private var failure: String?
    @Published private(set) var isUpdating = false
    private var enableOnLaunch = CommandLine.arguments.contains("--enable-open-at-login")

    var isEnabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    var message: String? {
        if needsApproval { return "Allow Margin Study in System Settings → General → Login Items." }
        if status == .notFound { return "Open Margin Study from Applications and try again." }
        return failure
    }

    func refresh() {
        let current = SMAppService.mainApp.status
        if current != status {
            status = current
            failure = nil
        }
    }

    func applyLaunchRequest() async -> Bool {
        guard enableOnLaunch else { return false }
        enableOnLaunch = false
        await setEnabled(true)
        return true
    }

    func setEnabled(_ enabled: Bool) async {
        guard !isUpdating else { return }
        refresh()
        failure = nil
        guard enabled != isEnabled, !needsApproval else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try await SMAppService.mainApp.unregister()
            }
            refresh()
            if enabled != isEnabled {
                failure = "Check Margin Study in System Settings → General → Login Items."
            }
        } catch {
            refresh()
            if enabled != isEnabled { failure = error.localizedDescription }
        }
    }

    func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
