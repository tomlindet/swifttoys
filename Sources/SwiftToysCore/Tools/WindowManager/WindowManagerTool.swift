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
    private var isSpaceMoveInFlight = false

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

        guard let currentFrame = readWindowFrame(windowElement) else {
            return
        }

        let screens = allScreensAX()
        guard !screens.isEmpty else { return }

        let target: CGRect
        switch action {
        case .nextDisplay:
            if screens.count >= 2,
               let moved = WindowLayout.frameForDisplayMove(
                   currentWindowFrame: currentFrame,
                   screens: screens,
                   direction: 1
               ) {
                target = moved
            } else {
                moveWindowToAdjacentDesktop(windowElement: windowElement, appElement: appElement, direction: 1)
                return
            }

        case .previousDisplay:
            if screens.count >= 2,
               let moved = WindowLayout.frameForDisplayMove(
                   currentWindowFrame: currentFrame,
                   screens: screens,
                   direction: -1
               ) {
                target = moved
            } else {
                moveWindowToAdjacentDesktop(windowElement: windowElement, appElement: appElement, direction: -1)
                return
            }

        case .nextDesktop:
            moveWindowToAdjacentDesktop(windowElement: windowElement, appElement: appElement, direction: 1)
            return

        case .previousDesktop:
            moveWindowToAdjacentDesktop(windowElement: windowElement, appElement: appElement, direction: -1)
            return

        default:
            guard let screen = WindowLayout.screenContaining(windowFrame: currentFrame, screens: screens) else {
                return
            }
            target = WindowLayout.targetFrame(
                for: action,
                in: screen.visibleFrame,
                currentWindowFrame: currentFrame,
                cycleFractions: config.cycleFractions
            )
        }
        applyWindowFrame(target, from: currentFrame, to: windowElement, appElement: appElement)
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

    private func allScreensAX() -> [ScreenBoundsAX] {
        let nsScreens = NSScreen.screens
        guard !nsScreens.isEmpty else { return [] }
        let primaryScreen = nsScreens.first(where: { $0.frame.origin == .zero }) ?? nsScreens[0]
        let primaryHeight = primaryScreen.frame.height

        return nsScreens.map { screen in
            ScreenBoundsAX(
                frame: WindowLayout.appKitToAX(screen.frame, primaryScreenHeight: primaryHeight),
                visibleFrame: WindowLayout.appKitToAX(screen.visibleFrame, primaryScreenHeight: primaryHeight)
            )
        }
    }

    // MARK: - Move Window Across macOS Desktops (Spaces) Without Disabling SIP

    private func moveWindowToAdjacentDesktop(
        windowElement: AXUIElement,
        appElement: AXUIElement,
        direction: Int
    ) {
        guard !isSpaceMoveInFlight else { return }
        isSpaceMoveInFlight = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSpaceMoveInFlight = false }

            // Wait briefly for physical Option/Command/Shift modifiers from the triggering hotkey
            // to be released so Mission Control sees a clean Control + Arrow shortcut.
            let deadline = Date().addingTimeInterval(0.45)
            while Date() < deadline {
                let held = NSEvent.modifierFlags.intersection([.option, .command, .shift])
                if held.isEmpty { break }
                try? await Task.sleep(nanoseconds: 15_000_000)
            }

            guard let frame = self.readWindowFrame(windowElement),
                  let grabPoint = self.findSafeTitleBarPoint(for: frame, appElement: appElement) else {
                return
            }

            let savedCursorCG = Self.currentCursorPointCG()

            await Task.detached(priority: .userInitiated) {
                Self.performSpaceDrag(at: grabPoint, direction: direction, restoreCursorTo: savedCursorCG)
            }.value
        }
    }

    private func findSafeTitleBarPoint(for frame: CGRect, appElement: AXUIElement) -> CGPoint? {
        let candidates = WindowLayout.titleBarCandidatePoints(for: frame)
        guard !candidates.isEmpty else { return nil }

        let interactiveRoles: Set<String> = [
            kAXButtonRole as String,
            kAXRadioButtonRole as String,
            kAXCheckBoxRole as String,
            kAXPopUpButtonRole as String,
            kAXMenuButtonRole as String,
            kAXTextFieldRole as String,
            "AXTabButton"
        ]

        for point in candidates {
            var hitElement: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(appElement, Float(point.x), Float(point.y), &hitElement)
            if err == .success, let hitElement {
                var roleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(hitElement, kAXRoleAttribute as CFString, &roleRef) == .success,
                   let role = roleRef as? String,
                   interactiveRoles.contains(role) {
                    continue
                }
            }
            return point
        }
        return candidates[0]
    }

    private static func currentCursorPointCG() -> CGPoint {
        let nsPoint = NSEvent.mouseLocation
        let primaryScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first
        let primaryHeight = primaryScreen?.frame.height ?? 900
        return CGPoint(x: nsPoint.x, y: primaryHeight - nsPoint.y)
    }

    private nonisolated static func performSpaceDrag(
        at grabPoint: CGPoint,
        direction: Int,
        restoreCursorTo originalCursor: CGPoint
    ) {
        let source = CGEventSource(stateID: .privateState)
        let draggedPoint = CGPoint(x: grabPoint.x + 1, y: grabPoint.y)

        // 1. Move cursor to title bar, press and start micro-drag so WindowServer grabs the window
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: grabPoint, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(12_000)

        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: grabPoint, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(20_000)

        CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: draggedPoint, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(45_000)

        // 2. Trigger Mission Control Space switch (Control + Right/Left Arrow) while holding the window
        let arrowKeyCode: CGKeyCode = direction >= 0 ? 124 : 123 // kVK_RightArrow : kVK_LeftArrow
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: arrowKeyCode, keyDown: true)
        keyDown?.flags = .maskControl
        keyDown?.post(tap: .cghidEventTap)
        usleep(25_000)

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: arrowKeyCode, keyDown: false)
        keyUp?.flags = .maskControl
        keyUp?.post(tap: .cghidEventTap)

        // 3. Wait for Space transition to latch, release the window, and restore cursor
        usleep(280_000)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: draggedPoint, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(15_000)

        CGWarpMouseCursorPosition(originalCursor)
    }

    private func applyWindowFrame(
        _ target: CGRect,
        from current: CGRect,
        to windowElement: AXUIElement,
        appElement: AXUIElement
    ) {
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

        // If shrinking, resize first so the window fits before repositioning; otherwise move first.
        let shrinking = target.width < current.width || target.height < current.height
        if shrinking {
            setSize(target.size, on: windowElement)
            setPosition(target.origin, on: windowElement)
            setSize(target.size, on: windowElement)
        } else {
            setPosition(target.origin, on: windowElement)
            setSize(target.size, on: windowElement)
            setPosition(target.origin, on: windowElement)
        }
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
        alert.informativeText = "SwiftToys needs Accessibility permission to move and resize windows. Enable SwiftToys in System Settings → Privacy & Security → Accessibility."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
