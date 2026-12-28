import AppKit
import CoreLocation

// This executable links the actual guide to inert stand-ins for the app and
// permission owners. Any action that could open another app fails the test.
enum IslandPage { case chat, clipboard, weather }
enum ChatVault { static func savedState() -> GuideRow.ChatState { .saved } }
final class IslandChat { var setupState: GuideRow.ChatState? = .connected }
enum MusicPlayer: CaseIterable {
    case music, spotify, youtube
    var label: String { String(describing: self) }
    var bundleID: String { "test.notchisland.no-player." + label }
    var applicationURL: URL? { nil }
}
final class Model {
    let chat = IslandChat()
    var overlayHidden = false
    var lastAudioSignal = Date.distantPast
    var settingUp = InstallGuide.pending()
    var defaultPlayer = MusicPlayer.music
    var resumed = 0
    func readMusic() { resumed += 1 }
}
enum Companion: CaseIterable {
    case study, clipboard, snapPaste
    var name: String { String(describing: self) }
}
enum StudyReadiness { case ready, screenPermission }
final class CompanionCenter {
    var online: Set<Companion> = [.study]
    var studyReadiness = StudyReadiness.screenPermission
    var studyGuidance = "Sample"
    var paste = "ready|off"
    var requests = [String]()
    var starting = Set<Companion>()
    var problems: [Companion: String] = [:]
    func enableForSetup(_ app: Companion, completion: @escaping (Bool) -> Void) {
        if problems[app] != nil { completion(false); return }
        online.insert(app)
        completion(true)
    }
    func requestStudyPermission() { studyReadiness = .ready }
    func send(_ helper: Companion, _ command: String, done: (Data?) -> Void = { _ in }) {
        if command == "setupStatus" {
            done(Data((helper == .snapPaste ? paste : helper == .study ? "signIn" : "running").utf8))
        } else {
            requests.append(command)
            done(CompanionWire.ok)
        }
    }
}
enum SnapPasteTool { static func open(background: Bool) { fatalError() } }
enum YouTubeMusicApp {
    static var installed: URL? { nil }
    static let privacyPane = ""
    static func requestAccess() { fatalError() }
}
struct BeatRoute {
    let player: MusicPlayer
    let hasOutput = false
    static func resolve(_ player: MusicPlayer) -> BeatRoute? { nil }
}
final class BeatMeter {
    func configure(_ player: MusicPlayer?) { fatalError() }
    struct Levels { let glow = 0.0 }
    func levels(at: Date) -> Levels { fatalError() }
}
final class IslandWeather {
    let locationAccess = CLAuthorizationStatus.notDetermined
    let automatic = false, apple = false
    enum Phase { case asking, idle, locationFailed, networkFailed
        var busy: Bool { false }
    }
    let city: String? = nil
    let label = "Test location"
    let lastReading: Date? = nil
    let status = ""
    func refresh(force: Bool) { fatalError() }
    let phase = Phase.idle
    func select(_ city: String?) { fatalError() }
}
final class IslandActivities {
    let calendarEnabled = false, requestingCalendar = false, watchingDownloads = false
    func setUpCalendar() { fatalError() }
    func setUpDownloads() { fatalError() }
}

@main struct GuideLaunchChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        precondition(Bundle.main.bundleIdentifier != "com.local.notchisland")
        let key = "completedInstallGuide"
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        let model = Model()
        precondition(model.settingUp)
        let helpers = CompanionCenter()
        var opened = [IslandPage]()
        let guide = InstallGuide(model: model, companions: helpers, activities: IslandActivities(),
                                 weather: IslandWeather()) { opened.append($0) }
        func windows() -> [NSWindow] { NSApp.windows.filter { $0.title == "Set Up Notcha" && $0.contentView != nil } }
        func row(_ id: GuideRow.Feature) -> GuideRow { guide.rows.first { $0.id == id }! }
        func open() {
            guide.open()
            precondition(windows().count == 1)
            windows().first!.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            guide.open()
            precondition(windows().count == 1)
            precondition(guide.page == .tools && guide.rows.count == 4)
        }
        open()
        guide.finish()
        precondition(InstallGuide.pending() && !model.settingUp)
        open()
        precondition(helpers.requests.isEmpty && model.resumed == 1 && opened.isEmpty)
        precondition(row(.clipboard).action == .start(.clipboard) && row(.screenshots).action == .start(.snapPaste))
        helpers.problems[.clipboard] = "Older helper. Save temporary items, quit that copy and reconnect."
        guide.perform(row(.clipboard).action)
        precondition(guide.message?.contains("Older helper") == true && !row(.clipboard).ready)
        helpers.problems[.clipboard] = nil
        guide.perform(row(.clipboard).action)
        precondition(guide.message == nil)
        guide.perform(row(.screenshots).action)
        precondition(row(.clipboard).ready && row(.screenshots).ready)
        precondition(row(.screenshots).action == .snap && helpers.requests.isEmpty)
        guide.perform(row(.screenshots).action)
        precondition(helpers.requests == ["setup"] && guide.message == nil)
        helpers.paste = "ready|permission"
        guide.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        precondition(guide.rows.count == 4 && row(.screenshots).ready && guide.message == nil)
        guide.perform(row(.study).action)
        precondition(row(.study).ready && row(.answers).button == "Sign In")
        guide.perform(row(.answers).action)
        precondition(helpers.requests == ["setup", "answers"])
        guide.select(.music)
        precondition(guide.rows.count == 4)
        guide.finish()
        precondition(windows().isEmpty && InstallGuide.pending())
        guide.open()
        windows().first!.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        precondition(guide.page == .music && guide.rows.count == 4)
        guide.select(.extras)
        precondition(guide.rows.count == 5 && row(.chat).status == .connected)
        model.chat.setupState = .signedOut
        guide.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        precondition(!row(.chat).ready)
        model.overlayHidden = true
        for action in [GuideRow.Action.manageClipboard, .weatherPage, .chat] {
            guide.perform(action)
            precondition(opened.isEmpty && guide.message?.contains("full screen") == true)
        }
        model.overlayHidden = false
        guide.perform(row(.chat).action)
        precondition(opened == [.chat] && guide.message == nil)
        print("PASS setup explains hidden pages in full screen and opens normally after exit")
        guide.finish()
        precondition(windows().isEmpty && !model.settingUp && model.resumed == 1 && !InstallGuide.pending())
        open()
        guide.finish()
        precondition(windows().isEmpty && model.resumed == 1)
        print("PASS single setup window, first launch, opt-in, permission refresh, completion and reopening")
    }
}
