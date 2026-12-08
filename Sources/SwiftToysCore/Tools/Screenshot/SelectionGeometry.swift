import CoreGraphics
import Foundation

public enum ResizeHandle: CaseIterable, Equatable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left
}

public enum SelectionGeometry {
    public static let minimumSelectionSize: CGFloat = 10.0

    public static func normalizedRect(from p1: CGPoint, to p2: CGPoint, clampedTo bounds: CGRect) -> CGRect {
        let minX = max(bounds.minX, min(p1.x, p2.x))
        let minY = max(bounds.minY, min(p1.y, p2.y))
        let maxX = min(bounds.maxX, max(p1.x, p2.x))
        let maxY = min(bounds.maxY, max(p1.y, p2.y))
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    public static func movedRect(_ rect: CGRect, delta: CGPoint, clampedTo bounds: CGRect) -> CGRect {
        var newX = rect.origin.x + delta.x
        var newY = rect.origin.y + delta.y
        newX = max(bounds.minX, min(newX, bounds.maxX - rect.width))
        newY = max(bounds.minY, min(newY, bounds.maxY - rect.height))
        return CGRect(x: newX, y: newY, width: rect.width, height: rect.height)
    }

    public static func resizedRect(
        _ initial: CGRect,
        handle: ResizeHandle,
        delta: CGPoint,
        clampedTo bounds: CGRect,
        minWidth: CGFloat = minimumSelectionSize,
        minHeight: CGFloat = minimumSelectionSize
    ) -> CGRect {
        var minX = initial.minX
        var maxX = initial.maxX
        var minY = initial.minY
        var maxY = initial.maxY

        switch handle {
        case .topLeft:
            minX += delta.x
            minY += delta.y
        case .top:
            minY += delta.y
        case .topRight:
            maxX += delta.x
            minY += delta.y
        case .right:
            maxX += delta.x
        case .bottomRight:
            maxX += delta.x
            maxY += delta.y
        case .bottom:
            maxY += delta.y
        case .bottomLeft:
            minX += delta.x
            maxY += delta.y
        case .left:
            minX += delta.x
        }

        // Clamp against screen bounds first
        minX = max(bounds.minX, min(minX, bounds.maxX))
        maxX = max(bounds.minX, min(maxX, bounds.maxX))
        minY = max(bounds.minY, min(minY, bounds.maxY))
        maxY = max(bounds.minY, min(maxY, bounds.maxY))

        // Enforce minimum size while keeping the anchored edge fixed
        if maxX - minX < minWidth {
            switch handle {
            case .topLeft, .left, .bottomLeft:
                minX = max(bounds.minX, maxX - minWidth)
                maxX = min(bounds.maxX, minX + minWidth)
            default:
                maxX = min(bounds.maxX, minX + minWidth)
                minX = max(bounds.minX, maxX - minWidth)
            }
        }
        if maxY - minY < minHeight {
            switch handle {
            case .topLeft, .top, .topRight:
                minY = max(bounds.minY, maxY - minHeight)
                maxY = min(bounds.maxY, minY + minHeight)
            default:
                maxY = min(bounds.maxY, minY + minHeight)
                minY = max(bounds.minY, maxY - minHeight)
            }
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func handleCenter(_ handle: ResizeHandle, for rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    /// Hit tests corners first (higher priority), then edges.
    public static func hitTestHandle(at point: CGPoint, for rect: CGRect, tolerance: CGFloat = 8.0) -> ResizeHandle? {
        let corners: [ResizeHandle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
        for corner in corners {
            let c = handleCenter(corner, for: rect)
            if hypot(point.x - c.x, point.y - c.y) <= tolerance {
                return corner
            }
        }

        // Edge strips
        let expanded = rect.insetBy(dx: -tolerance, dy: -tolerance)
        guard expanded.contains(point) else { return nil }

        if abs(point.y - rect.minY) <= tolerance && point.x >= rect.minX && point.x <= rect.maxX {
            return .top
        }
        if abs(point.y - rect.maxY) <= tolerance && point.x >= rect.minX && point.x <= rect.maxX {
            return .bottom
        }
        if abs(point.x - rect.minX) <= tolerance && point.y >= rect.minY && point.y <= rect.maxY {
            return .left
        }
        if abs(point.x - rect.maxX) <= tolerance && point.y >= rect.minY && point.y <= rect.maxY {
            return .right
        }
        return nil
    }

    /// Computes toolbar frame in flipped coordinates (top-left origin):
    /// Prefers below selection aligned to right edge, flips above if near bottom,
    /// or inside bottom-right if selection spans nearly the full screen height.
    public static func toolbarFrame(
        size: CGSize,
        for selection: CGRect,
        in bounds: CGRect,
        margin: CGFloat = 8.0
    ) -> CGRect {
        let preferredX = selection.maxX - size.width
        let clampedX = max(bounds.minX + margin, min(preferredX, bounds.maxX - size.width - margin))

        let belowY = selection.maxY + margin
        let aboveY = selection.minY - size.height - margin

        let chosenY: CGFloat
        if belowY + size.height + margin <= bounds.maxY {
            chosenY = belowY
        } else if aboveY >= bounds.minY + margin {
            chosenY = aboveY
        } else {
            // Selection covers nearly full screen height: place neatly inside bottom-right
            chosenY = max(bounds.minY + margin, selection.maxY - size.height - margin)
        }

        return CGRect(x: round(clampedX), y: round(chosenY), width: size.width, height: size.height)
    }

    /// Computes dimension badge frame in flipped coordinates (top-left origin).
    public static func dimensionBadgeFrame(
        size: CGSize,
        for selection: CGRect,
        in bounds: CGRect,
        margin: CGFloat = 6.0
    ) -> CGRect {
        let preferredX = selection.minX
        let clampedX = max(bounds.minX + margin, min(preferredX, bounds.maxX - size.width - margin))

        let aboveY = selection.minY - size.height - margin
        let chosenY: CGFloat
        if aboveY >= bounds.minY + margin {
            chosenY = aboveY
        } else {
            chosenY = min(bounds.maxY - size.height - margin, selection.minY + margin)
        }
        return CGRect(x: round(clampedX), y: round(chosenY), width: size.width, height: size.height)
    }
}
