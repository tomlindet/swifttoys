import AppKit
import Foundation
import ServiceManagement

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var runningProcessMenuItem: NSMenuItem?
    private var runningProcessSeparator: NSMenuItem?
    private var screenshotMenuItem: NSMenuItem?
    private var textExtractorMenuItem: NSMenuItem?
    private var clipboardMenuItem: NSMenuItem?
    private var colorPickerMenuItem: NSMenuItem?
    private var secretsMenuItem: NSMenuItem?
    private var windowSnapLeftMenuItem: NSMenuItem?
    private var windowSnapRightMenuItem: NSMenuItem?
    private var windowSnapMaximizeMenuItem: NSMenuItem?
    private var windowSnapNextDisplayMenuItem: NSMenuItem?
    private var windowSnapPrevDisplayMenuItem: NSMenuItem?
    private var awakeMenuItem: NSMenuItem?
    private var awakeOffMenuItem: NSMenuItem?
    private var awakeIndefiniteMenuItem: NSMenuItem?
    private var closePinnedMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    private var config: SwiftToysConfig = .default
    private var screenshotTool: ScreenshotTool?
    private var textExtractorTool: TextExtractorTool?
    private var clipboardTool: ClipboardTool?
    private var colorPickerTool: ColorPickerTool?
    private var secretsTool: SecretsTool?
    private var windowManagerTool: WindowManagerTool?
    private var awakeTool: AwakeTool?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        config = SwiftToysConfig.loadOrCreate()

        let screenshot = ScreenshotTool(config: config.screenshot)
        screenshot.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.screenshot
        }
        screenshot.start()
        self.screenshotTool = screenshot

        let clipboard = ClipboardTool(config: config.clipboard)
        clipboard.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.clipboard
        }
        clipboard.start()
        self.clipboardTool = clipboard

        screenshot.onDidExtractText = { [weak clipboard] text in
            clipboard?.recordExternalText(text)
        }

        let colorPicker = ColorPickerTool(config: config.colorPicker)
        colorPicker.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.colorPicker
        }
        colorPicker.start()
        self.colorPickerTool = colorPicker

        let secrets = SecretsTool(config: config.secrets)
        secrets.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.secrets
        }
        secrets.onPersistConfig = { [weak self] updatedSecrets in
            guard let self else { return }
            self.config.secrets = updatedSecrets
            try? SwiftToysConfig.save(self.config)
        }
        secrets.onDidWritePasteboard = { [weak clipboard] in
            clipboard?.markExternalSelfWrite()
        }
        secrets.start()
        self.secretsTool = secrets

        let windowManager = WindowManagerTool(config: config.windowManager)
        windowManager.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.windowManager
        }
        windowManager.start()
        self.windowManagerTool = windowManager

        let textExtractor = TextExtractorTool(config: config.textExtractor)
        textExtractor.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.textExtractor
        }
        textExtractor.onActivityChanged = { [weak self, weak clipboard] count in
            clipboard?.setActiveExtractionCount(count)
            self?.refreshStatusBarIcon()
        }
        textExtractor.onDidExtractText = { [weak clipboard] text in
            clipboard?.recordExternalText(text)
        }
        textExtractor.start()
        self.textExtractorTool = textExtractor

        let awake = AwakeTool(config: config.awake)
        awake.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = SwiftToysConfig.loadOrCreate()
            return self.config.awake
        }
        awake.onStateChanged = { [weak self] _ in
            self?.refreshStatusBarIcon()
        }
        awake.start()
        self.awakeTool = awake

        setupStatusBar()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    public func applicationWillTerminate(_ notification: Notification) {
        awakeTool?.deactivate(showToast: false)
    }

    @objc private func activeSpaceDidChange() {
        screenshotTool?.handleActiveSpaceDidChange()
        textExtractorTool?.handleActiveSpaceDidChange()
        clipboardTool?.handleActiveSpaceDidChange()
        colorPickerTool?.handleActiveSpaceDidChange()
        secretsTool?.handleActiveSpaceDidChange()
    }

    // MARK: - Status Bar Menu

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = statusBarSymbol("square.grid.2x2", accessibilityDescription: "SwiftToys")
            button.imagePosition = .imageLeading
            button.toolTip = "SwiftToys"
        }

        let menu = NSMenu()
        menu.delegate = self

        let runningItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        runningItem.isEnabled = false
        runningItem.isHidden = true
        menu.addItem(runningItem)
        self.runningProcessMenuItem = runningItem

        let runningSep = NSMenuItem.separator()
        runningSep.isHidden = true
        menu.addItem(runningSep)
        self.runningProcessSeparator = runningSep

        let captureItem = NSMenuItem(
            title: menuTitle("Screenshot", shortcut: config.screenshot.shortcut?.validDisplayString),
            action: #selector(captureFromMenu),
            keyEquivalent: ""
        )
        captureItem.target = self
        menu.addItem(captureItem)
        self.screenshotMenuItem = captureItem

        let textExtractorItem = NSMenuItem(
            title: menuTitle("Text Extractor", shortcut: config.textExtractor.shortcut?.validDisplayString),
            action: #selector(extractTextFromMenu),
            keyEquivalent: ""
        )
        textExtractorItem.target = self
        menu.addItem(textExtractorItem)
        self.textExtractorMenuItem = textExtractorItem

        let clipboardItem = NSMenuItem(
            title: menuTitle("Clipboard History", shortcut: config.clipboard.shortcut?.validDisplayString),
            action: #selector(openClipboardFromMenu),
            keyEquivalent: ""
        )
        clipboardItem.target = self
        menu.addItem(clipboardItem)
        self.clipboardMenuItem = clipboardItem

        let pickerItem = NSMenuItem(
            title: menuTitle("Color Picker", shortcut: config.colorPicker.shortcut?.validDisplayString),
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
        let leftHalfItem = NSMenuItem(
            title: config.windowManager.menuTitle(base: "Left Half / Cycle", for: [.leftHalf]),
            action: #selector(snapLeftHalfFromMenu),
            keyEquivalent: ""
        )
        leftHalfItem.target = self
        windowSubmenu.addItem(leftHalfItem)
        self.windowSnapLeftMenuItem = leftHalfItem

        let rightHalfItem = NSMenuItem(
            title: config.windowManager.menuTitle(base: "Right Half / Cycle", for: [.rightHalf]),
            action: #selector(snapRightHalfFromMenu),
            keyEquivalent: ""
        )
        rightHalfItem.target = self
        windowSubmenu.addItem(rightHalfItem)
        self.windowSnapRightMenuItem = rightHalfItem

        let maxItem = NSMenuItem(
            title: config.windowManager.menuTitle(base: "Maximize", for: [.maximize]),
            action: #selector(snapMaximizeFromMenu),
            keyEquivalent: ""
        )
        maxItem.target = self
        windowSubmenu.addItem(maxItem)
        self.windowSnapMaximizeMenuItem = maxItem

        windowSubmenu.addItem(.separator())

        let nextDisplayItem = NSMenuItem(
            title: config.windowManager.menuTitle(base: "Next Display / Desktop", for: [.nextDisplay, .nextDesktop]),
            action: #selector(snapNextDisplayFromMenu),
            keyEquivalent: ""
        )
        nextDisplayItem.target = self
        windowSubmenu.addItem(nextDisplayItem)
        self.windowSnapNextDisplayMenuItem = nextDisplayItem

        let prevDisplayItem = NSMenuItem(
            title: config.windowManager.menuTitle(base: "Previous Display / Desktop", for: [.previousDisplay, .previousDesktop]),
            action: #selector(snapPrevDisplayFromMenu),
            keyEquivalent: ""
        )
        prevDisplayItem.target = self
        windowSubmenu.addItem(prevDisplayItem)
        self.windowSnapPrevDisplayMenuItem = prevDisplayItem

        windowMenuItem.submenu = windowSubmenu
        menu.addItem(windowMenuItem)

        let awakeRootItem = NSMenuItem(title: "Awake", action: nil, keyEquivalent: "")
        let awakeSubmenu = NSMenu()
        let awakeOff = NSMenuItem(title: "Off", action: #selector(awakeOffFromMenu), keyEquivalent: "")
        awakeOff.target = self
        awakeSubmenu.addItem(awakeOff)
        self.awakeOffMenuItem = awakeOff

        let awakeIndef = NSMenuItem(title: "Indefinitely", action: #selector(awakeIndefiniteFromMenu), keyEquivalent: "")
        awakeIndef.target = self
        awakeSubmenu.addItem(awakeIndef)
        self.awakeIndefiniteMenuItem = awakeIndef

        awakeSubmenu.addItem(.separator())
        for (title, minutes) in [("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120)] {
            let timedItem = NSMenuItem(title: title, action: #selector(awakeTimedFromMenu(_:)), keyEquivalent: "")
            timedItem.target = self
            timedItem.tag = minutes
            awakeSubmenu.addItem(timedItem)
        }
        awakeRootItem.submenu = awakeSubmenu
        menu.addItem(awakeRootItem)
        self.awakeMenuItem = awakeRootItem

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
            title: "Quit SwiftToys",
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

        let screenshotShortcut = screenshotTool != nil
            ? screenshotTool?.shortcutDisplayString
            : config.screenshot.shortcut?.validDisplayString
        screenshotMenuItem?.title = menuTitle("Screenshot", shortcut: screenshotShortcut)

        let textExtractorShortcut = textExtractorTool != nil
            ? textExtractorTool?.shortcutDisplayString
            : config.textExtractor.shortcut?.validDisplayString
        textExtractorMenuItem?.title = menuTitle("Text Extractor", shortcut: textExtractorShortcut)

        let clipboardShortcut = clipboardTool != nil
            ? clipboardTool?.shortcutDisplayString
            : config.clipboard.shortcut?.validDisplayString
        clipboardMenuItem?.title = menuTitle("Clipboard History", shortcut: clipboardShortcut)

        let pickerShortcut = colorPickerTool != nil
            ? colorPickerTool?.shortcutDisplayString
            : config.colorPicker.shortcut?.validDisplayString
        colorPickerMenuItem?.title = menuTitle("Color Picker", shortcut: pickerShortcut)

        let wmConfig = windowManagerTool?.currentConfig ?? config.windowManager
        windowSnapLeftMenuItem?.title = wmConfig.menuTitle(base: "Left Half / Cycle", for: [.leftHalf])
        windowSnapRightMenuItem?.title = wmConfig.menuTitle(base: "Right Half / Cycle", for: [.rightHalf])
        windowSnapMaximizeMenuItem?.title = wmConfig.menuTitle(base: "Maximize", for: [.maximize])
        windowSnapNextDisplayMenuItem?.title = wmConfig.menuTitle(base: "Next Display / Desktop", for: [.nextDisplay, .nextDesktop])
        windowSnapPrevDisplayMenuItem?.title = wmConfig.menuTitle(base: "Previous Display / Desktop", for: [.previousDisplay, .previousDesktop])

        awakeTool?.checkExpiration()
        let awakeMode = awakeTool?.mode ?? .off
        if awakeMode.isActive {
            awakeMenuItem?.title = "Awake (\(awakeMode.statusSummary()))"
        } else {
            let awakeShortcut = awakeTool != nil
                ? awakeTool?.shortcutDisplayString
                : config.awake.shortcut?.validDisplayString
            awakeMenuItem?.title = menuTitle("Awake", shortcut: awakeShortcut)
        }
        awakeOffMenuItem?.state = (awakeMode == .off) ? .on : .off
        awakeIndefiniteMenuItem?.state = (awakeMode == .indefinite) ? .on : .off

        let activeOCR = textExtractorTool?.activeExtractionCount ?? 0
        if activeOCR > 0 {
            runningProcessMenuItem?.title = activeOCR == 1
                ? "Running: Extracting text…"
                : "Running: Extracting text (\(activeOCR) queued)…"
            runningProcessMenuItem?.isHidden = false
            runningProcessSeparator?.isHidden = false
        } else {
            runningProcessMenuItem?.isHidden = true
            runningProcessSeparator?.isHidden = true
        }
        refreshStatusBarIcon()

        let pinnedCount = screenshotTool?.pinnedCount ?? 0
        closePinnedMenuItem?.isHidden = (pinnedCount == 0)
        if pinnedCount > 0 {
            closePinnedMenuItem?.title = pinnedCount == 1
                ? "Close Pinned Screenshot"
                : "Close All Pinned (\(pinnedCount))"
        }
    }

    private func menuTitle(_ base: String, shortcut: String?) -> String {
        guard let shortcut, !shortcut.isEmpty else { return base }
        return "\(base) (\(shortcut))"
    }

    private func statusBarSymbol(_ name: String, accessibilityDescription: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 15.5, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    private func refreshStatusBarIcon() {
        guard let button = statusItem?.button else { return }
        let activeOCR = textExtractorTool?.activeExtractionCount ?? 0
        let mode = awakeTool?.mode ?? .off

        if activeOCR > 0 {
            button.image = statusBarSymbol("text.viewfinder", accessibilityDescription: "Extracting Text")
            button.title = " \(activeOCR)"
            button.toolTip = activeOCR == 1
                ? "SwiftToys — Extracting text…"
                : "SwiftToys — Extracting text (\(activeOCR) queued)"
        } else if mode.isActive {
            button.image = statusBarSymbol("cup.and.saucer.fill", accessibilityDescription: "SwiftToys Awake")
            button.title = ""
            button.toolTip = "SwiftToys — Awake (\(mode.statusSummary()))"
        } else {
            button.image = statusBarSymbol("square.grid.2x2", accessibilityDescription: "SwiftToys")
            button.title = ""
            button.toolTip = "SwiftToys"
        }
    }

    // MARK: - Actions

    @objc private func captureFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.screenshotTool?.triggerCapture()
        }
    }

    @objc private func extractTextFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.textExtractorTool?.triggerExtraction()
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

    @objc private func snapNextDisplayFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.windowManagerTool?.perform(.nextDisplay)
        }
    }

    @objc private func snapPrevDisplayFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.windowManagerTool?.perform(.previousDisplay)
        }
    }

    @objc private func awakeOffFromMenu() {
        awakeTool?.deactivate(showToast: true)
    }

    @objc private func awakeIndefiniteFromMenu() {
        awakeTool?.activateIndefinitely(showToast: true)
    }

    @objc private func awakeTimedFromMenu(_ sender: NSMenuItem) {
        awakeTool?.activate(forMinutes: sender.tag, showToast: true)
    }

    @objc private func closeAllPinnedWindows() {
        screenshotTool?.closeAllPinnedWindows()
    }

    @objc private func reloadConfig() {
        config = SwiftToysConfig.loadOrCreate()
        screenshotTool?.updateConfig(config.screenshot)
        textExtractorTool?.updateConfig(config.textExtractor)
        clipboardTool?.updateConfig(config.clipboard)
        colorPickerTool?.updateConfig(config.colorPicker)
        secretsTool?.updateConfig(config.secrets)
        windowManagerTool?.updateConfig(config.windowManager)
        awakeTool?.updateConfig(config.awake)
    }

    @objc private func openConfigFile() {
        let url = SwiftToysConfig.defaultConfigURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? SwiftToysConfig.save(config, to: url)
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
            alert.informativeText = "Could not update Launch at Login setting: \(error.localizedDescription)\nMake sure SwiftToys.app is installed in /Applications."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

public enum SwiftToysApp {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
