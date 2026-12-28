import AppKit
import Carbon.HIToolbox

private let previewHotkeySignature: OSType = 0x4D537450 // MStP

private let regionShortcutID: UInt32 = 2

private let previewHotkeyHandler: EventHandlerUPP = { _, event, context in
    guard let event, let context, Thread.isMainThread else { return OSStatus(eventNotHandledErr) }
    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
    )
    guard status == noErr, identifier.signature == previewHotkeySignature,
          identifier.id == regionShortcutID else {
        return OSStatus(eventNotHandledErr)
    }

    let owner = Unmanaged<PreviewHotkeys>.fromOpaque(context).takeUnretainedValue()
    return MainActor.assumeIsolated {
        owner.receive() ? noErr : OSStatus(eventNotHandledErr)
    }
}

@MainActor
final class PreviewHotkeys {
    private let region: () -> Void
    private let onError: (String?) -> Void
    private let notifications = NSWorkspace.shared.notificationCenter
    private var activationObserver: NSObjectProtocol?
    private var eventHandler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var useAlternate = false
    private var isEnabled: Bool

    init(
        enabled: Bool = true,
        alternate: Bool,
        region: @escaping () -> Void,
        onError: @escaping (String?) -> Void
    ) {
        self.isEnabled = enabled
        self.useAlternate = alternate
        self.region = region
        self.onError = onError

        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(
            GetApplicationEventTarget(), previewHotkeyHandler, 1, &event,
            Unmanaged.passUnretained(self).toOpaque(), &eventHandler
        )
        guard result == noErr else {
            if isEnabled { reportHandlerError() }
            return
        }

        activationObserver = notifications.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRegistration() }
        }
        refreshRegistration()
    }

    isolated deinit {
        if let activationObserver { notifications.removeObserver(activationObserver) }
        if let registration { UnregisterEventHotKey(registration) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            refreshRegistration()
        } else {
            unregister()
            onError(nil)
        }
    }

    func setUseAlternate(_ enabled: Bool) {
        guard enabled != useAlternate else { return }
        useAlternate = enabled
        unregister()
        onError(nil)
        refreshRegistration()
    }

    fileprivate func receive() -> Bool {
        guard registration != nil, canRegister else { return false }
        region()
        return true
    }

    private func refreshRegistration() {
        guard isEnabled else { return }
        guard eventHandler != nil else {
            reportHandlerError()
            return
        }
        guard canRegister else {
            unregister()
            return
        }
        guard registration == nil else { return }
        let modifiers = UInt32(controlKey | optionKey | (useAlternate ? shiftKey : 0))
        let identifier = EventHotKeyID(signature: previewHotkeySignature, id: regionShortcutID)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_R), modifiers, identifier, GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &reference
        )
        if status == noErr, let reference {
            registration = reference
            onError(nil)
        } else {
            // Retry on the next activation if another app briefly owned the key.
            onError("Select an area is unavailable. Try changing the shortcut in Settings.")
        }
    }

    private var canRegister: Bool {
        guard isEnabled, let foreground = NSWorkspace.shared.frontmostApplication else { return false }
        return PreviewCapture.supportsApplication(foreground)
    }

    private func reportHandlerError() {
        onError("Margin Study couldn’t register its shortcut outside the app.")
    }

    private func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
    }
}

@MainActor
final class PreviewSelection {
    private let notifications = NSWorkspace.shared.notificationCenter
    private var activationObserver: NSObjectProtocol?
    private var panel: SelectionPanel?
    private var completion: ((CGRect?) -> Void)?

    isolated deinit {
        if let activationObserver { notifications.removeObserver(activationObserver) }
    }

    func select(in frame: CGRect, processID: pid_t, completion: @escaping (CGRect?) -> Void) {
        cancel()
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID,
              StudyLink.allowed,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) else {
            completion(nil)
            return
        }
        let overlay = frame.intersection(screen.frame)
        guard !overlay.isNull, overlay.width >= 12, overlay.height >= 12 else {
            completion(nil)
            return
        }

        let panel = SelectionPanel(
            contentRect: overlay, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
            defer: false, screen: screen
        )
        panel.setFrame(overlay, display: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false

        let surface = SelectionSurface(frame: CGRect(origin: .zero, size: overlay.size)) { [weak self] chosen in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID else {
                self?.cancel()
                return
            }
            let global = chosen?.offsetBy(dx: overlay.minX, dy: overlay.minY)
            self?.finish(global)
        }
        panel.contentView = surface
        self.panel = panel
        self.completion = completion
        activationObserver = notifications.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != processID {
                    self?.cancel()
                }
            }
        }

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(surface)
    }

    func cancel() {
        finish(nil)
    }

    private func finish(_ rectangle: CGRect?) {
        guard let completion else { return }
        self.completion = nil
        if let activationObserver {
            notifications.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        (panel?.contentView as? SelectionSurface)?.stopTrackingDrag()
        panel?.orderOut(nil)
        panel?.close()
        panel = nil

        if let rectangle {
            // Give AppKit a turn to remove the panel before a capture begins.
            DispatchQueue.main.async { completion(rectangle) }
        } else {
            completion(nil)
        }
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// This view owns a single gesture. Only a press delivered to this overlay
// can begin a selection. No global mouse monitor or Accessibility access.
final class SelectionSurface: NSView {
    private var complete: ((CGRect?) -> Void)?
    private var dragStart: CGPoint?
    private var selection: CGRect?
    private var lastPosition: CGPoint?
    private var releaseTimer: Timer?
    private var releasedOnce = false

    init(frame: CGRect, complete: @escaping (CGRect?) -> Void) {
        self.complete = complete
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Select an area in the window")
        setAccessibilityHelp("Drag around a practice question. Press Escape to cancel.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard complete != nil, dragStart == nil else { return }
        dragStart = position(event.locationInWindow)
        lastPosition = dragStart
        releasedOnce = false
        // A trackpad release can be delivered outside the panel. Watch button
        // state only during this drag, including during event tracking.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let active = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.window, window.isVisible,
                      self.dragStart != nil else { return false }
                if NSEvent.pressedMouseButtons & 3 != 0 {
                    self.lastPosition = self.position(window.convertPoint(fromScreen: NSEvent.mouseLocation))
                    self.releasedOnce = false
                    return true
                }
                // Give the normal mouse-up event the first chance to finish.
                if self.releasedOnce, let last = self.lastPosition {
                    self.end(at: last)
                } else {
                    self.releasedOnce = true
                }
                return self.dragStart != nil
            }
            if !active { timer.invalidate() }
        }
        releaseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let current = position(event.locationInWindow)
        lastPosition = current
        selection = rectangle(from: start, to: current)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // A drag begun before the overlay became visible has no trusted
        // starting corner. Dismiss it without guessing a capture area.
        guard dragStart != nil else { finish(nil); return }
        end(at: position(event.locationInWindow))
    }

    // Holding Control after the shortcut can turn a primary drag into a
    // secondary drag. Both event sequences use exactly the same rectangle.
    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func rightMouseUp(with event: NSEvent) { mouseUp(with: event) }

    private func end(at end: CGPoint) {
        guard let start = dragStart else { return }
        // Always remove the shade, even for a short line or accidental click.
        // Validation happens after dismissal and never expands the chosen area.
        finish(rectangle(from: start, to: end))
    }

    private func finish(_ rect: CGRect?) {
        let callback = complete
        stopTrackingDrag()
        callback?(rect)
    }

    func stopTrackingDrag() {
        complete = nil
        releaseTimer?.invalidate()
        releaseTimer = nil
        dragStart = nil
        lastPosition = nil
        selection = nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            cancelOperation(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        finish(nil)
    }

    override func draw(_ dirtyRect: CGRect) {
        super.draw(dirtyRect)
        NSColor.black.withAlphaComponent(0.42).setFill()
        let shade = NSBezierPath(rect: bounds)
        if let selection, !selection.isEmpty {
            shade.appendRect(selection)
            shade.windingRule = .evenOdd
            shade.fill()

            NSColor.white.setStroke()
            let border = NSBezierPath(rect: selection)
            border.lineWidth = 1
            border.stroke()
        } else {
            shade.fill()
        }
    }

    private func rectangle(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    private func position(_ location: CGPoint) -> CGPoint {
        let point = convert(location, from: nil)
        return CGPoint(
            x: min(bounds.maxX, max(bounds.minX, point.x)),
            y: min(bounds.maxY, max(bounds.minY, point.y))
        )
    }
}
