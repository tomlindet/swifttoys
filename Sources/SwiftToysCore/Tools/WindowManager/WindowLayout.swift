import CoreGraphics
import Foundation

public struct ScreenBoundsAX: Equatable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public enum WindowLayout {
    public static let snapFractions: [CGFloat] = [0.5, 2.0 / 3.0, 1.0 / 3.0]
    public static let matchTolerance: CGFloat = 18.0

    /// Converts an AppKit screen rect (bottom-left primary origin, +Y up) into
    /// Accessibility / CoreGraphics coordinates (top-left primary origin, +Y down).
    public static func appKitToAX(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - (rect.origin.y + rect.size.height),
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Selects the screen with the largest overlap with `windowFrame` (in AX coordinates),
    /// falling back to the screen containing the window's center or the first screen.
    public static func screenContaining(windowFrame: CGRect, screens: [ScreenBoundsAX]) -> ScreenBoundsAX? {
        guard !screens.isEmpty else { return nil }
        var bestScreen: ScreenBoundsAX?
        var bestArea: CGFloat = 0

        for screen in screens {
            let intersection = windowFrame.intersection(screen.frame)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        if let bestScreen {
            return bestScreen
        }

        let center = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        if let containingCenter = screens.first(where: { $0.frame.contains(center) }) {
            return containingCenter
        }
        return screens.first
    }

    public static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = matchTolerance) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.size.width - b.size.width) <= tolerance
            && abs(a.size.height - b.size.height) <= tolerance
    }

    /// Computes a fractional half/third/two-thirds frame for directional edge actions.
    public static func fractionalFrame(
        for action: WindowAction,
        fraction: CGFloat,
        in visibleFrame: CGRect
    ) -> CGRect {
        let x = visibleFrame.origin.x
        let y = visibleFrame.origin.y
        let w = visibleFrame.size.width
        let h = visibleFrame.size.height

        switch action {
        case .leftHalf:
            let snapW = floor(w * fraction)
            return CGRect(x: x, y: y, width: snapW, height: h)

        case .rightHalf:
            let complementW = floor(w * (1.0 - fraction))
            return CGRect(x: x + complementW, y: y, width: w - complementW, height: h)

        case .topHalf:
            let snapH = floor(h * fraction)
            return CGRect(x: x, y: y, width: w, height: snapH)

        case .bottomHalf:
            let complementH = floor(h * (1.0 - fraction))
            return CGRect(x: x, y: y + complementH, width: w, height: h - complementH)

        default:
            return visibleFrame
        }
    }

    /// Computes the target AX frame for `action` inside `visibleFrame` (AX coordinates).
    /// When `cycleFractions` is true, repeating a directional snap cycles 50% -> 66% -> 33% -> 50%.
    public static func targetFrame(
        for action: WindowAction,
        in visibleFrame: CGRect,
        currentWindowFrame: CGRect,
        cycleFractions: Bool = false
    ) -> CGRect {
        let x = visibleFrame.origin.x
        let y = visibleFrame.origin.y
        let w = visibleFrame.size.width
        let h = visibleFrame.size.height

        switch action {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf:
            let candidates = snapFractions.map { fractionalFrame(for: action, fraction: $0, in: visibleFrame) }
            if cycleFractions,
               let currentIndex = candidates.firstIndex(where: { approximatelyEqual(currentWindowFrame, $0) }) {
                return candidates[(currentIndex + 1) % candidates.count]
            }
            return candidates[0]

        case .maximize:
            return CGRect(x: x, y: y, width: w, height: h)

        case .center:
            let targetW = min(currentWindowFrame.width > 0 ? currentWindowFrame.width : w * 0.7, w)
            let targetH = min(currentWindowFrame.height > 0 ? currentWindowFrame.height : h * 0.7, h)
            return CGRect(
                x: round(x + (w - targetW) / 2.0),
                y: round(y + (h - targetH) / 2.0),
                width: round(targetW),
                height: round(targetH)
            )

        case .nextDisplay, .previousDisplay, .nextDesktop, .previousDesktop:
            return visibleFrame
        }
    }

    /// Generates safe candidate points along a window's title bar (skipping the left traffic-light buttons)
    /// for Accessibility title-bar drag detection.
    public static func titleBarCandidatePoints(for windowFrame: CGRect) -> [CGPoint] {
        guard windowFrame.width > 40, windowFrame.height > 28 else { return [] }
        let y = windowFrame.minY + 13
        let minSafeX = min(windowFrame.maxX - 16, windowFrame.minX + 86)
        let maxSafeX = max(minSafeX, windowFrame.maxX - 24)
        if maxSafeX <= minSafeX + 4 {
            return [CGPoint(x: windowFrame.midX, y: y)]
        }
        let span = maxSafeX - minSafeX
        let ratios: [CGFloat] = [0.5, 0.05, 0.95, 0.25, 0.75]
        return ratios.map { ratio in
            CGPoint(x: round(minSafeX + span * ratio), y: round(y))
        }
    }

    /// Moves `currentWindowFrame` to the next (`direction > 0`) or previous (`direction < 0`)
    /// screen ordered left-to-right, preserving maximized or edge-snapped proportions cleanly.
    public static func frameForDisplayMove(
        currentWindowFrame: CGRect,
        screens: [ScreenBoundsAX],
        direction: Int
    ) -> CGRect? {
        guard screens.count >= 2 else { return nil }

        let sorted = screens.sorted { lhs, rhs in
            if lhs.frame.minX != rhs.frame.minX {
                return lhs.frame.minX < rhs.frame.minX
            }
            return lhs.frame.minY < rhs.frame.minY
        }

        guard let currentScreen = screenContaining(windowFrame: currentWindowFrame, screens: sorted),
              let currentIndex = sorted.firstIndex(of: currentScreen) else {
            return nil
        }

        let step = direction >= 0 ? 1 : -1
        let destIndex = (currentIndex + step + sorted.count) % sorted.count
        let destScreen = sorted[destIndex]

        let srcVis = currentScreen.visibleFrame
        let dstVis = destScreen.visibleFrame

        // Preserve maximized windows
        if currentWindowFrame.width >= srcVis.width * 0.95 && currentWindowFrame.height >= srcVis.height * 0.95 {
            return dstVis
        }

        // Preserve snapped left/right/top/bottom fractions across displays
        let snapActions: [WindowAction] = [.leftHalf, .rightHalf, .topHalf, .bottomHalf]
        for action in snapActions {
            for fraction in snapFractions {
                let expected = fractionalFrame(for: action, fraction: fraction, in: srcVis)
                if approximatelyEqual(currentWindowFrame, expected) {
                    return fractionalFrame(for: action, fraction: fraction, in: dstVis)
                }
            }
        }

        // Otherwise map proportionally & clamp size cleanly into destination visibleFrame
        let targetW = min(currentWindowFrame.width, dstVis.width)
        let targetH = min(currentWindowFrame.height, dstVis.height)

        let srcSlackX = max(1.0, srcVis.width - currentWindowFrame.width)
        let srcSlackY = max(1.0, srcVis.height - currentWindowFrame.height)
        let relX = min(max((currentWindowFrame.minX - srcVis.minX) / srcSlackX, 0.0), 1.0)
        let relY = min(max((currentWindowFrame.minY - srcVis.minY) / srcSlackY, 0.0), 1.0)

        let dstSlackX = max(0.0, dstVis.width - targetW)
        let dstSlackY = max(0.0, dstVis.height - targetH)

        return CGRect(
            x: round(dstVis.minX + relX * dstSlackX),
            y: round(dstVis.minY + relY * dstSlackY),
            width: round(targetW),
            height: round(targetH)
        )
    }
}
