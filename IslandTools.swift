import SwiftUI
import AppKit
import CoreLocation
import UniformTypeIdentifiers

enum IslandPage { case home, chat, weather }

// Keep the cadence independent of SwiftUI updates and AppleScript sampling jitter.
final class PlaybackClock: ObservableObject {
    @Published private(set) var remaining = 0
    private var end: Date?
    private var ticker: Timer?

    deinit { ticker?.invalidate() }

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
        remaining = Int(ceil(left))
        guard remaining > 0 else { stop(); return }
        let next = candidate.addingTimeInterval(1 - Double(remaining))
        let timer = Timer(fire: next, interval: 1, repeats: true) { [weak self] _ in
            guard let self, let end = self.end else { return }
            self.remaining = Int(ceil(max(0, end.timeIntervalSinceNow)))
            if self.remaining == 0 { self.stop() }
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

@MainActor
final class IslandWeather: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    struct City: Codable, Identifiable {
        let id: Int
        let name: String
        let admin1: String?
        let country: String?
        let latitude: Double
        let longitude: Double
        var label: String { [name, admin1, country].compactMap { $0 }.joined(separator: ", ") }
    }
    struct Conditions: Decodable {
        let temperature_2m: Double
        let weather_code: Int
        let is_day: Int
        var symbol: String {
            switch weather_code {
            case 0: return is_day == 1 ? "sun.max.fill" : "moon.stars.fill"
            case 1, 2: return is_day == 1 ? "cloud.sun.fill" : "cloud.moon.fill"
            case 45, 48: return "cloud.fog.fill"
            case 51...57: return "cloud.drizzle.fill"
            case 61...67, 80...82: return "cloud.rain.fill"
            case 71...77, 85, 86: return "cloud.snow.fill"
            case 95...99: return "cloud.bolt.rain.fill"
            default: return "cloud.fill"
            }
        }
        var degrees: String { "\(Int(temperature_2m.rounded()))°F" }
    }
    private struct Forecast: Decodable { let current: Conditions }
    private struct Matches: Decodable { let results: [City]? }
    private let prefs = MusicPlayer.preferences
    private var manager: CLLocationManager?
    private var lookup: Task<Void, Never>?
    private var search: Task<Void, Never>?
    private var lastAttempt = Date.distantPast
    @Published private(set) var conditions: Conditions?
    @Published private(set) var status = ""
    @Published private(set) var matches: [City] = []
    @Published private(set) var searching = false
    @Published private(set) var searchError = ""
    @Published private(set) var city: City?
    @Published private(set) var automatic = false
    private var waiting = false
    private let session = URLSession(configuration: .ephemeral)

    override init() {
        super.init()
        automatic = prefs.bool(forKey: "weather.current")
        if let data = prefs.data(forKey: "weather.city") { city = try? JSONDecoder().decode(City.self, from: data) }
    }

    var label: String { automatic ? "Current location" : city?.label ?? "Local weather" }
    var contentHeight: CGFloat {
        if !matches.isEmpty { return 312 }
        return status.isEmpty && searchError.isEmpty && !searching ? 168 : 199
    }

    func select(_ place: City?) {
        lookup?.cancel()
        waiting = false
        manager?.stopUpdatingLocation()
        automatic = place == nil
        city = place
        conditions = nil
        prefs.set(automatic, forKey: "weather.current")
        prefs.set(place.flatMap { try? JSONEncoder().encode($0) }, forKey: "weather.city")
        refresh(force: true)
    }

    func disable() {
        lookup?.cancel()
        waiting = false
        manager?.stopUpdatingLocation()
        city = nil
        automatic = false
        status = ""
        conditions = nil
        prefs.removeObject(forKey: "weather.city")
        prefs.removeObject(forKey: "weather.current")
    }

    func refresh(force: Bool = false) {
        guard automatic || city != nil, force || Date().timeIntervalSince(lastAttempt) > 900 else { return }
        lastAttempt = Date()
        lookup?.cancel()
        if let city, !automatic { fetch(city.latitude, city.longitude); return }
        status = "Finding your location…"
        if manager == nil {
            let location = CLLocationManager()
            location.desiredAccuracy = kCLLocationAccuracyThreeKilometers
            manager = location
            location.delegate = self
        }
        guard let manager else { return }
        waiting = true
        if manager.authorizationStatus == .notDetermined {
            // The notch uses a nonactivating panel. Bring the app forward for
            // the system prompt only after the user chooses Use My Location.
            guard force else {
                status = "Choose Use My Location to allow weather updates."
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            manager.requestWhenInUseAuthorization()
        } else {
            locationManagerDidChangeAuthorization(manager)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard automatic else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if waiting || conditions == nil { waiting = true; manager.requestLocation() }
        case .denied, .restricted:
            waiting = false
            lookup?.cancel()
            conditions = nil
            status = "Location unavailable. Choose a city below."
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard automatic, waiting, let value = locations.last, value.horizontalAccuracy >= 0 else { return }
        waiting = false
        fetch(value.coordinate.latitude, value.coordinate.longitude)
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard automatic, waiting else { return }
        waiting = false
        status = "Location unavailable. Retry or choose a city."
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

    private func fetch(_ latitude: Double, _ longitude: Double) {
        status = "Updating weather…"
        lookup?.cancel()
        lookup = Task {
            do {
                let (data, response) = try await session.data(from: Self.forecastURL(latitude, longitude))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let result = try JSONDecoder().decode(Forecast.self, from: data)
                guard !Task.isCancelled else { return }
                conditions = result.current
                status = ""
            } catch {
                if !Task.isCancelled { status = "Couldn’t update weather. Try again." }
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
                let (data, _) = try await session.data(from: url.url!)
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
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 4) {
                Image(systemName: weather.conditions?.symbol ?? "cloud.sun.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 14))
                if let reading = weather.conditions {
                    Text(reading.degrees).monospacedDigit()
                }
            }.frame(height: 28).contentShape(Rectangle())
        }
        .help(weather.label + (weather.status.isEmpty ? "" : " · " + weather.status))
        .accessibilityLabel("Weather, " + (weather.conditions?.degrees ?? weather.label))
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
                    .disabled(!weather.automatic && weather.city == nil)
            }.overlay { Text("Weather").fontWeight(.bold) }
            HStack(spacing: 9) {
                Image(systemName: weather.conditions?.symbol ?? "cloud.sun.fill")
                    .symbolRenderingMode(.multicolor).font(.title2)
                if let reading = weather.conditions { Text(reading.degrees).font(.title2.bold()) }
                Text(weather.label).lineLimit(1).help(weather.label)
                Spacer(minLength: 0)
                Button { weather.select(nil) } label: {
                    Label(weather.automatic && weather.conditions != nil ? "Automatic" : "Use My Location",
                          systemImage: "location.fill")
                        .padding(.horizontal, 11).frame(height: 32)
                        .background(.white.opacity(0.13), in: Capsule())
                }.fixedSize()
            }
            HStack {
                TextField("City name or postal code", text: $name)
                    .textFieldStyle(.plain).onSubmit { weather.find(name) }
                if weather.searching { ProgressView().controlSize(.mini) }
                Button { weather.find(name) } label: { Image(systemName: "magnifyingglass") }.help("Search")
            }.padding(9).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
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
                Text("Approximate location or city search sent to")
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

    static func fileURL(_ data: Data) -> URL? {
        guard let value = URL(dataRepresentation: data, relativeTo: nil), value.isFileURL else { return nil }
        return value.standardizedFileURL
    }

    func receive(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) -> Bool {
        let type = UTType.fileURL.identifier
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        guard !files.isEmpty else { return false }
        var results = [URL?](repeating: nil, count: files.count)
        var left = files.count
        for (index, item) in files.enumerated() {
            item.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                DispatchQueue.main.async {
                    results[index] = data.flatMap(Self.fileURL)
                    left -= 1
                    if left == 0 {
                        var seen = Set<URL>()
                        let valid = results.compactMap { $0 }.filter { seen.insert($0).inserted }
                        if results.contains(nil) { self.warn("Some files couldn’t be read. Drag them again from Finder.") }
                        else { completion(valid) }
                    }
                }
            }
        }
        return true
    }

    func send(_ urls: [URL]) {
        guard sharing == nil, !urls.isEmpty else { return }
        guard urls.allSatisfy({ $0.isFileURL && FileManager.default.isReadableFile(atPath: $0.path) }),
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
    private func warn(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t share files"
        alert.informativeText = message
        alert.runModal()
    }
}
