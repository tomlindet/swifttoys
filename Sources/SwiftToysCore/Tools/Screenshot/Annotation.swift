import AppKit
import CoreGraphics
import CoreImage
import Foundation

public enum DrawingTool: String, CaseIterable, Equatable {
    case pen
    case arrow
    case line
    case rectangle
    case pixelate
    case text
}

/// All annotation coordinates are in view-local flipped coordinates (origin at top-left, points).
public enum Annotation: Equatable {
    case pen(points: [CGPoint], color: NSColor, lineWidth: CGFloat)
    case line(start: CGPoint, end: CGPoint, color: NSColor, lineWidth: CGFloat)
    case arrow(start: CGPoint, end: CGPoint, color: NSColor, lineWidth: CGFloat)
    case rectangle(rect: CGRect, color: NSColor, lineWidth: CGFloat)
    case pixelate(rect: CGRect, blockSize: CGFloat)
    case text(rect: CGRect, content: String, color: NSColor, fontName: String, fontSize: CGFloat)
}

public enum AnnotationGeometry {
    /// Snaps the vector from `start` to `end` onto the nearest 45-degree increment (0°, 45°, 90°, ...).
    public static func snappedEndPoint(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let distance = hypot(dx, dy)
        guard distance > 0.001 else { return end }

        let angle = atan2(dy, dx)
        let step = CGFloat.pi / 4.0 // 45 degrees
        let snappedAngle = (angle / step).rounded() * step
        return CGPoint(
            x: start.x + cos(snappedAngle) * distance,
            y: start.y + sin(snappedAngle) * distance
        )
    }

    /// Builds a normalized rectangle from `start` to `end`, optionally constrained to a square.
    public static func dragRect(from start: CGPoint, to end: CGPoint, square: Bool, clampedTo bounds: CGRect) -> CGRect {
        let clampedEnd = CGPoint(
            x: max(bounds.minX, min(end.x, bounds.maxX)),
            y: max(bounds.minY, min(end.y, bounds.maxY))
        )
        if !square {
            return SelectionGeometry.normalizedRect(from: start, to: clampedEnd, clampedTo: bounds)
        }

        let dx = clampedEnd.x - start.x
        let dy = clampedEnd.y - start.y
        let side = min(abs(dx), abs(dy))
        let signedX = dx >= 0 ? side : -side
        let signedY = dy >= 0 ? side : -side
        let squareEnd = CGPoint(x: start.x + signedX, y: start.y + signedY)
        return SelectionGeometry.normalizedRect(from: start, to: squareEnd, clampedTo: bounds)
    }
}

public enum TextLayout {
    public static let minFontSize: CGFloat = 6.0
    public static let maxFontSize: CGFloat = 200.0
    public static let minBoxWidth: CGFloat = 24.0
    public static let minBoxHeight: CGFloat = 14.0

    public struct LayoutStack {
        public let storage: NSTextStorage
        public let layoutManager: NSLayoutManager
        public let container: NSTextContainer
    }

    public static func resolveFont(name: String, size: CGFloat) -> NSFont {
        NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size)
    }

    public static func makeLayoutStack(
        text: String,
        fontName: String,
        fontSize: CGFloat,
        color: NSColor = .black,
        containerSize: CGSize
    ) -> LayoutStack {
        let font = resolveFont(name: fontName, size: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]

        let storage = NSTextStorage(string: text, attributes: attributes)
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: containerSize)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        return LayoutStack(storage: storage, layoutManager: layoutManager, container: container)
    }

    /// Measures natural wrapped size for a given font size and max width.
    public static func measureSize(
        for text: String,
        fontName: String,
        fontSize: CGFloat,
        maxWidth: CGFloat
    ) -> CGSize {
        let font = resolveFont(name: fontName, size: fontSize)
        let singleLineHeight = ceil(font.ascender - font.descender + font.leading)
        guard !text.isEmpty else {
            return CGSize(width: minBoxWidth, height: max(minBoxHeight, singleLineHeight))
        }

        let stack = makeLayoutStack(
            text: text,
            fontName: fontName,
            fontSize: fontSize,
            containerSize: CGSize(width: max(minBoxWidth, maxWidth), height: .greatestFiniteMagnitude)
        )
        return withExtendedLifetime(stack) {
            stack.layoutManager.ensureLayout(for: stack.container)
            let used = stack.layoutManager.usedRect(for: stack.container)
            return CGSize(
                width: max(minBoxWidth, ceil(used.width) + 2),
                height: max(minBoxHeight, ceil(used.height))
            )
        }
    }

    /// Computes the largest font size within `[minSize, maxSize]` so that `text`
    /// word-wraps and fits cleanly inside `boxSize` (both width and height).
    public static func fitFontSize(
        for text: String,
        in boxSize: CGSize,
        fontName: String,
        fallback: CGFloat = 12.0,
        minSize: CGFloat = minFontSize,
        maxSize: CGFloat = maxFontSize
    ) -> CGFloat {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, boxSize.width > 0, boxSize.height > 0 else {
            return fallback
        }

        let targetW = max(minBoxWidth, boxSize.width)
        let targetH = max(minBoxHeight, boxSize.height)
        let words = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        func fits(_ candidateSize: CGFloat) -> Bool {
            let font = resolveFont(name: fontName, size: candidateSize)

            for word in words {
                let wordW = (word as NSString).size(withAttributes: [.font: font]).width
                if wordW > targetW + 0.5 {
                    return false
                }
            }

            let stack = makeLayoutStack(
                text: text,
                fontName: fontName,
                fontSize: candidateSize,
                containerSize: CGSize(width: targetW, height: .greatestFiniteMagnitude)
            )
            return withExtendedLifetime(stack) {
                stack.layoutManager.ensureLayout(for: stack.container)
                let used = stack.layoutManager.usedRect(for: stack.container)
                return used.width <= targetW + 0.5 && used.height <= targetH + 0.5
            }
        }

        if !fits(minSize) {
            return minSize
        }

        var low = minSize
        var high = min(maxSize, max(minSize, targetH * 1.25))
        if fits(high) {
            low = high
            high = maxSize
        }

        for _ in 0..<12 {
            let mid = (low + high) / 2.0
            if fits(mid) {
                low = mid
            } else {
                high = mid
            }
            if high - low < 0.25 {
                break
            }
        }

        return (low * 2.0).rounded(.down) / 2.0
    }
}

public struct SourceBackdrop {
    public let image: CGImage
    public let displayPointSize: CGSize

    public init(image: CGImage, displayPointSize: CGSize) {
        self.image = image
        self.displayPointSize = displayPointSize
    }
}

public enum AnnotationRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Renders an annotation into a flipped CoreGraphics context (origin top-left, points).
    /// `offset` shifts annotation coordinates (e.g., pass `-selectionRect.origin` when rendering into cropped export image).
    public static func draw(
        _ annotation: Annotation,
        in ctx: CGContext,
        offset: CGPoint = .zero,
        sourceBackdrop: SourceBackdrop? = nil
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        switch annotation {
        case let .pen(points, color, lineWidth):
            drawPen(points: points, color: color, lineWidth: lineWidth, in: ctx, offset: offset)

        case let .line(start, end, color, lineWidth):
            drawLine(start: start, end: end, color: color, lineWidth: lineWidth, in: ctx, offset: offset)

        case let .arrow(start, end, color, lineWidth):
            drawArrow(start: start, end: end, color: color, lineWidth: lineWidth, in: ctx, offset: offset)

        case let .rectangle(rect, color, lineWidth):
            drawRectangle(rect: rect, color: color, lineWidth: lineWidth, in: ctx, offset: offset)

        case let .pixelate(rect, blockSize):
            drawPixelate(rect: rect, blockSize: blockSize, in: ctx, offset: offset, sourceBackdrop: sourceBackdrop)

        case let .text(rect, content, color, fontName, fontSize):
            drawText(
                rect: rect,
                content: content,
                color: color,
                fontName: fontName,
                fontSize: fontSize,
                in: ctx,
                offset: offset
            )
        }
    }

    private static func shifted(_ pt: CGPoint, by offset: CGPoint) -> CGPoint {
        CGPoint(x: pt.x + offset.x, y: pt.y + offset.y)
    }

    private static func drawPen(
        points: [CGPoint],
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext,
        offset: CGPoint
    ) {
        guard !points.isEmpty else { return }
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if points.count == 1 {
            let p = shifted(points[0], by: offset)
            let dotRect = CGRect(
                x: p.x - lineWidth / 2,
                y: p.y - lineWidth / 2,
                width: lineWidth,
                height: lineWidth
            )
            ctx.fillEllipse(in: dotRect)
            return
        }

        let path = CGMutablePath()
        let first = shifted(points[0], by: offset)
        path.move(to: first)

        if points.count == 2 {
            path.addLine(to: shifted(points[1], by: offset))
        } else {
            for i in 1..<(points.count - 1) {
                let current = shifted(points[i], by: offset)
                let next = shifted(points[i + 1], by: offset)
                let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
                path.addQuadCurve(to: mid, control: current)
            }
            if let last = points.last {
                path.addLine(to: shifted(last, by: offset))
            }
        }

        ctx.addPath(path)
        ctx.strokePath()
    }

    private static func drawLine(
        start: CGPoint,
        end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext,
        offset: CGPoint
    ) {
        let p0 = shifted(start, by: offset)
        let p1 = shifted(end, by: offset)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: p0)
        ctx.addLine(to: p1)
        ctx.strokePath()
    }

    private static func drawArrow(
        start: CGPoint,
        end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext,
        offset: CGPoint
    ) {
        let p0 = shifted(start, by: offset)
        let p1 = shifted(end, by: offset)
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }

        let angle = atan2(dy, dx)
        let headLength = min(max(lineWidth * 4.5, 13.0), length * 0.65)
        let headAngle: CGFloat = .pi / 6.5

        let shaftEnd = CGPoint(
            x: p1.x - cos(angle) * (headLength * 0.65),
            y: p1.y - sin(angle) * (headLength * 0.65)
        )

        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.move(to: p0)
        ctx.addLine(to: shaftEnd)
        ctx.strokePath()

        let leftWing = CGPoint(
            x: p1.x - headLength * cos(angle - headAngle),
            y: p1.y - headLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: p1.x - headLength * cos(angle + headAngle),
            y: p1.y - headLength * sin(angle + headAngle)
        )
        let notch = CGPoint(
            x: p1.x - (headLength * 0.72) * cos(angle),
            y: p1.y - (headLength * 0.72) * sin(angle)
        )

        ctx.beginPath()
        ctx.move(to: p1)
        ctx.addLine(to: leftWing)
        ctx.addLine(to: notch)
        ctx.addLine(to: rightWing)
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawRectangle(
        rect: CGRect,
        color: NSColor,
        lineWidth: CGFloat,
        in ctx: CGContext,
        offset: CGPoint
    ) {
        guard rect.width >= 1, rect.height >= 1 else { return }
        let drawRect = rect.offsetBy(dx: offset.x, dy: offset.y)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.stroke(drawRect)
    }

    private static func drawPixelate(
        rect: CGRect,
        blockSize: CGFloat,
        in ctx: CGContext,
        offset: CGPoint,
        sourceBackdrop: SourceBackdrop?
    ) {
        guard rect.width >= 2, rect.height >= 2,
              let backdrop = sourceBackdrop,
              backdrop.displayPointSize.width > 0,
              backdrop.displayPointSize.height > 0 else { return }

        let scaleX = CGFloat(backdrop.image.width) / backdrop.displayPointSize.width
        let scaleY = CGFloat(backdrop.image.height) / backdrop.displayPointSize.height
        let imageBounds = CGRect(x: 0, y: 0, width: backdrop.image.width, height: backdrop.image.height)

        let rawPixelRect = CGRect(
            x: (rect.minX * scaleX).rounded(.down),
            y: (rect.minY * scaleY).rounded(.down),
            width: max(1, (rect.width * scaleX).rounded(.up)),
            height: max(1, (rect.height * scaleY).rounded(.up))
        )
        let cropPixelRect = rawPixelRect.intersection(imageBounds)
        guard !cropPixelRect.isEmpty, let patch = backdrop.image.cropping(to: cropPixelRect) else { return }

        let ciInput = CIImage(cgImage: patch)
        let pixelScale = max(4.0, blockSize * scaleX)
        let filtered = ciInput
            .clampedToExtent()
            .applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: pixelScale,
                kCIInputCenterKey: CIVector(x: ciInput.extent.midX, y: ciInput.extent.midY)
            ])
            .cropped(to: ciInput.extent)

        guard let pixelatedCG = ciContext.createCGImage(filtered, from: ciInput.extent) else { return }

        let drawRect = rect.offsetBy(dx: offset.x, dy: offset.y)
        // Draw upright inside flipped CGContext
        ctx.saveGState()
        ctx.translateBy(x: 0, y: drawRect.minY + drawRect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(pixelatedCG, in: drawRect)
        ctx.restoreGState()
    }

    private static func drawText(
        rect: CGRect,
        content: String,
        color: NSColor,
        fontName: String,
        fontSize: CGFloat,
        in ctx: CGContext,
        offset: CGPoint
    ) {
        guard !content.isEmpty else { return }
        let drawOrigin = shifted(rect.origin, by: offset)
        let drawSize = CGSize(
            width: max(TextLayout.minBoxWidth, rect.width),
            height: max(TextLayout.minBoxHeight, rect.height)
        )

        let stack = TextLayout.makeLayoutStack(
            text: content,
            fontName: fontName,
            fontSize: fontSize,
            color: color,
            containerSize: CGSize(width: drawSize.width, height: .greatestFiniteMagnitude)
        )

        withExtendedLifetime(stack) {
            stack.layoutManager.ensureLayout(for: stack.container)
            let glyphRange = stack.layoutManager.glyphRange(for: stack.container)

            let nsContext = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsContext
            defer { NSGraphicsContext.restoreGraphicsState() }

            ctx.clip(to: CGRect(origin: drawOrigin, size: CGSize(width: drawSize.width + 2, height: drawSize.height + 2)))
            stack.layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: drawOrigin)
        }
    }
}
