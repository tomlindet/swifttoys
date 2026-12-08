import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import HotKey

@MainActor
public final class ClipboardTool {
    public var onRequestReloadConfig: (() -> ClipboardConfig)?

    private var config: ClipboardConfig
    private let store: ClipboardStore
    private let monitor: ClipboardMonitor
    private var hotKey: HotKey?

    private var popupWindow: ClipboardWindow?
    private var previousApp: NSRunningApplication?
    private var hasPromptedAccessibility = false
    private var activeExtractionCount = 0

    public var shortcutDisplayString: String? {
        config.shortcut?.validDisplayString
    }

    public init(config: ClipboardConfig) {
        self.config = config
        self.store = ClipboardStore(maxUnpinnedItems: config.maxItems)
        self.monitor = ClipboardMonitor(store: store, ignoreConcealed: config.ignoreConcealed)
    }

    public func start() {
        monitor.start()
        registerHotKey()
    }

    public func updateConfig(_ newConfig: ClipboardConfig) {
        let shortcutChanged = newConfig.shortcut != config.shortcut
        config = newConfig
        store.updateMaxItems(newConfig.maxItems)
        monitor.updateIgnoreConcealed(newConfig.ignoreConcealed)
        if shortcutChanged {
            registerHotKey()
        }
    }

    public func handleActiveSpaceDidChange() {
        closePopup(restorePreviousApp: false)
    }

    /// Marks the current pasteboard changeCount as originated by another SwiftToys tool
    /// (such as Password Helpers) so Clipboard History never records it.
    public func markExternalSelfWrite() {
        monitor.markSelfWrite()
    }

    /// Immediately records text extracted by Text Extractor or Screenshot OCR into Clipboard History
    /// (bypassing the 350ms poll interval so rapid queued extractions are never missed).
    public func recordExternalText(_ text: String) {
        monitor.markSelfWrite()
        store.recordText(text)
        popupWindow?.refreshFromStore()
    }

    /// Updates the live OCR extraction banner shown inside the Clipboard popup while jobs are running.
    public func setActiveExtractionCount(_ count: Int) {
        activeExtractionCount = max(0, count)
        popupWindow?.setActiveExtractionCount(activeExtractionCount)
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
                self?.togglePopup()
            }
        }
        hotKey = hk
    }

    // MARK: - Popup Lifecycle

    public func togglePopup() {
        if popupWindow != nil {
            closePopup(restorePreviousApp: true)
            return
        }

        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontmost
        }

        let window = ClipboardWindow(store: store, activeExtractionCount: activeExtractionCount)
        window.onSelectEntry = { [weak self] entry, forceRaw in
            self?.pasteEntry(entry, forceRaw: forceRaw)
        }
        window.onDismiss = { [weak self] in
            self?.closePopup(restorePreviousApp: true)
        }

        popupWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.presentAnimated()
    }

    private func closePopup(restorePreviousApp: Bool) {
        popupWindow?.orderOut(nil)
        popupWindow = nil

        if restorePreviousApp, let prev = previousApp, !prev.isTerminated {
            prev.activate()
        }
        previousApp = nil
    }

    // MARK: - Write to Pasteboard & Simulate ⌘V

    private func pasteEntry(_ entry: ClipboardEntry, forceRaw: Bool) {
        store.bumpToTop(id: entry.id)

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        switch entry.payload {
        case .text(let raw):
            let output = ClipboardTextFormatter.textForPaste(
                raw,
                trimByDefault: config.trimOnPaste,
                forceRaw: forceRaw
            )
            pasteboard.setString(output, forType: .string)

        case .image(_, let w, let h):
            guard let pngData = store.imageData(for: entry) else {
                closePopup(restorePreviousApp: true)
                return
            }
            let item = NSPasteboardItem()
            item.setData(pngData, forType: .png)
            if let nsImage = NSImage(data: pngData) {
                let scale = NSScreen.main?.backingScaleFactor ?? 2.0
                nsImage.size = NSSize(width: CGFloat(w) / scale, height: CGFloat(h) / scale)
                if let tiff = nsImage.tiffRepresentation {
                    item.setData(tiff, forType: .tiff)
                }
            }
            pasteboard.writeObjects([item])
        }

        monitor.markSelfWrite()

        let targetApp = previousApp
        closePopup(restorePreviousApp: false)

        if let targetApp, !targetApp.isTerminated {
            targetApp.activate()
        }

        // Simulate ⌘V if Accessibility permission is granted; otherwise prompt once (item is already on clipboard)
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                Self.postCommandV()
            }
        } else if !hasPromptedAccessibility {
            hasPromptedAccessibility = true
            promptAccessibilityPermission()
        }
    }

    private static func postCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKeyCode: CGKeyCode = 9 // kVK_ANSI_V

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true)
        keyDown?.flags = .maskCommand

        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cgSessionEventTap)
        keyUp?.post(tap: .cgSessionEventTap)
    }

    private func promptAccessibilityPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Accessibility Permission for Auto-Paste"
        alert.informativeText = "Your item was copied to the clipboard. To paste automatically when selecting from Clipboard History, enable SwiftToys in System Settings → Privacy & Security → Accessibility."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
