import AppKit
import Foundation

private final class ColorFormatRowView: NSView {
    let formatLabel: String
    let valueText: String
    let hintText: String?
    var onClick: ((String) -> Void)?

    private let titleField = NSTextField(labelWithString: "")
    private let valueField = NSTextField(labelWithString: "")
    private let trailingField = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateHover() }
    }

    init(frame: NSRect, formatLabel: String, valueText: String, hintText: String?) {
        self.formatLabel = formatLabel
        self.valueText = valueText
        self.hintText = hintText
        super.init(frame: frame)

        self.wantsLayer = true
        self.layer?.cornerRadius = 7

        titleField.stringValue = formatLabel
        titleField.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        titleField.textColor = NSColor.white.withAlphaComponent(0.52)
        titleField.frame = NSRect(x: 10, y: (frame.height - 14) / 2, width: 32, height: 14)
        addSubview(titleField)

        valueField.stringValue = valueText
        valueField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        valueField.textColor = .white
        valueField.frame = NSRect(x: 46, y: (frame.height - 16) / 2, width: frame.width - 84, height: 16)
        addSubview(valueField)

        trailingField.stringValue = hintText ?? ""
        trailingField.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .medium)
        trailingField.textColor = NSColor.white.withAlphaComponent(0.48)
        trailingField.alignment = .right
        trailingField.frame = NSRect(x: frame.width - 38, y: (frame.height - 14) / 2, width: 28, height: 14)
        addSubview(trailingField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(valueText)
    }

    private func updateHover() {
        layer?.backgroundColor = isHovered
            ? NSColor.white.withAlphaComponent(0.14).cgColor
            : NSColor.clear.cgColor
        trailingField.stringValue = isHovered ? "Copy" : (hintText ?? "")
        trailingField.textColor = isHovered ? .white : NSColor.white.withAlphaComponent(0.48)
    }
}

@MainActor
public final class ColorCardWindow: NSPanel {
    public let color: PickedColor
    public let config: ColorPickerConfig

    public var onCopyAndClose: ((String) -> Void)?
    public var onRepick: (() -> Void)?
    public var onDismiss: (() -> Void)?

    private let cardWidth: CGFloat = 248
    private let cardHeight: CGFloat = 152

    public init(color: PickedColor, anchorPoint: NSPoint, config: ColorPickerConfig) {
        self.color = color
        self.config = config

        let frame = Self.anchoredFrame(size: NSSize(width: cardWidth, height: cardHeight), near: anchorPoint)
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.animationBehavior = .none
        self.level = .floating
        self.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false

        setupUI()
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    private var hexValue: String {
        color.hexString(uppercase: config.uppercaseHex, includeHash: config.includeHashPrefix)
    }

    private static func anchoredFrame(size: NSSize, near point: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 12

        var x = point.x + 14
        var y = point.y - size.height / 2
        if x + size.width + margin > visible.maxX {
            x = point.x - size.width - 14
        }
        x = max(visible.minX + margin, min(x, visible.maxX - size.width - margin))
        y = max(visible.minY + margin, min(y, visible.maxY - size.height - margin))
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func setupUI() {
        let bounds = NSRect(x: 0, y: 0, width: cardWidth, height: cardHeight)
        let glass = NSGlassEffectView(frame: bounds)
        glass.style = .regular
        glass.cornerRadius = 14
        glass.tintColor = NSColor(white: 0.08, alpha: 0.68)
        glass.appearance = NSAppearance(named: .darkAqua)

        let container = NSView(frame: bounds)
        glass.contentView = container
        self.contentView = glass

        // Swatch banner header
        let swatchBanner = NSView(frame: NSRect(x: 10, y: cardHeight - 44, width: cardWidth - 72, height: 34))
        swatchBanner.wantsLayer = true
        swatchBanner.layer?.cornerRadius = 8
        swatchBanner.layer?.backgroundColor = color.cgColor
        swatchBanner.layer?.borderWidth = 1
        swatchBanner.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        container.addSubview(swatchBanner)

        // Pick-again pipette button
        let repickBtn = makeHeaderButton(
            symbol: "eyedropper",
            tooltip: "Pick another color (P)",
            frame: NSRect(x: cardWidth - 56, y: cardHeight - 40, width: 24, height: 26),
            action: #selector(handleRepick)
        )
        container.addSubview(repickBtn)

        // Close button
        let closeBtn = makeHeaderButton(
            symbol: "xmark",
            tooltip: "Close (Esc)",
            frame: NSRect(x: cardWidth - 28, y: cardHeight - 40, width: 20, height: 26),
            action: #selector(handleDismiss)
        )
        container.addSubview(closeBtn)

        // Format rows: HEX (default ⌘C), RGB, HSL
        let rows: [(String, String, String?)] = [
            ("HEX", hexValue, "⌘C"),
            ("RGB", color.rgbString, nil),
            ("HSL", color.hslString, nil)
        ]

        let rowH: CGFloat = 28
        let startY = cardHeight - 52 - rowH
        for (idx, item) in rows.enumerated() {
            let row = ColorFormatRowView(
                frame: NSRect(x: 8, y: startY - CGFloat(idx) * (rowH + 3), width: cardWidth - 16, height: rowH),
                formatLabel: item.0,
                valueText: item.1,
                hintText: item.2
            )
            row.onClick = { [weak self] value in
                self?.copyAndClose(value)
            }
            container.addSubview(row)
        }
    }

    private func makeHeaderButton(symbol: String, tooltip: String, frame: NSRect, action: Selector) -> NSButton {
        let btn = NSButton(frame: frame)
        btn.isBordered = false
        btn.bezelStyle = .regularSquare
        btn.setButtonType(.momentaryChange)
        btn.refusesFirstResponder = true
        btn.toolTip = tooltip
        btn.contentTintColor = NSColor.white.withAlphaComponent(0.82)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            btn.image = img.withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        }
        btn.imagePosition = .imageOnly
        btn.target = self
        btn.action = action
        return btn
    }

    private func copyAndClose(_ value: String) {
        orderOut(nil)
        onCopyAndClose?(value)
    }

    @objc private func handleRepick() {
        orderOut(nil)
        onRepick?()
    }

    @objc private func handleDismiss() {
        orderOut(nil)
        onDismiss?()
    }

    // MARK: - Keyboard

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            handleDismiss()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter -> fast copy HEX
            copyAndClose(hexValue)
            return
        }
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           event.charactersIgnoringModifiers?.lowercased() == "p" {
            handleRepick()
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        handleDismiss()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            handleDismiss()
            return true
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            copyAndClose(hexValue)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
