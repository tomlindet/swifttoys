import AppKit
import Foundation
import ServiceManagement

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var screenshotMenuItem: NSMenuItem?
    private var clipboardMenuItem: NSMenuItem?
    private var colorPickerMenuItem: NSMenuItem?
    private var secretsMenuItem: NSMenuItem?
    private var closePinnedMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    private var config: PowerToysConfig = .default
    private var screenshotTool: ScreenshotTool?
    private var clipboardTool: ClipboardTool?
    private var colorPickerTool: ColorPickerTool?
    private var secretsTool: SecretsTool?
    private var windowManagerTool: WindowManagerTool?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        config = PowerToysConfig.loadOrCreate()

        let screenshot = ScreenshotTool(config: config.screenshot)
        screenshot.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.screenshot
        }
        screenshot.start()
        self.screenshotTool = screenshot

        let clipboard = ClipboardTool(config: config.clipboard)
        clipboard.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.clipboard
        }
        clipboard.start()
        self.clipboardTool = clipboard

        let colorPicker = ColorPickerTool(config: config.colorPicker)
        colorPicker.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.colorPicker
        }
        colorPicker.start()
        self.colorPickerTool = colorPicker

        let secrets = SecretsTool(config: config.secrets)
        secrets.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.secrets
        }
        secrets.onPersistConfig = { [weak self] updatedSecrets in
            guard let self else { return }
            self.config.secrets = updatedSecrets
            try? PowerToysConfig.save(self.config)
        }
        secrets.onDidWritePasteboard = { [weak clipboard] in
            clipboard?.markExternalSelfWrite()
        }
        secrets.start()
        self.secretsTool = secrets

        let windowManager = WindowManagerTool(config: config.windowManager)
        windowManager.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.windowManager
        }
        windowManager.start()
        self.windowManagerTool = windowManager

        setupStatusBar()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc private func activeSpaceDidChange() {
        screenshotTool?.handleActiveSpaceDidChange()
        clipboardTool?.handleActiveSpaceDidChange()
        colorPickerTool?.handleActiveSpaceDidChange()
        secretsTool?.handleActiveSpaceDidChange()
    }

    // MARK: - Status Bar Menu

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "PowerToys")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "PowerToys"
        }

        let menu = NSMenu()
        menu.delegate = self

        let captureItem = NSMenuItem(
            title: "Screenshot (\(config.screenshot.shortcut.displayString))",
            action: #selector(captureFromMenu),
            keyEquivalent: ""
        )
        captureItem.target = self
        menu.addItem(captureItem)
        self.screenshotMenuItem = captureItem

        let clipboardItem = NSMenuItem(
            title: "Clipboard History (\(config.clipboard.shortcut.displayString))",
            action: #selector(openClipboardFromMenu),
            keyEquivalent: ""
        )
        clipboardItem.target = self
        menu.addItem(clipboardItem)
        self.clipboardMenuItem = clipboardItem

        let pickerItem = NSMenuItem(
            title: "Color Picker (\(config.colorPicker.shortcut.displayString))",
            action: #selector(openColorPickerFromMenu),
            keyEquivalent: ""
        )
        pickerItem.target = self
        menu.addItem(pickerItem)
        self.colorPickerMenuItem = pickerItem

        let secretsItem = NSMenuItem(
            title: "Password Helpers…",
            action: #selector(openSecretsManagerFromMenu),
            keyEquivalent: ""
        )
        secretsItem.target = self
        menu.addItem(secretsItem)
        self.secretsMenuItem = secretsItem

        let windowMenuItem = NSMenuItem(title: "Window Snap", action: nil, keyEquivalent: "")
        let windowSubmenu = NSMenu()
        let leftHalfItem = NSMenuItem(title: "Left Half (⌥⌘←)", action: #selector(snapLeftHalfFromMenu), keyEquivalent: "")
        leftHalfItem.target = self
        windowSubmenu.addItem(leftHalfItem)
        let rightHalfItem = NSMenuItem(title: "Right Half (⌥⌘→)", action: #selector(snapRightHalfFromMenu), keyEquivalent: "")
        rightHalfItem.target = self
        windowSubmenu.addItem(rightHalfItem)
        let maxItem = NSMenuItem(title: "Maximize (⌥⌘↑ / ⌥⌘F)", action: #selector(snapMaximizeFromMenu), keyEquivalent: "")
        maxItem.target = self
        windowSubmenu.addItem(maxItem)
        windowMenuItem.submenu = windowSubmenu
        menu.addItem(windowMenuItem)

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
            title: "Quit PowerToys",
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

        let screenshotShortcut = screenshotTool?.shortcutDisplayString ?? config.screenshot.shortcut.displayString
        screenshotMenuItem?.title = "Screenshot (\(screenshotShortcut))"

        let clipboardShortcut = clipboardTool?.shortcutDisplayString ?? config.clipboard.shortcut.displayString
        clipboardMenuItem?.title = "Clipboard History (\(clipboardShortcut))"

        let pickerShortcut = colorPickerTool?.shortcutDisplayString ?? config.colorPicker.shortcut.displayString
        colorPickerMenuItem?.title = "Color Picker (\(pickerShortcut))"

        let pinnedCount = screenshotTool?.pinnedCount ?? 0
        closePinnedMenuItem?.isHidden = (pinnedCount == 0)
        if pinnedCount > 0 {
            closePinnedMenuItem?.title = pinnedCount == 1
                ? "Close Pinned Screenshot"
                : "Close All Pinned (\(pinnedCount))"
        }
    }

    // MARK: - Actions

    @objc private func captureFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.screenshotTool?.triggerCapture()
        }
    }

    @objc private func openClipboardFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.clipboardTool?.togglePopup()
        }
    }

    @objc private func openColorPickerFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.colorPickerTool?.triggerPicker()
        }
    }

    @objc private func openSecretsManagerFromMenu() {
        secretsTool?.openManagerWindow()
    }

    @objc private func snapLeftHalfFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.windowManagerTool?.perform(.leftHalf)
        }
    }

    @objc private func snapRightHalfFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.windowManagerTool?.perform(.rightHalf)
        }
    }

    @objc private func snapMaximizeFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.windowManagerTool?.perform(.maximize)
        }
    }

    @objc private func closeAllPinnedWindows() {
        screenshotTool?.closeAllPinnedWindows()
    }

    @objc private func reloadConfig() {
        config = PowerToysConfig.loadOrCreate()
        screenshotTool?.updateConfig(config.screenshot)
        clipboardTool?.updateConfig(config.clipboard)
        colorPickerTool?.updateConfig(config.colorPicker)
        secretsTool?.updateConfig(config.secrets)
        windowManagerTool?.updateConfig(config.windowManager)
    }

    @objc private func openConfigFile() {
        let url = PowerToysConfig.defaultConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? PowerToysConfig.save(config, to: url)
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
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Launch at Login"
            alert.informativeText = "Could not update Launch at Login setting: \(error.localizedDescription)\nMake sure PowerToys.app is installed in /Applications."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

public enum PowerToysApp {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
