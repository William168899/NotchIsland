import SwiftUI
import AppKit
import IOKit.ps

@MainActor func checkActivities() throws {
    checkPowerEvents()
    checkTwoFingerSwipe()
    checkActivityPriority()
    try checkDownloadEvents()
    try checkBrowserProgress()
    try checkLiveDownloadFolder()
    checkPersistentDownloads()
    checkBatteryPresentation()
    checkMeterMotion()
    try checkFolderRecovery()
    checkReleaseVersions()
    checkActivityTransitions()
    checkExternalReadings()
    checkActivityUI()
    checkCalendarPermissions()
}

@MainActor private final class CalendarFixture: ActivityCalendar {
    var allowed = true
    var requests = [@MainActor @Sendable ([IslandAppointment]) -> Void]()
    func request(_ completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        preconditionFailure("Checking for permission changes must never prompt")
    }
    func fetch(now: Date, completion: @escaping @MainActor @Sendable ([IslandAppointment]) -> Void) {
        requests.append(completion)
    }
}

@MainActor private func checkCalendarPermissions() {
    let domain = "NotchIsland.Calendar." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    prefs.set(true, forKey: "activities.calendar")
    let calendar = CalendarFixture()
    let activities = IslandActivities(prefs: prefs, calendarAllowed: { calendar.allowed }, makeCalendar: { calendar })
    let menu = NSMenu()
    activities.addMenu(to: menu)
    let live = menu.item(withTitle: "Live Activities")!.submenu!
    let item = live.item(withTitle: "Upcoming Events")!
    let now = Date()
    let appointment = IslandAppointment(id: "event", title: "Class", start: now.addingTimeInterval(300))
    activities.tick(power: nil, now: now)
    calendar.requests.removeFirst()([appointment])
    precondition(activities.current?.title == "Class" && item.state == .on)
    calendar.allowed = false
    activities.tick(power: nil, now: now.addingTimeInterval(1))
    precondition(activities.current == nil && item.state == .off && prefs.bool(forKey: "activities.calendar"))
    calendar.allowed = true
    activities.tick(power: nil, now: now.addingTimeInterval(2))
    precondition(item.state == .on && calendar.requests.count == 1)
    let stale = calendar.requests.removeFirst()
    calendar.allowed = false
    activities.tick(power: nil, now: now.addingTimeInterval(3))
    calendar.allowed = true
    activities.tick(power: nil, now: now.addingTimeInterval(4))
    stale([appointment])
    precondition(activities.current == nil)
    calendar.requests.removeFirst()([appointment])
    precondition(activities.current?.title == "Class")
    activities.tick(power: nil, now: now.addingTimeInterval(65))
    calendar.allowed = false
    calendar.requests.removeFirst()([appointment])
    precondition(activities.current == nil && item.state == .off)
    print("PASS calendar revocation, automatic regrant, menu state and stale fetch rejection")
}

@MainActor private func checkActivityTransitions() {
    let domain = "NotchIsland.Transitions." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    let activities = IslandActivities(prefs: prefs)
    let now = Date()
    func power(_ connected: Bool, _ charging: Bool) {
        activities.tick(power: .init(percent: 55, connected: connected, charging: charging), now: now)
    }
    power(false, false)
    power(true, false)
    power(true, true)
    precondition(activities.current?.battery?.charging == true)
    power(true, false)
    precondition(activities.current?.battery?.charging == false && activities.current?.title == "Power connected")
    power(false, false)

    let first = HeadphoneSnapshot(route: .init(uid: "a", name: "AirPods A"))
    let fallback = HeadphoneSnapshot(route: .init(uid: "b", name: "AirPods B"))
    activities.headphonesChanged(first, announce: true, now: now)
    precondition(activities.current?.headphones == first)
    activities.headphonesChanged(fallback, announce: false, now: now)
    precondition(activities.current == nil, "The previous output is no longer connected")

    var timer = IslandCountdown(label: "Tea", remaining: 1, deadline: now.addingTimeInterval(1))
    activities.timersChanged([timer], now: now)
    func notify(_ name: Notification.Name) { activities.sessionChanged(Notification(name: name)) }
    notify(NSWorkspace.sessionDidResignActiveNotification)
    notify(NSWorkspace.screensDidSleepNotification)
    notify(NSWorkspace.willSleepNotification)
    timer.completed = true
    timer.deadline = nil
    timer.remaining = 0
    activities.timersChanged([timer])
    notify(.init("com.apple.screenIsLocked"))
    notify(NSWorkspace.didWakeNotification)
    notify(NSWorkspace.screensDidWakeNotification)
    precondition(activities.inactive && activities.current == nil)
    notify(NSWorkspace.sessionDidBecomeActiveNotification)
    precondition(activities.inactive && activities.current == nil)
    notify(.init("com.apple.screenIsUnlocked"))
    precondition(!activities.inactive && activities.current?.kind == .timerDone)
    activities.timersChanged([])
    notify(NSWorkspace.screensDidSleepNotification)
    activities.timersChanged([timer])
    activities.timersChanged([])
    notify(NSWorkspace.screensDidWakeNotification)
    precondition(!activities.inactive && activities.current == nil)
    print("PASS charging and output changes, overlapping sleep and session events, background timer completion")
}

private final class CitySearchFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "geocoding-api.open-meteo.com")
        let failure = url.query?.contains("name=retry") == true
        let response = HTTPURLResponse(url: url, statusCode: failure ? 429 : 200,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((failure ? #"{"error":true}"# : "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func checkExternalReadings() {
    precondition(YouTubeSong(title: "Sample", artist: "Demo", playing: true,
                             position: 1, duration: .greatestFiniteMagnitude) == nil)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CitySearchFixture.self]
    let transport = URLSession(configuration: config)
    let domain = "NotchIsland.Search." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer {
        prefs.removePersistentDomain(forName: domain)
        transport.invalidateAndCancel()
    }
    let weather = IslandWeather(prefs: prefs, session: transport)
    for (name, expected) in [("retry", "Search failed. Try again."), ("none", "No cities found.")] {
        weather.find(name)
        let deadline = Date().addingTimeInterval(3)
        while weather.searching && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(!weather.searching && weather.searchError == expected)
    }
    print("PASS oversized player duration and failed versus empty weather searches")
}

private func checkPowerEvents() {
    var data: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
                               kIOPSCurrentCapacityKey: 40, kIOPSMaxCapacityKey: 200,
                               kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue]
    precondition(IslandPower.reading(data)?.percent == 20)
    data[kIOPSMaxCapacityKey] = 0
    precondition(IslandPower.reading(data) == nil)
    data[kIOPSMaxCapacityKey] = 100
    data[kIOPSTypeKey] = kIOPSUPSType
    precondition(IslandPower.reading(data) == nil)

    let origin = Date()
    var alerts = PowerAlerts()
    func step(_ level: Int, _ offset: Double, plugged: Bool = false, charging: Bool = false,
              charged: Bool = false, limit: Int? = nil) -> PowerAlerts.Event? {
        alerts.observe(IslandPower(percent: level, connected: plugged, charging: charging, charged: charged),
                       limit: limit, now: origin.addingTimeInterval(offset))
    }
    precondition(step(21, -1) == nil && step(20, 0) == .low)
    precondition(step(20, 1) == nil && step(19, 2) == nil && step(18, 3) == nil)
    precondition(step(3, 3.5) == nil && step(2, 4) == .critical && step(1, 5) == nil)
    precondition(step(1, 6, plugged: true) == .pluggedIn)
    precondition(step(2, 7, plugged: true, charging: true) == .charging)
    precondition(step(79, 8, plugged: true, charging: true, limit: 80) == nil)
    precondition(step(80, 9, plugged: true, charging: true, limit: 80) == .limit)
    precondition(step(80, 10, plugged: true, limit: 80) == nil)
    precondition(step(78, 11) == nil && step(1, 12) == .critical)
    alerts = PowerAlerts()
    precondition(step(77, 0, plugged: true, charging: true) == nil)
    precondition(step(79, 1, plugged: true, limit: 80) == nil)
    precondition(step(79, 9, plugged: true, limit: 80) == .limit)
    alerts = PowerAlerts()
    precondition(step(80, 0, plugged: true, charging: true) == nil)
    precondition(step(80, 1, plugged: true) == nil)
    precondition(step(80, 10, plugged: true) == .stopped)
    precondition(step(80, 20, plugged: true) == nil)
    alerts = PowerAlerts()
    precondition(step(90, 0) == nil)
    precondition(step(91, 3, plugged: true, charging: true) == .pluggedIn)
    precondition(step(92, 4, plugged: true) == nil)
    precondition(step(92, 5, plugged: true, charging: true) == .charging)
    precondition(step(100, 20, plugged: true, charged: true) == .full)
    precondition(step(100, 40, plugged: true, charged: true) == nil)
    alerts = PowerAlerts()
    precondition(step(22, 0) == nil && step(18, 90) == .low)
    precondition(step(21, 91) == nil && step(20, 92) == nil)
    precondition(step(21, 93, plugged: true) == .pluggedIn && step(20, 94) == .low)
    precondition(step(1, 95) == .critical && step(2, 96) == nil)
    precondition(step(3, 97, plugged: true) == .pluggedIn && step(2, 98) == .critical)
    alerts = PowerAlerts()
    precondition(step(20, 0, plugged: true) == nil && step(2, 1, plugged: true) == nil)
    precondition(step(2, 2) == .critical && step(0, 3) == nil)
    alerts = PowerAlerts()
    var events = [(Int, PowerAlerts.Event)]()
    for level in (0...100).reversed() {
        if let event = step(level, Double(100 - level)) { events.append((level, event)) }
    }
    precondition(events.count == 2 && events[0] == (20, .low) && events[1] == (2, .critical))
    print("PASS 100 to 0, exactly one warning each at 20% and 2%, charge cycles, skipped levels, limits and AC")
}

private func checkTwoFingerSwipe() {
    var swipe = TrackSwipe()
    func send(_ x: CGFloat, y: CGFloat = 0, phase: NSEvent.Phase = .changed,
              momentum: Bool = false, inside: Bool = true, precise: Bool = true,
              natural: Bool = true) -> TrackSwipe.Direction? {
        swipe.consume(inside: inside, phase: phase, momentum: momentum, precise: precise,
                      inverted: natural, x: x, y: y)
    }
    precondition(send(-100) == nil)
    precondition(send(-5, phase: .began) == nil)
    precondition(send(-25, y: 4) == nil && swipe.capturesScroll)
    precondition(send(-20) == .previous && send(-70) == nil)
    precondition(send(-70, phase: .ended) == nil && !swipe.capturesScroll)
    precondition(send(-80, momentum: true) == nil)
    precondition(send(60, phase: .began) == .next && send(70) == nil)
    precondition(send(70, phase: .began, natural: false) == .previous)
    precondition(send(-70, phase: .began, natural: false) == .next)
    precondition(send(3, y: 13, phase: .began) == nil && send(100) == nil)
    precondition(send(-60, y: 50, phase: .began) == nil)
    precondition(send(70, phase: .began, inside: false) == nil && send(100) == nil)
    precondition(send(65, phase: .began, precise: false) == nil)
    precondition(send(-25, phase: .began) == nil && send(-25, phase: .cancelled) == nil)
    precondition(send(100, phase: []) == nil)
    print("Passed swipe right for next, left for previous, both scroll settings, one track per gesture, diagonal, wheel and momentum checks.")
}

private func checkActivityPriority() {
    let date = Date()
    var board = ActivityBoard()
    var agenda = AgendaHighlights()
    var countdown = CountdownHighlights()
    let file = IslandActivity(kind: .download, id: "one", title: "Example.zip", reading: "45%")
    let warning = IslandActivity.power(.critical, IslandPower(percent: 2, connected: false, charging: false), limit: nil)
    let event = IslandAppointment(id: "sample", title: "Class", start: date.addingTimeInterval(601))
    let at: (Double) -> Date = { date.addingTimeInterval($0) }
    board.put(file, now: date)
    agenda.update([event], at: date, board: &board)
    precondition(board.visible(at: date) == file)
    agenda.update([event], at: at(1), board: &board)
    precondition(board.visible(at: at(1))?.reading == "In 10m")
    agenda.update([event], at: at(8), board: &board)
    precondition(board.visible(at: at(8)) == nil)
    agenda.update([event], at: at(541), board: &board)
    precondition(board.visible(at: at(541))?.reading == "In 1m")
    agenda.update([event], at: at(601), board: &board)
    precondition(board.visible(at: at(601))?.reading == "Now")
    agenda.update([], at: at(602), board: &board)
    precondition(board.visible(at: at(602)) == nil)

    var first = IslandCountdown(label: "Long", remaining: 60, deadline: at(60))
    var short = IslandCountdown(label: "Short", remaining: 12, deadline: at(12))
    countdown.update([first, short], now: date, board: &board)
    precondition(board.visible(at: date)?.reading == "0:12")
    precondition(board.visible(at: at(4)) == nil)
    short.remaining = 8
    countdown.update([first, short], now: at(4), board: &board)
    precondition(board.visible(at: at(4))?.progress == 0.8)
    short.completed = true
    short.deadline = nil
    short.remaining = 0
    countdown.update([first, short], now: at(12), board: &board)
    precondition(board.visible(at: at(12))?.action == .timer(short.id))
    board.put(warning, now: at(12))
    precondition(board.visible(at: at(12)) == warning)
    board.refreshPower(IslandPower(percent: 1, connected: false, charging: false), limit: nil)
    precondition(board.visible(at: at(13))?.reading == "1%")
    board.clear(.power)
    first.remaining = 9
    countdown.update([first, short], now: at(14), board: &board)
    precondition(board.visible(at: at(14))?.kind == .timerDone)
    first.remaining = 7
    countdown.update([first], now: at(53), board: &board)
    precondition(board.visible(at: at(53))?.action == .timer(first.id))
    first.deadline = nil
    countdown.update([first], now: at(54), board: &board)
    precondition(board.visible(at: at(54)) == nil)
    var simultaneous = ActivityBoard()
    var both = CountdownHighlights()
    let done = [IslandCountdown(label: "Tea", remaining: 0, deadline: nil, completed: true),
                IslandCountdown(label: "Lunch", remaining: 0, deadline: nil, completed: true)]
    both.update(done, now: date, board: &simultaneous)
    simultaneous.put(warning, now: date)
    precondition(simultaneous.visible(at: date) == warning)
    precondition(simultaneous.visible(at: at(11))?.action == .timer(done[0].id))
    precondition(simultaneous.visible(at: at(17))?.action == .timer(done[1].id))
    let meetings = ["A", "B"].map { IslandAppointment(id: $0, title: $0, start: at(500)) }
    var sameTime = AgendaHighlights()
    sameTime.update(meetings, at: at(24), board: &simultaneous)
    precondition(simultaneous.visible(at: at(24))?.id == "A")
    precondition(simultaneous.visible(at: at(31))?.id == "B")
    sameTime.update([], at: at(32), board: &simultaneous)
    precondition(simultaneous.visible(at: at(32)) == nil)
    print("PASS simultaneous timer finishes and calendar events survive priority changes")
    print("Passed competing activities, expiry, calendar lead times, multiple timers and pause checks.")
}

@MainActor private func checkFolderRecovery() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: folder) }
    var status = [Bool]()
    let observer = DownloadFolderObserver(folder: folder) { status.append($0 != nil) }
    func wait(_ expected: [Bool], timeout: Double = 4.5) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.015)) }
        while status.count < expected.count && Date() < deadline
        precondition(status == expected, "Download observer did not reconnect")
    }
    observer.start()
    wait([false])
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    wait([false, true])
    try fm.removeItem(at: folder)
    wait([false, true, false])
    observer.setPaused(true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    observer.setPaused(false)
    wait([false, true, false, true], timeout: 1.5)
    print("PASS actual missing download folder, automatic recovery, removal and immediate wake retry")
}

private func checkDownloadEvents() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }
    let date = Date()
    var tracker = DownloadTracker()
    let old = directory.appendingPathComponent("stale.part")
    try Data([1]).write(to: old)
    let baseline = try tracker.scan(directory, now: date)
    precondition(baseline == DownloadSnapshot())
    try fm.removeItem(at: old)
    let partial = directory.appendingPathComponent("sample.zip.crdownload")
    try Data(count: 2048).write(to: partial)
    let changes = try tracker.scan(directory, now: date)
    guard let initial = changes.card else { preconditionFailure("No download activity") }
    precondition(initial.title == "sample.zip" && initial.progress == nil)
    try Data(count: 4096).write(to: partial)
    let growth = try tracker.scan(directory, now: date, namesChanged: false)
    guard let updated = growth.card else { preconditionFailure("No byte update") }
    precondition(updated.reading != initial.reading)
    let final = partial.deletingPathExtension()
    try fm.moveItem(at: partial, to: final)
    let done = try tracker.scan(directory, now: date)
    guard let completed = done.completion, done.card == nil else { preconditionFailure("No completion") }
    precondition(completed.kind == .downloaded && completed.action == .reveal(final))
    precondition(initial.presentationID == updated.presentationID && updated.presentationID == completed.presentationID)

    try Data([5]).write(to: old)
    _ = try tracker.scan(directory, now: date)
    try fm.removeItem(at: old)
    let cancelled = try tracker.scan(directory, now: date)
    precondition(cancelled == DownloadSnapshot())
    let safari = directory.appendingPathComponent("Photo.png.download", isDirectory: true)
    try fm.createDirectory(at: safari, withIntermediateDirectories: true)
    let info = ["DownloadEntryProgressBytesSoFar": 240, "DownloadEntryProgressTotalToLoad": 600]
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        .write(to: safari.appendingPathComponent("Info.plist"))
    let package = try tracker.scan(directory, now: date)
    guard let file = package.card else { preconditionFailure("No Safari progress") }
    precondition(file.title == "Photo.png" && file.reading == "40%" && file.progress == 0.4)
    let payload = safari.appendingPathComponent("Photo.png")
    try Data(count: 360).write(to: payload)
    let recent = try tracker.scan(directory, now: date.addingTimeInterval(62), namesChanged: false)
    precondition(recent.card?.progress == 0.6 && recent.card?.reading == "60%")
    try Data(count: 1024).write(to: partial)
    let simultaneous = try tracker.scan(directory, now: date.addingTimeInterval(63))
    precondition(simultaneous.active.count == 2 && simultaneous.card?.progress == nil)
    precondition(simultaneous.card?.title == "2 downloads")
    let destination = directory.appendingPathComponent("Photo.png")
    try fm.moveItem(at: payload, to: destination)
    try fm.removeItem(at: safari)
    let oneLeft = try tracker.scan(directory, now: date.addingTimeInterval(64), namesChanged: false)
    precondition(oneLeft.completion?.action == .reveal(destination) && oneLeft.active.count == 1)
    precondition(oneLeft.card?.title == "sample.zip" && oneLeft.card?.progress == nil)
    try fm.removeItem(at: partial)
    let abandoned = try tracker.scan(directory, now: date.addingTimeInterval(65))
    precondition(abandoned == DownloadSnapshot(), "A prior destination is not a new completion")
    let placeholder = directory.appendingPathComponent("notes.pdf")
    let firefox = placeholder.appendingPathExtension("part")
    try Data().write(to: placeholder)
    try Data(count: 16).write(to: firefox)
    _ = try tracker.scan(directory, now: date)
    try Data(count: 128).write(to: placeholder)
    try fm.removeItem(at: firefox)
    let copied = try tracker.scan(directory, now: date)
    precondition(copied.completion?.action == .reveal(placeholder) && copied.card == nil)
    let unconfirmed = directory.appendingPathComponent("Unconfirmed 1.crdownload")
    try Data(count: 22).write(to: unconfirmed)
    _ = try tracker.scan(directory, now: date)
    let renamed = directory.appendingPathComponent("renamed.dat")
    try fm.moveItem(at: unconfirmed, to: renamed)
    let realName = try tracker.scan(directory, now: date)
    precondition(realName.completion?.action == .reveal(renamed) && realName.card == nil)
    for bytes in [0, 20] {
        let final = directory.appendingPathComponent("cancelled-\(bytes).bin")
        let part = final.appendingPathExtension("part")
        try Data(count: 1024).write(to: part)
        _ = try tracker.scan(directory, now: date)
        try Data(count: bytes).write(to: final)
        try fm.removeItem(at: part)
        let cancelled = try tracker.scan(directory, now: date)
        precondition(cancelled == DownloadSnapshot(), "A placeholder is not a completed transfer")
    }
    let expected = directory.appendingPathComponent("file.txt")
    let actual = directory.appendingPathComponent("file (1).txt")
    let part = expected.appendingPathExtension("part")
    try Data(count: 16).write(to: part)
    _ = try tracker.scan(directory, now: date)
    try Data(count: 32).write(to: expected)
    try fm.moveItem(at: part, to: actual)
    let conflict = try tracker.scan(directory, now: date)
    precondition(conflict.completion?.action == .reveal(actual))
    let reused = directory.appendingPathComponent("retry.bin.part")
    try Data(count: 16).write(to: reused)
    _ = try tracker.scan(directory, now: date)
    try Data(count: 32).write(to: reused.deletingPathExtension())
    try Data(count: 10).write(to: reused, options: .atomic)
    let replacement = try tracker.scan(directory, now: date)
    precondition(replacement.active.count == 1 && replacement.completion == nil)
    try fm.removeItem(at: reused)
    let canceledRetry = try tracker.scan(directory, now: date)
    precondition(canceledRetry == DownloadSnapshot(), "Reusing a partial must reset the destination baseline")
    print("PASS canceled transfers ignore empty and short placeholders, exact renames win filename collisions")
    print("PASS download baseline, Safari progress, mixed downloads, missed rename, cancellation, placeholder and changed filename")
}

private func checkBrowserProgress() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let partial = folder.appendingPathComponent("Example.zip.crdownload")
    let reading = Progress(totalUnitCount: 1000)
    reading.kind = .file
    reading.completedUnitCount = 290
    reading.fileURL = partial
    reading.fileOperationKind = .copying
    precondition(PublishedDownload(reading, in: folder) == nil)
    reading.fileOperationKind = .downloading
    precondition(PublishedDownload(reading, in: folder.deletingLastPathComponent()) == nil)
    let status = PublishedDownload(reading, in: folder)!
    var tracker = DownloadTracker()
    let start = Date()
    try Data(count: 1000).write(to: partial)
    let existing = try tracker.scan(folder, now: start, published: [status.name: status])
    precondition(existing.card?.reading == "29%", "Active browser metadata must win over preallocated bytes")
    reading.completedUnitCount = 720
    let later = PublishedDownload(reading, in: folder)!
    let update = try tracker.scan(folder, now: start.addingTimeInterval(2), namesChanged: false,
                                  published: [later.name: later])
    precondition(update.card?.progress == 0.72)
    let finalizing = try tracker.scan(folder, now: start.addingTimeInterval(3), namesChanged: false)
    precondition(finalizing.active.count == 1 && finalizing.completion == nil)
    precondition(finalizing.card?.progress == 0.72, "Preallocation must not imply 99% when the publisher goes away")
    let stalled = try tracker.scan(folder, now: start.addingTimeInterval(48), namesChanged: false)
    precondition(stalled.quiet && stalled.card != nil)
    let file = partial.deletingPathExtension()
    try fm.moveItem(at: partial, to: file)
    let ended = try tracker.scan(folder, now: start.addingTimeInterval(49))
    precondition(ended.completion?.action == .reveal(file) && !ended.quiet)
    reading.cancel()
    precondition(PublishedDownload(reading, in: folder) == nil)
    try Data(count: 60).write(to: partial)
    let new = try tracker.scan(folder, now: start.addingTimeInterval(50))
    precondition(new.card?.progress == nil, "Reusing a filename must not reuse a previous total")
    print("PASS browser progress, correct folder, preallocation, stalled motion, rename and filename reuse")
}

@MainActor private func checkLiveDownloadFolder() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    var events: [DownloadSnapshot] = []
    let observer = DownloadFolderObserver(folder: folder) { if let value = $0 { events.append(value) } }
    observer.start()
    defer { observer.setPaused(true) }
    func wait(_ label: String, until ready: () -> Bool) {
        let deadline = Date().addingTimeInterval(4)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) } while !ready() && Date() < deadline
        precondition(ready(), "Missing download event: \(label)")
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.25))
    let file = folder.appendingPathComponent("Test.dmg.crdownload")
    try Data(count: 512).write(to: file)
    wait("start") { events.last?.active.first?.bytes == 512 }
    try Data(count: 2048).write(to: file)
    wait("growth") { events.last?.active.first?.bytes == 2048 }
    observer.setPaused(true)
    try fm.moveItem(at: file, to: file.deletingPathExtension())
    observer.setPaused(false)
    wait("finish on wake") { events.last?.completion?.kind == .downloaded }
    precondition(events.last?.card == nil && events.compactMap(\.completion).count == 1)
    try Data(count: 128).write(to: file)
    wait("second start") { events.last?.active.first?.bytes == 128 }
    try fm.removeItem(at: file)
    wait("cancel") { events.last == DownloadSnapshot() }
    precondition(events.compactMap(\.completion).count == 1)
    print("PASS actual directory watcher start, growing bytes, sleep/wake, rename, restart and cancellation")
}

@MainActor private func checkPersistentDownloads() {
    let domain = "Notcha.Downloads." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    prefs.set(false, forKey: "activities.airPods")
    let controller = IslandActivities(prefs: prefs)
    let origin = Date()
    func at(_ d: Double) -> Date { origin.addingTimeInterval(d) }
    func sample(_ name: String, _ bytes: Int64, _ total: Int64?) -> DownloadSample {
        DownloadSample(path: URL(fileURLWithPath: "/example/\(name).part"), bytes: bytes, total: total, inode: 1)
    }
    let g = Geo(notchH: 32, notchW: 190)
    func rail(_ expanded: Bool = false, visible: Bool = true) -> DownloadRailLayout? {
        let card = controller.current ?? (expanded ? controller.transfer : nil)
        return DownloadRailLayout(transfer: controller.transfer, card: card, visible: visible, expanded: expanded,
                                  width: expanded ? g.ow : card.map { ActivityLayout($0, in: g).width } ?? g.cw, geometry: g)
    }
    controller.downloadsChanged(.init(active: [sample("Example", 40, 200)]), now: origin)
    precondition(controller.current?.label == "Downloading" && rail()?.fraction == 0.2 && rail()?.compact == false)
    for tick in [4.0, 8.0, 45.0, 60.0, 120.0, 3599.0] {
        controller.tick(power: nil, now: at(tick))
        precondition(controller.current == nil && rail()?.compact == true)
        precondition(rail()?.fraction == 0.2 && rail()?.width == 125 && rail()?.offset == 6)
        precondition(rail(true)?.compact == false && rail(true)?.offset == -7)
        precondition(rail(visible: false) == nil)
    }
    controller.downloadsChanged(.init(active: [sample("Example", 110, 200)]), now: at(3600))
    precondition(controller.current == nil && rail()?.fraction == 0.55, "Growth must not replay the large card")
    controller.downloadsChanged(.init(active: [sample("Example", 110, 200), sample("B", 40, 100)]), now: at(3601))
    precondition(rail()?.fraction == 0.5 && controller.transfer?.title == "2 downloads")
    controller.tick(power: .init(percent: 20, connected: false, charging: false), now: at(3602))
    precondition(controller.current?.kind == .power(.low) && rail()?.compact == true)
    let complete = IslandActivity(kind: .downloaded, id: "finished", title: "B", reading: "Done", progress: 1)
    controller.downloadsChanged(.init(active: [sample("Example", 200, 200)], completion: complete), now: at(3603))
    precondition(rail()?.fraction == 0.99 && rail()?.complete == false)
    controller.tick(power: nil, now: at(3610))
    precondition(controller.current == complete && rail()?.compact == true && rail()?.complete == false)
    controller.tick(power: nil, now: at(3616))
    precondition(controller.current == nil && rail()?.compact == true)
    controller.sessionChanged(Notification(name: NSWorkspace.willSleepNotification))
    precondition(controller.inactive && controller.current == nil)
    controller.sessionChanged(Notification(name: NSWorkspace.didWakeNotification))
    precondition(!controller.inactive && controller.transfer?.progress == 0.99)
    controller.downloadsChanged(.init(completion: complete), now: at(3617))
    precondition(controller.transfer == nil && rail()?.complete == true && rail()?.fraction == 1)
    controller.tick(power: nil, now: at(3623))
    precondition(rail() == nil && controller.current == nil)
    controller.downloadsChanged(.init(active: [sample("Partial", 120, nil)]), now: at(3624))
    controller.tick(power: nil, now: at(3630))
    precondition(rail() != nil && rail()?.fraction == nil && rail()?.compact == true)
    controller.downloadsChanged(nil, now: at(3631))
    precondition(controller.current?.id == "folder-missing" && rail() == nil)
    controller.downloadsChanged(.init(), now: at(3632))
    precondition(rail() == nil && controller.current == nil)
    print("PASS one-hour persistent bar, hover details, concurrent files, low power, hidden mode, wake, completion and lost folder")
}

@MainActor private func checkBatteryPresentation() {
    let domain = "Notcha.Battery." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    prefs.set(false, forKey: "activities.airPods")
    let controller = IslandActivities(prefs: prefs)
    let date = Date()
    func send(_ level: Int, _ instant: Double, ac: Bool = false) {
        controller.tick(power: .init(percent: level, connected: ac, charging: false), now: date.addingTimeInterval(instant))
    }
    send(21, 0)
    send(20, 1)
    precondition(controller.current?.kind == .power(.low) && controller.current?.reading == "20%")
    send(19, 8)
    send(18, 15)
    precondition(controller.current == nil)
    controller.setActivityVisibility(false, now: date.addingTimeInterval(16))
    send(2, 20)
    controller.sessionChanged(Notification(name: NSWorkspace.willSleepNotification))
    controller.sessionChanged(Notification(name: NSWorkspace.didWakeNotification))
    send(2, 120)
    controller.setActivityVisibility(true, now: date.addingTimeInterval(121))
    precondition(controller.current?.kind == .power(.critical) && controller.current?.reading == "2%")
    send(2, 130)
    precondition(controller.current?.kind == .power(.critical))
    send(1, 132)
    precondition(controller.current == nil)
    send(40, 150, ac: true)
    controller.setActivityVisibility(false, now: date.addingTimeInterval(159))
    send(20, 160)
    send(18, 161)
    send(18, 162, ac: true)
    precondition(controller.current?.kind == .power(.pluggedIn))
    controller.setActivityVisibility(true, now: date.addingTimeInterval(170))
    precondition(controller.current == nil)
    send(35, 180, ac: true)
    controller.setActivityVisibility(false, now: date.addingTimeInterval(181))
    send(20, 182)
    send(22, 183)
    controller.setActivityVisibility(true, now: date.addingTimeInterval(184))
    precondition(controller.current == nil)
    print("PASS 20% card, no repeat at 18%, hidden critical warning across sleep, recovery clears stale alerts")
}

@MainActor private func checkMeterMotion() {
    let meter = MeterBars.Meter(frame: NSRect(x: 0, y: 0, width: 12.5, height: 16))
    meter.update(.init(tint: .blue, compact: true, contrast: false, animating: true))
    precondition(meter.bars.count == 4 && meter.bars.allSatisfy { $0.animation(forKey: "meter") != nil })
    let colors = meter.bars[0].colors as! [CGColor]
    precondition(colors.count == 2 && colors[0] != NSColor.white.cgColor)
    meter.update(.init(tint: .red, compact: true, contrast: true, animating: false))
    precondition(meter.bars.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
    let updated = meter.bars[0].colors as! [CGColor]
    precondition(updated != colors)
    print("PASS album color, four compositor animations, paused and Reduce Motion behavior")
}

private final class ReleaseFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.url == IslandRelease.endpoint && request.httpMethod == "GET")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let response = HTTPURLResponse(url: IslandRelease.endpoint, statusCode: 200,
                                        httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"html_url":"https://example.org/ignored"}"#
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor private func checkReleaseVersions() {
    precondition(IslandRelease.endpoint.absoluteString == "https://api.github.com/repos/William168899/Notcha/releases/latest")
    precondition(IslandRelease.newer("v1.10.0", than: "1.9.99"))
    precondition(!IslandRelease.newer("v1.1.10", than: "1.2.0"))
    precondition(!IslandRelease.newer("v1.2.0", than: "1.2.0"))
    for invalid in ["v1.2.3-beta", "2", "v9.9.9/other", "v0..1", "v3.1.2.3", "-2.5.0"] {
        precondition(IslandVersion(invalid) == nil)
    }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ReleaseFixture.self]
    let transport = URLSession(configuration: config)
    var passed = false
    let operation = Task {
        defer { transport.invalidateAndCancel() }
        let newer = try await IslandRelease.latest(installed: "1.9.99", session: transport)
        let same = try await IslandRelease.latest(installed: "1.10.0", session: transport)
        passed = newer?.tag_name == "v1.10.0" && same == nil
    }
    let timeout = Date().addingTimeInterval(4)
    while !passed && Date() < timeout { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(passed)
    print("Passed numerical GitHub version checks and an anonymous update query using an offline response.")
}

@MainActor private func checkActivityUI() {
    _ = NSApplication.shared
    let domain = "NotchIslandActivityTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(false, forKey: "activities.updates")
    let activities = IslandActivities(prefs: prefs, installed: "1.2.0")
    let menu = NSMenu()
    activities.addMenu(to: menu)
    let live = menu.item(withTitle: "Live Activities")!.submenu!
    precondition(live.item(withTitle: "Upcoming Events…")?.state == .off)
    precondition(live.item(withTitle: "Downloads…")?.state == .off)
    precondition(activities.swipesEnabled)
    let now = Date()
    activities.tick(power: IslandPower(percent: 35, connected: false, charging: false), now: now)
    precondition(activities.current == nil && activities.sweepStart == nil)
    activities.tick(power: IslandPower(percent: 35, connected: true, charging: true), now: now)
    precondition(activities.sweepStart == now)
    guard let card = activities.current else { preconditionFailure("Missing charging card") }
    let capped = IslandActivity.power(.limit, IslandPower(percent: 80, connected: true, charging: false), limit: 80)
    precondition(capped.progress == 1 && capped.battery?.percent == 80)
    let connected = IslandActivity.power(.pluggedIn, .init(percent: 35, connected: true, charging: false), limit: nil)
    let charging = IslandActivity.power(.charging, .init(percent: 35, connected: true, charging: true), limit: nil)
    precondition(connected.id == charging.id && connected.title != charging.title)
    let timer = IslandActivity(kind: .timer, id: "timer", title: "Almost done", reading: "0:09",
                               progress: 0.9, action: .timer(UUID()))
    let finished = IslandActivity(kind: .timerDone, id: "done", title: "Time’s up", reading: "Done", action: timer.action)
    precondition(timer.presentationID == finished.presentationID)
    let event = IslandActivity(kind: .calendar, id: "event", title: "Calendar event", reading: "In 1m",
                               trailing: "11:45 AM", action: .calendar)
    let file = IslandActivity(kind: .download, id: "file", title: "A very long filename.zip", reading: "58%", progress: 0.58)
    for width: CGFloat in [164, 190, 239] {
        let geo = Geo(notchH: 32, notchW: width)
        for sample in [card, capped, timer, finished, event, file] {
            let layout = ActivityLayout(sample, in: geo)
            precondition(layout.width <= geo.ow && layout.width - geo.notchW >= 184)
            precondition(layout.twoRows == (sample == event || sample == file))
            let view = LiveActivityView(card: sample, geometry: geo, expanded: false, perform: {})
                .background {
                    AlbumGlass(shape: .init(bottomLeadingRadius: layout.radius, bottomTrailingRadius: layout.radius),
                               palette: .graphite, showWave: false, motionTime: 0, levels: BeatLevels())
                }
            let image = ImageRenderer(content: view).cgImage
            precondition(image?.width == Int(layout.width) && image?.height == Int(layout.height))
            let size = CGSize(width: layout.width, height: layout.height)
            let path = ChargingSweep.perimeter(size: size, radius: layout.radius)
            precondition(path.boundingRect.width >= size.width - 4 && path.boundingRect.maxY <= size.height)
            precondition(path.boundingRect.height >= size.height - 2)
            if sample.action != nil {
                let rect = layout.actionRect(at: CGPoint(x: 0, y: layout.height))
                precondition(rect.minX >= width / 2 && rect.maxX < layout.width / 2)
                precondition(rect.minY > 0 && rect.maxY < layout.height)
                if sample == event { precondition(rect.maxY <= layout.height - geo.notchH) }
                if sample == timer { precondition(rect.midY == layout.height / 2) }
            }
        }
    }
    activities.tick(power: IslandPower(percent: 36, connected: true, charging: true), now: now.addingTimeInterval(5))
    precondition(activities.current == nil && activities.sweepStart == nil)
    print("Passed alert identities, actual charge vs. limit, ring paths, action bounds and three camera widths.")
}
