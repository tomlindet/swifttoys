import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

public struct CapturedScreen: @unchecked Sendable {
    public let image: CGImage
    public let scaleFactor: CGFloat
    public let frame: NSRect

    public init(image: CGImage, scaleFactor: CGFloat, frame: NSRect) {
        self.image = image
        self.scaleFactor = scaleFactor
        self.frame = frame
    }
}

public enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplayFound
    case captureFailed(Error)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Enable Screenshot in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch."
        case .noDisplayFound:
            return "Could not locate the active display to capture."
        case .captureFailed(let underlying):
            return "Screen capture failed: \(underlying.localizedDescription)"
        }
    }
}

public final class ScreenCapturer {
    public init() {}

    /// Finds the screen currently containing the mouse cursor, falling back to main screen.
    public static func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        if let match = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return match
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    public func captureActiveDisplay() async throws -> CapturedScreen {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            throw CaptureError.permissionDenied
        }

        let screenInfo: (displayID: CGDirectDisplayID?, frame: NSRect, scaleFactor: CGFloat)? = await MainActor.run {
            guard let targetScreen = Self.activeScreen() else { return nil }
            let displayID = targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return (displayID, targetScreen.frame, targetScreen.backingScaleFactor)
        }

        guard let screenInfo else {
            throw CaptureError.noDisplayFound
        }

        let targetDisplayID = screenInfo.displayID
        let screenFrame = screenInfo.frame
        let scaleFactor = screenInfo.scaleFactor

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let display: SCDisplay?
            if let targetDisplayID {
                display = content.displays.first(where: { $0.displayID == targetDisplayID }) ?? content.displays.first
            } else {
                display = content.displays.first
            }

            guard let matchedDisplay = display else {
                throw CaptureError.noDisplayFound
            }

            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownWindows = content.windows.filter { $0.owningApplication?.processID == ownPID }
            let filter = SCContentFilter(display: matchedDisplay, excludingWindows: ownWindows)

            let config = SCStreamConfiguration()
            config.width = max(1, Int((screenFrame.width * scaleFactor).rounded()))
            config.height = max(1, Int((screenFrame.height * scaleFactor).rounded()))
            config.scalesToFit = false
            config.showsCursor = false
            config.capturesAudio = false

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )

            return CapturedScreen(
                image: cgImage,
                scaleFactor: scaleFactor,
                frame: screenFrame
            )
        } catch let error as CaptureError {
            throw error
        } catch {
            throw CaptureError.captureFailed(error)
        }
    }
}
