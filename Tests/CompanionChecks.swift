import AppKit
import SwiftUI

@MainActor
func checkCompanions() throws {
    let a = BluetoothRoute(uid: "11-22-33-44-55-66:output", name: "Sky’s AirPods Pro")
    let b = BluetoothRoute(uid: "headset", name: "Studio")
    let input: [String: Any] = ["SPBluetoothDataType": [[
        "device_not_connected": [[a.name: ["device_batteryLevelLeft": "2%"]]],
        "device_connected": [
            [a.name: ["device_address": "00:11:22:33:44:55", "device_batteryLevelLeft": "7%"]],
            ["Earlier name": ["device_address": "11:22:33:44:55:66", "device_batteryLevelLeft": "75 %",
                              "device_batteryLevelRight": 41, "device_batteryLevelCase": "0%"]],
            [b.name: ["device_batteryLevelMain": "96%"]]
        ]
    ]]]
    let report = try JSONSerialization.data(withJSONObject: input)
    let levels = a.levels(in: report)
    precondition(levels == PodLevels(left: 75, right: 41, caseLevel: 0))
    precondition(levels.budLevel == 41 && levels.values.count == 3)
    precondition(b.levels(in: report).combined == 96)
    precondition(a.levels(in: Data()).values.isEmpty)
    let ambiguous = BluetoothRoute(uid: "non-address", name: "Pods")
    let twins = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Pods":{"device_batteryLevelLeft":"34%"}},{"Pods":{"device_batteryLevelLeft":"71%"}}]}]}"#.utf8)
    precondition(ambiguous.levels(in: twins).values.isEmpty)
    let partial = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Pods":{"device_batteryLevelRight":"22%","device_batteryLevelCase":"Unknown"}}]}]}"#.utf8)
    precondition(ambiguous.levels(in: partial) == PodLevels(right: 22))
    for invalid: Any in ["", "—", "-1%", 101, 1.4, false, "1%1", "n/a"] {
        precondition(PodLevels.percent(invalid) == nil)
    }
    var scans = 0
    let monitor = HeadphoneMonitor(outputs: { scans += 1; return BluetoothOutputs() }, registerListeners: false)
    let prefsID = "test.notchisland.pods." + UUID().uuidString
    let settings = UserDefaults(suiteName: prefsID)!
    defer { settings.removePersistentDomain(forName: prefsID) }
    let activities = IslandActivities(prefs: settings, headphones: monitor)
    settings.set(false, forKey: "activities.airPods")
    activities.refreshHeadphones()
    monitor.tick(.distantFuture)
    precondition(scans == 0 && !monitor.monitoring)
    settings.set(true, forKey: "activities.airPods")
    activities.refreshHeadphones()
    precondition(scans == 1 && monitor.monitoring)
    settings.set(false, forKey: "activities.airPods")
    activities.refreshHeadphones()
    monitor.sleep()
    monitor.wake()
    monitor.tick(.distantFuture)
    precondition(scans == 1 && !monitor.monitoring)
    print("PASS disabled AirPods start, re-enable, stop, wake and tick without Bluetooth access")
    var session = HeadphoneSession()
    let attached = BluetoothOutputs(devices: [a], selected: a)
    precondition(session.update(attached) && !session.takeConnection())
    precondition(session.update(.init()) && session.current == nil)
    precondition(session.update(.init(devices: [a])) && session.takeConnection())
    precondition(!session.update(attached) && !session.takeConnection())
    session.apply(levels, to: a.uid)
    precondition(session.current?.levels == levels && !session.takeConnection())
    precondition(session.update(.init(devices: [b], selected: b)))
    session.apply(levels, to: a.uid)
    precondition(session.current?.levels == PodLevels() && !session.takeConnection())
    session.apply(.init(right: 30), to: b.uid)
    precondition(session.takeConnection() && !session.takeConnection())
    print("Passed connected-only AirPods reports, missing readings, ambiguous names, startup, reconnect and stale callbacks.")

    let domain = "NotchIsland.LinkTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    for key in ["startClipboard", "startSnapPaste", "studyInBackground"] {
        precondition(!CompanionCenter.shouldStart(key, prefs: prefs))
        prefs.set(true, forKey: key)
        precondition(CompanionCenter.shouldStart(key, prefs: prefs))
        prefs.set(false, forKey: key)
        precondition(!CompanionCenter.shouldStart(key, prefs: prefs))
    }
    let board = IslandActivities(prefs: prefs, installed: "1.3.0")
    let now = Date()
    let device = HeadphoneSnapshot(route: a, levels: levels)
    board.headphonesChanged(.init(route: a), announce: true, now: now)
    let identity = board.current?.presentationID
    board.headphonesChanged(device, announce: false, now: now.addingTimeInterval(3))
    precondition(board.current?.headphones == device && board.current?.presentationID == identity)
    board.tick(power: nil, now: now.addingTimeInterval(7))
    precondition(board.current == nil)
    board.headphonesChanged(device, announce: false, now: now.addingTimeInterval(8))
    precondition(board.current == nil)
    board.headphonesChanged(device, announce: true, now: now)
    board.headphonesChanged(nil, announce: false, now: now)
    precondition(board.current == nil)
    prefs.set(false, forKey: "activities.airPods")
    board.headphonesChanged(device, announce: true, now: now)
    precondition(board.current == nil)
    board.headphonesChanged(device, announce: true, manual: true, now: now)
    guard let card = board.current else { preconditionFailure() }
    board.tick(power: .init(percent: 2, connected: false, charging: false), now: now)
    precondition(board.current?.kind == .power(.critical))
    for width: CGFloat in [164,190,239] {
        let g = Geo(notchH: 32, notchW: width)
        let layout = ActivityLayout(card, in: g)
        precondition(layout.width <= g.ow && layout.height < g.pageHeight)
        let alert = AirPodsAlert(device: device, geometry: g, expanded: false)
        let size = ImageRenderer(content: alert).nsImage?.size
        precondition(size == CGSize(width: layout.width, height: layout.height))
        let compact = AirPodsAlert(device: device, geometry: g, expanded: true).frame(width: g.idleWidth)
        precondition(ImageRenderer(content: compact).nsImage?.size.height == g.activityStrip)
        let short = StudyPreview(title: "√16 = 4")
        let inline = InlineStudyAnswer(preview: short, open: {}, dismiss: {})
            .frame(width: g.idleWidth, height: short.compactHeight)
        precondition(ImageRenderer(content: inline).nsImage?.size.height == short.compactHeight)
    }
    precondition(StudyLink.restricted("org.safeexambrowser.mac", nil))
    precondition(StudyPage(kind: "hint", title: "Example", detail: nil) == nil)
    precondition(StudyPage(kind: "answer", title: "24", detail: "18 + 6") != nil)
    precondition(StudyReadiness("Ready  ·  ⌃⌥R") == .ready)
    precondition(StudyReadiness("Ready").actionTitle == nil)
    precondition(StudyReadiness("Screen Recording permission needed") == .screenPermission)
    precondition(StudyReadiness("Shortcuts are off") == .shortcutsOff)
    precondition(StudyReadiness("Check keyboard shortcuts in Settings") == .shortcutConflict)
    precondition(StudyReadiness("Unrecognized").actionTitle == nil)
    print("Passed study shortcut and permission menu states.")
    precondition(!Companion.clipboard.matches(getpid()) && !Companion.study.matches(getpid()))
    precondition(!IslandTool.snapPaste.matches(getpid()))
    for tool in [IslandTool.clipboard, .study, .snapPaste] {
        precondition(!tool.matches(0) && !tool.matches(-1))
    }
    print("Passed alert expiry and priority, manual checks, three notch widths, study restrictions, and peer rejection.")
    checkClipboardPage()
    checkStudyDelivery()
}

@MainActor private func checkClipboardPage() {
    let model = ClipboardBrowser()
    var callbacks: [(Data?) -> Void] = []
    let item = ClipListing.Entry(id: UUID(), kind: "Text", title: "Sample", detail: "6 characters", preview: nil)
    let fixture = try! PropertyListEncoder().encode(ClipListing(paused: false, total: 1, newest: item.id, entries: [item]))
    var closed = false
    var copyResult: Data? = CompanionWire.ok
    model.begin { action, argument, reply in
        if action == "list" { callbacks.append(reply) }
        if action == "close" { closed = true }
        if action == "copy" { precondition(argument == item.id.uuidString); reply(copyResult) }
    }
    func waitForRequests(_ count: Int) {
        let limit = Date().addingTimeInterval(2)
        while callbacks.count < count && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(callbacks.count == count)
    }
    waitForRequests(1)
    model.search = "sample"
    model.reload()
    waitForRequests(2)
    callbacks[1](fixture)
    callbacks[0](Data())
    precondition(model.rows.count == 1 && model.message == nil)
    model.filter = .images
    precondition(model.rows.isEmpty)
    model.filter = .text
    precondition(model.rows.first?.id == item.id)
    var pasted = 0
    for _ in 0..<3 {
        model.perform("copy", id: item.id) { pasted += 1 }
        precondition(model.copied == item.id)
    }
    precondition(pasted == 3 && model.search == "sample" && model.rows.count == 1 && !closed)
    print("Passed three consecutive copies without closing, losing search or resetting the filter.")
    model.reload()
    waitForRequests(3)
    copyResult = nil
    model.perform("copy", id: item.id) { pasted += 1 }
    callbacks[2](fixture)
    model.historyChanged()
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    precondition(model.message != nil && !model.refreshing && pasted == 3 && callbacks.count == 3)
    precondition(model.listing == nil && model.copied == nil && model.rows.isEmpty)
    model.reload()
    waitForRequests(4)
    callbacks[3](fixture)
    precondition(model.message == nil && model.rows.first?.id == item.id)
    print("PASS failed clipboard copy stays visible across stale replies until explicit refresh")
    model.clearing = item.id
    model.reload()
    waitForRequests(5)
    callbacks[4](nil)
    precondition(model.message != nil && model.clearing == nil && model.listing == nil)
    model.reload()
    waitForRequests(6)
    callbacks[5](fixture)
    precondition(model.message == nil && model.clearing == nil && model.rows.first?.id == item.id)
    print("PASS failed history refresh drops stale controls and pending clear confirmation")
    model.reload()
    waitForRequests(7)
    model.end()
    callbacks[6](fixture)
    precondition(closed && model.listing == nil && model.rows.isEmpty && model.search.isEmpty && model.copied == nil)
    print("Passed clipboard filters, stale search rejection, restore acknowledgement and clearing previews on close.")
}

@MainActor private func checkStudyDelivery() {
    let tiny = StudyPreview(title: "36")
    let sentence = "The second measurement is more precise because the ruler has smaller divisions."
    let more = StudyPreview(title: sentence)
    let longText = Array(repeating: sentence, count: 24).joined(separator: "\n")
    let long = StudyPreview(title: longText)
    precondition(long.title == longText)
    precondition(tiny.bodySize.width < more.bodySize.width && tiny.bodySize.height < more.bodySize.height)
    precondition(tiny.compactHeight < more.compactHeight && more.compactHeight >= more.playerHeight)
    precondition(tiny.playerHeight < long.playerHeight && tiny.compactHeight < long.compactHeight)
    let simple = StudyPage(kind: "answer", title: "36", detail: "")!
    let extended = StudyPage(kind: "answer", title: sentence, detail: longText)!
    for width: CGFloat in [164, 185, 241, 360] {
        let g = Geo(notchH: 32, notchW: width)
        precondition(g.studySize(tiny).width >= width && g.studySize(long).width <= g.ow)
        precondition(g.studySize(long).height <= g.pageHeight)
        precondition(g.idleHeight + long.compactHeight <= g.pageHeight)
        precondition(g.oh + long.playerHeight <= g.pageHeight)
        precondition(g.bookSize(simple).width < g.bookSize(extended).width)
        precondition(g.bookSize(simple).height < g.bookSize(extended).height)
        precondition(g.bookSize(extended).height == g.pageHeight && g.bookSize(extended).width <= g.ow)
    }
    print("PASS short, multiline and very long answer popups, inline answers and scrollable explanations")
    precondition(StudyPreviewTiming.quick.interval(for: 100) == 10)
    precondition(StudyPreviewTiming.automatic.interval(for: 1) == 10)
    precondition(StudyPreviewTiming.automatic.interval(for: 45) == 12.5)
    precondition(StudyPreviewTiming.automatic.interval(for: 200) == 15)
    precondition(StudyPreviewTiming.extended.interval(for: 5) == 15)
    for mode in StudyPreviewTiming.allCases {
        for length in 0...200 {
            precondition((10...15).contains(mode.interval(for: length)))
        }
    }
    let reader = IslandStudy()
    var visible = false
    reader.canPreview = { visible }
    reader.updateResult("answer", title: "36", detail: "18 + 18", announce: true)
    precondition(reader.preview == nil && reader.latest?.title == "36")
    visible = true
    reader.refreshPresentation()
    precondition(reader.preview?.title == "36")
    let previewID = reader.preview?.id
    reader.hoverPreview(true)
    let remaining = reader.preview!.timeLeft
    precondition(reader.preview?.paused == true)
    visible = false
    reader.refreshPresentation()
    precondition(reader.preview == nil)
    visible = true
    reader.refreshPresentation()
    precondition(reader.preview?.paused == false)
    precondition(reader.preview?.id == previewID && reader.preview!.timeLeft <= remaining)
    reader.close()
    precondition(reader.latest?.detail == "18 + 18" && reader.preview == nil)
    reader.updateResult("answer", title: "48", detail: "12 × 4", announce: true)
    precondition(reader.preview?.title == "48" && reader.latest?.title == "48")
    reader.updateResult("working", title: "Reading…", detail: "", announce: true)
    precondition(reader.preview == nil && reader.latest?.title == "48")
    reader.updateResult("restored", title: "48", detail: "12 × 4", announce: true)
    precondition(reader.preview == nil && reader.latest?.title == "48" && !reader.working)
    reader.updateResult("review", title: "Try again", detail: "Drag again", announce: true)
    precondition(reader.lastNotice?.title == "Try again" && reader.latest?.title == "48")
    reader.updateResult("empty", title: "", detail: "", announce: true)
    precondition(reader.preview == nil && reader.latest == nil)
    reader.updateResult("review", title: "", detail: "", announce: true)
    precondition(reader.preview?.title == "Check Margin Study" && reader.latest == nil)
    reader.updateResult("review", title: "Uncover the question", detail: "Move the covering window aside.", announce: true)
    precondition(reader.preview?.title == "Uncover the question")
    precondition(reader.lastNotice?.isAnswer == false && reader.latest == nil)
    reader.close()
    precondition(reader.lastNotice?.detail == "Move the covering window aside.")
    reader.updateResult("working", title: "Reading…", detail: "", announce: true)
    precondition(reader.lastNotice == nil && reader.preview == nil && reader.latest == nil)
    reader.updateResult("answer", title: "18", detail: "9 + 9", announce: true)
    precondition(reader.lastNotice == nil && reader.latest?.title == "18")
    reader.close()
    print("Passed 10–15 second answer timing, deferred display, hover, rereading, replacement, clearing and review notices.")
}
