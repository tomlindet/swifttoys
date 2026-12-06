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

    /// Computes the target AX frame for `action` inside `visibleFrame` (AX coordinates).
    public static func targetFrame(
        for action: WindowAction,
        in visibleFrame: CGRect,
        currentWindowFrame: CGRect
    ) -> CGRect {
        let x = visibleFrame.origin.x
        let y = visibleFrame.origin.y
        let w = visibleFrame.size.width
        let h = visibleFrame.size.height

        switch action {
        case .leftHalf:
            let leftW = floor(w / 2.0)
            return CGRect(x: x, y: y, width: leftW, height: h)

        case .rightHalf:
            let leftW = floor(w / 2.0)
            return CGRect(x: x + leftW, y: y, width: w - leftW, height: h)

        case .topHalf:
            let topH = floor(h / 2.0)
            return CGRect(x: x, y: y, width: w, height: topH)

        case .bottomHalf:
            let topH = floor(h / 2.0)
            return CGRect(x: x, y: y + topH, width: w, height: h - topH)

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
        }
    }
}
