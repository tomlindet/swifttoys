import AppKit
import Foundation
import HotKey

@MainActor
public final class ScreenshotTool {
    public var onRequestReloadConfig: (() -> ScreenshotConfig)?
    public var onDidExtractText: ((String) -> Void)?

    private var config: ScreenshotConfig
    private var hotKey: HotKey?
    private let capturer = ScreenCapturer()

    private var overlayWindow: OverlayWindow?
    private var pinnedWindows: Set<PinnedWindow> = []
    private var previousApp: NSRunningApplication?
    private var isCapturing = false

    public var shortcutDisplayString: String? {
        config.shortcut?.validDisplayString
    }

    public var pinnedCount: Int {
        pinnedWindows.count
    }

    public init(config: ScreenshotConfig) {
        self.config = config
    }

    public func start() {
        registerHotKey()
    }

    public func updateConfig(_ newConfig: ScreenshotConfig) {
        let shortcutChanged = newConfig.shortcut != config.shortcut
        config = newConfig
        if shortcutChanged {
            registerHotKey()
        }
    }

    public func handleActiveSpaceDidChange() {
        guard overlayWindow != nil else { return }
        closeOverlay(restorePreviousApp: false)
    }

    public func closeAllPinnedWindows() {
        let current = Array(pinnedWindows)
        for window in current {
            window.dismiss()
        }
        pinnedWindows.removeAll()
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
                self?.triggerCapture()
            }
        }
        hotKey = hk
    }

    // MARK: - Capture & Overlay Lifecycle

    public func triggerCapture() {
        guard !isCapturing else { return }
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
                self.presentOverlay(with: captured)
            } catch CaptureError.permissionDenied {
                self.showPermissionAlert()
            } catch {
                self.showAlert(
                    title: "Screenshot Failed",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func presentOverlay(with captured: CapturedScreen) {
        let window = OverlayWindow(screenFrame: captured.frame)
        let view = OverlayView(capturedScreen: captured, config: config)

        window.contentView = view
        window.onEscape = { [weak view] in
            view?.handleEscape()
        }
        window.onSave = { [weak view] in
            view?.handleSave()
        }
        window.onCopy = { [weak view] in
            view?.handleCopy()
        }
        window.onPin = { [weak view] in
            view?.handlePin()
        }
        window.onOCR = { [weak view] in
            view?.handleOCR()
        }
        window.onUndo = { [weak view] in
            view?.handleUndo() ?? false
        }
        window.onRedo = { [weak view] in
            view?.handleRedo() ?? false
        }
        window.onKeyDown = { [weak view] event in
            view?.handleKeyDown(event) ?? false
        }
        window.onFlagsChanged = { [weak view] event in
            view?.handleFlagsChanged(event)
        }

        view.onRequestClose = { [weak self] in
            self?.closeOverlay()
        }
        view.onRequestSave = { [weak self] rect, annotations in
            self?.exportAndClose(captured: captured, rect: rect, annotations: annotations, copyOnly: false)
        }
        view.onRequestCopy = { [weak self] rect, annotations in
            self?.exportAndClose(captured: captured, rect: rect, annotations: annotations, copyOnly: true)
        }
        view.onRequestPin = { [weak self] rect, annotations in
            self?.pinAndClose(captured: captured, rect: rect, annotations: annotations)
        }
        view.onRequestOCR = { [weak self, weak view] rect, annotations in
            self?.runOCR(captured: captured, rect: rect, annotations: annotations, overlayView: view)
        }

        overlayWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    private func exportAndClose(
        captured: CapturedScreen,
        rect: CGRect,
        annotations: [Annotation],
        copyOnly: Bool
    ) {
        do {
            let finalImage = try ImageExporter.render(
                capturedScreen: captured,
                selectionRect: rect,
                annotations: annotations
            )
            if copyOnly {
                try ImageExporter.copyToClipboard(cgImage: finalImage, pointSize: rect.size)
            } else {
                _ = try ImageExporter.saveToDisk(cgImage: finalImage, config: config)
            }
            closeOverlay()
        } catch {
            closeOverlay()
            showAlert(title: "Export Failed", message: error.localizedDescription)
        }
    }

    private func pinAndClose(
        captured: CapturedScreen,
        rect: CGRect,
        annotations: [Annotation]
    ) {
        do {
            let finalImage = try ImageExporter.render(
                capturedScreen: captured,
                selectionRect: rect,
                annotations: annotations
            )
            let pinned = PinnedWindow(
                image: finalImage,
                screenFrame: captured.frame,
                selectionRect: rect,
                config: config
            )
            pinned.onClosed = { [weak self] closedWindow in
                self?.pinnedWindows.remove(closedWindow)
            }
            pinnedWindows.insert(pinned)
            closeOverlay()
            pinned.orderFrontRegardless()
        } catch {
            closeOverlay()
            showAlert(title: "Pin Failed", message: error.localizedDescription)
        }
    }

    private func runOCR(
        captured: CapturedScreen,
        rect: CGRect,
        annotations: [Annotation],
        overlayView: OverlayView?
    ) {
        do {
            let cropped = try ImageExporter.render(
                capturedScreen: captured,
                selectionRect: rect,
                annotations: annotations
            )
            overlayView?.showTransientHUD("Recognizing text…", duration: 2.0)

            Task { @MainActor in
                do {
                    let extracted = try await TextRecognizer.recognizeText(in: cropped)
                    if extracted.isEmpty {
                        overlayView?.showTransientHUD("No text detected", duration: 1.2)
                    } else {
                        TextRecognizer.copyTextToClipboard(extracted)
                        self.onDidExtractText?(extracted)
                        self.closeOverlay()
                    }
                } catch {
                    overlayView?.showTransientHUD("OCR failed", duration: 1.2)
                }
            }
        } catch {
            overlayView?.showTransientHUD("OCR failed", duration: 1.2)
        }
    }

    private func closeOverlay(restorePreviousApp: Bool = true) {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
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
