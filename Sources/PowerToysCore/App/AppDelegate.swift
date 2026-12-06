import AppKit
import Foundation
import ServiceManagement

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var screenshotMenuItem: NSMenuItem?
    private var closePinnedMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?

    private var config: PowerToysConfig = .default
    private var screenshotTool: ScreenshotTool?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        config = PowerToysConfig.loadOrCreate()

        let tool = ScreenshotTool(config: config.screenshot)
        tool.onRequestReloadConfig = { [weak self] in
            guard let self else { return .default }
            self.config = PowerToysConfig.loadOrCreate()
            return self.config.screenshot
        }
        tool.start()
        self.screenshotTool = tool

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

        let shortcut = screenshotTool?.shortcutDisplayString ?? config.screenshot.shortcut.displayString
        let captureItem = NSMenuItem(
            title: "Screenshot (\(shortcut))",
            action: #selector(captureFromMenu),
            keyEquivalent: ""
        )
        captureItem.target = self
        menu.addItem(captureItem)
        self.screenshotMenuItem = captureItem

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

        let shortcut = screenshotTool?.shortcutDisplayString ?? config.screenshot.shortcut.displayString
        screenshotMenuItem?.title = "Screenshot (\(shortcut))"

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

    @objc private func closeAllPinnedWindows() {
        screenshotTool?.closeAllPinnedWindows()
    }

    @objc private func reloadConfig() {
        config = PowerToysConfig.loadOrCreate()
        screenshotTool?.updateConfig(config.screenshot)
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
