import AppKit
import SwiftUI
import CoreAudio
import IOKit.ps

struct PodLevels: Equatable {
    var left: Int?
    var right: Int?
    var caseLevel: Int?
    var combined: Int?

    enum Part: String, CaseIterable {
        case left = "Left", right = "Right", pair = "Battery", box = "Case"

        var short: String {
            switch self {
            case .left: return "L"
            case .right: return "R"
            case .pair: return ""
            case .box: return "Case"
            }
        }
    }

    var values: [(part: Part, percent: Int)] {
        var result: [(Part, Int)] = []
        if let left { result.append((.left, left)) }
        if let right { result.append((.right, right)) }
        if result.isEmpty, let combined { result.append((.pair, combined)) }
        if let caseLevel { result.append((.box, caseLevel)) }
        return result
    }

    var summary: String {
        values.map { "\($0.part.rawValue) \($0.percent)%" }.joined(separator: ", ")
    }

    var budLevel: Int? { [left, right].compactMap { $0 }.min() ?? combined }

    static func percent(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID(), (0...100).contains(n.doubleValue),
                  n.doubleValue == Double(n.intValue) else { return nil }
            return n.intValue
        }
        guard let string = raw as? String else { return nil }
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("%") { text.removeLast() }
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (0...100).contains(value) else { return nil }
        return value
    }
}

struct BluetoothRoute: Equatable {
    let uid: String
    let name: String
    var model = ""

    var family: String? {
        let label = (model + " " + name).lowercased().filter { $0.isLetter || $0.isNumber }
        if label.contains("airpodsmax") { return "AirPods Max" }
        if label.contains("airpodspro") { return "AirPods Pro" }
        if label.contains("airpods") { return "AirPods" }
        return nil
    }

    // Match an address, when supplied, without retaining Bluetooth reports or
    // using a similarly named device's readings.
    var address: String? {
        guard let match = uid.firstMatch(of: #/(?i)(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}/#) else { return nil }
        return Self.normalize(String(match.output))
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isHexDigit }
    }

    func levels(in json: Data) -> PodLevels {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let radios = root["SPBluetoothDataType"] as? [[String: Any]] else { return PodLevels() }
        var byName: [[String: Any]] = []
        var byAddress: [[String: Any]] = []
        let target = address
        for radio in radios {
            guard let devices = radio["device_connected"] as? [[String: Any]] else { continue }
            for device in devices {
                for (label, raw) in device {
                    guard let properties = raw as? [String: Any] else { continue }
                    if let target, let mac = properties["device_address"] as? String,
                       Self.normalize(mac).count == 12 {
                        if Self.normalize(mac) == target { byAddress.append(properties) }
                        continue
                    }
                    if label.caseInsensitiveCompare(name) == .orderedSame { byName.append(properties) }
                }
            }
        }
        let matches = byAddress.isEmpty ? byName : byAddress
        guard matches.count == 1, let device = matches.first else { return PodLevels() }
        func value(_ suffix: String) -> Int? { PodLevels.percent(device["device_batteryLevel" + suffix]) }
        return PodLevels(left: value("Left"), right: value("Right"), caseLevel: value("Case"),
                         combined: value("Main") ?? value("Single") ?? value(""))
    }
}

struct HeadphoneSnapshot: Equatable {
    let route: BluetoothRoute
    var levels = PodLevels()
    var family: String? {
        if let family = route.family { return family }
        if levels.left != nil || levels.right != nil || levels.caseLevel != nil { return "Earbuds" }
        return nil
    }
    var symbol: String {
        switch family {
        case "AirPods Max": return "airpodsmax"
        case "AirPods Pro": return "airpodspro"
        case "AirPods", "Earbuds": return "airpods"
        default: return "headphones"
        }
    }
}

struct BluetoothOutputs: Equatable {
    var devices: [BluetoothRoute] = []
    var selected: BluetoothRoute?

    static func read() -> Self {
        let system = AudioObjectID(kAudioObjectSystemObject)
        func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                       mElement: kAudioObjectPropertyElementMain)
        }
        func number(_ object: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
            var result: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            var field = address(key)
            guard AudioObjectGetPropertyData(object, &field, 0, nil, &size, &result) == noErr else { return 0 }
            return result
        }
        func string(_ object: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
            var result: Unmanaged<CFString>?
            var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var field = address(key)
            guard AudioObjectGetPropertyData(object, &field, 0, nil, &size, &result) == noErr,
                  let result else { return nil }
            return result.takeRetainedValue() as String
        }
        var field = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &field, 0, nil, &size) == noErr, size > 0 else { return Self() }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &field, 0, nil, &size, &devices) == noErr else { return Self() }
        let current = number(system, kAudioHardwarePropertyDefaultOutputDevice)
        var outputs = Self()
        for device in devices where device != kAudioObjectUnknown {
            let type = number(device, kAudioDevicePropertyTransportType)
            guard type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE,
                  number(device, kAudioDevicePropertyDeviceIsAlive) != 0 else { continue }
            var streams = address(kAudioDevicePropertyStreams)
            streams.mScope = kAudioDevicePropertyScopeOutput
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr, size > 0,
                  let name = string(device, kAudioObjectPropertyName), !name.isEmpty else { continue }
            let uid = string(device, kAudioDevicePropertyDeviceUID) ?? name
            let route = BluetoothRoute(uid: uid, name: name, model: string(device, kAudioDevicePropertyModelUID) ?? "")
            if device == current { outputs.selected = route }
            outputs.devices.append(route)
        }
        return outputs
    }
}

// The output device may appear before it becomes the default, or before the
// case posts a reading. Keep one presentation across these separate events.
struct HeadphoneSession {
    private(set) var outputs: BluetoothOutputs?
    private(set) var current: HeadphoneSnapshot?
    private(set) var pending = false

    mutating func update(_ next: BluetoothOutputs) -> Bool {
        guard next != outputs else { return false }
        let old = outputs
        outputs = next
        let added = next.devices.filter { device in
            old?.devices.contains(where: { $0.uid == device.uid }) != true
        }
        let target = added.first(where: { $0.family != nil }) ?? next.selected
            ?? next.devices.first(where: { $0.family != nil }) ?? next.devices.first
        guard current?.route != target else { return false }
        pending = old != nil && target != nil && (added.contains { $0.uid == target?.uid }
            || (next.selected != nil && old?.selected?.uid != next.selected?.uid))
        current = target.map { HeadphoneSnapshot(route: $0) }
        return true
    }

    mutating func apply(_ levels: PodLevels, to uid: String) {
        guard current?.route.uid == uid else { return }
        current?.levels = levels
    }

    mutating func takeConnection() -> Bool {
        guard pending, current?.family != nil else { return false }
        pending = false
        return true
    }
}

// Launch happens off the UI thread. Cancellation can race with launch, so
// check it both before and immediately after starting the report.
private final class HeadphoneReadings: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var running: Process?

    func cancel() {
        let task = lock.withLock { () -> Process? in
            cancelled = true
            return running
        }
        if let task, task.isRunning { task.terminate() }
    }

    func read(_ route: BluetoothRoute) -> PodLevels {
        guard !lock.withLock({ cancelled }) else { return PodLevels() }
        defer { lock.withLock { running = nil } }
        var levels = PodLevels()
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType", "-json", "-timeout", "4"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        if (try? task.run()) != nil {
            let stop = lock.withLock { running = task; return cancelled }
            if stop && task.isRunning { task.terminate() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard !lock.withLock({ cancelled }) else { return PodLevels() }
            if task.terminationStatus == 0 { levels = route.levels(in: data) }
        }
        // Fall back to the power service for devices with one combined battery.
        guard levels.budLevel == nil, let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return levels }
        for source in sources {
            guard let properties = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let name = properties[kIOPSNameKey] as? String,
                  name.caseInsensitiveCompare(route.name) == .orderedSame,
                  properties[kIOPSTypeKey] as? String != kIOPSInternalBatteryType,
                  let now = properties[kIOPSCurrentCapacityKey] as? Int,
                  let max = properties[kIOPSMaxCapacityKey] as? Int, max > 0, (0...max).contains(now) else { continue }
            levels.combined = Int((Double(now) * 100 / Double(max)).rounded())
            break
        }
        return levels
    }
}

@MainActor
final class HeadphoneMonitor: NSObject, ObservableObject {
    @Published private(set) var current: HeadphoneSnapshot?
    private var session = HeadphoneSession()
    private var observers: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var deliver: ((HeadphoneSnapshot?, Bool) -> Void)?
    private var debounce: DispatchWorkItem?
    private var retry: DispatchWorkItem?
    private var serial = UUID()
    private var reading = false
    private var awake = true
    private var lastRead = Date.distantPast
    private var nextScan = Date.distantPast
    private let queue = DispatchQueue(label: "notchisland.headphones", qos: .utility)
    private var report: HeadphoneReadings?
    private let readOutputs: () -> BluetoothOutputs
    private let registerListeners: Bool
    var monitoring: Bool { deliver != nil }

    init(outputs: @escaping () -> BluetoothOutputs = BluetoothOutputs.read, registerListeners: Bool = true) {
        self.readOutputs = outputs
        self.registerListeners = registerListeners
        super.init()
    }

    func start(_ callback: @escaping (HeadphoneSnapshot?, Bool) -> Void) {
        guard deliver == nil else { return }
        deliver = callback
        if !registerListeners { scan(); return }
        for key in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                DispatchQueue.main.async { self?.schedule() }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener) == noErr {
                observers.append((address, listener))
            }
        }
        scan()
    }

    func stop() {
        deliver = nil
        debounce?.cancel()
        cancelReport()
        for (var address, listener) in observers {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
        observers.removeAll()
        session = HeadphoneSession()
        if current != nil { current = nil }
    }

    isolated deinit {
        report?.cancel()
        for (var address, listener) in observers {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
    }

    private func schedule() {
        guard monitoring, awake else { return }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scan() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func sleep() {
        awake = false
        debounce?.cancel()
        cancelReport()
    }

    private func cancelReport() {
        report?.cancel()
        report = nil
        retry?.cancel()
        serial = UUID()
        reading = false
        lastRead = .distantPast
    }

    func wake() {
        awake = true
        schedule()
    }

    func tick(_ now: Date) {
        if monitoring && awake && now >= nextScan { scan() }
    }

    private func scan() {
        guard monitoring, awake else { return }
        nextScan = Date().addingTimeInterval(observers.count == 2 ? 60 : 4)
        if session.update(readOutputs()) {
            cancelReport()
            publish()
        }
        if lastRead == .distantPast { readLevels(onConnect: true) }
    }

    private func publish() {
        let show = session.takeConnection()
        if current != session.current { current = session.current }
        deliver?(current, show)
    }

    private func readLevels(onConnect: Bool = false) {
        guard monitoring, awake, !reading, let route = current?.route, route.family != nil else { return }
        lastRead = Date()
        reading = true
        let ticket = serial
        let job = HeadphoneReadings()
        report = job
        queue.async { [weak self] in
            let levels = job.read(route)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.serial == ticket, self.awake, self.monitoring else { return }
                self.report = nil
                self.reading = false
                self.session.apply(levels, to: route.uid)
                self.publish()
                if onConnect && self.current?.family != nil && self.current?.family != "AirPods Max"
                    && (levels.left == nil || levels.right == nil || levels.caseLevel == nil) {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, self.serial == ticket else { return }
                        self.readLevels()
                    }
                    self.retry = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
                }
            }
        }
    }
}

// The lid turns about its hinge behind the earbuds. The front of the case
// occludes the stems until the buds lift clear of it.
private struct ChargingCase: View {
    let opened: Bool
    let lit: Bool
    private let shell = LinearGradient(colors: [Color(white: 0.65), .white, Color(white: 0.95),
                                                Color(white: 0.86), Color(white: 0.55)],
                                       startPoint: .leading, endPoint: .trailing)

    var body: some View {
        ZStack {
            Capsule().fill(.mint.opacity(lit ? 0.20 : 0)).frame(width: 60, height: 36)
                .blur(radius: 16).offset(y: 7)
            // The back of the lid stays behind the stems as the hinge opens.
            RoundedRectangle(cornerRadius: 10).fill(shell)
                .overlay { RoundedRectangle(cornerRadius: 9).fill(.black.opacity(0.62)).padding(2) }
                .frame(width: 56, height: opened ? 18 : 3)
                .offset(y: opened ? -3.5 : 4)
                .animation(.easeInOut(duration: 0.21).delay(0.19), value: opened)
            Capsule().fill(shell).frame(width: 58, height: 13)
                .overlay(Capsule().fill(.black.opacity(0.64)).padding(2.5))
                .offset(y: 4)
            ForEach([-1.0, 1.0], id: \.self) { side in
                bud
                    .scaleEffect(x: side, y: 1)
                    .rotationEffect(.degrees(opened ? -side * 21 : 0))
                    .offset(x: side * (opened ? 17 : 12), y: opened ? -13 : 12)
                    .opacity(opened ? 1 : 0)
                    .animation(.spring(response: 0.46, dampingFraction: 0.69).delay(0.31), value: opened)
            }
            UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 16,
                                   bottomTrailingRadius: 16, topTrailingRadius: 4)
                .fill(shell)
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.6), .clear, .black.opacity(0.21)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 16,
                                                  bottomTrailingRadius: 16, topTrailingRadius: 4))
                .overlay(alignment: .top) {
                    Circle().fill(lit ? Color(red: 0.09, green: 0.76, blue: 0.21) : Color(white: 0.55))
                        .frame(width: 3, height: 3).shadow(color: .green.opacity(lit ? 0.75 : 0), radius: 2)
                        .padding(.top, 7)
                }
                .frame(width: 58, height: 27).offset(y: 18)
            UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 2,
                                   bottomTrailingRadius: 2, topTrailingRadius: 13)
                .fill(shell)
                .frame(width: 58, height: opened ? 1 : 14)
                .opacity(opened ? 0 : 1)
                .offset(y: opened ? -9 : -3.4)
                .animation(.easeInOut(duration: 0.18).delay(0.14), value: opened)
        }
        .frame(width: 86, height: 70).compositingGroup()
        .accessibilityHidden(true)
    }

    private var bud: some View {
        ZStack {
            Capsule().fill(shell).frame(width: 8, height: 25)
                .overlay(alignment: .bottom) {
                    Capsule().fill(.gray.opacity(0.65)).frame(width: 5, height: 1.6).padding(.bottom, 1)
                }.offset(x: 4, y: 6)
            Ellipse().fill(LinearGradient(colors: [.white, .gray], startPoint: .top, endPoint: .bottom))
                .frame(width: 11, height: 13).offset(x: -9, y: -6)
            Ellipse().fill(RadialGradient(colors: [.white, Color(white: 0.94), Color(white: 0.58)],
                                            center: .init(x: 0.38, y: 0.20), startRadius: 2, endRadius: 17))
                .frame(width: 21, height: 19).offset(y: -8)
            Capsule().fill(.black.opacity(0.90)).frame(width: 9, height: 3.5)
                .rotationEffect(.degrees(23)).offset(x: 2, y: -10)
            Circle().fill(.black.opacity(0.84)).frame(width: 2.5, height: 2.5).offset(x: 4, y: 0)
        }
        .frame(width: 30, height: 39)
        .shadow(color: .black.opacity(0.32), radius: 1.5, y: 2)
    }
}

struct AirPodsAlert: View {
    let device: HeadphoneSnapshot
    let geometry: Geo
    let expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @LyricState private var appeared = false

    private var family: String { device.family ?? "Headphones" }
    private var status: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .symbolEffect(.bounce, value: appeared && !reduced)
            Text("Connected")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color(red: 0.33, green: 0.93, blue: 0.54))
    }

    var body: some View {
        Group {
            if expanded {
                HStack(spacing: 8) {
                    Image(systemName: device.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .symbolEffect(.bounce, value: appeared && !reduced)
                    Text(device.route.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if device.levels.values.isEmpty { status }
                    else { gauges.fixedSize() }
                }
                .padding(.horizontal, 18)
                .frame(height: geometry.activityStrip)
                .background(.black.opacity(0.5))
            } else {
                let width = ActivityLayout.airPodsWidth(in: geometry)
                let wing = (width - geometry.notchW) / 2 - 19
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text(family).font(.system(size: 14, weight: .semibold))
                            .frame(width: wing, alignment: .leading)
                        Spacer(minLength: geometry.notchW)
                        status.frame(width: wing, alignment: .trailing)
                    }
                    .frame(height: geometry.notchH)
                    HStack(spacing: 16) {
                        if family == "AirPods Max" {
                            Image(systemName: device.symbol)
                                .font(.system(size: 50, weight: .medium))
                                .foregroundStyle(.linearGradient(colors: [.white, .gray], startPoint: .top, endPoint: .bottom))
                                .symbolEffect(.bounce, value: appeared && !reduced)
                                .frame(width: 86)
                        } else {
                            ChargingCase(opened: reduced || appeared, lit: reduced || appeared)
                                .transaction { if reduced { $0.disablesAnimations = true } }
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text(device.route.name).font(.system(size: 15, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                            if device.levels.values.isEmpty {
                                Image(systemName: "waveform")
                                    .foregroundStyle(.mint).font(.system(size: 19, weight: .medium))
                                    .symbolEffect(.variableColor.iterative, options: .repeat(2), value: appeared && !reduced)
                            } else {
                                gauges.transition(.opacity)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .animation(reduced ? nil : .easeOut(duration: 0.24), value: device.levels.values.count)
                    }
                    .frame(height: ActivityLayout.airPodsBody - 8).padding(.bottom, 8)
                }
                .padding(.horizontal, 19)
                .frame(width: width, height: geometry.notchH + ActivityLayout.airPodsBody)
            }
        }
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.84)
        .onAppear { appeared = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([device.route.name, "Connected", device.levels.summary].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var gauges: some View {
        HStack(spacing: expanded ? 8 : 14) {
            ForEach(device.levels.values, id: \.part) { value in
                PodGauge(part: value.part, percent: value.percent, compact: expanded)
            }
        }
    }
}

private struct PodGauge: View {
    let part: PodLevels.Part
    let percent: Int
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @LyricState private var appeared = false
    var body: some View {
        let color: Color = percent <= 10 ? .red : percent < 20 ? .orange : Color(red: 0.28, green: 0.94, blue: 0.49)
        HStack(spacing: compact ? 3 : 6) {
            if !compact {
                ZStack {
                    Circle().stroke(color.opacity(0.19), lineWidth: 2.5)
                    Circle().trim(from: 0, to: appeared || reduced ? CGFloat(percent) / 100 : 0)
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduced ? nil : .easeOut(duration: 0.55).delay(0.19), value: appeared)
                        .animation(reduced ? nil : .easeOut(duration: 0.26), value: percent)
                    if part == .box {
                        Image(systemName: "airpodspro.chargingcase.wireless.fill").font(.system(size: 12))
                    } else if part == .pair {
                        Image(systemName: "battery.100percent").font(.system(size: 11))
                    } else {
                        Text(part.short).font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                }
                .frame(width: 27, height: 27)
            } else if !part.short.isEmpty {
                Text(part.short).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            }
            Text("\(percent)%")
                .font(.system(size: compact ? 12 : 14, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(compact ? color : .white)
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : .easeOut(duration: 0.23), value: percent)
        }
        .onAppear { appeared = true }
    }
}
