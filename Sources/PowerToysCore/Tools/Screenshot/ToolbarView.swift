import AppKit
import Foundation

private final class ToolButton: NSButton {
    let tool: DrawingTool
    var isToolSelected: Bool = false {
        didSet { updateAppearance() }
    }

    init(tool: DrawingTool, symbolName: String, tooltip: String) {
        self.tool = tool
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))

        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryChange)
        self.refusesFirstResponder = true
        self.toolTip = tooltip
        self.wantsLayer = true
        self.layer?.cornerRadius = 7

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            self.image = img.withSymbolConfiguration(symbolConfig)
        }
        self.imagePosition = .imageOnly
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func updateAppearance() {
        if isToolSelected {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.28).cgColor
            contentTintColor = .white
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = NSColor.white.withAlphaComponent(0.86)
        }
    }
}

private final class ColorSwatchButton: NSButton {
    let colorName: AnnotationColorName
    let swatchColor: NSColor
    var isColorSelected: Bool = false {
        didSet { needsDisplay = true }
    }

    init(colorName: AnnotationColorName, color: NSColor, shortcutIndex: Int) {
        self.colorName = colorName
        self.swatchColor = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))

        self.isBordered = false
        self.title = ""
        self.refusesFirstResponder = true
        self.toolTip = "\(colorName.rawValue.capitalized) (\(shortcutIndex))"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dotRadius: CGFloat = 6.5
        let dotRect = CGRect(
            x: center.x - dotRadius,
            y: center.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        )

        ctx.setFillColor(swatchColor.cgColor)
        ctx.fillEllipse(in: dotRect)

        // Subtle rim so black swatch remains clearly visible on dark glass
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.42).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: dotRect)

        if isColorSelected {
            let ringRadius: CGFloat = 9.0
            let ringRect = CGRect(
                x: center.x - ringRadius,
                y: center.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            )
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: ringRect)
        }
    }
}

public final class ToolbarView: NSGlassEffectView {
    public var onSelectTool: ((DrawingTool?) -> Void)?
    public var onSelectColor: ((AnnotationColorName) -> Void)?

    private let innerContainer = NSView()
    private var toolButtons: [ToolButton] = []
    private var colorButtons: [ColorSwatchButton] = []
    private var selectedTool: DrawingTool?
    private var selectedColor: AnnotationColorName

    private let barHeight: CGFloat = 40
    private var computedWidth: CGFloat = 300

    public override var fittingSize: NSSize {
        NSSize(width: computedWidth, height: barHeight)
    }

    public init(config: ScreenshotConfig, selectedColor: AnnotationColorName) {
        self.selectedColor = selectedColor
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 40))

        self.style = .regular
        self.cornerRadius = 12
        self.tintColor = NSColor(white: 0.08, alpha: 0.55)
        self.effectIsInteractive = true
        self.appearance = NSAppearance(named: .darkAqua)

        innerContainer.autoresizingMask = [.width, .height]
        self.contentView = innerContainer

        setupButtons(config: config)
        setSelectedColor(selectedColor)
        setSelectedTool(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setupButtons(config: ScreenshotConfig) {
        let paddingX: CGFloat = 8
        let toolSpacing: CGFloat = 4
        let colorSpacing: CGFloat = 4
        var cursorX = paddingX

        let toolSpecs: [(DrawingTool, String, String)] = [
            (.pen, "pencil.tip", "Pen (P)"),
            (.arrow, "arrow.up.right", "Arrow (A)"),
            (.line, "line.diagonal", "Line (L)"),
            (.rectangle, "rectangle", "Rectangle (R)"),
            (.pixelate, "square.grid.3x3.fill", "Pixelate (B)"),
            (.text, "textformat", "Text (T)")
        ]

        for (tool, symbol, tip) in toolSpecs {
            let btn = ToolButton(tool: tool, symbolName: symbol, tooltip: tip)
            btn.frame = NSRect(x: cursorX, y: (barHeight - 28) / 2, width: 28, height: 28)
            btn.target = self
            btn.action = #selector(toolButtonClicked(_:))
            innerContainer.addSubview(btn)
            toolButtons.append(btn)
            cursorX += 28 + toolSpacing
        }

        // Divider
        cursorX += 2
        let divider = NSView(frame: NSRect(x: cursorX, y: (barHeight - 18) / 2, width: 1, height: 18))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
        innerContainer.addSubview(divider)
        cursorX += 1 + 6

        // Color swatches
        for (idx, colorName) in AnnotationColorName.allCases.enumerated() {
            let swatch = ColorSwatchButton(
                colorName: colorName,
                color: config.colors.nsColor(for: colorName),
                shortcutIndex: idx + 1
            )
            swatch.frame = NSRect(x: cursorX, y: (barHeight - 22) / 2, width: 22, height: 22)
            swatch.target = self
            swatch.action = #selector(colorButtonClicked(_:))
            innerContainer.addSubview(swatch)
            colorButtons.append(swatch)
            cursorX += 22 + colorSpacing
        }

        computedWidth = cursorX - colorSpacing + paddingX
        self.frame = NSRect(x: 0, y: 0, width: computedWidth, height: barHeight)
        innerContainer.frame = self.bounds
    }

    public func setSelectedTool(_ tool: DrawingTool?) {
        selectedTool = tool
        for btn in toolButtons {
            btn.isToolSelected = (btn.tool == tool)
        }
    }

    public func setSelectedColor(_ colorName: AnnotationColorName) {
        selectedColor = colorName
        for btn in colorButtons {
            btn.isColorSelected = (btn.colorName == colorName)
        }
    }

    @objc private func toolButtonClicked(_ sender: ToolButton) {
        if selectedTool == sender.tool {
            onSelectTool?(nil)
        } else {
            onSelectTool?(sender.tool)
        }
    }

    @objc private func colorButtonClicked(_ sender: ColorSwatchButton) {
        onSelectColor?(sender.colorName)
    }
}

public final class ShortcutPeekPillView: NSGlassEffectView {
    private let label = NSTextField(labelWithString: "")
    private let pillHeight: CGFloat = 28
    private var computedWidth: CGFloat = 260

    public override var fittingSize: NSSize {
        NSSize(width: computedWidth, height: pillHeight)
    }

    public init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 28))

        self.style = .regular
        self.cornerRadius = pillHeight / 2
        self.tintColor = NSColor(white: 0.08, alpha: 0.62)
        self.appearance = NSAppearance(named: .darkAqua)

        let attr = NSMutableAttributedString()
        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.76)
        ]
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.35)
        ]

        let items: [(String, String)] = [
            ("⌘C", "Copy"),
            ("⌘S", "Save"),
            ("⌘O", "OCR"),
            ("⌘P", "Pin")
        ]
        for (idx, item) in items.enumerated() {
            if idx > 0 {
                attr.append(NSAttributedString(string: "  ·  ", attributes: sepAttrs))
            }
            attr.append(NSAttributedString(string: item.0, attributes: keyAttrs))
            attr.append(NSAttributedString(string: " \(item.1)", attributes: labelAttrs))
        }

        label.attributedStringValue = attr
        label.alignment = .center
        label.sizeToFit()

        let padX: CGFloat = 12
        computedWidth = ceil(label.frame.width) + padX * 2
        let container = NSView(frame: NSRect(x: 0, y: 0, width: computedWidth, height: pillHeight))
        label.frame = NSRect(
            x: padX,
            y: round((pillHeight - label.frame.height) / 2),
            width: ceil(label.frame.width),
            height: ceil(label.frame.height)
        )
        container.addSubview(label)
        self.contentView = container
        self.frame = NSRect(x: 0, y: 0, width: computedWidth, height: pillHeight)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
