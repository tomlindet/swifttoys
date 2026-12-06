import AppKit
import CoreGraphics
import Foundation

private final class PinnedImageView: NSView {
    let cgImage: CGImage
    var onDoubleClick: (() -> Void)?
    var onScrollZoom: ((CGFloat) -> Void)?
    var onBuildContextMenu: (() -> NSMenu)?

    init(frame: NSRect, cgImage: CGImage) {
        self.cgImage = cgImage
        super.init(frame: frame)
        self.wantsLayer = true
        self.layer?.cornerRadius = 6
        self.layer?.masksToBounds = true
        self.layer?.borderWidth = 1
        self.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: bounds)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.01 else { return }
        let factor: CGFloat = event.hasPreciseScrollingDeltas ? (delta * 0.004) : (delta * 0.05)
        onScrollZoom?(factor)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildContextMenu?()
    }
}

@MainActor
public final class PinnedWindow: NSPanel {
    private let pinnedImage: CGImage
    private let basePointSize: NSSize
    private let config: ScreenshotConfig
    private var currentScale: CGFloat = 1.0

    public var onClosed: ((PinnedWindow) -> Void)?

    public init(image: CGImage, screenFrame: NSRect, selectionRect: CGRect, config: ScreenshotConfig) {
        self.pinnedImage = image
        self.basePointSize = selectionRect.size
        self.config = config

        // Convert flipped OverlayView selectionRect to Cocoa screen coordinates (bottom-left origin)
        let cocoaRect = NSRect(
            x: screenFrame.minX + selectionRect.minX,
            y: screenFrame.maxY - selectionRect.maxY,
            width: selectionRect.width,
            height: selectionRect.height
        )

        super.init(
            contentRect: cocoaRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.animationBehavior = .none
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isMovableByWindowBackground = true
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false

        let imageView = PinnedImageView(frame: NSRect(origin: .zero, size: cocoaRect.size), cgImage: image)
        imageView.autoresizingMask = [.width, .height]
        imageView.onDoubleClick = { [weak self] in
            self?.dismiss()
        }
        imageView.onScrollZoom = { [weak self] delta in
            self?.adjustScale(by: delta)
        }
        imageView.onBuildContextMenu = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }
        self.contentView = imageView
    }

    public override var canBecomeKey: Bool { true }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            dismiss()
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            dismiss()
            return true
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command {
            switch chars {
            case "c":
                copyPinnedImage()
                return true
            case "s":
                savePinnedImage()
                return true
            case "w":
                dismiss()
                return true
            case "0":
                resetScale()
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func adjustScale(by delta: CGFloat) {
        let newScale = min(max(currentScale + delta, 0.25), 3.0)
        guard abs(newScale - currentScale) > 0.001 else { return }
        applyScale(newScale)
    }

    @objc private func resetScale() {
        applyScale(1.0)
    }

    private func applyScale(_ scale: CGFloat) {
        currentScale = scale
        let newWidth = max(40, (basePointSize.width * scale).rounded())
        let newHeight = max(40, (basePointSize.height * scale).rounded())
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let newFrame = NSRect(
            x: round(center.x - newWidth / 2),
            y: round(center.y - newHeight / 2),
            width: newWidth,
            height: newHeight
        )
        setFrame(newFrame, display: true)
    }

    @objc private func copyPinnedImage() {
        try? ImageExporter.copyToClipboard(cgImage: pinnedImage, pointSize: basePointSize)
    }

    @objc private func savePinnedImage() {
        _ = try? ImageExporter.saveToDisk(cgImage: pinnedImage, config: config)
    }

    @objc private func setOpacity100() { alphaValue = 1.0 }
    @objc private func setOpacity75() { alphaValue = 0.75 }
    @objc private func setOpacity50() { alphaValue = 0.50 }

    @objc public func dismiss() {
        orderOut(nil)
        onClosed?(self)
    }

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: "Copy Image", action: #selector(copyPinnedImage), keyEquivalent: "c")
        copyItem.target = self
        menu.addItem(copyItem)

        let saveItem = NSMenuItem(title: "Save to Downloads", action: #selector(savePinnedImage), keyEquivalent: "s")
        saveItem.target = self
        menu.addItem(saveItem)

        let resetItem = NSMenuItem(title: "Reset Size (100%)", action: #selector(resetScale), keyEquivalent: "0")
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let opacityMenu = NSMenu()
        for (title, action, value) in [
            ("100%", #selector(setOpacity100), CGFloat(1.0)),
            ("75%", #selector(setOpacity75), CGFloat(0.75)),
            ("50%", #selector(setOpacity50), CGFloat(0.50))
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = abs(alphaValue - value) < 0.05 ? .on : .off
            opacityMenu.addItem(item)
        }
        let opacityParent = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        opacityParent.submenu = opacityMenu
        menu.addItem(opacityParent)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: "Close", action: #selector(dismiss), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        return menu
    }
}
