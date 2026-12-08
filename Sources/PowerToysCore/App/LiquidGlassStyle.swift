import AppKit
import QuartzCore

/// Shared visual tokens, helpers, and animations for macOS Liquid Glass floating panels.
///
/// Hosting `NSGlassEffectView` (or `NSGlassEffectContainerView`) inside a transparent padded
/// root view with `panel.hasShadow = false` avoids the rectangular window-server border/shadow
/// artifact that appears on borderless `NSPanel` windows, while giving room for native glass
/// refraction rims and the Spotlight-style settle-in scale animation.
@MainActor
public enum LiquidGlassStyle {
    /// Transparent margin around glass surfaces inside borderless `NSPanel` windows.
    /// Provides room for glass edge rendering and the ~1.06× opening scale without clipping.
    nonisolated public static let windowPadding: CGFloat = 24

    nonisolated public static let cardCornerRadius: CGFloat = 22
    nonisolated public static let compactCardCornerRadius: CGFloat = 20

    /// Configures a borderless floating `NSPanel` to host Liquid Glass views cleanly.
    public static func configureFloatingPanel(_ panel: NSPanel, movableByBackground: Bool) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = movableByBackground
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
    }

    /// Creates a native macOS Liquid Glass view that automatically follows system Light/Dark mode.
    public static func makeGlassView(
        frame: NSRect,
        cornerRadius: CGFloat,
        interactive: Bool = false
    ) -> NSGlassEffectView {
        let glass = NSGlassEffectView(frame: frame)
        glass.style = .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = nil
        glass.effectIsInteractive = interactive
        glass.appearance = nil // Inherit system Light/Dark mode
        return glass
    }

    /// Resolves a dynamic `NSColor` into a `CGColor` using the given view's effective appearance.
    public static func resolvedCGColor(_ color: NSColor, for view: NSView) -> CGColor {
        var result = color.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            result = color.cgColor
        }
        return result
    }

    /// Plays a snappy Spotlight-style settle-in animation: appears slightly larger and settles to 1.0×.
    /// Animates the layer only, so text input and keyboard focus work immediately with zero delay.
    public static func animateSpotlightAppear(view: NSView, initialScale: CGFloat = 1.055) {
        view.wantsLayer = true
        guard let layer = view.layer else { return }

        layer.removeAnimation(forKey: "spotlightScaleIn")
        layer.removeAnimation(forKey: "spotlightFadeIn")

        let size = view.bounds.size
        let fromTransform = centeredScaleTransform(scale: initialScale, size: size)
        let toTransform = CATransform3DIdentity

        let scaleAnim = CASpringAnimation(keyPath: "transform")
        scaleAnim.fromValue = NSValue(caTransform3D: fromTransform)
        scaleAnim.toValue = NSValue(caTransform3D: toTransform)
        scaleAnim.mass = 1.0
        scaleAnim.stiffness = 380
        scaleAnim.damping = 34
        scaleAnim.initialVelocity = 0
        scaleAnim.duration = scaleAnim.settlingDuration

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = 0.0
        fadeAnim.toValue = 1.0
        fadeAnim.duration = 0.14
        fadeAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)

        layer.transform = toTransform
        layer.opacity = 1.0
        layer.add(scaleAnim, forKey: "spotlightScaleIn")
        layer.add(fadeAnim, forKey: "spotlightFadeIn")
    }

    private static func centeredScaleTransform(scale: CGFloat, size: CGSize) -> CATransform3D {
        let cx = size.width / 2
        let cy = size.height / 2
        var t = CATransform3DIdentity
        t = CATransform3DTranslate(t, cx, cy, 0)
        t = CATransform3DScale(t, scale, scale, 1)
        t = CATransform3DTranslate(t, -cx, -cy, 0)
        return t
    }
}

/// `NSTextFieldCell` subclass that vertically centers single-line text and the field editor.
/// Fixes AppKit's default top-aligned rendering inside taller pill search bars.
public final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    public var horizontalInset: CGFloat = 0

    private func adjustedRect(for rect: NSRect) -> NSRect {
        var inset = rect.insetBy(dx: horizontalInset, dy: 0)
        let textHeight = cellSize(forBounds: inset).height
        let delta = max(0, inset.height - textHeight)
        inset.origin.y += floor(delta / 2)
        inset.size.height = textHeight
        return inset
    }

    public override func drawingRect(forBounds rect: NSRect) -> NSRect {
        adjustedRect(for: super.drawingRect(forBounds: rect))
    }

    public override func titleRect(forBounds rect: NSRect) -> NSRect {
        adjustedRect(for: super.titleRect(forBounds: rect))
    }

    public override func edit(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        event: NSEvent?
    ) {
        super.edit(
            withFrame: adjustedRect(for: rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
    }

    public override func select(
        withFrame rect: NSRect,
        in controlView: NSView,
        editor textObj: NSText,
        delegate: Any?,
        start selStart: Int,
        length selLength: Int
    ) {
        super.select(
            withFrame: adjustedRect(for: rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }
}

/// Circular translucent icon button styled to harmonize with macOS Control Center & Liquid Glass panels.
public final class GlassCircleIconButton: NSButton {
    private var trackingArea: NSTrackingArea?
    private var isHovered = false {
        didSet { updateColors() }
    }

    public var showsRestBackground: Bool = true {
        didSet { updateColors() }
    }

    public var customTintColor: NSColor? {
        didSet { updateColors() }
    }

    public init(frame: NSRect, symbol: String, pointSize: CGFloat = 12, weight: NSFont.Weight = .medium, tooltip: String) {
        super.init(frame: frame)
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryChange)
        self.refusesFirstResponder = true
        self.toolTip = tooltip
        self.imagePosition = .imageOnly
        self.wantsLayer = true
        self.layer?.cornerRadius = min(frame.width, frame.height) / 2
        setSymbol(symbol, pointSize: pointSize, weight: weight, accessibilityDescription: tooltip)
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setSymbol(_ symbol: String, pointSize: CGFloat = 12, weight: NSFont.Weight = .medium, accessibilityDescription: String? = nil) {
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibilityDescription ?? toolTip) {
            self.image = img.withSymbolConfiguration(.init(pointSize: pointSize, weight: weight))
        }
    }

    public override func layout() {
        super.layout()
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    public override func updateTrackingAreas() {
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

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func updateColors() {
        let bgAlpha: CGFloat
        if isHovered {
            bgAlpha = 0.16
        } else if showsRestBackground {
            bgAlpha = 0.08
        } else {
            bgAlpha = 0.0
        }
        layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(bgAlpha),
            for: self
        )
        contentTintColor = customTintColor ?? (isHovered ? .labelColor : .secondaryLabelColor)
    }
}
