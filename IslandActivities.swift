import AppKit
import SwiftUI
import IOKit.ps
import EventKit

// Use the built-in pack, never a headset or a UPS. Max Capacity is the scale
// used for Current Capacity, not the user's charge limit.
struct IslandPower: Equatable {
    let percent: Int
    let connected: Bool
    let charging: Bool
    var charged = false

    static func reading(_ properties: [String: Any]) -> Self? {
        guard properties[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              (properties[kIOPSIsPresentKey] as? Bool) != false,
              let current = properties[kIOPSCurrentCapacityKey] as? Int,
              let maximum = properties[kIOPSMaxCapacityKey] as? Int,
              maximum > 0, (0...maximum).contains(current),
              let source = properties[kIOPSPowerSourceStateKey] as? String,
              source == kIOPSBatteryPowerValue || source == kIOPSACPowerValue else { return nil }
        let charging = properties[kIOPSIsChargingKey] as? Bool == true
        return Self(percent: Int((Double(current) * 100 / Double(maximum)).rounded()),
                    connected: source == kIOPSACPowerValue || charging, charging: charging,
                    charged: properties[kIOPSIsChargedKey] as? Bool == true)
    }

    static func read() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            if let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let reading = reading(data) { return reading }
        }
        return nil
    }
}

struct PowerAlerts {
    enum Event: Equatable {
        case pluggedIn, charging, full, limit, stopped, low, critical
    }
    static let lowLevel = 20
    static let criticalLevel = 2
    private(set) var previous: IslandPower?
    private var stoppedAt: Date?
    private var announcedFull = false
    private var announcedLow = false
    private var announcedCritical = false

    mutating func observe(_ power: IslandPower, limit: Int?, now: Date) -> Event? {
        let prior = previous
        defer { previous = power }
        let level = power.percent
        // Re-arm only after a recovery, not on a one-point fluctuation.
        if level >= Self.lowLevel + 2 || (power.connected && level > Self.lowLevel) { announcedLow = false }
        if level >= Self.criticalLevel + 3 || (power.connected && level > Self.criticalLevel) { announcedCritical = false }
        guard power.connected else {
            stoppedAt = nil
            announcedFull = false
            if level <= Self.criticalLevel && !announcedCritical {
                announcedLow = true
                announcedCritical = true
                return .critical
            }
            if level <= Self.lowLevel && !announcedLow {
                announcedLow = true
                return .low
            }
            return nil
        }

        let reachedTarget = limit.map { level >= $0 } ?? false
        let full = level == 100 || (power.charged && !power.charging)
        guard let prior else {
            announcedFull = full || reachedTarget
            return nil
        }
        if !prior.connected {
            announcedFull = full || reachedTarget
            return .pluggedIn
        }
        if power.charging {
            stoppedAt = nil
            if level <= (limit ?? 100) - 5 { announcedFull = false }
        } else if prior.charging {
            stoppedAt = now
        }
        // Charge management may stop a little below the selected cap. Wait
        // through short pauses and describe the measured level in automatic mode.
        let settled = stoppedAt.map { now.timeIntervalSince($0) >= 8 } ?? false
        let nearTarget = limit.map { level >= $0 - 3 } ?? false
        if !announcedFull {
            if full || reachedTarget || (settled && (nearTarget || (limit == nil && level >= 77))) {
                announcedFull = true
                if level == 100 { return .full }
                if reachedTarget || nearTarget { return .limit }
                return .stopped
            }
        }
        if !prior.charging && power.charging && !announcedFull { return .charging }
        return nil
    }
}

// Physical two-finger travel, independent of the user's natural scrolling
// preference. Lock the axis early, and never start midway through a scroll.
struct TrackSwipe {
    enum Direction { case next, previous }
    private enum Axis { case pending, horizontal, vertical }
    private var axis = Axis.pending
    private var tracking = false
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var fired = false
    var capturesScroll: Bool { tracking && axis == .horizontal }

    mutating func consume(inside: Bool, phase: NSEvent.Phase, momentum: Bool, precise: Bool,
                          inverted: Bool, x: CGFloat, y: CGFloat) -> Direction? {
        guard inside, precise, !momentum, !phase.isEmpty,
              phase.isDisjoint(with: [.cancelled, .ended, .mayBegin]) else {
            self = Self()
            return nil
        }
        if phase.contains(.began) {
            self = Self()
            tracking = true
        }
        guard tracking, !fired, axis != .vertical else { return nil }
        dx += inverted ? x : -x
        dy += abs(y)
        if axis == .pending && max(abs(dx), dy) >= 9 {
            axis = abs(dx) > dy * 1.65 ? .horizontal : .vertical
        }
        guard axis == .horizontal, abs(dx) >= 48, abs(dx) > dy * 1.65 else { return nil }
        fired = true
        // Match the physical swipe to the transport buttons on either side.
        return dx > 0 ? .next : .previous
    }
}

// An activity has a stable identity while the reading or progress changes.
// A later tick never extends a card's lifetime just because its digits changed.
struct IslandActivity: Identifiable, Equatable {
    enum Kind: Equatable {
        case power(PowerAlerts.Event), timer, timerDone, download, downloaded, calendar, update, airPods
    }
    enum Action: Equatable {
        case reveal(URL), release, calendar, timer(UUID)
    }
    enum Channel: Hashable { case power, timer, download, calendar, update, airPods }

    let kind: Kind
    let id: String
    let title: String
    let reading: String
    var progress: Double? = nil
    var trailing: String? = nil
    var action: Action? = nil
    // A charge target can be complete while the battery itself is only 80% full.
    var battery: IslandPower? = nil
    var headphones: HeadphoneSnapshot? = nil
    var quietTransfer = false

    var channel: Channel {
        switch kind {
        case .power: return .power
        case .airPods: return .airPods
        case .timer, .timerDone: return .timer
        case .download, .downloaded: return .download
        case .calendar: return .calendar
        case .update: return .update
        }
    }

    var isBatteryWarning: Bool { kind == .power(.low) || kind == .power(.critical) }

    var priority: Int {
        switch kind {
        case .power(.critical): return 100
        case .power(.low): return 95
        case .timerDone: return 90
        case .power: return 85
        case .airPods: return 80
        case .calendar: return 75
        case .downloaded: return 70
        case .timer: return 65
        case .update: return 55
        case .download: return 45
        }
    }

    var duration: TimeInterval {
        switch kind {
        case .power(.critical): return 10
        case .power(.low), .timerDone, .calendar: return 6
        case .downloaded: return 4.5
        case .update: return 9
        case .power: return 3.6
        case .airPods: return HeadphoneSession.announcementDuration
        case .download: return 3
        case .timer: return 3
        }
    }

    static func power(_ event: PowerAlerts.Event, _ reading: IslandPower, limit: Int?) -> Self {
        let title: String
        switch event {
        case .pluggedIn: title = reading.charging ? "Charging" : "Power connected"
        case .charging: title = "Charging"
        case .full: title = "Fully charged"
        case .limit: title = "Charge limit reached"
        case .stopped: title = "Charged to \(reading.percent)%"
        case .low: title = "Low battery"
        case .critical: title = "Connect power now"
        }
        let maximum = event == .limit ? (limit ?? 100) : 100
        // Some adapters report connection before delivering current. Reuse
        // the same card so the label changes without a second entrance.
        let identity = event == .pluggedIn ? PowerAlerts.Event.charging : event
        return Self(kind: .power(event), id: "power-\(identity)", title: title,
                    reading: "\(reading.percent)%", progress: min(1, Double(reading.percent) / Double(maximum)),
                    battery: reading)
    }
}

struct ActivityBoard {
    // Arrival order breaks ties. Only a visible card starts its display clock.
    // Time-sensitive progress is refreshed in place, and obsolete alerts are
    // discarded even if a higher-priority card kept them off screen.
    private struct Entry {
        var card: IslandActivity
        var duration: TimeInterval
        var expires: Date?
        var discardAfter: Date
        func active(_ now: Date) -> Bool { (expires ?? discardAfter) > now }
    }
    private var entries: [Entry] = []

    mutating func put(_ card: IslandActivity, now: Date, duration: TimeInterval? = nil) {
        entries.removeAll { !$0.active(now) }
        let life = duration ?? card.duration
        let queued = card.kind == .timerDone || card.kind == .calendar || card.kind == .downloaded
        entries.removeAll { entry in
            guard entry.card.channel == card.channel, entry.card.id != card.id else { return false }
            if card.channel == .timer { return entry.card.kind != .timerDone }
            if card.channel == .download { return entry.card.kind != .downloaded }
            return !queued
        }
        if let index = index(of: card) {
            entries[index].card = card
            if duration != nil || card.kind == .calendar {
                entries[index].duration = life
                if entries[index].expires != nil { entries[index].expires = now.addingTimeInterval(life) }
            }
            return
        }
        let brief = card.kind == .timer || card.kind == .download || card.channel == .power
        let maxDelay: TimeInterval = brief ? life : 60
        // A low charge can be reached while a full-screen movie is hiding
        // the island. Keep the warning eligible until visible or reconnected.
        let expiry = card.isBatteryWarning ? Date.distantFuture : now.addingTimeInterval(maxDelay)
        entries.append(Entry(card: card, duration: life, expires: nil, discardAfter: expiry))
    }

    private func index(of card: IslandActivity) -> Int? {
        entries.firstIndex { $0.card.channel == card.channel && $0.card.id == card.id }
    }

    mutating func refresh(_ card: IslandActivity) {
        if let i = index(of: card) { entries[i].card = card }
    }

    mutating func clear(_ channel: IslandActivity.Channel) { entries.removeAll { $0.card.channel == channel } }
    mutating func dismiss(_ card: IslandActivity) {
        if let i = index(of: card) { entries.remove(at: i) }
    }
    mutating func retainCalendar(_ ids: Set<String>) {
        entries.removeAll { $0.card.channel == .calendar && !ids.contains($0.card.id) }
    }
    mutating func retainTimers(_ timers: [IslandCountdown]) {
        let live = Set(timers.filter { $0.completed || $0.running }.map(\.id))
        entries.removeAll {
            if case .timer(let id) = $0.card.action { return !live.contains(id) }
            return false
        }
    }

    mutating func cancelDownload(id: String) {
        entries.removeAll { $0.card.channel == .download && $0.card.id == id }
    }

    mutating func suspend() {
        entries.removeAll { !$0.card.isBatteryWarning || $0.expires != nil }
    }

    mutating func refreshPower(_ reading: IslandPower, limit: Int?) {
        guard case .power(let event) = entries.first(where: { $0.card.channel == .power })?.card.kind else { return }
        if (event == .low && reading.percent > PowerAlerts.lowLevel) ||
            (event == .critical && reading.percent > PowerAlerts.criticalLevel) {
            clear(.power)
            return
        }
        let state: PowerAlerts.Event = event == .charging && !reading.charging ? .pluggedIn : event
        refresh(.power(state, reading, limit: limit))
    }

    mutating func refreshHeadphones(_ card: IslandActivity) {
        // Disconnecting one pair can leave another connected without announcing a new connection.
        entries.removeAll { $0.card.channel == .airPods && $0.card.id != card.id }
        refresh(card)
    }

    func showingFinishedTimer(at now: Date) -> Bool {
        entries.contains { $0.card.kind == .timerDone && $0.active(now) }
    }

    mutating func visible(at date: Date, canDisplay: Bool = true) -> IslandActivity? {
        entries.removeAll { !$0.active(date) }
        guard let best = entries.indices.max(by: { entries[$0].card.priority < entries[$1].card.priority }) else { return nil }
        if canDisplay && entries[best].expires == nil {
            let duration = entries[best].duration
            entries[best].expires = date.addingTimeInterval(duration)
        }
        return entries[best].card
    }
}

struct CountdownHighlights {
    private var previous: [UUID: IslandCountdown] = [:]
    private(set) var featured: UUID?

    mutating func update(_ timers: [IslandCountdown], now: Date, board: inout ActivityBoard) {
        defer { previous = Dictionary(uniqueKeysWithValues: timers.map { ($0.id, $0) }) }
        board.retainTimers(timers)
        let completed = timers.filter { $0.completed && previous[$0.id]?.completed != true }
        for finished in completed {
            let title = finished.label == "Timer" ? "Time’s up" : finished.label
            board.put(IslandActivity(kind: .timerDone, id: "done-\(finished.id)", title: title,
                                     reading: "Done", action: .timer(finished.id)), now: now)
        }
        if let first = completed.first { featured = first.id }
        if let featured, !timers.contains(where: { $0.id == featured && ($0.running || $0.completed) }) {
            self.featured = nil
        }
        // Don't let the next second of a parallel timer hide the Dismiss button.
        if board.showingFinishedTimer(at: now) { return }
        let running = timers.filter(\.running).sorted { $0.remaining < $1.remaining }
        let urgent = running.first { $0.remaining <= 10 }
        let started = running.first { previous[$0.id]?.running != true }
        guard let item = urgent ?? started ?? running.first(where: { $0.id == featured }) else { return }
        let lastSeconds = item.remaining <= 10
        let card = IslandActivity(kind: .timer, id: "timer-\(item.id)", title: lastSeconds ? "Almost done" : "Timer running",
                                  reading: fmt(item.remaining),
                                  progress: lastSeconds ? Double(item.remaining) / 10 : nil,
                                  action: .timer(item.id))
        if lastSeconds || started != nil {
            featured = item.id
            board.put(card, now: now, duration: lastSeconds ? 1.6 : nil)
        } else {
            board.refresh(card)
        }
    }
}

@MainActor protocol ActivityCalendar: AnyObject {
    func request(_ completion: @escaping @MainActor @Sendable (Bool) -> Void)
    func fetch(now: Date, completion: @escaping @MainActor @Sendable ([IslandAppointment]) -> Void)
}

extension IslandCalendar: ActivityCalendar {}

@MainActor
final class IslandActivities: NSObject, ObservableObject {
    @Published private(set) var current: IslandActivity?
    // The announcement expires, but this state lives until the watch folder
    // reports completion, cancellation or loss of access.
    @Published private(set) var transfer: IslandActivity?
    private var canDisplay = true
    @Published private(set) var sweepStart: Date?
    @Published private(set) var swipeFeedback: TrackSwipe.Direction?
    private var swipeReset: DispatchWorkItem?
    private var board = ActivityBoard()
    private var battery = PowerAlerts()
    private var highlights = CountdownHighlights()
    private var agenda = AgendaHighlights()
    private var appointments = [IslandAppointment]()
    private let calendarAllowed: () -> Bool
    private let makeCalendar: () -> ActivityCalendar
    private var calendar: ActivityCalendar?
    private var calendarPending = false
    private var calendarGeneration = 0
    private var nextRefresh = Date.distantPast
    private var downloads: DownloadFolderObserver?
    private var downloadGeneration = 0
    private var downloadUnavailable = false
    @Published private(set) var inactive = false
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionInactive = false
    private var locked = false
    private var deferredTimers: [IslandCountdown]?
    private let headphones: HeadphoneMonitor
    private let prefs: UserDefaults
    private var updateTask: Task<Void, Never>?
    private var manualCheck = false
    private lazy var updateWindow = UpdateWindow(installed: installed, cancelCheck: { [weak self] in
        guard let self, self.manualCheck else { return }
        self.manualCheck = false
        self.updateTask?.cancel()
        self.updateTask = nil
        self.updateLabels()
    }) { [weak self] in
        self?.checkRelease(manual: true)
    }
    private var nextCheck: Date
    private let installed: String
    private var available: String?
    private weak var updateItem: NSMenuItem?
    private weak var checkItem: NSMenuItem?
    private weak var calendarItem: NSMenuItem?
    private weak var downloadsItem: NSMenuItem?
    private weak var folderItem: NSMenuItem?
    private var observesCalendar = false

    var calendarEnabled: Bool { enabled(.calendar) && calendarAllowed() }
    var requestingCalendar: Bool { calendarPending }
    var watchingDownloads: Bool { downloads != nil && !downloadUnavailable }
    func setUpDownloads() { chooseFolder() }
    func setUpCalendar() {
        if !calendarEnabled { toggleCalendar() }
    }

    private enum Option: String {
        case power, timers, swipes, updates, calendar, folder, chargeTarget, lastCheck, availableTag, airPods
        var key: String { "activities." + rawValue }
    }

    private func enabled(_ option: Option) -> Bool {
        (prefs.object(forKey: option.key) as? Bool) ?? (option != .calendar)
    }

    var swipesEnabled: Bool { enabled(.swipes) }
    private var chargeTarget: Int? {
        let limit = prefs.integer(forKey: Option.chargeTarget.key)
        return (50...100).contains(limit) ? limit : nil
    }

    init(prefs: UserDefaults = MusicPlayer.preferences,
         headphones: HeadphoneMonitor? = nil,
         calendarAllowed: @escaping () -> Bool = { IslandCalendar.allowed },
         makeCalendar: @escaping () -> ActivityCalendar = { IslandCalendar() },
         installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        self.prefs = prefs
        self.headphones = headphones ?? HeadphoneMonitor()
        self.calendarAllowed = calendarAllowed
        self.makeCalendar = makeCalendar
        self.installed = installed
        let last = prefs.object(forKey: Option.lastCheck.key) as? Date ?? .distantPast
        nextCheck = last > Date() ? .distantPast : last.addingTimeInterval(24 * 60 * 60)
        if let tag = prefs.string(forKey: Option.availableTag.key), IslandRelease.newer(tag, than: installed) {
            available = tag
        }
        super.init()
    }

    func refreshHeadphones() {
        guard enabled(.airPods) else {
            headphones.stop()
            board.clear(.airPods)
            return
        }
        headphones.start { [weak self] device, announce in
            self?.headphonesChanged(device, announce: announce)
        }
    }

    func start() {
        refreshHeadphones()
        if let folder = prefs.url(forKey: Option.folder.key), folder.isFileURL { observe(folder: folder) }
        if calendarEnabled { enableCalendar() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(sessionChanged(_:)), name: name, object: nil)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(sessionChanged(_:)),
                                                               name: .init(name), object: nil)
        }
        if enabled(.updates), Date() >= nextCheck { checkRelease(manual: false) }
        updateLabels()
    }

    // The display can wake before the active user returns or unlocks the Mac.
    @objc func sessionChanged(_ event: Notification) {
        switch event.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: screensAsleep = true
        case NSWorkspace.screensDidWakeNotification: screensAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false
        case .init("com.apple.screenIsLocked"): locked = true
        case .init("com.apple.screenIsUnlocked"): locked = false
        default: return
        }
        let shouldPause = systemAsleep || screensAsleep || sessionInactive || locked
        guard shouldPause != inactive else { return }
        inactive = shouldPause
        downloads?.setPaused(shouldPause)
        if shouldPause {
            headphones.sleep()
            current = nil
            sweepStart = nil
            board.suspend()
            appointments = []
            calendarGeneration += 1
        } else {
            headphones.wake()
            nextRefresh = .distantPast
            if let timers = deferredTimers {
                deferredTimers = nil
                timersChanged(timers)
            }
        }
    }

    func tick(power: IslandPower?, now: Date) {
        guard !inactive else { return }
        headphones.tick(now)
        if let power, enabled(.power) {
            let previous = battery.previous
            if previous?.connected != power.connected { board.clear(.power) }
            if let event = battery.observe(power, limit: chargeTarget, now: now) {
                if event == .pluggedIn { sweepStart = now }
                board.put(.power(event, power, limit: chargeTarget), now: now)
            } else if previous != power {
                board.refreshPower(power, limit: chargeTarget)
            }
            if !power.connected || (sweepStart.map { now.timeIntervalSince($0) > 2 } ?? false) {
                if sweepStart != nil { sweepStart = nil }
            }
        }
        // Permission can change between the minute-spaced EventKit fetches.
        if calendarEnabled && !calendarPending {
            if calendar == nil || now >= nextRefresh { refreshCalendar(now) }
            agenda.update(appointments, at: now, board: &board)
        } else if calendar != nil && !calendarPending {
            clearCalendar()
        }
        if now >= nextCheck && enabled(.updates) { checkRelease(manual: false) }
        publish(now)
    }

    func headphonesChanged(_ device: HeadphoneSnapshot?, announce: Bool, manual: Bool = false,
                           now: Date = Date()) {
        guard !inactive else { return }
        if let device, device.family != nil {
            let card = IslandActivity(kind: .airPods, id: "headset-" + device.route.uid,
                                      title: device.route.name, reading: device.levels.summary, headphones: device)
            if announce && (manual || enabled(.airPods)) {
                board.put(card, now: now)
            } else {
                board.refreshHeadphones(card)
            }
        } else {
            board.clear(.airPods)
        }
        publish(now)
    }

    func timersChanged(_ timers: [IslandCountdown], now: Date = Date()) {
        guard enabled(.timers) else { return }
        // SwiftUI may deliver the final timer update while the screen is off.
        // Once complete the timer no longer ticks, so reconcile on resume.
        guard !inactive else { deferredTimers = timers; return }
        highlights.update(timers, now: now, board: &board)
        publish(now)
    }

    func setActivityVisibility(_ visible: Bool, now: Date = Date()) {
        guard canDisplay != visible else { return }
        canDisplay = visible
        publish(now)
    }

    private func publish(_ now: Date = Date()) {
        let next = inactive ? nil : board.visible(at: now, canDisplay: canDisplay)
        if next != current { current = next }
    }

    func acknowledge(_ card: IslandActivity) {
        guard current?.id == card.id else { return }
        board.dismiss(card)
        publish()
    }

    func showSwipe(_ direction: TrackSwipe.Direction) {
        swipeReset?.cancel()
        swipeFeedback = direction
        let work = DispatchWorkItem { [weak self] in self?.swipeFeedback = nil }
        swipeReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
    }

    // MARK: Calendar and Downloads are enabled only from the user's menu.

    private func clearCalendar() {
        calendarGeneration += 1
        appointments = []
        agenda = AgendaHighlights()
        calendar = nil
        board.clear(.calendar)
        updateLabels()
    }

    @objc nonisolated private func calendarChanged() {
        Task { @MainActor [weak self] in self?.nextRefresh = .distantPast }
    }

    private func enableCalendar() {
        prefs.set(true, forKey: Option.calendar.key)
        if calendarEnabled && !inactive { refreshCalendar(Date()) }
        updateLabels()
    }

    private func refreshCalendar(_ now: Date) {
        if calendar == nil {
            calendar = makeCalendar()
            updateLabels()
        }
        if !observesCalendar {
            observesCalendar = true
            NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged),
                                                   name: .EKEventStoreChanged, object: nil)
        }
        nextRefresh = now.addingTimeInterval(60)
        calendarGeneration += 1
        let generation = calendarGeneration
        calendar?.fetch(now: now) { [weak self] items in
            guard let self, self.calendarGeneration == generation, !self.inactive else { return }
            guard self.calendarEnabled else {
                self.clearCalendar()
                self.publish()
                return
            }
            self.appointments = items
            let date = Date()
            self.agenda.update(items, at: date, board: &self.board)
            self.publish(date)
        }
    }

    @objc private func toggleCalendar() {
        guard !calendarPending else { return }
        if calendarEnabled {
            prefs.set(false, forKey: Option.calendar.key)
            clearCalendar()
            publish()
            return
        }
        if calendarAllowed() { enableCalendar(); return }
        clearCalendar()
        publish()
        let store = makeCalendar()
        calendar = store
        calendarPending = true
        updateLabels()
        NSApp.activate(ignoringOtherApps: true)
        store.request { [weak self] granted in
            guard let self else { return }
            self.calendarPending = false
            if granted {
                self.enableCalendar()
            } else {
                self.calendar = nil
                self.prefs.set(false, forKey: Option.calendar.key)
                self.updateLabels()
                let alert = NSAlert()
                alert.messageText = "Calendar access is off"
                alert.informativeText = "To see upcoming events, allow full access for Notcha in System Settings → Privacy & Security → Calendars. Notcha only reads upcoming events."
                alert.runModal()
            }
        }
    }

    func downloadsChanged(_ snapshot: DownloadSnapshot?, now: Date = Date()) {
        let wasActive = transfer != nil
        let latest = snapshot?.card
        if latest != transfer { transfer = latest }
        if let latest {
            if wasActive {
                board.refresh(latest)
            } else if !inactive {
                board.put(latest, now: now)
            }
        } else {
            board.cancelDownload(id: "transfers")
        }
        if let finish = snapshot?.completion, !inactive { board.put(finish, now: now) }
        if downloadUnavailable != (snapshot == nil) {
            downloadUnavailable = snapshot == nil
            updateLabels()
        }
        if snapshot == nil {
            board.put(IslandActivity(kind: .download, id: "folder-missing",
                                     title: "Waiting for downloads folder", reading: "Retrying"), now: now)
        } else {
            board.cancelDownload(id: "folder-missing")
        }
        publish(now)
    }

    private func observe(folder: URL?) {
        downloadUnavailable = false
        downloadGeneration += 1
        let generation = downloadGeneration
        downloads = nil
        transfer = nil
        board.clear(.download)
        publish()
        prefs.set(folder, forKey: Option.folder.key)
        if let folder {
            let observer = DownloadFolderObserver(folder: folder) { [weak self] snapshot in
                guard let self, generation == self.downloadGeneration else { return }
                self.downloadsChanged(snapshot)
            }
            downloads = observer
            observer.start()
        }
        updateLabels()
    }

    @objc private func toggleDownloads() {
        if downloads != nil { observe(folder: nil) }
        else { chooseFolder() }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = prefs.url(forKey: Option.folder.key) ??
            FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.message = "Choose the folder your browser downloads to. Notcha checks download names and progress on this Mac."
        panel.prompt = "Watch Folder"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { observe(folder: url) }
    }

    // Background checks only refresh the notice. A menu or island click
    // opens the same in-app window and revalidates any cached version.
    @objc private func checkNow() { checkRelease(manual: true) }
    @objc func showUpdate() { checkRelease(manual: true) }

    private func checkRelease(manual: Bool) {
        if manual {
            guard updateWindow.begin() else { return }
            manualCheck = true
        }
        guard IslandVersion(installed) != nil else {
            if manual { updateWindow.failed(UpdateFailure.owner); manualCheck = false }
            return
        }
        guard updateTask == nil else { return }
        updateTask = Task { [weak self, installed] in
            guard !Task.isCancelled else { return }
            let session = UpdatePackage.session()
            defer { session.finishTasksAndInvalidate() }
            do {
                let release = try await IslandRelease.latest(installed: installed, session: session)
                guard let self, !Task.isCancelled else { return }
                if self.manualCheck { self.updateWindow.receive(release) }
                self.receivedRelease(release?.tag_name, manual: self.manualCheck, now: Date())
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.nextCheck = Date().addingTimeInterval(60 * 60)
                if self.manualCheck { self.updateWindow.failed(error) }
            }
            self?.manualCheck = false
            self?.updateTask = nil
            self?.updateLabels()
            self?.publish()
        }
        updateLabels()
    }

    private func receivedRelease(_ tag: String?, manual: Bool, now: Date) {
        let changed = tag != available
        available = tag
        prefs.set(tag, forKey: Option.availableTag.key)
        prefs.set(now, forKey: Option.lastCheck.key)
        nextCheck = now.addingTimeInterval(24 * 60 * 60)
        if manual || tag == nil { board.clear(.update) }
        if let tag, changed && !manual {
            board.put(IslandActivity(kind: .update, id: "release-" + tag, title: "Notcha update",
                                     reading: tag, action: .release), now: now)
        }
    }

    // MARK: Menu

    func addMenu(to menu: NSMenu) {
        func add(_ title: String, _ target: NSMenu, _ selector: Selector) -> NSMenuItem {
            let item = target.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            return item
        }
        func toggle(_ option: Option, title: String, in target: NSMenu) {
            let item = add(title, target, #selector(toggleOption(_:)))
            item.representedObject = option.rawValue
            item.state = enabled(option) ? .on : .off
        }
        let live = NSMenu(title: "Live Activities")
        live.autoenablesItems = false
        toggle(.power, title: "Battery Alerts", in: live)
        let limits = NSMenu(title: "Charge Limit Alert")
        for percent in [0, 50, 60, 70, 75, 80, 85, 90, 95, 100] {
            let item = add(percent == 0 ? "Automatic" : "\(percent)%", limits, #selector(selectLimit(_:)))
            item.tag = percent
            item.state = percent == (chargeTarget ?? 0) ? .on : .off
        }
        let threshold = live.addItem(withTitle: limits.title, action: nil, keyEquivalent: "")
        threshold.submenu = limits
        threshold.toolTip = "Sets the alert only. Your Mac still manages charging."
        toggle(.airPods, title: "AirPods Connections", in: live)
        toggle(.timers, title: "Timer Highlights", in: live)
        live.addItem(.separator())
        downloadsItem = add("Downloads…", live, #selector(toggleDownloads))
        folderItem = add("Change Downloads Folder…", live, #selector(chooseFolder))
        calendarItem = add("Upcoming Events…", live, #selector(toggleCalendar))
        menu.addItem(withTitle: live.title, action: nil, keyEquivalent: "").submenu = live
        toggle(.swipes, title: "Swipe to Change Tracks", in: menu)
        menu.addItem(.separator())
        updateItem = add("Update Notcha…", menu, #selector(showUpdate))
        checkItem = add("Check for Updates…", menu, #selector(checkNow))
        toggle(.updates, title: "Automatically Check for Updates", in: menu)
        updateLabels()
    }

    private func updateLabels() {
        downloadsItem?.state = downloads == nil ? .off : .on
        downloadsItem?.title = downloads == nil ? "Downloads…" : downloadUnavailable ? "Downloads · Retrying…" : "Downloads"
        folderItem?.isHidden = downloads == nil
        let events = calendarEnabled
        calendarItem?.state = events ? .on : .off
        calendarItem?.title = events ? "Upcoming Events" : "Upcoming Events…"
        calendarItem?.isEnabled = !calendarPending
        updateItem?.isHidden = available == nil
        if let available { updateItem?.title = "Update to \(available)…" }
        checkItem?.title = updateTask == nil ? "Check for Updates…" : "Checking for Updates…"
    }

    @objc private func selectLimit(_ item: NSMenuItem) {
        item.menu?.items.forEach { $0.state = $0 === item ? .on : .off }
        prefs.set(item.tag, forKey: Option.chargeTarget.key)
        battery = PowerAlerts()
        board.clear(.power)
        publish()
    }

    @objc private func toggleOption(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let option = Option(rawValue: key) else { return }
        let on = !enabled(option)
        item.state = on ? .on : .off
        prefs.set(on, forKey: option.key)
        switch option {
        case .power:
            battery = PowerAlerts()
            sweepStart = nil
            board.clear(.power)
        case .timers:
            deferredTimers = nil
            highlights = CountdownHighlights()
            board.clear(.timer)
        case .airPods:
            refreshHeadphones()
        case .updates:
            if on {
                checkRelease(manual: false)
            } else {
                if !manualCheck {
                    updateTask?.cancel()
                    updateTask = nil
                }
                board.clear(.update)
                updateLabels()
            }
        default: break
        }
        publish()
    }
}
