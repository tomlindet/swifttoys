import AppKit
import CoreGraphics
import Foundation
import HotKey

public enum TextExtractorSummary {
    public static func toastMessage(
        for extractedText: String,
        remainingQueued: Int = 0
    ) -> (symbol: String, message: String) {
        let trimmed = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = remainingQueued > 0 ? " · \(remainingQueued) queued…" : ""
        guard !trimmed.isEmpty else {
            return ("text.viewfinder", "No text detected\(suffix)")
        }
        let lines = trimmed.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let charCount = trimmed.count
        if lines.count > 1 {
            return ("doc.on.clipboard.fill", "Copied \(lines.count) lines (\(charCount) chars)\(suffix)")
        } else {
            return ("doc.on.clipboard.fill", "Copied \(charCount) chars\(suffix)")
        }
    }

    public static func inProgressMessage(activeCount: Int) -> String {
        if activeCount > 1 {
            return "Extracting text (\(activeCount) queued)…"
        }
        return "Extracting text…"
    }
}

/// Manages a FIFO queue of in-memory cropped OCR jobs (nothing is ever written to disk)
/// so users can extract multiple screen regions back-to-back without waiting.
@MainActor
public final class TextExtractionQueue {
    public typealias RecognizerFn = @Sendable (CGImage) async throws -> String

    private struct Job {
        let image: CGImage
    }

    private let recognizer: RecognizerFn
    private var pendingJobs: [Job] = []
    private var isWorkerRunning = false

    public private(set) var activeCount: Int = 0
    public var onActiveCountChanged: ((Int) -> Void)?
    public var onJobCompleted: ((Result<String, Error>, Int) -> Void)?

    public init(recognizer: @escaping RecognizerFn) {
        self.recognizer = recognizer
    }

    public func enqueue(_ image: CGImage) {
        pendingJobs.append(Job(image: image))
        activeCount += 1
        onActiveCountChanged?(activeCount)

        if !isWorkerRunning {
            startWorker()
        }
    }

    private func startWorker() {
        isWorkerRunning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.pendingJobs.isEmpty {
                let job = self.pendingJobs.removeFirst()
                let result: Result<String, Error>
                do {
                    let text = try await self.recognizer(job.image)
                    result = .success(text)
                } catch {
                    result = .failure(error)
                }
                self.activeCount = max(0, self.activeCount - 1)
                self.onActiveCountChanged?(self.activeCount)
                self.onJobCompleted?(result, self.activeCount)
            }
            self.isWorkerRunning = false
        }
    }
}

@MainActor
public final class TextExtractorTool {
    public var onRequestReloadConfig: (() -> TextExtractorConfig)?
    public var onActivityChanged: ((Int) -> Void)?
    public var onDidExtractText: ((String) -> Void)?

    private var config: TextExtractorConfig
    private var hotKey: HotKey?
    private let capturer = ScreenCapturer()
    private var queue: TextExtractionQueue!

    private var overlayWindow: OverlayWindow?
    private var previousApp: NSRunningApplication?
    private var isCapturing = false

    public var shortcutDisplayString: String? {
        config.shortcut?.validDisplayString
    }

    public var activeExtractionCount: Int {
        queue.activeCount
    }

    public init(config: TextExtractorConfig) {
        self.config = config
        self.queue = makeQueue(for: config)
    }

    public func start() {
        registerHotKey()
        // Lazily warm up Vision's Neural Engine pipeline in the background so first OCR is fast.
        let langs = config.languages
        let fast = config.fastMode
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            TextRecognizer.warmUp(languages: langs, fast: fast)
        }
    }

    public func updateConfig(_ newConfig: TextExtractorConfig) {
        let shortcutChanged = newConfig.shortcut != config.shortcut
        let ocrChanged = newConfig.languages != config.languages || newConfig.fastMode != config.fastMode
        config = newConfig
        if shortcutChanged {
            registerHotKey()
        }
        if ocrChanged && queue.activeCount == 0 {
            queue = makeQueue(for: config)
        }
    }

    public func handleActiveSpaceDidChange() {
        guard overlayWindow != nil else { return }
        closeOverlay(restorePreviousApp: false)
    }

    private func makeQueue(for cfg: TextExtractorConfig) -> TextExtractionQueue {
        let languages = cfg.languages
        let fast = cfg.fastMode
        let q = TextExtractionQueue { image in
            try await TextRecognizer.recognizeText(in: image, languages: languages, fast: fast)
        }
        q.onActiveCountChanged = { [weak self] count in
            self?.onActivityChanged?(count)
        }
        q.onJobCompleted = { [weak self] result, remaining in
            switch result {
            case .success(let extracted):
                let trimmed = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    TextRecognizer.copyTextToClipboard(trimmed)
                    self?.onDidExtractText?(trimmed)
                }
                let summary = TextExtractorSummary.toastMessage(for: trimmed, remainingQueued: remaining)
                HUDToastPresenter.shared.show(
                    symbol: summary.symbol,
                    message: summary.message,
                    isSpinning: remaining > 0,
                    duration: remaining > 0 ? nil : 1.45
                )
            case .failure:
                let suffix = remaining > 0 ? " · \(remaining) queued…" : ""
                HUDToastPresenter.shared.show(
                    symbol: "exclamationmark.triangle",
                    message: "OCR failed\(suffix)",
                    isSpinning: remaining > 0,
                    duration: remaining > 0 ? nil : 1.45
                )
            }
        }
        return q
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
                self?.triggerExtraction()
            }
        }
        hotKey = hk
    }

    // MARK: - Capture & Queued Instant OCR

    public func triggerExtraction() {
        guard !isCapturing else { return }
        if let existing = overlayWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        isCapturing = true
        if let fresh = onRequestReloadConfig?() {
            updateConfig(fresh)
        }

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
                HUDToastPresenter.shared.show(symbol: "exclamationmark.triangle", message: "Capture failed")
            }
        }
    }

    private func presentOverlay(with captured: CapturedScreen) {
        let window = OverlayWindow(screenFrame: captured.frame)
        let view = TextExtractorOverlayView(capturedScreen: captured, dimOpacity: config.dimOpacity)

        window.contentView = view
        window.onEscape = { [weak self] in
            self?.closeOverlay(restorePreviousApp: true)
        }
        view.onCancel = { [weak self] in
            self?.closeOverlay(restorePreviousApp: true)
        }
        view.onSelectRect = { [weak self] rect in
            self?.enqueueExtraction(captured: captured, rect: rect)
        }

        overlayWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    private func enqueueExtraction(captured: CapturedScreen, rect: CGRect) {
        // Dismiss overlay immediately so the user can keep working or queue another extract right away
        closeOverlay(restorePreviousApp: true)

        guard let cropped = TextRecognizer.cropForOCR(
            sourceImage: captured.image,
            displayPointSize: captured.frame.size,
            selectionRect: rect
        ) else {
            HUDToastPresenter.shared.show(symbol: "exclamationmark.triangle", message: "OCR failed")
            return
        }

        queue.enqueue(cropped)
        let count = queue.activeCount
        HUDToastPresenter.shared.show(
            symbol: "text.viewfinder",
            message: TextExtractorSummary.inProgressMessage(activeCount: count),
            isSpinning: true,
            duration: nil
        )
    }

    private func closeOverlay(restorePreviousApp: Bool) {
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        NSCursor.arrow.set()

        if restorePreviousApp, let prev = previousApp, !prev.isTerminated {
            prev.activate()
        }
        previousApp = nil
    }

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = "Enable SwiftToys in System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen SwiftToys."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
