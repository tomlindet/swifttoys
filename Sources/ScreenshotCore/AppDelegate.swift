import AppKit
import Foundation
import HotKey
import ServiceManagement

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var captureMenuItem: NSMenuItem?
    private var closePinnedMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    private var config: AppConfig = .default
    private var hotKey: HotKey?
    private let capturer = ScreenCapturer()

    private var overlayWindow: OverlayWindow?
    private var pinnedWindows: Set<PinnedWindow> = []
    private var previousApp: NSRunningApplication?
    private var isCapturing = false

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        config = AppConfig.loadOrCreate()
        setupStatusBar()
        registerHotKey()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc private func activeSpaceDidChange() {
        guard overlayWindow != nil else { return }
        closeOverlay(restorePreviousApp: false)
    }

    // MARK: - Status Bar Menu

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Screenshot")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Screenshot (\(config.shortcut.displayString))"
        }

        let menu = NSMenu()
        menu.delegate = self

        let captureItem = NSMenuItem(
            title: "Capture (\(config.shortcut.displayString))",
            action: #selector(captureFromMenu),
            keyEquivalent: ""
        )
        captureItem.target = self
        menu.addItem(captureItem)
        self.captureMenuItem = captureItem

        let closePinnedItem = NSMenuItem(
            title: "Close All Pinned",
            action: #selector(closeAllPinnedWindows),
            keyEquivalent: ""
        )
        closePinnedItem.target = self
        closePinnedItem.isHidden = true
        menu.addItem(closePinnedItem)
        self.closePinnedMenuItem = closePinnedItem

        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        menu.addItem(loginItem)
        self.launchAtLoginMenuItem = loginItem

        let openConfigItem = NSMenuItem(
            title: "Open Config…",
            action: #selector(openConfigFile),
            keyEquivalent: ""
        )
        openConfigItem.target = self
        menu.addItem(openConfigItem)

        let reloadConfigItem = NSMenuItem(
            title: "Reload Config",
            action: #selector(reloadConfig),
            keyEquivalent: ""
        )
        reloadConfigItem.target = self
        menu.addItem(reloadConfigItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Screenshot",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    public func menuWillOpen(_ menu: NSMenu) {
        let enabled = SMAppService.mainApp.status == .enabled
        launchAtLoginMenuItem?.state = enabled ? .on : .off
        captureMenuItem?.title = "Capture (\(config.shortcut.displayString))"
        closePinnedMenuItem?.isHidden = pinnedWindows.isEmpty
        if !pinnedWindows.isEmpty {
            closePinnedMenuItem?.title = pinnedWindows.count == 1
                ? "Close Pinned Screenshot"
                : "Close All Pinned (\(pinnedWindows.count))"
        }
    }

    // MARK: - Hotkey & Config

    private func registerHotKey() {
        hotKey = nil
        let key = config.shortcut.hotKey
        let modifiers = config.shortcut.modifierFlags
        let hk = HotKey(key: key, modifiers: modifiers)
        hk.keyDownHandler = { [weak self] in
            Task { @MainActor in
                self?.triggerCapture()
            }
        }
        hotKey = hk
        statusItem?.button?.toolTip = "Screenshot (\(config.shortcut.displayString))"
        captureMenuItem?.title = "Capture (\(config.shortcut.displayString))"
    }

    @objc private func reloadConfig() {
        let updated = AppConfig.loadOrCreate()
        let shortcutChanged = updated.shortcut != config.shortcut
        config = updated
        if shortcutChanged {
            registerHotKey()
        }
    }

    @objc private func openConfigFile() {
        let url = AppConfig.defaultConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? AppConfig.save(config, to: url)
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert(
                title: "Launch at Login",
                message: "Could not update Launch at Login setting: \(error.localizedDescription)\nMake sure Screenshot.app is installed in /Applications."
            )
        }
    }

    @objc private func captureFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.triggerCapture()
        }
    }

    @objc private func closeAllPinnedWindows() {
        let current = Array(pinnedWindows)
        for window in current {
            window.dismiss()
        }
        pinnedWindows.removeAll()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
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
        reloadConfig()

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
            // Render cropped area (including any redactions) before running Vision OCR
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
        alert.informativeText = "Enable Screenshot in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen Screenshot."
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

public enum ScreenshotApp {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
