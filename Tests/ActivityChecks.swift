import SwiftUI
import AppKit
import IOKit.ps

@MainActor func checkActivities() throws {
    checkPowerEvents()
    checkTwoFingerSwipe()
    checkActivityPriority()
    try checkDownloadEvents()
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
    precondition(step(20, 0) == nil)
    precondition(step(19, 1) == .low)
    precondition(step(20, 2) == nil && step(19, 3) == nil)
    precondition(step(2, 4) == .critical && step(1, 5) == nil)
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
    print("Passed internal battery, charge limits, AC transitions, sleep jumps, 19% and 2% alerts.")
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
    precondition(baseline.isEmpty)
    try fm.removeItem(at: old)
    let partial = directory.appendingPathComponent("sample.zip.crdownload")
    try Data(count: 2048).write(to: partial)
    let changes = try tracker.scan(directory, now: date)
    guard case .showing(let initial) = changes.first else { preconditionFailure("No download activity") }
    precondition(initial.title == "sample.zip" && initial.progress == nil)
    try Data(count: 4096).write(to: partial)
    let growth = try tracker.scan(directory, now: date, namesChanged: false)
    guard case .refreshing(let updated) = growth.first else { preconditionFailure("No byte update") }
    precondition(updated.reading != initial.reading)
    let final = partial.deletingPathExtension()
    try fm.moveItem(at: partial, to: final)
    let done = try tracker.scan(directory, now: date)
    guard case .showing(let completed) = done.first else { preconditionFailure("No completion") }
    precondition(completed.kind == .downloaded && completed.action == .reveal(final))
    precondition(initial.presentationID == updated.presentationID && updated.presentationID == completed.presentationID)

    try Data([5]).write(to: old)
    _ = try tracker.scan(directory, now: date)
    try fm.removeItem(at: old)
    let cancelled = try tracker.scan(directory, now: date)
    precondition(cancelled == [.cancelled("stale.part")])
    let safari = directory.appendingPathComponent("Photo.png.download", isDirectory: true)
    try fm.createDirectory(at: safari, withIntermediateDirectories: true)
    let info = ["DownloadEntryProgressBytesSoFar": 240, "DownloadEntryProgressTotalToLoad": 600]
    try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        .write(to: safari.appendingPathComponent("Info.plist"))
    let package = try tracker.scan(directory, now: date)
    guard case .showing(let file) = package.first else { preconditionFailure("No Safari progress") }
    precondition(file.title == "Photo.png" && file.reading == "40%" && file.progress == 0.4)
    print("Passed temporary download start, progress, rename, cancellation, abandoned file and Safari package checks.")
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
    precondition(IslandRelease.page.absoluteString == "https://github.com/William168899/Notcha/releases/latest")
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
        let newer = try await IslandRelease.check(installed: "1.9.99", session: transport)
        let same = try await IslandRelease.check(installed: "1.10.0", session: transport)
        passed = newer == "v1.10.0" && same == nil
    }
    let timeout = Date().addingTimeInterval(4)
    while !passed && Date() < timeout { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
    operation.cancel()
    precondition(passed && IslandRelease.page.host == "github.com")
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
                .background(ActivityBackdrop(layout: layout, geometry: geo))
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
