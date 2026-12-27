import AppKit
import Carbon.HIToolbox
import CoreGraphics

enum PasteScope: Int, CaseIterable {
    case screenshots = 0
    case everything
    case off

    var title: String {
        switch self {
        case .screenshots: return "Screenshots Only"
        case .everything: return "Everything"
        case .off: return "Off"
        }
    }

    func wantsShortcut(current: Bool) -> Bool {
        self == .everything || (self == .screenshots && current)
    }
}

/// Carbon delivers only the requested shortcut. No keyboard monitoring,
/// event tap, accessibility tree access, or polling which keys are down.
final class PasteKey {
    static let identifier = EventHotKeyID(signature: 0x536E5056, id: 1)
    private var handler: EventHandlerRef?
    private var shortcut: EventHotKeyRef?
    private var held = false
    private let action: () -> Void
    private(set) var error: OSStatus = noErr
    var registered: Bool { shortcut != nil }

    init(action: @escaping () -> Void) {
        self.action = action
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        error = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), nil,
                                         MemoryLayout<EventHotKeyID>.size, nil, &identifier)
            guard status == noErr, identifier.signature == PasteKey.identifier.signature,
                  identifier.id == PasteKey.identifier.id else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<PasteKey>.fromOpaque(userData).takeUnretainedValue()
            key.received(down: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func received(down: Bool) {
        let wasHeld = held
        held = down
        if down && !wasHeld && registered { action() }
    }

    func setEnabled(_ enabled: Bool) {
        guard handler != nil else { return }
        if enabled && shortcut == nil {
            error = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey), Self.identifier,
                                      GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &shortcut)
        } else if !enabled {
            if let shortcut { UnregisterEventHotKey(shortcut) }
            shortcut = nil
            held = false
            error = noErr
        }
    }

    static var allowed: Bool { CGPreflightPostEventAccess() }

    static func commandV() -> (down: CGEvent, up: CGEvent)? {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return nil }
        down.flags = .maskCommand
        up.flags = .maskCommand
        return (down, up)
    }

    @discardableResult static func paste() -> Bool {
        guard allowed, let events = commandV(),
              let app = NSWorkspace.shared.frontmostApplication, app.isActive,
              app.processIdentifier > 0 else { return false }
        // Target the app that was in front at key-down, even if focus changes
        // during delivery. Don't modify the state of the physical Control key.
        events.down.postToPid(app.processIdentifier)
        events.up.postToPid(app.processIdentifier)
        return true
    }

    deinit {
        setEnabled(false)
        if let handler { RemoveEventHandler(handler) }
    }
}
