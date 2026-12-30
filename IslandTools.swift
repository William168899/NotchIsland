import SwiftUI
import AppKit
import CoreLocation
import Network
import UniformTypeIdentifiers

enum IslandPage {
    case home, chat, weather, camera, clipboard
    var isPrivate: Bool { self == .camera || self == .clipboard || self == .chat }
}

// Keep the cadence independent of SwiftUI updates and AppleScript sampling jitter.
@MainActor final class PlaybackClock: ObservableObject {
    @Published private(set) var remaining = 0
    private var end: Date?
    private var ticker: Timer?

    isolated deinit { ticker?.invalidate() }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        end = nil
        if remaining != 0 { remaining = 0 }
    }

    func sync(remaining seconds: TimeInterval, at sample: Date, playing: Bool, force: Bool = false) {
        guard seconds.isFinite && seconds > 0 else { stop(); return }
        if !playing {
            ticker?.invalidate()
            ticker = nil
            end = nil
            if remaining != Int(ceil(seconds)) { remaining = Int(ceil(seconds)) }
            return
        }
        let candidate = sample.addingTimeInterval(seconds)
        if !force, let end, abs(end.timeIntervalSince(candidate)) < 0.3 { return }
        ticker?.invalidate()
        end = candidate
        let left = max(0, candidate.timeIntervalSinceNow)
        let value = Int(ceil(left))
        if remaining != value { remaining = value }
        guard remaining > 0 else { stop(); return }
        let next = candidate.addingTimeInterval(1 - Double(remaining))
        let timer = Timer(fire: next, interval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let end = self.end else { return }
                let value = Int(ceil(max(0, end.timeIntervalSinceNow)))
                if self.remaining != value { self.remaining = value }
                if self.remaining == 0 { self.stop() }
            }
        }
        timer.tolerance = 0.02
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

struct RemainingLabel: View {
    @ObservedObject var clock: PlaybackClock
    var body: some View { Text(fmt(clock.remaining)) }
}

// Core Location belongs to the app's foreground session. Keep the delegate alive
// across an authorization prompt, including a reply after the UI times out.
@MainActor
protocol WeatherLocationSource: AnyObject {
    var authorization: CLAuthorizationStatus { get }
    var onEvent: ((WeatherLocationEvent) -> Void)? { get set }
    func askPermission()
    func locate()
    func stop()
}

enum WeatherLocationEvent {
    case permissionChanged, unavailable
    case position(CLLocation)

    static func isRecent(_ location: CLLocation) -> Bool {
        CLLocationCoordinate2DIsValid(location.coordinate) && location.horizontalAccuracy >= 0
            && abs(location.timestamp.timeIntervalSinceNow) < 300
    }
}

@MainActor
private final class MacWeatherLocation: NSObject, WeatherLocationSource, @preconcurrency CLLocationManagerDelegate {
    var onEvent: ((WeatherLocationEvent) -> Void)?
    private var activation: Task<Void, Never>?
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.delegate = self
        return manager
    }()
    var authorization: CLAuthorizationStatus { manager.authorizationStatus }

    func askPermission() {
        activation?.cancel()
        // The island itself is a nonactivating NSPanel. Activation is asynchronous.
        // Wait for the foreground before making the one system permission request.
        NSApp.activate(ignoringOtherApps: true)
        activation = Task { [weak self] in
            for _ in 0..<30 {
                guard !Task.isCancelled, let self else { return }
                if self.authorization != .notDetermined { self.onEvent?(.permissionChanged); return }
                if NSApp.isActive {
                    self.manager.requestWhenInUseAuthorization()
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled { self?.onEvent?(.unavailable) }
        }
    }

    func locate() {
        if let location = manager.location, WeatherLocationEvent.isRecent(location) {
            onEvent?(.position(location))
        } else {
            // A one-shot request can finish immediately with a stale reading on
            // wake. Wait for one recent fix, bounded by IslandWeather's deadline.
            manager.startUpdatingLocation()
        }
    }

    func stop() {
        activation?.cancel()
        activation = nil
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onEvent?(.permissionChanged)
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let location = locations.last(where: WeatherLocationEvent.isRecent) {
            onEvent?(.position(location))
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        onEvent?(.unavailable)
    }
}

@MainActor
final class IslandWeather: ObservableObject {
    struct City: Codable, Identifiable {
        let id: Int
        let name: String
        let admin1: String?
        let country: String?
        let latitude: Double
        let longitude: Double
        var label: String { [name, admin1, country].compactMap { $0 }.joined(separator: ", ") }
    }

    struct Conditions: Codable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int

        // WMO current weather codes from Open-Meteo. Don't guess sunny
        // conditions before a response, or show the sun at night.
        private var description: (symbol: String, name: String) {
            let day = is_day == 1
            switch weather_code {
            case 0: return (day ? "sun.max.fill" : "moon.stars.fill", "Clear")
            case 1, 2: return (day ? "cloud.sun.fill" : "cloud.moon.fill", weather_code == 1 ? "Mostly clear" : "Partly cloudy")
            case 3: return ("cloud.fill", "Overcast")
            case 45, 48: return ("cloud.fog.fill", "Fog")
            case 51, 53, 55: return ("cloud.drizzle.fill", "Drizzle")
            case 56, 57, 66, 67: return ("cloud.sleet.fill", "Freezing precipitation")
            case 61, 63: return ("cloud.rain.fill", "Rain")
            case 65, 82: return ("cloud.heavyrain.fill", "Heavy rain")
            case 71, 73, 75, 77, 85, 86: return ("cloud.snow.fill", "Snow")
            case 80, 81: return (day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill", "Showers")
            case 95: return ("cloud.bolt.rain.fill", "Thunderstorm")
            case 96, 99: return ("cloud.hail.fill", "Thunderstorm with hail")
            default: return ("questionmark.circle", "Unknown conditions")
            }
        }
        var symbol: String { description.symbol }
        var name: String { description.name }
        var degrees: String { "\(Int(temperature_2m.rounded()))°F" }
    }

    enum Phase: Equatable {
        case idle, needsPermission, asking, locating, updating, blocked, locationFailed, networkFailed
        var busy: Bool { self == .asking || self == .locating || self == .updating }
    }
    private struct Forecast: Decodable { let current: Conditions }
    private struct Matches: Decodable { let results: [City]? }
    private let prefs: UserDefaults
    private let location: WeatherLocationSource
    var locationAccess: CLAuthorizationStatus { location.authorization }
    private let session: URLSession
    private let locationTimeout: Duration
    private let promptTimeout: Duration
    private var lookup: Task<Void, Never>?
    private var search: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var offline = false
    private var sleeping = false
    private var refreshTimer: Timer?
    private var nextUpdate = Date.distantPast {
        didSet {
            refreshTimer?.invalidate()
            refreshTimer = nil
            guard nextUpdate != .distantFuture else { return }
            let due = nextUpdate
            let timer = Timer(fire: due, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(now: max(due, Date())) }
            }
            refreshTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private struct CachedReading: Codable {
        let date: Date
        let conditions: Conditions
    }
    private(set) var lastReading: Date?
    private let shortcut: () async throws -> String
    private var failures = 0
    private var cacheKey: String { apple ? "weather.appleReading" : "weather.localReading" }
    private var shortcutError: ShortcutFailure?
    private enum ShortcutFailure: Error {
        case unavailable, timedOut, unreadable

        var message: String {
            switch self {
            case .unavailable: return "Check NotchIsland Weather in Shortcuts and its location permission."
            case .timedOut: return "Apple Weather took too long to respond."
            case .unreadable: return "The shortcut returned an unreadable temperature."
            }
        }
    }

    var showingLastReading: Bool {
        conditions != nil && (phase != .idle || (lastReading?.timeIntervalSinceNow ?? 0) <= -1800)
    }

    private func remember(_ value: Conditions) {
        let now = Date()
        conditions = value
        lastReading = now
        failures = 0
        phase = .idle
        nextUpdate = now.addingTimeInterval(1800)
        if automatic {
            let snapshot = CachedReading(date: now, conditions: value)
            prefs.set(try? JSONEncoder().encode(snapshot), forKey: cacheKey)
        }
    }

    @Published private(set) var conditions: Conditions?
    @Published private(set) var phase = Phase.idle
    @Published private(set) var matches: [City] = []
    @Published private(set) var searching = false
    @Published private(set) var searchError = ""
    @Published private(set) var city: City?
    @Published private(set) var apple = false
    @Published private(set) var automatic = false

    init(prefs: UserDefaults = MusicPlayer.preferences, location: WeatherLocationSource? = nil,
         session: URLSession? = nil, locationTimeout: Duration = .seconds(10), promptTimeout: Duration = .seconds(18),
         shortcut: @escaping () async throws -> String = IslandWeather.readShortcut) {
        self.prefs = prefs
        self.location = location ?? MacWeatherLocation()
        self.shortcut = shortcut
        self.locationTimeout = locationTimeout
        self.promptTimeout = promptTimeout
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.urlCache = nil
        self.session = session ?? URLSession(configuration: config)
        automatic = prefs.bool(forKey: "weather.current")
        apple = automatic && prefs.bool(forKey: "weather.apple")
        prefs.removeObject(forKey: apple ? "weather.localReading" : "weather.appleReading")
        if automatic, apple || self.location.authorization == .authorizedAlways,
           let data = prefs.data(forKey: cacheKey),
           let cached = try? JSONDecoder().decode(CachedReading.self, from: data),
           (-200...200).contains(cached.conditions.temperature_2m),
           (0..<7200).contains(Date().timeIntervalSince(cached.date)) {
            conditions = cached.conditions
            lastReading = cached.date
        } else {
            prefs.removeObject(forKey: cacheKey)
        }
        if !automatic, let data = prefs.data(forKey: "weather.city") {
            city = try? JSONDecoder().decode(City.self, from: data)
        }
        self.location.onEvent = { [weak self] event in self?.handle(event) }
    }

    isolated deinit {
        pathMonitor?.cancel()
        refreshTimer?.invalidate()
    }

    var label: String { apple ? "Apple Weather" : automatic ? "Current location" : city?.label ?? "Local weather" }
    var status: String {
        switch phase {
        case .idle: return ""
        case .needsPermission: return "Click the location icon to allow weather access."
        case .asking: return "Allow location access in the macOS prompt."
        case .locating: return "Finding your location…"
        case .updating: return "Updating weather…"
        case .blocked: return "Allow Notcha in Location Services or choose a city."
        case .locationFailed, .networkFailed:
            if let lastReading {
                return "Last reading at " + lastReading.formatted(date: .omitted, time: .shortened) + ". Retrying automatically."
            }
            if phase == .locationFailed { return "Waiting for your location. Retrying automatically." }
            return shortcutError?.message ?? "Couldn’t update weather. Retrying automatically."
        }
    }
    var contentHeight: CGFloat {
        if !matches.isEmpty { return 312 }
        return status.isEmpty && searchError.isEmpty && !searching ? 168 : 199
    }

    func start() {
        // 1.1.0 could save Use My Location but never get the system prompt.
        // Resume that explicit request once after migration to the app bundle.
        // A new install, a city choice or a denial never triggers a prompt.
        let resume = automatic && !prefs.bool(forKey: "weather.bundlePromptHandled")
        if resume { prefs.set(true, forKey: "weather.bundlePromptHandled") }
        refresh(force: resume)
    }

    func select(_ place: City?, useApple: Bool = false) {
        if place == nil, useApple, apple {
            refresh(force: true)
            return
        }
        reset()
        apple = useApple && place == nil
        prefs.set(apple, forKey: "weather.apple")
        automatic = place == nil
        city = place
        prefs.set(true, forKey: "weather.bundlePromptHandled")
        prefs.set(automatic, forKey: "weather.current")
        prefs.set(place.flatMap { try? JSONEncoder().encode($0) }, forKey: "weather.city")
        refresh(force: true)
    }

    func disable() {
        reset()
        pathMonitor?.cancel()
        pathMonitor = nil
        offline = false
        city = nil
        apple = false
        prefs.removeObject(forKey: "weather.apple")
        automatic = false
        prefs.removeObject(forKey: "weather.city")
        prefs.removeObject(forKey: "weather.current")
    }

    private func cancelRefresh() {
        nextUpdate = .distantFuture
        lookup?.cancel()
        timeout?.cancel()
        if phase == .locating || phase == .asking { location.stop() }
        if phase.busy { phase = .idle }
    }

    private func reset() {
        cancelRefresh()
        prefs.removeObject(forKey: cacheKey)
        shortcutError = nil
        failures = 0
        conditions = nil
        lastReading = nil
        phase = .idle
    }

    func refresh(force: Bool = false, now: Date = Date()) {
        if let lastReading, now.timeIntervalSince(lastReading) >= 7200 {
            self.lastReading = nil
            conditions = nil
            prefs.removeObject(forKey: cacheKey)
        }
        guard !sleeping, automatic || city != nil, !phase.busy, force || now >= nextUpdate else { return }
        watchNetwork()
        nextUpdate = .distantFuture
        if apple { fetchApple(); return }
        if let city, !automatic { fetch(city.latitude, city.longitude); return }
        switch location.authorization {
        case .authorizedAlways: beginLocating()
        case .notDetermined:
            guard force else { phase = .needsPermission; return }
            phase = .asking
            deadline(after: promptTimeout)
            location.askPermission()
        default: blocked()
        }
    }

    private func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            MainActor.assumeIsolated {
                guard let self, let monitor, self.pathMonitor === monitor else { return }
                self.networkChanged(available: path.status == .satisfied)
            }
        }
        monitor.start(queue: .main)
    }

    func networkChanged(available: Bool) {
        let reconnected = offline && available
        offline = !available
        guard reconnected, !sleeping else { return }
        if phase == .locationFailed || phase == .networkFailed || phase == .locating || phase == .updating {
            resume()
        }
    }

    func prepareForSleep() {
        sleeping = true
        // Retire the timeout as well as the lookup. A permission callback
        // received during sleep cannot start a location request.
        let awaitingGrant = phase == .asking
        cancelRefresh()
        if awaitingGrant { phase = .needsPermission }
    }

    // A wake, screen wake and session activation often arrive together. One
    // timer replaces all pre-sleep work and gives Wi-Fi a moment to reconnect.
    func resume(after delay: TimeInterval = 2) {
        sleeping = false
        guard automatic || city != nil else { return }
        let awaitingGrant = phase == .asking || phase == .needsPermission
        cancelRefresh()
        if automatic && !apple && awaitingGrant {
            switch location.authorization {
            case .authorizedAlways: phase = .idle
            case .notDetermined: phase = .needsPermission; return
            default: blocked(); return
            }
        }
        failures = 0
        nextUpdate = Date().addingTimeInterval(delay)
    }

    private func retry(_ failure: Phase) {
        phase = failure
        let delays: [TimeInterval] = apple ? [15, 60, 300] : [8, 25, 60, 120, 300]
        nextUpdate = Date().addingTimeInterval(delays[min(failures, delays.count - 1)])
        failures += 1
    }

    private func blocked() {
        reset()
        phase = .blocked
        nextUpdate = .distantFuture
    }

    private func beginLocating() {
        guard !sleeping, phase != .locating && phase != .updating else { return }
        phase = .locating
        deadline(after: locationTimeout)
        location.locate()
    }

    private func deadline(after limit: Duration) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: limit) } catch { return }
            guard !Task.isCancelled, let self, self.automatic else { return }
            if self.phase == .asking && self.location.authorization != .notDetermined {
                self.handle(.permissionChanged)
            } else {
                self.handle(.unavailable)
            }
        }
    }

    private func handle(_ event: WeatherLocationEvent) {
        guard automatic, !apple else { return }
        switch event {
        case .permissionChanged:
            switch location.authorization {
            case .authorizedAlways:
                if phase == .asking || phase == .needsPermission || phase == .blocked { beginLocating() }
            case .restricted, .denied: blocked()
            case .notDetermined:
                if phase != .asking { reset(); phase = .needsPermission }
            @unknown default: blocked()
            }
        case .unavailable:
            guard phase == .locating || phase == .asking else { return }
            timeout?.cancel()
            location.stop()
            if location.authorization == .denied || location.authorization == .restricted { blocked() }
            else if location.authorization == .notDetermined { phase = .needsPermission }
            else { retry(.locationFailed) }
        case .position(let value):
            guard phase == .locating, WeatherLocationEvent.isRecent(value) else { return }
            timeout?.cancel()
            location.stop()
            guard location.authorization == .authorizedAlways else {
                blocked(); return
            }
            fetch(value.coordinate.latitude, value.coordinate.longitude)
        }
    }

    // Run only after explicit selection. No coordinates are passed to Shortcuts.
    static func appleReading(_ raw: String, hour: Int) -> Conditions? {
        let text = raw.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "−", with: "-")
        guard let match = text.firstMatch(of: #/(-?[0-9]+(?:[.,][0-9]+)?)\s*°(?:\s*([fc])\b)?/#),
              let temp = Double(match.1.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let celsius = match.2.map { $0 == "c" } ?? (Locale.current.measurementSystem != .us)
        let degrees = celsius ? temp * 1.8 + 32 : temp
        guard (-200...200).contains(degrees) else { return nil }
        let codes = [("thunder",95),("storm",95),("hail",96),("freezing",66),("sleet",66),
                     ("snow",71),("flurr",71),("blizzard",71),("heavy rain",65),("drizzle",51),
                     ("shower",80),("rain",61),("fog",45),("haze",45),("mist",45),("smok",45),
                     ("partly",2),("mostly clear",1),("mostly sunny",1),("cloud",3),("overcast",3),
                     ("clear",0),("sunny",0)]
        let code = codes.first { text.contains($0.0) }?.1 ?? -1
        return Conditions(temperature_2m: degrees, weather_code: code, is_day: (6..<18).contains(hour) ? 1 : 0)
    }

    private nonisolated static func readShortcut() async throws -> String {
        try Task.checkCancellation()
        let task = Process()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = ["run", "NotchIsland Weather", "--output-type", "public.plain-text", "-o", file.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer {
            if task.isRunning { task.terminate() }
            try? FileManager.default.removeItem(at: file)
        }
        let deadline = ContinuousClock.now + .seconds(45)
        while task.isRunning {
            guard ContinuousClock.now < deadline else { throw ShortcutFailure.timedOut }
            try await Task.sleep(for: .milliseconds(200))
        }
        guard task.terminationStatus == 0 else { throw ShortcutFailure.unavailable }
        return try String(contentsOf: file, encoding: .utf8)
    }

    private func fetchApple() {
        phase = .updating
        lookup?.cancel()
        lookup = Task { [weak self, shortcut] in
            do {
                let raw = try await shortcut()
                guard let self, !Task.isCancelled, self.apple else { return }
                guard let reading = Self.appleReading(raw, hour: Calendar.current.component(.hour, from: Date())) else {
                    throw ShortcutFailure.unreadable
                }
                self.shortcutError = nil
                self.remember(reading)
            } catch {
                guard let self, !Task.isCancelled, self.apple else { return }
                self.shortcutError = error as? ShortcutFailure ?? .unavailable
                self.retry(.networkFailed)
            }
        }
    }

    static func forecastURL(_ latitude: Double, _ longitude: Double) -> URL {
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        func rounded(_ value: Double) -> String { String((value * 10).rounded() / 10) }
        url.queryItems = [.init(name: "latitude", value: rounded(latitude)),
                          .init(name: "longitude", value: rounded(longitude)),
                          .init(name: "current", value: "temperature_2m,weather_code,is_day"),
                          .init(name: "temperature_unit", value: "fahrenheit")]
        return url.url!
    }

    // Permission can change before the queued request starts or while the
    // forecast is in flight, even before Core Location delivers its callback.
    private func canUseForecast() -> Bool {
        guard !Task.isCancelled else { return false }
        guard !automatic || location.authorization == .authorizedAlways else {
            blocked()
            return false
        }
        return true
    }

    private func fetch(_ latitude: Double, _ longitude: Double) {
        phase = .updating
        lookup?.cancel()
        lookup = Task { [weak self, session] in
            guard self?.canUseForecast() == true else { return }
            do {
                let (data, response) = try await session.data(from: Self.forecastURL(latitude, longitude))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let result = try JSONDecoder().decode(Forecast.self, from: data)
                guard (-200...200).contains(result.current.temperature_2m) else { throw URLError(.cannotParseResponse) }
                guard let self, self.canUseForecast() else { return }
                self.remember(result.current)
            } catch {
                guard let self, self.canUseForecast() else { return }
                self.retry(.networkFailed)
            }
        }
    }

    func find(_ text: String) {
        search?.cancel()
        matches = []
        searchError = ""
        searching = false
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count >= 2 else {
            if !name.isEmpty { searchError = "Enter at least two characters." }
            return
        }
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "5")]
        searching = true
        search = Task {
            defer { if !Task.isCancelled { searching = false } }
            do {
                let (data, response) = try await session.data(from: url.url!)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let results = try JSONDecoder().decode(Matches.self, from: data)
                guard !Task.isCancelled else { return }
                matches = results.results ?? []
                if matches.isEmpty { searchError = "No cities found." }
            } catch {
                if !Task.isCancelled { searchError = "Search failed. Try again." }
            }
        }
    }
}

struct WeatherBadge: View {
    @ObservedObject var weather: IslandWeather
    var compact = false
    let open: () -> Void

    private var summary: String {
        if let reading = weather.conditions { return "\(reading.name), \(reading.degrees) · \(weather.label)" }
        return "Local weather"
    }

    private var action: String {
        switch weather.phase {
        case .blocked: return "Open Location Services"
        case .needsPermission: return "Use My Location"
        case .locationFailed, .networkFailed: return "Retry"
        default: return weather.city == nil && !weather.automatic ? "Use My Location" : "Refresh weather"
        }
    }

    private func refresh() {
        guard !weather.phase.busy else { return }
        if weather.phase == .blocked {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
        } else if weather.city == nil && !weather.automatic {
            weather.select(nil)
        } else {
            weather.refresh(force: true)
        }
    }

    var body: some View {
        Button(action: refresh) {
            HStack(spacing: compact ? 2 : 4) {
                if let reading = weather.conditions {
                    Image(systemName: reading.symbol)
                        .symbolRenderingMode(.multicolor)
                        .foregroundStyle(reading.symbol == "sun.max.fill" ? Color.yellow : .white)
                        .font(.system(size: compact ? 12 : 14, weight: .medium))
                        .overlay(alignment: .bottomTrailing) {
                            if weather.showingLastReading {
                                Image(systemName: "clock.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.black, .white)
                                    .font(.system(size: 9))
                                    .offset(x: 2, y: 2)
                            }
                        }
                } else if weather.phase.busy {
                    ProgressView().controlSize(.mini).frame(width: 15, height: 15)
                } else {
                    Image(systemName: weather.phase == .blocked ? "location.slash.fill" :
                            weather.phase == .locationFailed || weather.phase == .networkFailed ?
                            "arrow.clockwise" : "location.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Text(weather.conditions?.degrees ?? "—°F")
                    .font(.system(size: compact ? 11 : 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.84)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(summary)
        .accessibilityHint(weather.phase.busy ? weather.status : action)
        .help([summary, weather.status, weather.phase.busy ? "" : action, weather.apple ? "Apple Weather via Shortcuts" : "Right-click for settings · Open-Meteo"]
            .filter { !$0.isEmpty }.joined(separator: "\n"))
        .contextMenu {
            if !weather.status.isEmpty { Text(weather.status) }
            Button(action, action: refresh).disabled(weather.phase.busy)
            Button("Use Apple Weather via Shortcuts") { weather.select(nil, useApple: true) }
            Button("Use Open-Meteo at My Location") { weather.select(nil) }
            Button("Open Weather") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Weather.app")) }
            Button("Weather Settings…", action: open)
            if weather.automatic || weather.city != nil { Button("Turn Off Weather") { weather.disable() } }
            Divider()
            if weather.apple {
                Link("Apple Weather sources", destination: URL(string: "https://weatherkit.apple.com/legal-attribution.html")!)
            } else {
                Link("Weather by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
            }
        }
    }
}

struct WeatherPage: View {
    @ObservedObject var weather: IslandWeather
    @LyricState private var name = ""
    let back: () -> Void

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left").frame(height: 26) }
                Spacer()
                Button { weather.refresh(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .frame(width: 28).help("Refresh weather")
                    .disabled(weather.phase.busy || (!weather.automatic && weather.city == nil))
            }.buttonStyle(PressStyle()).overlay { Text("Weather").fontWeight(.bold) }
            HStack(spacing: 9) {
                Image(systemName: weather.conditions?.symbol ?? "location.circle")
                    .symbolRenderingMode(.multicolor).font(.title2)
                if let reading = weather.conditions { Text(reading.degrees).font(.title2.bold()) }
                Text(weather.label).lineLimit(1).help(weather.label)
                Spacer(minLength: 0)
                Button {
                    if weather.phase == .blocked {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                    } else if weather.automatic { weather.refresh(force: true) }
                    else { weather.select(nil) }
                } label: {
                    Label(weather.phase == .blocked ? "Location Services" :
                          weather.automatic && weather.conditions != nil ? "Automatic" : "Use My Location",
                          systemImage: "location.fill")
                        .padding(.horizontal, 11).frame(height: 32)
                        .background(IslandInset(shape: Capsule(), highlighted: true))
                }.fixedSize()
            }
            HStack {
                TextField("City name or postal code", text: $name)
                    .textFieldStyle(.plain).onSubmit { weather.find(name) }
                if weather.searching { ProgressView().controlSize(.mini) }
                Button { weather.find(name) } label: { Image(systemName: "magnifyingglass") }.help("Search")
            }.padding(9).background(IslandInset(shape: RoundedRectangle(cornerRadius: 11, style: .continuous)))
            if !weather.matches.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(weather.matches) { city in
                            Button { weather.select(city); back() } label: {
                                HStack {
                                    Text(city.label).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.left").foregroundStyle(.secondary)
                                }.padding(4).contentShape(Rectangle())
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if !weather.searchError.isEmpty || !weather.status.isEmpty {
                Text(weather.searchError.isEmpty ? weather.status : weather.searchError)
                    .foregroundStyle(.white.opacity(0.8)).font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Text(weather.apple ? "City search uses" : "Approximate location or city search sent to")
                Link("Open-Meteo", destination: URL(string: "https://open-meteo.com/")!).underline()
                Spacer()
                if weather.automatic || weather.city != nil {
                    Button("Turn Off") { weather.disable(); back() }.foregroundStyle(.white)
                }
            }.font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
        }
        .font(.system(size: 13, weight: .medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 22).padding(.bottom, 16)
        .onChange(of: name) { _, _ in weather.find("") }
        .onDisappear { weather.find("") }
    }
}

struct AirDropGlyph: View {
    var body: some View {
        Canvas { context, bounds in
            let center = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
            for radius in [3.0, 5.0, 7.0] {
                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: .degrees(120),
                           endAngle: .degrees(420), clockwise: false)
                context.stroke(arc, with: .foreground, style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
            context.fill(Path(ellipseIn: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2)), with: .foreground)
        }.accessibilityHidden(true)
    }
}

// Resolve every dropped URL before opening Apple's recipient picker. Only a
// drop on the AirDrop target or a deliberate share click can reach perform().
@MainActor
final class IslandFiles: NSObject, ObservableObject, NSSharingServiceDelegate {
    private var sharing: NSSharingService?

    nonisolated static func fileURL(_ data: Data) -> URL? {
        guard let value = URL(dataRepresentation: data, relativeTo: nil), value.isFileURL else { return nil }
        return value.standardizedFileURL
    }

    @MainActor final class Batch {
        private var results: [URL?]
        private var pending: Set<Int>
        private var done: (([URL], Int) -> Void)?
        private var deadline: Task<Void, Never>?
        private var progress: [Int: Progress] = [:]

        init(count: Int, timeout: Duration = .seconds(8), completion: @escaping ([URL], Int) -> Void) {
            results = Array(repeating: nil, count: count)
            pending = Set(0..<count)
            done = completion
            deadline = Task { [self] in
                do { try await Task.sleep(for: timeout) } catch { return }
                finish()
            }
        }

        func track(_ token: Progress, at i: Int) { if pending.contains(i) { progress[i] = token } }
        func resolve(_ url: URL?, at i: Int) {
            guard done != nil, pending.remove(i) != nil else { return }
            progress[i] = nil
            results[i] = url
            if pending.isEmpty { finish() }
        }
        func finish() {
            guard let completion = done else { return }
            done = nil
            deadline?.cancel()
            deadline = nil
            progress.values.forEach { $0.cancel() }
            progress.removeAll()
            var seen: Set<URL> = []
            let valid = results.compactMap { $0 }.filter { seen.insert($0).inserted }
            completion(valid, results.filter { $0 == nil }.count)
        }
    }

    func receive(_ providers: [NSItemProvider], forSharing: Bool = false,
                 completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let type = UTType.fileURL.identifier
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        guard !files.isEmpty else { return false }
        let batch = Batch(count: files.count) { [weak self] urls, failures in
            guard let self else { return }
            if urls.isEmpty { self.warn("No file could be read. Drag the files again from Finder."); return }
            if forSharing, failures > 0, !self.confirmPartial(urls.count, skipped: failures) { return }
            completion(urls)
            if !forSharing && failures > 0 {
                self.warn("Added \(urls.count) to the shelf. Couldn’t read \(failures). Try dragging those files again.", title: "Some files were skipped")
            }
        }
        for (i, item) in files.enumerated() {
            let job = item.loadDataRepresentation(forTypeIdentifier: type) { [weak batch] data, _ in
                let url = data.flatMap(Self.fileURL)
                let valid = url.flatMap { FileManager.default.isReadableFile(atPath: $0.path) ? $0 : nil }
                Task { @MainActor [weak batch] in batch?.resolve(valid, at: i) }
            }
            batch.track(job, at: i)
        }
        return true
    }

    private func confirmPartial(_ available: Int, skipped: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Share only the available files?"
        alert.informativeText = "AirDrop can share \(available). \(skipped) could not be read."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Continue to AirDrop")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func send(_ candidates: [URL]) {
        guard sharing == nil, !candidates.isEmpty else { return }
        let urls = candidates.filter { $0.isFileURL && FileManager.default.isReadableFile(atPath: $0.path) }
        if !urls.isEmpty && urls.count < candidates.count && !confirmPartial(urls.count, skipped: candidates.count - urls.count) { return }
        guard !urls.isEmpty,
              let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            warn("AirDrop is unavailable. Check the files, Wi-Fi and Bluetooth.")
            return
        }
        sharing = service
        service.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { sharing = nil }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        sharing = nil
        if (error as NSError).code != NSUserCancelledError { warn(error.localizedDescription) }
    }
    private func warn(_ message: String, title: String = "Couldn’t read or share files") {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
