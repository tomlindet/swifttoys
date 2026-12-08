import AppKit
import CoreGraphics
import Foundation

public final class ColorPickerOverlayWindow: NSPanel {
    public var onEscape: (() -> Void)?
    public var onConfirm: (() -> Void)?
    public var onNudge: ((Int, Int) -> Void)?

    public init(screenFrame: NSRect) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = true
        self.backgroundColor = .clear
        self.hasShadow = false
        self.animationBehavior = .none
        self.level = .screenSaver
        self.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovable = false
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.setFrame(screenFrame, display: true)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Escape
            onEscape?()
            return
        case 36, 76, 49: // Return, Enter, Space
            onConfirm?()
            return
        case 123: // Left
            onNudge?(-1, 0)
            return
        case 124: // Right
            onNudge?(1, 0)
            return
        case 125: // Down
            onNudge?(0, 1)
            return
        case 126: // Up
            onNudge?(0, -1)
            return
        default:
            super.keyDown(with: event)
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            onEscape?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

public final class ColorLoupeView: NSView {
    public let capturedScreen: CapturedScreen
    public let pixelBuffer: SRGBPixelBuffer
    public let config: ColorPickerConfig

    public var onPickColor: ((PickedColor, NSPoint) -> Void)?
    public var onCancel: (() -> Void)?

    private var sampledPixelX: Int = 0
    private var sampledPixelY: Int = 0
    private var cursorViewPoint: CGPoint = .zero
    private var trackingArea: NSTrackingArea?

    private let gridCells: Int = 11 // 11×11 zoomed pixels (odd so there's an exact center pixel)
    private let cellPixelSize: CGFloat = 11.0

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(capturedScreen: CapturedScreen, pixelBuffer: SRGBPixelBuffer, config: ColorPickerConfig) {
        self.capturedScreen = capturedScreen
        self.pixelBuffer = pixelBuffer
        self.config = config
        super.init(frame: NSRect(origin: .zero, size: capturedScreen.frame.size))
        self.wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NSCursor.crosshair.set()
        syncWithCurrentMouse()
    }

    public func syncWithCurrentMouse() {
        guard let window else { return }
        let mouseScreen = NSEvent.mouseLocation
        let mouseWindow = window.convertPoint(fromScreen: mouseScreen)
        let local = convert(mouseWindow, from: nil)
        updateSampledPoint(local)
    }

    private func updateSampledPoint(_ point: CGPoint) {
        let clampedX = max(0, min(point.x, bounds.width))
        let clampedY = max(0, min(point.y, bounds.height))
        cursorViewPoint = CGPoint(x: clampedX, y: clampedY)

        let scaleX = CGFloat(pixelBuffer.width) / max(1, bounds.width)
        let scaleY = CGFloat(pixelBuffer.height) / max(1, bounds.height)
        sampledPixelX = max(0, min(Int((clampedX * scaleX).rounded(.down)), pixelBuffer.width - 1))
        sampledPixelY = max(0, min(Int((clampedY * scaleY).rounded(.down)), pixelBuffer.height - 1))
        needsDisplay = true
    }

    public func nudgePixel(dx: Int, dy: Int) {
        sampledPixelX = max(0, min(sampledPixelX + dx, pixelBuffer.width - 1))
        sampledPixelY = max(0, min(sampledPixelY + dy, pixelBuffer.height - 1))

        let scaleX = CGFloat(pixelBuffer.width) / max(1, bounds.width)
        let scaleY = CGFloat(pixelBuffer.height) / max(1, bounds.height)
        cursorViewPoint = CGPoint(
            x: (CGFloat(sampledPixelX) + 0.5) / scaleX,
            y: (CGFloat(sampledPixelY) + 0.5) / scaleY
        )
        needsDisplay = true
    }

    public func confirmCurrentColor() {
        let color = pixelBuffer.colorAt(pixelX: sampledPixelX, pixelY: sampledPixelY)
        let cocoaScreenPoint = NSPoint(
            x: capturedScreen.frame.minX + cursorViewPoint.x,
            y: capturedScreen.frame.maxY - cursorViewPoint.y
        )
        onPickColor?(color, cocoaScreenPoint)
    }

    public override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        let point = convert(event.locationInWindow, from: nil)
        updateSampledPoint(point)
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateSampledPoint(point)
        confirmCurrentColor()
    }

    public override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen 1:1 screenshot (un-dimmed for true color fidelity)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(capturedScreen.image, in: bounds)
        ctx.restoreGState()

        // 2. Magnifying circular pixel-grid loupe + live HEX/RGB/HSL readout
        let picked = pixelBuffer.colorAt(pixelX: sampledPixelX, pixelY: sampledPixelY)
        drawLoupeAndReadout(picked: picked, in: ctx)
    }

    private func drawLoupeAndReadout(picked: PickedColor, in ctx: CGContext) {
        let loupeDiameter = CGFloat(gridCells) * cellPixelSize // 121pt
        let readoutW: CGFloat = 178
        let readoutH: CGFloat = 62
        let spacing: CGFloat = 8
        let cursorOffset: CGFloat = 22
        let screenMargin: CGFloat = 10

        let totalH = loupeDiameter + spacing + readoutH
        let totalW = max(loupeDiameter, readoutW)

        // Choose side near cursor without going off-screen
        var originX = cursorViewPoint.x + cursorOffset
        if originX + totalW + screenMargin > bounds.maxX {
            originX = cursorViewPoint.x - cursorOffset - totalW
        }
        originX = max(bounds.minX + screenMargin, min(originX, bounds.maxX - totalW - screenMargin))

        var originY = cursorViewPoint.y - loupeDiameter / 2
        if originY + totalH + screenMargin > bounds.maxY {
            originY = bounds.maxY - totalH - screenMargin
        }
        originY = max(bounds.minY + screenMargin, originY)

        let loupeRect = CGRect(
            x: round(originX + (totalW - loupeDiameter) / 2),
            y: round(originY),
            width: loupeDiameter,
            height: loupeDiameter
        )

        // Draw circular loupe shadow & clipped zoomed pixel grid
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillEllipse(in: loupeRect)
        ctx.restoreGState()

        ctx.saveGState()
        let clipCircle = CGPath(ellipseIn: loupeRect, transform: nil)
        ctx.addPath(clipCircle)
        ctx.clip()

        let half = gridCells / 2
        for dy in -half...half {
            for dx in -half...half {
                let c = pixelBuffer.colorAt(pixelX: sampledPixelX + dx, pixelY: sampledPixelY + dy)
                let cellRect = CGRect(
                    x: loupeRect.minX + CGFloat(dx + half) * cellPixelSize,
                    y: loupeRect.minY + CGFloat(dy + half) * cellPixelSize,
                    width: cellPixelSize,
                    height: cellPixelSize
                )
                ctx.setFillColor(c.cgColor)
                ctx.fill(cellRect)
            }
        }

        // Subtle pixel grid lines
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.setLineWidth(0.5)
        for i in 1..<gridCells {
            let offset = CGFloat(i) * cellPixelSize
            ctx.move(to: CGPoint(x: loupeRect.minX + offset, y: loupeRect.minY))
            ctx.addLine(to: CGPoint(x: loupeRect.minX + offset, y: loupeRect.maxY))
            ctx.move(to: CGPoint(x: loupeRect.minX, y: loupeRect.minY + offset))
            ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: loupeRect.minY + offset))
        }
        ctx.strokePath()

        // Highlight exact center sampled pixel
        let centerCell = CGRect(
            x: loupeRect.minX + CGFloat(half) * cellPixelSize,
            y: loupeRect.minY + CGFloat(half) * cellPixelSize,
            width: cellPixelSize,
            height: cellPixelSize
        )
        let contrastStroke: NSColor = picked.relativeLuminance > 0.55 ? .black : .white
        ctx.setStrokeColor(contrastStroke.cgColor)
        ctx.setLineWidth(1.6)
        ctx.stroke(centerCell.insetBy(dx: 0.5, dy: 0.5))
        ctx.restoreGState()

        // Loupe outer ring tinted with picked color + crisp rim
        ctx.saveGState()
        ctx.setStrokeColor(picked.cgColor)
        ctx.setLineWidth(3.5)
        ctx.strokeEllipse(in: loupeRect.insetBy(dx: 1.5, dy: 1.5))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: loupeRect)
        ctx.restoreGState()

        // Readout HUD card directly beneath loupe
        let readoutRect = CGRect(
            x: round(originX + (totalW - readoutW) / 2),
            y: round(loupeRect.maxY + spacing),
            width: readoutW,
            height: readoutH
        )
        let cardPath = CGPath(roundedRect: readoutRect, cornerWidth: 10, cornerHeight: 10, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 10, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setFillColor(NSColor(white: 0.08, alpha: 0.86).cgColor)
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.2).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(cardPath)
        ctx.strokePath()
        ctx.restoreGState()

        // Color swatch dot inside readout
        let swatchRect = CGRect(x: readoutRect.minX + 10, y: readoutRect.minY + 11, width: 14, height: 14)
        ctx.saveGState()
        ctx.setFillColor(picked.cgColor)
        ctx.fillEllipse(in: swatchRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: swatchRect)
        ctx.restoreGState()

        let hexText = picked.hexString(uppercase: config.uppercaseHex, includeHash: config.includeHashPrefix)
        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.76)
        ]

        NSAttributedString(string: hexText, attributes: hexAttrs)
            .draw(at: CGPoint(x: readoutRect.minX + 31, y: readoutRect.minY + 9))
        NSAttributedString(string: picked.rgbString, attributes: subAttrs)
            .draw(at: CGPoint(x: readoutRect.minX + 10, y: readoutRect.minY + 29))
        NSAttributedString(string: picked.hslString, attributes: subAttrs)
            .draw(at: CGPoint(x: readoutRect.minX + 10, y: readoutRect.minY + 44))
    }
}
