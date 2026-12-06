import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import HotKey

@MainActor
public final class WindowManagerTool {
    public var onRequestReloadConfig: (() -> WindowManagerConfig)?

    private var config: WindowManagerConfig
    private var hotKeys: [HotKey] = []
    private var hasPromptedAccessibility = false

    public init(config: WindowManagerConfig) {
        self.config = config
    }

    public var currentConfig: WindowManagerConfig {
        config
    }

    public func start() {
        registerHotKeys()
    }

    public func updateConfig(_ newConfig: WindowManagerConfig) {
        let changed = newConfig != config
        config = newConfig
        if changed {
            registerHotKeys()
        }
    }

    // MARK: - Hotkeys

    private func registerHotKeys() {
        hotKeys.removeAll()
        guard config.enabled else { return }

        for binding in config.bindings {
            guard let key = ShortcutConfig.parseKey(binding.shortcut.key) else { continue }
            let hk = HotKey(key: key, modifiers: binding.shortcut.modifierFlags)
            let action = binding.action
            hk.keyDownHandler = { [weak self] in
                Task { @MainActor in
                    self?.perform(action)
                }
            }
            hotKeys.append(hk)
        }
    }

    // MARK: - Window Positioning

    public func perform(_ action: WindowAction) {
        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }
        guard config.enabled else { return }

        guard AXIsProcessTrusted() else {
            if !hasPromptedAccessibility {
                hasPromptedAccessibility = true
                promptAccessibilityPermission()
            } else {
                NSSound.beep()
            }
            return
        }

        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }

        let appElement = AXUIElementCreateApplication(frontmost.processIdentifier)
        guard let windowElement = focusedWindow(for: appElement) else { return }

        // Avoid interfering with macOS native fullscreen windows
        if isFullScreen(windowElement) {
            return
        }

        guard let currentFrame = readWindowFrame(windowElement),
              let screen = targetScreen(for: currentFrame) else {
            return
        }

        let target = WindowLayout.targetFrame(
            for: action,
            in: screen.visibleFrame,
            currentWindowFrame: currentFrame
        )
        applyWindowFrame(target, to: windowElement, appElement: appElement)
    }

    // MARK: - Accessibility Helpers

    private func focusedWindow(for appElement: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &value)
        if result == .success, let value {
            return (value as! AXUIElement)
        }
        var mainValue: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXMainWindowAttribute as CFString, &mainValue) == .success,
           let mainValue {
            return (mainValue as! AXUIElement)
        }
        return nil
    }

    private func isFullScreen(_ windowElement: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(windowElement, "AXFullScreen" as CFString, &value)
        if err == .success, let boolNum = value as? Bool {
            return boolNum
        }
        return false
    }

    private func readWindowFrame(_ windowElement: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(windowElement, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(windowElement, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef else {
            return nil
        }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeVal as! AXValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    private func targetScreen(for windowFrame: CGRect) -> ScreenBoundsAX? {
        let nsScreens = NSScreen.screens
        guard !nsScreens.isEmpty else { return nil }
        let primaryScreen = nsScreens.first(where: { $0.frame.origin == .zero }) ?? nsScreens[0]
        let primaryHeight = primaryScreen.frame.height

        let axScreens = nsScreens.map { screen in
            ScreenBoundsAX(
                frame: WindowLayout.appKitToAX(screen.frame, primaryScreenHeight: primaryHeight),
                visibleFrame: WindowLayout.appKitToAX(screen.visibleFrame, primaryScreenHeight: primaryHeight)
            )
        }
        return WindowLayout.screenContaining(windowFrame: windowFrame, screens: axScreens)
    }

    private func applyWindowFrame(_ target: CGRect, to windowElement: AXUIElement, appElement: AXUIElement) {
        // Temporarily disable AXEnhancedUserInterface (used by Electron/Chromium apps) during resize
        // so animated accessibility layout passes don't fight the new frame.
        var enhancedRef: CFTypeRef?
        let hadEnhancedUI: Bool = {
            if AXUIElementCopyAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, &enhancedRef) == .success,
               let flag = enhancedRef as? Bool {
                return flag
            }
            return false
        }()
        if hadEnhancedUI {
            AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        defer {
            if hadEnhancedUI {
                AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }

        // Set size -> position -> size so macOS respects target bounds cleanly when shrinking
        // into a half-screen or moving across monitors with different sizes.
        setSize(target.size, on: windowElement)
        setPosition(target.origin, on: windowElement)
        setSize(target.size, on: windowElement)
        setPosition(target.origin, on: windowElement)
    }

    private func setPosition(_ origin: CGPoint, on windowElement: AXUIElement) {
        var mutableOrigin = origin
        if let value = AXValueCreate(.cgPoint, &mutableOrigin) {
            AXUIElementSetAttributeValue(windowElement, kAXPositionAttribute as CFString, value)
        }
    }

    private func setSize(_ size: CGSize, on windowElement: AXUIElement) {
        var mutableSize = size
        if let value = AXValueCreate(.cgSize, &mutableSize) {
            AXUIElementSetAttributeValue(windowElement, kAXSizeAttribute as CFString, value)
        }
    }

    private func promptAccessibilityPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Accessibility Permission for Window Snapping"
        alert.informativeText = "PowerToys needs Accessibility permission to move and resize windows. Enable PowerToys in System Settings → Privacy & Security → Accessibility."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
