import AppKit

@MainActor enum Interface {
    static func header(_ text: String, detail: String, color: NSColor) -> NSMenuItem {
        let item = NSMenuItem()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 292, height: 61))
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.frame = NSRect(x: 9, y: 7, width: 47, height: 47)
        view.addSubview(icon)
        let heading = NSTextField(labelWithString: text)
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.frame = NSRect(x: 60, y: 31, width: 222, height: 19)
        view.addSubview(heading)
        let dot = NSImageView(image: NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)!)
        dot.contentTintColor = color
        dot.frame = NSRect(x: 62, y: 15, width: 8, height: 8)
        view.addSubview(dot)
        let description = NSTextField(labelWithString: detail)
        description.font = .systemFont(ofSize: 12)
        description.textColor = .secondaryLabelColor
        description.lineBreakMode = .byTruncatingMiddle
        description.frame = NSRect(x: 74, y: 10, width: 211, height: 18)
        view.addSubview(description)
        item.view = view
        return item
    }

    static func symbol(_ name: String) -> NSImage? {
        let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        icon?.isTemplate = true
        return icon
    }
}

/// The embedded helper keeps its full menu available in Setup.
final class SetupWindow: NSWindowController {
    static let readyInstructions = "Press ⇧⌘4 and drag to take a screenshot. Once it saves, press ⌘V in an app that accepts images. The original stays in your screenshot folder."

    private let controls: NSMenu
    private let status = NSTextField(labelWithString: "")
    private let light = NSImageView()
    private let titleText = NSTextField(labelWithString: "")
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton(title: "", target: nil, action: nil)
    private let dismiss = NSButton(title: "Later", target: nil, action: nil)
    var whenPrimary: (() -> Void)?

    init(controls: NSMenu) {
        self.controls = controls
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 323),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.title = "SnapPaste"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.center()
        let background = NSVisualEffectView(frame: panel.contentView!.bounds)
        background.material = .windowBackground
        background.state = .active
        panel.contentView = background

        let options = NSButton(title: "Controls", image: Interface.symbol("slider.horizontal.3")!,
                               target: self, action: #selector(showControls(_:)))
        options.bezelStyle = .rounded
        options.imagePosition = .imageLeading
        options.controlSize = .small
        options.setAccessibilityLabel("SnapPaste controls")
        options.sizeToFit()
        options.setFrameOrigin(NSPoint(x: 385 - options.frame.width, y: 273))
        background.addSubview(options)

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.frame = NSRect(x: 156, y: 218, width: 88, height: 88)
        background.addSubview(icon)

        titleText.alignment = .center
        titleText.font = .systemFont(ofSize: 22, weight: .bold)
        titleText.frame = NSRect(x: 12, y: 183, width: 376, height: 30)
        background.addSubview(titleText)

        explanation.font = .systemFont(ofSize: 13)
        explanation.alignment = .center
        explanation.textColor = .secondaryLabelColor
        explanation.maximumNumberOfLines = 4
        background.addSubview(explanation)

        light.image = Interface.symbol("circle.fill")
        background.addSubview(light)
        status.font = .systemFont(ofSize: 12, weight: .medium)
        background.addSubview(status)
        for button in [primary, dismiss] {
            button.bezelStyle = .rounded
            button.target = self
            button.controlSize = .large
            background.addSubview(button)
        }
        primary.action = #selector(performPrimary)
        primary.keyEquivalent = "\r"
        dismiss.action = #selector(closePanel)
        dismiss.keyEquivalent = "\u{1b}"
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }
    @objc private func showControls(_ sender: NSButton) {
        controls.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 3), in: sender)
    }
    @objc private func performPrimary() { whenPrimary?() }
    @objc private func closePanel() { close() }

    func configure(title: String, body: String, detail: String, color: NSColor,
                   main: String, secondary: String? = "Later", action: @escaping () -> Void) {
        whenPrimary = action
        titleText.stringValue = title
        explanation.stringValue = body
        let height = min(70, ceil(explanation.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 342, height: 1000)).height))
        explanation.frame = NSRect(x: 29, y: 176 - height, width: 342, height: height)
        status.stringValue = detail
        status.sizeToFit()
        let width = min(340, status.frame.width)
        status.frame = NSRect(x: (400 - width + 14)/2, y: 82, width: width, height: 19)
        light.frame = NSRect(x: status.frame.minX - 14, y: 87, width: 9, height: 9)
        light.contentTintColor = color
        primary.title = main
        primary.bezelColor = .controlAccentColor
        dismiss.title = secondary ?? ""
        dismiss.isHidden = secondary == nil
        let full = secondary == nil
        primary.frame = NSRect(x: full ? 104 : 175, y: 20, width: 192, height: 43)
        dismiss.frame = NSRect(x: 33, y: 20, width: 136, height: 43)
    }

    func present() {
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
