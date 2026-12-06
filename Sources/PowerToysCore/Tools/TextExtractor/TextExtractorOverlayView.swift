import AppKit
import CoreGraphics
import Foundation

/// Minimal frozen-screen drag-selection overlay for instant OCR:
/// drag a box and release to immediately extract text straight to clipboard.
public final class TextExtractorOverlayView: NSView {
    private let capturedScreen: CapturedScreen
    private let dimOpacity: CGFloat

    public var onSelectRect: ((CGRect) -> Void)?
    public var onCancel: (() -> Void)?

    private var dragOrigin: CGPoint?
    private var selectionRect: CGRect?
    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(capturedScreen: CapturedScreen, dimOpacity: CGFloat) {
        self.capturedScreen = capturedScreen
        self.dimOpacity = dimOpacity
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
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NSCursor.crosshair.set()
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    public override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        dragOrigin = pt
        selectionRect = CGRect(origin: pt, size: .zero)
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        selectionRect = SelectionGeometry.normalizedRect(from: origin, to: pt, clampedTo: bounds)
        needsDisplay = true
    }

    public override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil }
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rect = SelectionGeometry.normalizedRect(from: origin, to: pt, clampedTo: bounds)
        selectionRect = nil
        needsDisplay = true

        if rect.width >= 8, rect.height >= 8 {
            onSelectRect?(rect)
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen screen backdrop (flipped back upright for CGImage drawing)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(capturedScreen.image, in: bounds)
        ctx.restoreGState()

        // 2. Dim mask with punch-out around active drag selection
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(dimOpacity).cgColor)
        if let rect = selectionRect, rect.width >= 1, rect.height >= 1 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(rect)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.fill(bounds)
        }
        ctx.restoreGState()

        // 3. Selection border + live pixel badge
        if let rect = selectionRect, rect.width >= 1, rect.height >= 1 {
            ctx.saveGState()
            ctx.setStrokeColor(NSColor.systemBlue.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(rect.insetBy(dx: 0.75, dy: 0.75))
            ctx.restoreGState()

            drawSizeBadge(for: rect)
        } else {
            drawHintBanner()
        }
    }

    private func drawSizeBadge(for rect: CGRect) {
        let pxW = Int((rect.width * capturedScreen.scaleFactor).rounded())
        let pxH = Int((rect.height * capturedScreen.scaleFactor).rounded())
        let text = "OCR  \(pxW) × \(pxH)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let badgeW = size.width + padX * 2
        let badgeH = size.height + padY * 2

        var badgeX = rect.minX
        var badgeY = rect.minY - badgeH - 6
        if badgeY < 8 {
            badgeY = min(bounds.height - badgeH - 8, rect.maxY + 6)
        }
        badgeX = max(8, min(badgeX, bounds.width - badgeW - 8))

        let pill = NSRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
        let bgPath = NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6)
        NSColor(white: 0.08, alpha: 0.82).setFill()
        bgPath.fill()

        (text as NSString).draw(
            at: NSPoint(x: pill.minX + padX, y: pill.minY + padY),
            withAttributes: attrs
        )
    }

    private func drawHintBanner() {
        let text = "Drag to extract text  ·  Esc to cancel"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.94)
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let padX: CGFloat = 14
        let padY: CGFloat = 7
        let w = size.width + padX * 2
        let h = size.height + padY * 2
        let pill = NSRect(x: round((bounds.width - w) / 2), y: 46, width: w, height: h)

        let path = NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2)
        NSColor(white: 0.08, alpha: 0.78).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        path.lineWidth = 1
        path.stroke()

        (text as NSString).draw(
            at: NSPoint(x: pill.minX + padX, y: pill.minY + padY),
            withAttributes: attrs
        )
    }
}
