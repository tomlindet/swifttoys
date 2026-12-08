import AppKit
import ApplicationServices
import Foundation
import HotKey

@MainActor
public final class SecretsTool {
    public var onRequestReloadConfig: (() -> SecretsConfig)?
    public var onPersistConfig: ((SecretsConfig) -> Void)?
    public var onDidWritePasteboard: (() -> Void)? {
        didSet { deliverer.onDidWritePasteboard = onDidWritePasteboard }
    }

    private var config: SecretsConfig
    private let vault: SecretsVault
    private let touchIDGate: TouchIDGate
    private let deliverer: SecretDeliverer
    private var hotKeys: [HotKey] = []
    private var isTriggerInFlight = false
    private var hasPromptedAccessibility = false
    private var managerWindow: SecretsManagerWindow?

    public init(
        config: SecretsConfig,
        vault: SecretsVault = SecretsVault(),
        touchIDGate: TouchIDGate? = nil
    ) {
        self.config = config
        self.vault = vault
        self.touchIDGate = touchIDGate ?? TouchIDGate()
        self.deliverer = SecretDeliverer()
    }

    public var currentConfig: SecretsConfig {
        config
    }

    public func start() {
        registerHotKeys()
    }

    public func updateConfig(_ newConfig: SecretsConfig) {
        let hotKeysChanged = newConfig.entries.map(\.shortcut) != config.entries.map(\.shortcut)
            || newConfig.entries.map(\.id) != config.entries.map(\.id)
        config = newConfig
        if hotKeysChanged {
            registerHotKeys()
        }
    }

    public func lockNow() {
        touchIDGate.invalidateGraceWindow()
    }

    public func handleActiveSpaceDidChange() {
        // Keep the management window open if the user intentionally switches spaces to grab a password.
    }

    // MARK: - Hotkeys

    private func registerHotKeys() {
        hotKeys.removeAll()
        for entry in config.entries {
            guard vault.hasSecret(for: entry.id),
                  let key = ShortcutConfig.parseKey(entry.shortcut.key) else {
                continue
            }
            let hk = HotKey(key: key, modifiers: entry.shortcut.modifierFlags)
            let entryID = entry.id
            hk.keyDownHandler = { [weak self] in
                Task { @MainActor in
                    self?.triggerSecret(id: entryID)
                }
            }
            hotKeys.append(hk)
        }
    }

    // MARK: - Trigger Flow

    public func triggerSecret(id: String) {
        guard !isTriggerInFlight else { return }

        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }
        guard let entry = config.entries.first(where: { $0.id == id }) else { return }

        // If no password has been saved for this slot yet, open the manager window directly to configure it.
        guard vault.hasSecret(for: entry.id) else {
            openManagerWindow(selectingID: entry.id, skipAuthIfEmptyVault: true)
            return
        }

        guard AXIsProcessTrusted() else {
            if !hasPromptedAccessibility {
                hasPromptedAccessibility = true
                promptAccessibilityPermission()
            } else {
                NSSound.beep()
            }
            return
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        let targetApp = (frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier) ? nil : frontmost

        isTriggerInFlight = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isTriggerInFlight = false }

            let authResult = await self.touchIDGate.authenticate(
                reason: "paste \"\(entry.label)\"",
                graceSeconds: self.config.touchIdGraceSeconds,
                allowPasswordFallback: self.config.allowPasswordFallback
            )

            switch authResult {
            case .failure(let error):
                if let authErr = error as? TouchIDAuthError, authErr.isCancellation {
                    return
                }
                self.showAlert(title: "Touch ID Authentication Failed", message: error.localizedDescription)

            case .success:
                do {
                    try self.vault.withDecryptedSecret(for: entry.id) { plaintextData in
                        self.deliverer.deliver(
                            secretUTF8: plaintextData,
                            mode: entry.delivery,
                            pressEnter: entry.pressEnter,
                            targetApp: targetApp
                        )
                    }
                } catch {
                    self.showAlert(title: "Could Not Decrypt \"\(entry.label)\"", message: error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Manage Secrets UI

    public func openManagerWindow(selectingID: String? = nil, skipAuthIfEmptyVault: Bool = false) {
        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }

        if let existing = managerWindow {
            existing.reload(config: config, selectingID: selectingID)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let vaultIsEmpty = vault.storedIDs().isEmpty
        if skipAuthIfEmptyVault && vaultIsEmpty {
            presentManagerWindow(selectingID: selectingID)
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            // Gate opening the manager window with Touch ID whenever any secret is already stored.
            if !vaultIsEmpty {
                let auth = await self.touchIDGate.authenticate(
                    reason: "manage saved passwords",
                    graceSeconds: self.config.touchIdGraceSeconds,
                    allowPasswordFallback: self.config.allowPasswordFallback
                )
                if case .failure(let error) = auth {
                    if let authErr = error as? TouchIDAuthError, authErr.isCancellation {
                        return
                    }
                    self.showAlert(title: "Authentication Failed", message: error.localizedDescription)
                    return
                }
            }
            self.presentManagerWindow(selectingID: selectingID)
        }
    }

    private func presentManagerWindow(selectingID: String?) {
        // Suspend global secret hotkeys while the manager window is open so recording F11/F12 doesn't trigger paste.
        hotKeys.removeAll()

        let window = SecretsManagerWindow(
            config: config,
            vault: vault,
            initialSelectionID: selectingID
        )
        window.onConfigChanged = { [weak self] updatedConfig in
            guard let self else { return }
            self.config = updatedConfig
            self.onPersistConfig?(updatedConfig)
        }
        window.onClosed = { [weak self] in
            guard let self else { return }
            self.managerWindow = nil
            self.registerHotKeys()
        }

        managerWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func promptAccessibilityPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Accessibility Permission Required"
        alert.informativeText = "SwiftToys needs Accessibility permission to paste passwords automatically. Enable SwiftToys in System Settings → Privacy & Security → Accessibility."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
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
