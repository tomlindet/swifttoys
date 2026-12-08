import AppKit
import Foundation
import HotKey
import IOKit.pwr_mgt

public enum AwakeMode: Equatable {
    case off
    case indefinite
    case timed(expiresAt: Date)

    public var isActive: Bool {
        if case .off = self { return false }
        return true
    }

    public func statusSummary(now: Date = Date()) -> String {
        switch self {
        case .off:
            return "Off"
        case .indefinite:
            return "Indefinitely"
        case .timed(let expiresAt):
            let remaining = max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
            if remaining == 0 {
                return "Off"
            }
            let totalMinutes = max(1, Int(ceil(Double(remaining) / 60.0)))
            let hours = totalMinutes / 60
            let mins = totalMinutes % 60
            if hours > 0 && mins > 0 {
                return "\(hours)h \(mins)m left"
            } else if hours > 0 {
                return "\(hours)h left"
            } else {
                return "\(mins)m left"
            }
        }
    }
}

public protocol PowerAssertionBackend: AnyObject {
    @discardableResult
    func acquire(keepDisplayAwake: Bool, reason: String) -> Bool
    func release()
}

public final class SystemPowerAssertionBackend: PowerAssertionBackend {
    private var assertionID: IOPMAssertionID = 0
    private var isHolding = false

    public init() {}

    deinit {
        release()
    }

    @discardableResult
    public func acquire(keepDisplayAwake: Bool, reason: String) -> Bool {
        release()
        let assertionType: String = keepDisplayAwake
            ? (kIOPMAssertionTypePreventUserIdleDisplaySleep as String)
            : (kIOPMAssertionTypePreventUserIdleSystemSleep as String)

        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            assertionType as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &newID
        )
        if result == kIOReturnSuccess {
            assertionID = newID
            isHolding = true
            return true
        }
        return false
    }

    public func release() {
        guard isHolding else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isHolding = false
    }
}

@MainActor
public final class AwakeTool {
    public var onRequestReloadConfig: (() -> AwakeConfig)?
    public var onStateChanged: ((AwakeMode) -> Void)?

    private var config: AwakeConfig
    private let backend: PowerAssertionBackend
    private let nowProvider: () -> Date
    private var hotKey: HotKey?
    private var expiryTimer: Timer?

    public private(set) var mode: AwakeMode = .off

    public var isActive: Bool {
        mode.isActive
    }

    public var shortcutDisplayString: String? {
        config.shortcut?.validDisplayString
    }

    public init(
        config: AwakeConfig,
        backend: PowerAssertionBackend = SystemPowerAssertionBackend(),
        nowProvider: @escaping () -> Date = { Date() }
    ) {
        self.config = config
        self.backend = backend
        self.nowProvider = nowProvider
    }

    public func start() {
        registerHotKey()
    }

    public func updateConfig(_ newConfig: AwakeConfig) {
        let shortcutChanged = newConfig.shortcut != config.shortcut
        let displayModeChanged = newConfig.keepDisplayAwake != config.keepDisplayAwake
        config = newConfig
        if shortcutChanged {
            registerHotKey()
        }
        if displayModeChanged && isActive {
            _ = backend.acquire(keepDisplayAwake: config.keepDisplayAwake, reason: "SwiftToys Awake")
        }
    }

    // MARK: - Hotkey

    private func registerHotKey() {
        hotKey = nil
        guard let shortcut = config.shortcut,
              let key = ShortcutConfig.parseKey(shortcut.key) else {
            return
        }
        let hk = HotKey(key: key, modifiers: shortcut.modifierFlags)
        hk.keyDownHandler = { [weak self] in
            Task { @MainActor in
                self?.toggleDefault(showToast: true)
            }
        }
        hotKey = hk
    }

    // MARK: - Controls

    public func activateIndefinitely(showToast: Bool = false) {
        cancelTimer()
        guard backend.acquire(keepDisplayAwake: config.keepDisplayAwake, reason: "SwiftToys Awake (Indefinite)") else {
            return
        }
        mode = .indefinite
        onStateChanged?(mode)
        if showToast {
            HUDToastPresenter.shared.show(symbol: "cup.and.saucer.fill", message: "Awake indefinitely")
        }
    }

    public func activate(forMinutes minutes: Int, showToast: Bool = false) {
        guard minutes > 0 else {
            activateIndefinitely(showToast: showToast)
            return
        }
        cancelTimer()
        let duration = TimeInterval(minutes * 60)
        let expiresAt = nowProvider().addingTimeInterval(duration)
        guard backend.acquire(keepDisplayAwake: config.keepDisplayAwake, reason: "SwiftToys Awake (\(minutes)m)") else {
            return
        }
        mode = .timed(expiresAt: expiresAt)
        scheduleExpiryTimer(delay: duration)
        onStateChanged?(mode)

        if showToast {
            let label = minutes >= 60 && minutes % 60 == 0
                ? "\(minutes / 60)h"
                : "\(minutes)m"
            HUDToastPresenter.shared.show(symbol: "cup.and.saucer.fill", message: "Awake for \(label)")
        }
    }

    public func deactivate(showToast: Bool = false) {
        cancelTimer()
        let wasActive = isActive
        backend.release()
        mode = .off
        if wasActive {
            onStateChanged?(mode)
            if showToast {
                HUDToastPresenter.shared.show(symbol: "moon.zzz.fill", message: "Awake off")
            }
        }
    }

    public func toggleDefault(showToast: Bool = false) {
        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }
        if isActive {
            deactivate(showToast: showToast)
        } else if config.defaultDurationMinutes > 0 {
            activate(forMinutes: config.defaultDurationMinutes, showToast: showToast)
        } else {
            activateIndefinitely(showToast: showToast)
        }
    }

    public func checkExpiration() {
        if case .timed(let expiresAt) = mode, nowProvider() >= expiresAt {
            deactivate(showToast: false)
        }
    }

    private func scheduleExpiryTimer(delay: TimeInterval) {
        let timer = Timer.scheduledTimer(withTimeInterval: max(1.0, delay), repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.deactivate(showToast: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func cancelTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }
}
