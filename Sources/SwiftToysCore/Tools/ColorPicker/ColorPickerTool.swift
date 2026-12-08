import AppKit
import Foundation
import HotKey

@MainActor
public final class ColorPickerTool {
    public var onRequestReloadConfig: (() -> ColorPickerConfig)?

    private var config: ColorPickerConfig
    private var hotKey: HotKey?
    private let capturer = ScreenCapturer()

    private var overlayWindow: ColorPickerOverlayWindow?
    private var cardWindow: ColorCardWindow?
    private var previousApp: NSRunningApplication?
    private var isCapturing = false

    public var shortcutDisplayString: String? {
        config.shortcut?.validDisplayString
    }

    public init(config: ColorPickerConfig) {
        self.config = config
    }

    public func start() {
        registerHotKey()
    }

    public func updateConfig(_ newConfig: ColorPickerConfig) {
        let shortcutChanged = newConfig.shortcut != config.shortcut
        config = newConfig
        if shortcutChanged {
            registerHotKey()
        }
    }

    public func handleActiveSpaceDidChange() {
        closeAll(restorePreviousApp: false)
    }

    // MARK: - Hotkey

    private func registerHotKey() {
        hotKey = nil
        guard let shortcut = config.shortcut,
              let key = shortcut.hotKey else {
            return
        }
        let hk = HotKey(key: key, modifiers: shortcut.modifierFlags)
        hk.keyDownHandler = { [weak self] in
            Task { @MainActor in
                self?.triggerPicker()
            }
        }
        hotKey = hk
    }

    // MARK: - Picker Lifecycle

    public func triggerPicker() {
        guard !isCapturing else { return }

        // Close any existing card before starting a fresh pick
        cardWindow?.orderOut(nil)
        cardWindow = nil

        if let existing = overlayWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        isCapturing = true
        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontmost
        }

        Task { @MainActor in
            defer { self.isCapturing = false }
            do {
                let captured = try await self.capturer.captureActiveDisplay()
                guard let buffer = SRGBPixelBuffer(cgImage: captured.image) else { return }
                self.presentLoupeOverlay(captured: captured, pixelBuffer: buffer)
            } catch CaptureError.permissionDenied {
                self.showPermissionAlert()
            } catch {
                self.showAlert(title: "Color Picker Failed", message: error.localizedDescription)
            }
        }
    }

    private func presentLoupeOverlay(captured: CapturedScreen, pixelBuffer: SRGBPixelBuffer) {
        let window = ColorPickerOverlayWindow(screenFrame: captured.frame)
        let view = ColorLoupeView(capturedScreen: captured, pixelBuffer: pixelBuffer, config: config)

        window.contentView = view
        window.onEscape = { [weak self] in
            self?.closeAll(restorePreviousApp: true)
        }
        window.onConfirm = { [weak view] in
            view?.confirmCurrentColor()
        }
        window.onNudge = { [weak view] dx, dy in
            view?.nudgePixel(dx: dx, dy: dy)
        }

        view.onCancel = { [weak self] in
            self?.closeAll(restorePreviousApp: true)
        }
        view.onPickColor = { [weak self] pickedColor, screenPoint in
            self?.presentLockedColorCard(color: pickedColor, at: screenPoint)
        }

        overlayWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    private func presentLockedColorCard(color: PickedColor, at screenPoint: NSPoint) {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        NSCursor.arrow.set()

        let card = ColorCardWindow(color: color, anchorPoint: screenPoint, config: config)
        card.onCopyAndClose = { [weak self] value in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(value, forType: .string)
            self?.closeAll(restorePreviousApp: true)
        }
        card.onRepick = { [weak self] in
            self?.cardWindow?.orderOut(nil)
            self?.cardWindow = nil
            self?.triggerPicker()
        }
        card.onDismiss = { [weak self] in
            self?.closeAll(restorePreviousApp: true)
        }

        cardWindow = card
        NSApp.activate(ignoringOtherApps: true)
        card.presentAnimated()
    }

    private func closeAll(restorePreviousApp: Bool) {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        cardWindow?.orderOut(nil)
        cardWindow = nil
        NSCursor.arrow.set()

        if restorePreviousApp, let prev = previousApp, !prev.isTerminated {
            prev.activate()
        }
        previousApp = nil
    }

    // MARK: - Alerts

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = "Enable SwiftToys in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen SwiftToys."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
