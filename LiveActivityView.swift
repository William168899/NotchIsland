import SwiftUI

extension Geo {
    // Leave the entire camera strip empty, including on wider MacBook notches.
    var activityWidth: CGFloat { ceil(notchW / 2) * 2 + 184 }
    var activityHeight: CGFloat { notchH + 32 }
    var activityStrip: CGFloat { 37 }
}

private extension IslandActivity {
    var label: String {
        switch kind {
        case .power: return "Power"
        case .timer, .timerDone: return "Timer"
        case .download, .downloaded: return "Files"
        case .calendar: return "Next"
        case .update: return "Update"
        }
    }

    var symbol: String {
        switch kind {
        case .power(.low), .power(.critical): return "battery.0percent"
        case .power(.full), .power(.limit), .power(.stopped): return "checkmark.circle.fill"
        case .power: return "bolt.fill"
        case .timer: return "timer"
        case .timerDone: return "bell.fill"
        case .download: return "arrow.down.circle.fill"
        case .downloaded: return "checkmark.circle.fill"
        case .calendar: return "calendar"
        case .update: return "arrow.down.app.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .power(.critical): return Color(red: 1, green: 0.31, blue: 0.34)
        case .power(.low), .timer, .timerDone: return Color(red: 1, green: 0.72, blue: 0.29)
        case .power, .downloaded: return Color(red: 0.33, green: 0.97, blue: 0.65)
        case .download: return Color(red: 0.34, green: 0.83, blue: 1)
        case .calendar: return Color(red: 1, green: 0.53, blue: 0.56)
        case .update: return Color(red: 0.71, green: 0.64, blue: 1)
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

    var body: some View {
        Group {
            if expanded { strip } else { compact }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(card.label), \(card.title), \(card.reading)")
    }

    private var icon: some View {
        Image(systemName: card.symbol)
            .font(.system(size: 13, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(card.tint)
            .symbolEffect(.pulse, options: .repeat(2), isActive: !reduceMotion && card.kind == .power(.critical))
            .frame(width: 18, height: 18)
            .shadow(color: card.tint.opacity(0.35), radius: 5)
            .accessibilityHidden(true)
    }

    private var reading: some View {
        Text(card.reading)
            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(card.tint)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: card.reading)
            .minimumScaleFactor(0.72)
    }

    private var title: some View {
        Text(card.title)
            .font(.system(size: 13, weight: .semibold))
            .tracking(-0.14)
            .truncationMode(card.channel == .download ? .middle : .tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compact: some View {
        let wing = (geometry.activityWidth - geometry.notchW) / 2 - 15
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    icon
                    Text(card.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(contrast == .increased ? 1 : 0.78))
                        .minimumScaleFactor(0.85)
                }
                .frame(width: wing, alignment: .leading)
                Spacer(minLength: geometry.notchW)
                reading.frame(width: wing, alignment: .trailing)
            }
            .frame(height: geometry.notchH)
            HStack(spacing: 12) {
                title
                if let progress = card.progress {
                    gauge(progress).frame(width: 94)
                } else {
                    accessory
                }
            }
            .frame(height: 22)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 15)
        .frame(width: geometry.activityWidth, height: geometry.activityHeight)
        .background {
            ZStack {
                Color(red: 0.025, green: 0.029, blue: 0.045)
                RadialGradient(colors: [card.tint.opacity(0.20), card.tint.opacity(0.06), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 152)
                RadialGradient(colors: [card.tint.opacity(0.12), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 122)
                LinearGradient(colors: [.clear, .white.opacity(0.034)], startPoint: .top, endPoint: .bottom)
                UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20)
                    .strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.08), card.tint.opacity(0.34)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 9) {
            icon
            title
            if let progress = card.progress, geometry.ow > 450, card.action == nil {
                gauge(progress).frame(maxWidth: 72)
            }
            reading.layoutPriority(1)
            if card.progress == nil || card.action != nil { accessory }
        }
        .padding(.horizontal, 19)
        .frame(height: geometry.activityStrip)
        .background {
            LinearGradient(colors: [card.tint.opacity(0.12), .clear, card.tint.opacity(0.06)],
                           startPoint: .leading, endPoint: .trailing)
                .background(.black.opacity(0.35))
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.clear, card.tint.opacity(0.33), .clear],
                                   startPoint: .leading, endPoint: .trailing).frame(height: 0.75)
                }
        }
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
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(card.tint)
                .padding(.horizontal, 9)
                .frame(height: 21)
                .background(Capsule().fill(card.tint.opacity(0.14)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .frame(width: 76, alignment: .trailing)
            .minimumScaleFactor(0.78)
            .layoutPriority(1)
        } else if let trailing = card.trailing {
            Text(trailing)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(card.tint)
                .layoutPriority(1)
        }
    }

    private func gauge(_ value: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.13))
                Capsule()
                    .fill(LinearGradient(colors: [card.tint.opacity(0.68), card.tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(2, proxy.size.width * min(1, max(0, value))))
                    .shadow(color: card.tint.opacity(0.4), radius: 3)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: value)
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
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
                let phase = min(1, max(0, (elapsed - 0.08) / 1.65))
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
                    layer.stroke(trail, with: light, lineWidth: 8)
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
