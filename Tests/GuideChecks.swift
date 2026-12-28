import AppKit
import AVFoundation
import CoreLocation
import EventKit

// Every permission, process and session below is simulated. No prompts, screen
// reads, live pasteboard requests, media app launches or preference changes.
@MainActor func checkSetup() {
    let name = "test.guide." + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    let id = UUID().uuidString
    var env: [String: String] = [:]
    func shouldOpen() -> Bool { InstallGuide.pending(environment: env, prefs: prefs) }
    precondition(!shouldOpen())
    env["NOTCHISLAND_SETUP_ID"] = id
    precondition(!shouldOpen())
    env["NOTCHISLAND_SUITE"] = "1"
    precondition(shouldOpen())
    prefs.set(id, forKey: "completedInstallGuide")
    precondition(!shouldOpen())
    env["NOTCHISLAND_SETUP_ID"] = UUID().uuidString
    precondition(shouldOpen())
    env["NOTCHISLAND_SETUP_ID"] = "invalid"
    precondition(!shouldOpen())
    env.removeValue(forKey: "NOTCHISLAND_SETUP_ID")
    env["NOTCHISLAND_REVIEW_ID"] = UUID().uuidString
    precondition(shouldOpen())
    prefs.set(env["NOTCHISLAND_REVIEW_ID"], forKey: "completedInstallGuide")
    precondition(!shouldOpen())

    var tools = ToolSetupStatus()
    var online = Set<Companion>()
    func row(_ id: GuideRow.Feature, _ study: StudyReadiness = .screenPermission) -> GuideRow {
        let rows = tools.rows(online: online, study: study, guidance: "Sample")
        precondition(Set(rows.map(\.id)).count == rows.count)
        return rows.first { $0.id == id }!
    }
    precondition(row(.clipboard).action == .start(.clipboard) && row(.screenshots).action == .start(.snapPaste))
    precondition(row(.study).action == .start(.study))
    precondition(tools.rows(online: [], study: .unavailable, guidance: "").map(\.id) == [.clipboard, .screenshots, .study])
    let waiting = tools.rows(online: [], study: .unavailable, guidance: "", starting: [.clipboard, .snapPaste])
    precondition(waiting.prefix(2).allSatisfy { $0.action == .none && !$0.ready && $0.button == "Connecting…" })
    let unavailable = SnapPastePresentation(connected: false, starting: false, failed: true, tool: tools)
    precondition(!unavailable.canCapture && unavailable.status == "Offline")
    online = Set(Companion.allCases)
    precondition(row(.study).action == .capture && !row(.study).ready)
    precondition(row(.study, .ready).ready && row(.study, .shortcutConflict).action == .study)
    precondition(row(.study, .shortcutsOff).action == .study && row(.answers).action == .answers)
    for state in [StudyAnswerStatus.unavailable, .addKey, .planPaused, .checkPlan, .appleText, .appleVision, .planReady, .signIn, .keySaved, .checkKey] {
        tools.update(.study, response: Data(state.rawValue.utf8))
        precondition(row(.study, .ready).ready && row(.answers).detail == state.explanation)
        let configured = [StudyAnswerStatus.appleVision, .appleText, .planReady, .keySaved].contains(state)
        precondition(row(.answers).action == .answers && row(.answers).ready == configured)
    }
    tools.update(.study, response: Data("anything else".utf8))
    precondition(tools.answers == nil)
    for raw in ["denied", "ask", "firstCopy", "running", "paused"] {
        tools.update(.clipboard, response: Data(raw.utf8))
        precondition(row(.clipboard).ready == (raw == "running" || raw == "firstCopy"))
        if raw == "paused" { precondition(row(.clipboard).action == .manageClipboard) }
        if raw == "denied" || raw == "ask" { precondition(row(.clipboard).action == .privacy("")) }
    }
    for folder in ["ready", "destination", "folder", "paused", "starting"] {
        for shortcut in ["allowed", "off", "conflict", "permission", "waiting"] {
            tools.update(.snapPaste, response: Data("\(folder)|\(shortcut)".utf8))
            precondition(row(.screenshots).ready == (folder == "ready"))
            let rows = tools.rows(online: online, study: .ready, guidance: "")
            precondition(rows.map(\.id) == [.clipboard, .screenshots, .study, .answers])
            precondition(!rows.contains { $0.symbol == "keyboard" || $0.detail.contains("⌃V") })
            let panel = SnapPastePresentation(connected: true, starting: false, failed: false, tool: tools)
            precondition(panel.canCapture == (folder == "ready"))
            if panel.canCapture {
                precondition(panel.status == "Ready" && panel.instructions.contains("⌘V") && !panel.instructions.contains("⌃V"))
                precondition(row(.screenshots).action == .snap && row(.screenshots).detail.contains("⌘V"))
            }
            let disconnected = SnapPastePresentation(connected: false, starting: false, failed: false, tool: tools)
            precondition(!disconnected.canCapture)
        }
    }
    tools.update(.snapPaste, response: Data("ready|off|failed".utf8))
    precondition(tools.copyFailed && !row(.screenshots).ready && row(.screenshots).status == .review)
    precondition(SnapPastePresentation(connected: true, starting: false, failed: false, tool: tools).status == "Copy failed")
    for raw in ["ready|allowed|extra", "ready", "ready|", "ready|unknown|failed", "invalid|off|failed", "ready|off|failed|more", "hidden data", String(repeating: "a", count: 1000)] {
        tools.update(.snapPaste, response: Data(raw.utf8))
        tools.update(.clipboard, response: Data(raw.utf8))
        precondition(!row(.clipboard).ready && !row(.screenshots).ready && !tools.copyFailed)
        precondition(!row(.screenshots).detail.contains(raw))
    }
    tools.update(.snapPaste, response: nil)
    tools.update(.clipboard, response: nil)
    precondition(tools.folder == nil && tools.clipboard == nil && !tools.copyFailed)
    for player in [MusicPlayer.music, .spotify] {
        precondition(MusicAuthorization.granted.row(player).ready)
        precondition(MusicAuthorization.denied.row(player).action == .privacy("Automation"))
        precondition(MusicAuthorization.ask.row(player).action == .player(player))
        precondition(MusicAuthorization.closed.row(player).action == .player(player))
        precondition(MusicAuthorization.missing.row(player).action == .none)
    }
    for available in [false, true] {
        for access in [false, true] {
            for canSeek in [false, true] {
                let music = GuideRow.musicRows(players: [.music: .granted, .spotify: .ask],
                                               requesting: .spotify, youtubeInstalled: available,
                                               hasAccess: access, canSeek: canSeek, testing: true, audioWorked: false)
                precondition(music.map(\.id) == [.music, .spotify, .youtube, .lighting])
                precondition(music[0].ready && music[1].action == .none && !music[1].ready)
                precondition(music[2].ready == (available && access && canSeek))
                precondition((music[2].action == .youtube) == (available && !access))
                precondition((music[2].action == .seek) == (available && access && !canSeek))
                precondition(music[3].action == .none && !music[3].ready)
            }
        }
    }
    let missed = GuideRow.musicRows(players: [:], requesting: nil, youtubeInstalled: true, hasAccess: true,
                                     canSeek: true, testing: false, audioWorked: false, audioFailed: true)
    precondition(missed.last?.status == .review && missed.last?.action == .testAudio)
    let allowed = GuideRow.extras(location: .authorizedAlways, local: true, askingLocation: false,
                                  camera: .authorized, checkingCamera: false, events: .fullAccess,
                                  enabled: true, waiting: false, downloads: true, reading: Date())
    precondition(allowed.map(\.id) == [.weather, .camera, .events, .downloads, .chat])
    precondition(allowed.dropLast().allSatisfy { $0.action == .none && $0.ready })
    precondition(allowed.last?.action == .chat)
    for date in [nil, Date().addingTimeInterval(-4000)] as [Date?] {
        let missing = GuideRow.extras(location: .authorizedAlways, local: true, askingLocation: false,
                                      camera: .authorized, checkingCamera: false, events: .fullAccess,
                                      enabled: true, waiting: false, downloads: false, reading: date)
        precondition(missing[0].status == .allowed && missing[0].action == .weather && missing[0].button == "Retry")
    }
    let city = GuideRow.extras(location: .denied, local: false, askingLocation: false,
                               camera: .authorized, checkingCamera: false, events: .fullAccess,
                               enabled: false, waiting: false, downloads: true, alternateWeather: "City", chat: .connected)
    precondition(city[0].ready && city[0].action == .weatherPage && city[1].ready && !city[2].ready)
    precondition(city[4].ready && city[4].status == .connected)
    precondition(GuideRow.ChatState.saved.row.status == .saved)
    for state in [GuideRow.ChatState.limit, .reconnect, .signedOut, .checking, .verify] {
        precondition(!state.row.ready && state.row.action == .chat)
    }
    let denied = GuideRow.extras(location: .denied, local: false, askingLocation: false,
                                 camera: .restricted, checkingCamera: false, events: .denied,
                                 enabled: false, waiting: false, downloads: false)
    precondition(denied.map(\.action) == [.privacy("LocationServices"), .privacy("Camera"),
                                         .privacy("Calendars"), .downloads, .chat])
    let pending = GuideRow.extras(location: .notDetermined, local: true, askingLocation: true,
                                  camera: .notDetermined, checkingCamera: true, events: .notDetermined,
                                  enabled: false, waiting: true, downloads: false)
    precondition(pending.prefix(3).allSatisfy { !$0.ready && $0.action == .none })
    let optional = GuideRow.extras(location: .notDetermined, local: false, askingLocation: false,
                                   camera: .notDetermined, checkingCamera: false, events: .notDetermined,
                                   enabled: false, waiting: false, downloads: false)
    precondition(optional.map(\.action) == [.weather, .camera, .calendar, .downloads, .chat])
    print("PASS setup launch, completion, optional tools, permissions, native screenshot paste and malformed replies")
}
