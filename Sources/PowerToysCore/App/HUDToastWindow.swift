import AppKit
import Foundation

/// Lightweight, non-activating Liquid Glass HUD toast shown briefly (or persistently while a job runs)
/// near the bottom center of the active screen.
@MainActor
public final class HUDToastPresenter {
    public static let shared = HUDToastPresenter()

    private var activePanel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    private init() {}

    public func show(
        symbol: String,
        message: String,
        isSpinning: Bool = false,
        duration: TimeInterval? = 1.45
    ) {
        dismissWorkItem?.cancel()
        activePanel?.orderOut(nil)
        activePanel = nil

        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let textSize = (message as NSString).size(withAttributes: [.font: font])
        let pillWidth = max(148, min(440, ceil(textSize.width) + 58))
        let pillHeight: CGFloat = 38
        let pad: CGFloat = 18

        let screen = ScreenCapturer.activeScreen() ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(
            x: round(visible.midX - (pillWidth + pad * 2) / 2),
            y: round(visible.minY + 64 - pad),
            width: pillWidth + pad * 2,
            height: pillHeight + pad * 2
        )

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let rootView = NSView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = rootView

        let glass = LiquidGlassStyle.makeGlassView(
            frame: NSRect(x: pad, y: pad, width: pillWidth, height: pillHeight),
            cornerRadius: pillHeight / 2,
            interactive: false
        )
        let content = NSView(frame: glass.bounds)
        glass.contentView = content
        rootView.addSubview(glass)

        if isSpinning {
            let spinner = NSProgressIndicator(frame: NSRect(x: 14, y: (pillHeight - 15) / 2, width: 15, height: 15))
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.isIndeterminate = true
            spinner.startAnimation(nil)
            content.addSubview(spinner)
        } else {
            let iconView = NSImageView(frame: NSRect(x: 14, y: (pillHeight - 16) / 2, width: 16, height: 16))
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: message) {
                iconView.image = img.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
            }
            iconView.contentTintColor = .labelColor
            content.addSubview(iconView)
        }

        let label = NSTextField(labelWithString: message)
        label.font = font
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 36, y: (pillHeight - 18) / 2, width: pillWidth - 48, height: 18)
        content.addSubview(label)

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        activePanel = panel

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }

        if let duration {
            let work = DispatchWorkItem { [weak self, weak panel] in
                guard let panel else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.20
                    panel.animator().alphaValue = 0
                }, completionHandler: { [weak self, weak panel] in
                    Task { @MainActor in
                        panel?.orderOut(nil)
                        if self?.activePanel === panel {
                            self?.activePanel = nil
                        }
                    }
                })
            }
            dismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    public func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        activePanel?.orderOut(nil)
        activePanel = nil
    }
}
