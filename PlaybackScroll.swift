import AppKit
import SwiftUI

// The two players can coexist. Use their actual control bounds, including
// the compact full-screen layout, without stealing drag or click events.
struct PlaybackRegion: NSViewRepresentable {
    enum Kind { case timeline, volume }
    var kind: Kind = .timeline
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.kind = kind }
    static func dismantleNSView(_ view: Marker, coordinator: ()) { view.detach() }

    final class Marker: NSView {
        private static let attached = NSHashTable<Marker>.weakObjects()
        var kind = Kind.timeline
        weak var gesture: PlaybackScroll?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            if window != nil { Self.attached.add(self) }
        }

        func detach() {
            Self.attached.remove(self)
            gesture?.cancel()
        }

        static func at(_ point: NSPoint, in window: NSWindow) -> Marker? {
            let hits = attached.allObjects.filter { bar in
                bar.window === window && !bar.isHiddenOrHasHiddenAncestor &&
                bar.bounds.intersection(bar.visibleRect).contains(bar.convert(point, from: nil))
            }
            return hits.first { $0.kind == .timeline } ?? hits.first
        }
    }
}

extension View {
    func scrollForVolume() -> some View {
        background { PlaybackRegion(kind: .volume).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

// Latch the destination at finger-down. An entire pan produces at most one
// transport command, even if the pointer drifts or a track changes underneath.
@MainActor final class PlaybackScroll {
    enum Action: Equatable {
        case pass, handled, skip(TrackSwipe.Direction), seek(Double), volume(Int)
    }

    private var swipe = TrackSwipe()
    private weak var marker: PlaybackRegion.Marker?
    private weak var model: Model?
    private let owner = UUID()
    private var track = ""
    private var target = 0.0
    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var horizontal = false
    private var vertical = false
    private var volumeScroll = ControlScroll()
    private var timeout: DispatchWorkItem?

    func cancel() {
        timeout?.cancel()
        timeout = nil
        swipe = TrackSwipe()
        marker?.gesture = nil
        marker = nil
        model?.previewScrub(nil, owner: owner, track: track)
        model = nil
        horizontal = false
        vertical = false
        volumeScroll = ControlScroll()
    }

    func route(model: Model, bar: PlaybackRegion.Marker?, canSkip: Bool, allowed: Bool,
               phase: NSEvent.Phase, momentum: Bool, precise: Bool, inverted: Bool,
               x: CGFloat, y: CGFloat) -> Action {
        if phase.contains(.began) { cancel() }
        guard allowed, !momentum, x.isFinite, y.isFinite,
              phase.isDisjoint(with: [.cancelled, .mayBegin]) else {
            cancel()
            return .pass
        }
        let up = inverted ? -y : y
        if phase.isEmpty {
            // A wheel has no begin/end. It never skips a track or moves the playhead.
            cancel()
            guard bar?.kind == .volume, abs(y) > abs(x), model.scrubProgress == nil else { return .pass }
            return .volume(up > 0 ? 2 : -2)
        }
        guard precise else { cancel(); return .pass }
        if phase.contains(.began) {
            guard model.scrubProgress == nil else { return .pass }
            if bar?.kind == .timeline {
                guard model.dur > 0, model.dur.isFinite else { return .pass }
                target = model.pendingPosition?.target ?? model.livePos(at: .now)
            }
            marker = bar
            bar?.gesture = self
            self.model = model
            track = model.lyricsKey
            dx = 0
            dy = 0
        }
        // A swipe over the artwork also belongs to its starting track. Do
        // not skip a new song that started before the gesture crossed 48 pt.
        guard self.model === model, model.lyricsKey == track else { cancel(); return .pass }
        if marker?.kind == .volume {
            guard model.scrubProgress == nil else { cancel(); return .pass }
            if phase.contains(.ended) {
                let handled = vertical || swipe.capturesScroll
                cancel()
                return handled ? .handled : .pass
            }
            // Decide once, based on initial travel. A diagonal tail on a skip
            // must never turn the volume up, even when track swipes are off.
            if !horizontal && !vertical {
                dx += abs(x)
                dy += up
                if max(dx, abs(dy)) >= 8 {
                    vertical = abs(dy) > dx * 1.3
                    horizontal = !vertical
                }
            }
            if let direction = swipe.consume(inside: canSkip && !vertical, phase: phase,
                                            momentum: false, precise: true, inverted: inverted, x: x, y: y) {
                return .skip(direction)
            }
            if horizontal { return swipe.capturesScroll ? .handled : .pass }
            let points = volumeScroll.change(inside: true, phase: phase, momentum: false,
                                             precise: true, x: x, y: up)
            return vertical && points != 0 ? .volume(points) : .handled
        }
        guard marker != nil else {
            let captured = swipe.capturesScroll
            if let direction = swipe.consume(inside: canSkip && model.scrubProgress == nil, phase: phase,
                                             momentum: momentum, precise: precise, inverted: inverted, x: x, y: y) {
                return .skip(direction)
            }
            return captured || swipe.capturesScroll ? .handled : .pass
        }
        guard model.dur > 0, model.dur.isFinite,
              model.scrubProgress == nil || model.ownsScrub(owner) else {
            cancel()
            return .pass
        }
        if phase.contains(.ended) {
            let action: Action = horizontal && model.ownsScrub(owner) ? .seek(min(target, model.dur)) : .pass
            cancel()
            return action
        }
        let travel = inverted ? x : -x
        dx += travel
        dy += abs(y)
        var movement = travel
        if !horizontal {
            guard max(abs(dx), dy) >= 6 else { return .pass }
            guard abs(dx) > dy * 1.5 else { cancel(); return .pass }
            horizontal = true
            movement = dx
        }
        // A short stroke gives fine control. Bound the speed for podcasts,
        // and clamp each step so reversing at an endpoint works immediately.
        let rate = min(0.30, max(0.04, model.dur / 1500))
        target = min(model.dur, max(0, target + Double(movement) * rate))
        model.previewScrub(target / model.dur, owner: owner, track: track)
        // An interrupted gesture may lose its end event when switching Spaces.
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.cancel() }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        return .handled
    }
}
