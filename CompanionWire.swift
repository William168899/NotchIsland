import AppKit
import Foundation

// Local, versioned XPC. A peer must validate the other process before sending
// requests or accepting commands. The launch notification never carries data.
@objc(NotchCompanionHostV1) protocol NotchCompanionHost: NSObjectProtocol {
    func hello(_ reply: @escaping (Bool) -> Void)
    func ready()
    func changed()
}

@objc(NotchCompanionClientV1) protocol NotchCompanionClient: NSObjectProtocol {
    func request(_ action: String, argument: String, reply: @escaping @Sendable (Data) -> Void)
}

// Only capability flags cross the setup channel. No account, prompt, image or reply.
enum StudyAnswerStatus: String, Sendable {
    case appleVision, appleText, unavailable, signIn, planReady, planPaused, checkPlan, keySaved, addKey, checkKey

    var explanation: String {
        switch self {
        case .appleVision: return "Apple Intelligence is available for text and images on this Mac."
        case .appleText: return "Apple Intelligence can answer text. Use another provider for diagrams."
        case .unavailable: return "Only local math is available. Choose a provider for other questions."
        case .signIn: return "Sign in to a ChatGPT plan with access, or choose another provider."
        case .planReady: return "A ChatGPT account and model are configured. Usage limits can apply."
        case .planPaused: return "Plan requests are paused. Check your usage or choose another provider."
        case .checkPlan: return "Open Answers to check your ChatGPT account and available models."
        case .keySaved: return "An API key is saved. Account access and billing are checked when you ask."
        case .addKey: return "Add an API key or choose a different provider. Local math still works."
        case .checkKey: return "Open Answers to check for a saved API key."
        }
    }
}

enum CompanionWire {
    static let version = Data("2".utf8)
    static let service = "com.local.notchisland.companions"
    static let started = Notification.Name(service + ".started.v1")
    static let ok = Data([1])
}


// Verified, read-only channel for a Margin Study answer.
@objc(NotchStudyDisplayV1) protocol NotchStudyDisplay: NSObjectProtocol {
    func accept(_ request: String, reply: @escaping @Sendable (Bool) -> Void)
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

