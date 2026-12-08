import AppKit
import Foundation
import LocalAuthentication

public protocol BiometricAuthBackend: Sendable {
    func evaluate(reason: String, allowPasswordFallback: Bool) async -> Result<Void, Error>
}

public enum TouchIDAuthError: LocalizedError {
    case unavailable(String)
    case cancelled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let detail):
            return "Touch ID / authentication unavailable: \(detail)"
        case .cancelled:
            return "Authentication was cancelled."
        case .failed(let detail):
            return detail
        }
    }

    public var isCancellation: Bool {
        if case .cancelled = self { return true }
        return false
    }
}

public struct SystemTouchIDBackend: BiometricAuthBackend {
    public init() {}

    public func evaluate(reason: String, allowPasswordFallback: Bool) async -> Result<Void, Error> {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        let policy: LAPolicy = allowPasswordFallback
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometricsOrCompanion

        var canEvalError: NSError?
        guard context.canEvaluatePolicy(policy, error: &canEvalError) else {
            let msg = canEvalError?.localizedDescription ?? "Authentication is not configured on this Mac."
            return .failure(TouchIDAuthError.unavailable(msg))
        }

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .success(()))
                    return
                }
                if let laError = error as? LAError {
                    switch laError.code {
                    case .userCancel, .systemCancel, .appCancel:
                        continuation.resume(returning: .failure(TouchIDAuthError.cancelled))
                    default:
                        continuation.resume(returning: .failure(TouchIDAuthError.failed(laError.localizedDescription)))
                    }
                } else {
                    let msg = error?.localizedDescription ?? "Authentication failed."
                    continuation.resume(returning: .failure(TouchIDAuthError.failed(msg)))
                }
            }
        }
    }
}

/// Manages Touch ID authentication with an optional grace window that auto-clears when the screen locks.
@MainActor
public final class TouchIDGate {
    private let backend: BiometricAuthBackend
    private let nowProvider: () -> Date
    private var lastAuthenticatedAt: Date?
    private var observers: [NSObjectProtocol] = []

    public init(
        backend: BiometricAuthBackend = SystemTouchIDBackend(),
        nowProvider: @escaping () -> Date = { Date() },
        observeScreenLock: Bool = true
    ) {
        self.backend = backend
        self.nowProvider = nowProvider

        if observeScreenLock {
            let sleepObs = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.invalidateGraceWindow()
                }
            }
            let lockObs = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.invalidateGraceWindow()
                }
            }
            observers = [sleepObs, lockObs]
        }
    }

    deinit {
        for obs in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            DistributedNotificationCenter.default().removeObserver(obs)
        }
    }

    public func invalidateGraceWindow() {
        lastAuthenticatedAt = nil
    }

    public func isWithinGraceWindow(graceSeconds: Int) -> Bool {
        guard graceSeconds > 0, let last = lastAuthenticatedAt else { return false }
        let elapsed = nowProvider().timeIntervalSince(last)
        return elapsed >= 0 && elapsed < TimeInterval(graceSeconds)
    }

    public func authenticate(
        reason: String,
        graceSeconds: Int,
        allowPasswordFallback: Bool,
        forcePrompt: Bool = false
    ) async -> Result<Void, Error> {
        if !forcePrompt && isWithinGraceWindow(graceSeconds: graceSeconds) {
            return .success(())
        }

        let result = await backend.evaluate(reason: reason, allowPasswordFallback: allowPasswordFallback)
        if case .success = result {
            lastAuthenticatedAt = nowProvider()
        }
        return result
    }
}
