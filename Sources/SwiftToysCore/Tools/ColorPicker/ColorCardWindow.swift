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
        self.layer?.cornerRadius = 10

        titleField.stringValue = formatLabel
        titleField.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        titleField.textColor = .secondaryLabelColor
        titleField.frame = NSRect(x: 10, y: (frame.height - 14) / 2, width: 32, height: 14)
        addSubview(titleField)

        valueField.stringValue = valueText
        valueField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        valueField.textColor = .labelColor
        valueField.lineBreakMode = .byTruncatingTail
        valueField.frame = NSRect(x: 46, y: (frame.height - 16) / 2, width: frame.width - 88, height: 16)
        addSubview(valueField)

        trailingField.stringValue = hintText ?? ""
        trailingField.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
        trailingField.textColor = .tertiaryLabelColor
        trailingField.alignment = .right
        trailingField.frame = NSRect(x: frame.width - 42, y: (frame.height - 14) / 2, width: 32, height: 14)
        addSubview(trailingField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHover()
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
        layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(isHovered ? 0.10 : 0.0),
            for: self
        )
        trailingField.stringValue = isHovered ? "Copy" : (hintText ?? "")
        trailingField.textColor = isHovered ? .labelColor : .tertiaryLabelColor
    }
}

@MainActor
public final class ColorCardWindow: NSPanel {
    public let color: PickedColor
    public let config: ColorPickerConfig

    public var onCopyAndClose: ((String) -> Void)?
    public var onRepick: (() -> Void)?
    public var onDismiss: (() -> Void)?

    private let cardWidth: CGFloat = 268
    private let cardHeight: CGFloat = 168

    private let rootView = NSView()
    private let animatedHostView = NSView()
    private let swatchBanner = NSView()

    public init(color: PickedColor, anchorPoint: NSPoint, config: ColorPickerConfig) {
        self.color = color
        self.config = config

        let pad = LiquidGlassStyle.windowPadding
        let cardSize = NSSize(width: cardWidth, height: cardHeight)
        let frame = Self.anchoredFrame(cardSize: cardSize, near: anchorPoint, padding: pad)
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        LiquidGlassStyle.configureFloatingPanel(self, movableByBackground: true)
        setupUI()
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    private var hexValue: String {
        color.hexString(uppercase: config.uppercaseHex, includeHash: config.includeHashPrefix)
    }

    private static func anchoredFrame(cardSize: NSSize, near point: NSPoint, padding: CGFloat) -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 12

        var contentX = point.x + 14
        var contentY = point.y - cardSize.height / 2
        if contentX + cardSize.width + margin > visible.maxX {
            contentX = point.x - cardSize.width - 14
        }
        contentX = max(visible.minX + margin, min(contentX, visible.maxX - cardSize.width - margin))
        contentY = max(visible.minY + margin, min(contentY, visible.maxY - cardSize.height - margin))

        return NSRect(
            x: round(contentX - padding),
            y: round(contentY - padding),
            width: cardSize.width + padding * 2,
            height: cardSize.height + padding * 2
        )
    }

    private func setupUI() {
        let pad = LiquidGlassStyle.windowPadding
        let winBounds = NSRect(x: 0, y: 0, width: cardWidth + pad * 2, height: cardHeight + pad * 2)
        rootView.frame = winBounds
        self.contentView = rootView

        animatedHostView.frame = NSRect(x: pad, y: pad, width: cardWidth, height: cardHeight)
        animatedHostView.wantsLayer = true
        rootView.addSubview(animatedHostView)

        let glass = LiquidGlassStyle.makeGlassView(
            frame: animatedHostView.bounds,
            cornerRadius: LiquidGlassStyle.compactCardCornerRadius,
            interactive: false
        )
        let container = NSView(frame: glass.bounds)
        glass.contentView = container
        animatedHostView.addSubview(glass)

        // Swatch banner pill header
        let headerY = cardHeight - 50
        swatchBanner.frame = NSRect(x: 12, y: headerY, width: cardWidth - 88, height: 38)
        swatchBanner.wantsLayer = true
        swatchBanner.layer?.cornerRadius = 12
        swatchBanner.layer?.backgroundColor = color.cgColor
        swatchBanner.layer?.borderWidth = 1
        swatchBanner.layer?.borderColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(0.16),
            for: container
        )
        container.addSubview(swatchBanner)

        // Circular Control-Center-style header buttons
        let btnSize: CGFloat = 28
        let btnY = headerY + (38 - btnSize) / 2
        let repickBtn = GlassCircleIconButton(
            frame: NSRect(x: cardWidth - 70, y: btnY, width: btnSize, height: btnSize),
            symbol: "eyedropper",
            pointSize: 12,
            weight: .medium,
            tooltip: "Pick another color (P)"
        )
        repickBtn.target = self
        repickBtn.action = #selector(handleRepick)
        container.addSubview(repickBtn)

        let closeBtn = GlassCircleIconButton(
            frame: NSRect(x: cardWidth - 38, y: btnY, width: btnSize, height: btnSize),
            symbol: "xmark",
            pointSize: 11,
            weight: .semibold,
            tooltip: "Close (Esc)"
        )
        closeBtn.target = self
        closeBtn.action = #selector(handleDismiss)
        container.addSubview(closeBtn)

        // Format rows: HEX (default ⌘C), RGB, HSL
        let rows: [(String, String, String?)] = [
            ("HEX", hexValue, "⌘C"),
            ("RGB", color.rgbString, nil),
            ("HSL", color.hslString, nil)
        ]

        let rowH: CGFloat = 31
        let startY = headerY - 10 - rowH
        for (idx, item) in rows.enumerated() {
            let row = ColorFormatRowView(
                frame: NSRect(x: 10, y: startY - CGFloat(idx) * (rowH + 3), width: cardWidth - 20, height: rowH),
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

    public func presentAnimated() {
        makeKeyAndOrderFront(nil)
        LiquidGlassStyle.animateSpotlightAppear(view: animatedHostView)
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
