import SwiftUI

extension Geo {
    var activityStrip: CGFloat { 37 }
}

// Both the SwiftUI content and the panel's click-through region use these bounds.
// A single row clears the camera on either side. Long names get a line below it.
struct ActivityLayout {
    static let airPodsBody: CGFloat = 78
    static func airPodsWidth(in g: Geo) -> CGFloat { ceil(g.notchW / 2) * 2 + 236 }
    static let inset: CGFloat = 16
    static let actionSize = CGSize(width: 76, height: 22)
    let width: CGFloat
    let height: CGFloat
    let twoRows: Bool

    init(_ card: IslandActivity, in g: Geo) {
        if card.channel == .airPods {
            width = Self.airPodsWidth(in: g)
            height = g.notchH + Self.airPodsBody
            twoRows = true
            return
        }
        let wing: CGFloat
        switch card.channel {
        case .power: wing = 112
        case .timer: wing = card.kind == .timerDone ? 112 : 98
        default: wing = 112
        }
        twoRows = card.channel != .power && card.channel != .timer
        width = ceil(g.notchW / 2) * 2 + wing * 2
        height = g.notchH + (twoRows ? 32 : 6)
    }

    var radius: CGFloat { min(25, height / 2) }

    func actionRect(at top: CGPoint) -> CGRect {
        let size = Self.actionSize
        let bottom = twoRows ? 10 : (height - size.height) / 2
        return CGRect(x: top.x + width / 2 - Self.inset - size.width,
                      y: top.y - height + bottom, width: size.width, height: size.height)
    }
}

enum ActivityMotion {
    static let open = Animation.spring(response: 0.39, dampingFraction: 0.75)
    static let close = Animation.spring(response: 0.32, dampingFraction: 0.87).delay(0.085)

    // Keep the shell pinned to the screen edge. Only the contents come into focus.
    static var content: AnyTransition {
        let reveal = AnyTransition.modifier(active: Reveal(hidden: true), identity: Reveal(hidden: false))
        return .asymmetric(insertion: reveal.animation(.spring(response: 0.32, dampingFraction: 0.82).delay(0.12)),
                           removal: reveal.animation(.easeOut(duration: 0.095)))
    }

    private struct Reveal: ViewModifier {
        let hidden: Bool
        func body(content: Content) -> some View {
            content
                .opacity(hidden ? 0 : 1)
                .blur(radius: hidden ? 3 : 0)
                .scaleEffect(hidden ? 0.93 : 1, anchor: .top)
                .offset(y: hidden ? -3 : 0)
        }
    }
}

// Kept outside the changing card identity so that one activity can morph directly
// into another. The separate frame starts at the cutout, inside the idle wings.
struct ActivityBackdrop: View {
    let layout: ActivityLayout?
    let geometry: Geo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.black
            .frame(width: layout?.width ?? geometry.notchW, height: layout?.height ?? geometry.notchH)
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: layout?.radius ?? 12,
                                               bottomTrailingRadius: layout?.radius ?? 12))
            .animation(reduceMotion ? nil : .linear(duration: 0.04).delay(layout == nil ? 0.26 : 0)) {
                $0.opacity(layout == nil ? 0 : 1)
            }
            .allowsHitTesting(false)
    }
}

extension IslandActivity {
    // A completion changes the controls in place, without closing the island
    // between the last second or byte and the finished state.
    var presentationID: String {
        if case .timer(let timer) = action { return "timer-\(timer)" }
        if channel == .download { return "download-\(title)" }
        return "\(channel)-\(id)"
    }
}

private extension IslandActivity {
    var label: String {
        switch kind {
        case .power(.full): return "Fully Charged"
        case .power(.limit): return "Limit Reached"
        case .power(.stopped): return "Charged"
        case .power(.critical): return "Plug In Now"
        case .power(.low): return "Low Battery"
        case .power: return battery?.charging == true ? "Charging" : "Connected"
        case .timer: return "Timer"
        case .timerDone: return "Time’s up"
        case .download, .downloaded: return "Download"
        case .calendar: return "Up Next"
        case .update: return "Update"
        case .airPods: return "Connected"
        }
    }

    var symbol: String {
        switch kind {
        case .power: return "battery.100percent"
        case .downloaded: return "checkmark.circle.fill"
        case .timer: return "timer"
        case .timerDone: return "bell.fill"
        case .download: return "arrow.down"
        case .calendar: return "calendar"
        case .update: return "arrow.down.app.fill"
        case .airPods: return "airpods"
        }
    }

    var tint: Color {
        switch kind {
        case .power(.critical): return Color(red: 1, green: 0.26, blue: 0.29)
        case .power(.low): return Color(red: 1, green: 0.78, blue: 0.16)
        case .timer, .timerDone: return Color(red: 1, green: 0.62, blue: 0.04)
        case .power, .downloaded: return Color(red: 0.20, green: 0.89, blue: 0.37)
        case .download: return Color(red: 0.27, green: 0.72, blue: 1)
        case .calendar: return Color(red: 1, green: 0.39, blue: 0.37)
        case .update: return Color(red: 0.71, green: 0.64, blue: 1)
        case .airPods: return .mint
        }
    }

    var actionLabel: String? {
        switch action {
        case .reveal: return "Show"
        case .release: return "GitHub"
        case .calendar: return trailing
        case .timer: return kind == .timerDone ? "Dismiss" : "Timers"
        case nil: return nil
        }
    }
}

struct LiveActivityView: View {
    let card: IslandActivity
    let geometry: Geo
    let expanded: Bool
    let perform: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @LyricState private var arrived = false

    private var layout: ActivityLayout { ActivityLayout(card, in: geometry) }
    private var pop: Bool { arrived && !reduceMotion }
    private var critical: Bool { card.kind == .power(.critical) }

    var body: some View {
        Group {
            if expanded { strip } else { compact }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(card.title), \(card.reading)")
        .onAppear { arrived = true }
    }

    private var icon: some View {
        let ring = card.kind == .download || (card.kind == .timer && card.progress != nil)
        return ZStack {
            if ring {
                Circle().stroke(card.tint.opacity(0.25), lineWidth: 2)
                if let progress = card.progress {
                    Circle()
                        .trim(from: 0, to: arrived || reduceMotion ? progress : 0)
                        .stroke(card.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: arrived)
                        .animation(reduceMotion ? nil : .linear(duration: card.kind == .timer ? 0.75 : 0.32),
                                   value: progress)
                }
            }
            if card.kind == .timer, let progress = card.progress {
                Capsule()
                    .fill(card.tint)
                    .frame(width: 2, height: 7)
                    .offset(y: -2.5)
                    .rotationEffect(.degrees(arrived || reduceMotion ? progress * 360 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: arrived)
                    .animation(reduceMotion ? nil : .linear(duration: 0.75), value: progress)
            } else {
                Image(systemName: card.symbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: ring ? 10 : 16, weight: ring ? .bold : .semibold))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: pop)
                    .symbolEffect(.wiggle, options: .repeat(2), isActive: !reduceMotion && card.kind == .timerDone)
                    .foregroundStyle(card.tint)
            }
        }
        .frame(width: 18, height: 18)
        .foregroundStyle(card.tint)
        .accessibilityHidden(true)
    }

    private var reading: some View {
        Text(card.reading)
            .font(.system(size: expanded ? 14 : card.kind == .timer ? 19 : 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(card.tint)
            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: card.kind == .timer))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: card.reading)
            .minimumScaleFactor(0.76)
    }

    private var title: some View {
        Text(card.title)
            .font(.system(size: expanded ? 13 : 14, weight: .medium))
            .truncationMode(card.channel == .download ? .middle : .tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compact: some View {
        let wing = (layout.width - geometry.notchW) / 2 - ActivityLayout.inset - 5
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if card.channel != .power { icon }
                    Text(card.label)
                        .font(.system(size: layout.twoRows ? 13 : 14, weight: .semibold))
                        .foregroundStyle(critical || card.channel == .timer ? card.tint : .white)
                        .minimumScaleFactor(0.84)
                        .contentTransition(reduceMotion ? .identity : .opacity)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: card.label)
                }
                .frame(width: wing, alignment: .leading)
                Spacer(minLength: geometry.notchW)
                compactReading.frame(width: wing, alignment: .trailing)
            }
            .frame(height: layout.twoRows ? geometry.notchH : layout.height)
            if layout.twoRows {
                HStack(spacing: 10) {
                    title
                    accessory
                }
                .frame(height: ActivityLayout.actionSize.height)
                .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, ActivityLayout.inset)
        .frame(width: layout.width, height: layout.height)
    }

    @ViewBuilder private var compactReading: some View {
        switch card.kind {
        case .power:
            HStack(spacing: 6) {
                reading
                battery
            }
        case .timer:
            Button(action: perform) {
                reading
                    .frame(width: ActivityLayout.actionSize.width, height: ActivityLayout.actionSize.height,
                           alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show timer, \(card.reading)")
        case .timerDone:
            accessory
        default:
            reading
        }
    }

    private var battery: some View {
        let level = CGFloat(card.battery?.percent ?? 0) / 100
        let charging = card.battery?.charging == true && (card.kind == .power(.charging) || card.kind == .power(.pluggedIn))
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.6)
                    .fill(.white.opacity(contrast == .increased ? 0.42 : 0.26))
                RoundedRectangle(cornerRadius: 3.6)
                    .fill(card.tint)
                    .frame(width: arrived || reduceMotion ? max(2, level * 25) : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.48).delay(0.08), value: arrived)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: level)
            }
            .frame(width: 25, height: 13)
            .overlay {
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(level >= 0.63 ? .black : .white)
                        .symbolEffect(.bounce, value: pop)
                }
            }
            Capsule().fill(.white.opacity(0.5)).frame(width: 2, height: 5)
        }
        .phaseAnimator([false, true, false, true, false], trigger: critical && pop) { content, pulse in
            content.scaleEffect(pulse ? 1.10 : 1)
                .shadow(color: card.tint.opacity(pulse ? 0.7 : 0), radius: 5)
        } animation: { _ in .easeInOut(duration: 0.23) }
        .accessibilityHidden(true)
    }

    private var strip: some View {
        HStack(spacing: 9) {
            if card.channel != .power { icon }
            title
            reading.layoutPriority(1)
            if card.channel == .power { battery }
            accessory
        }
        .padding(.horizontal, 19)
        .frame(height: geometry.activityStrip)
        .background(.black.opacity(0.52))
    }

    @ViewBuilder private var accessory: some View {
        if let label = card.actionLabel {
            Button(action: perform) {
                HStack(spacing: 4) {
                    Text(label)
                    if card.action == .release {
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .minimumScaleFactor(0.78)
                .foregroundStyle(card.tint)
                .padding(.horizontal, 10)
                .frame(height: ActivityLayout.actionSize.height)
                .background(Capsule().fill(card.tint.opacity(0.16)))
                .frame(width: ActivityLayout.actionSize.width, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
        }
    }
}

// One pass along the exposed perimeter. The controller removes the timeline after 2 s.
struct ChargingSweep: View {
    let start: Date
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let green = Color(red: 0.23, green: 1, blue: 0.56)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { clock in
            let elapsed = clock.date.timeIntervalSince(start)
            Canvas { context, size in
                let path = Self.perimeter(size: size, radius: radius)
                if reduceMotion {
                    context.stroke(path, with: .color(green.opacity(0.53)), lineWidth: 1.3)
                    return
                }
                // Let the wings clear the camera before the light starts to travel.
                let phase = min(1, max(0, (elapsed - 0.19) / 1.60))
                let glow = sin(.pi * phase)
                context.stroke(path, with: .color(green.opacity(0.24 * glow)), lineWidth: 1)
                let head = (0.5 - cos(.pi * phase) / 2) * 1.32
                let from = max(0, head - 0.32)
                let to = min(1, head)
                guard to - from > 0.001 else { return }
                let trail = path.trimmedPath(from: from, to: to)
                let tail = path.trimmedPath(from: 0, to: from).currentPoint ?? CGPoint(x: 1.5, y: 0)
                guard let tip = trail.currentPoint else { return }
                // A single stroke avoids little seams between the highlights
                // as the light rounds the lower corners on a Retina display.
                let light = GraphicsContext.Shading.linearGradient(Gradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: green.opacity(0.36), location: 0.46),
                    .init(color: green, location: 0.88),
                    .init(color: Color(red: 0.83, green: 1, blue: 0.89), location: 1)
                ]), startPoint: tail, endPoint: tip)
                context.opacity = min(1, head / 0.09, (1.32 - head) / 0.32)
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: 5))
                    layer.stroke(trail, with: light, lineWidth: 6)
                }
                context.stroke(trail, with: light, style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func perimeter(size: CGSize, radius: CGFloat) -> Path {
        let x = max(1.5, size.width - 1.5)
        let y = max(1.5, size.height - 1.5)
        let r = min(radius - 1.5, y - 1.5, (x - 1.5) / 2)
        var path = Path()
        path.move(to: CGPoint(x: 1.5, y: 0))
        path.addArc(tangent1End: CGPoint(x: 1.5, y: y), tangent2End: CGPoint(x: x, y: y), radius: max(0, r))
        path.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x, y: 0), radius: max(0, r))
        path.addLine(to: CGPoint(x: x, y: 0))
        return path
    }
}
