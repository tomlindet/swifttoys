import AppKit
import Foundation

public final class OverlayWindow: NSPanel {
    public var onEscape: (() -> Void)?
    public var onSave: (() -> Void)?
    public var onCopy: (() -> Void)?
    public var onPin: (() -> Void)?
    public var onOCR: (() -> Void)?
    public var onUndo: (() -> Bool)?
    public var onRedo: (() -> Bool)?
    public var onKeyDown: ((NSEvent) -> Bool)?
    public var onFlagsChanged: ((NSEvent) -> Void)?

    public init(screenFrame: NSRect) {
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = true
        self.backgroundColor = .clear
        self.hasShadow = false
        self.animationBehavior = .none
        self.level = .screenSaver
        self.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovable = false
        self.isFloatingPanel = true
        self.hidesOnDeactivate = false
        self.acceptsMouseMovedEvents = true
        self.setFrame(screenFrame, display: true)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    public override func flagsChanged(with event: NSEvent) {
        onFlagsChanged?(event)
        super.flagsChanged(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return true
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        if mods == .command {
            switch chars {
            case "s":
                onSave?()
                return true
            case "c":
                onCopy?()
                return true
            case "p":
                onPin?()
                return true
            case "o":
                onOCR?()
                return true
            case "z":
                if onUndo?() == true {
                    return true
                }
                if let textView = firstResponder as? NSTextView {
                    textView.undoManager?.undo()
                    return true
                }
                return true
            case "a":
                if let textView = firstResponder as? NSTextView {
                    textView.selectAll(nil)
                    return true
                }
            case "x":
                if let textView = firstResponder as? NSTextView {
                    textView.cut(nil)
                    return true
                }
            case "v":
                if let textView = firstResponder as? NSTextView {
                    textView.paste(nil)
                    return true
                }
            default:
                break
            }
        } else if mods == [.command, .shift] && chars == "z" {
            if onRedo?() == true {
                return true
            }
            if let textView = firstResponder as? NSTextView {
                textView.undoManager?.redo()
                return true
            }
            return true
        }

        return super.performKeyEquivalent(with: event)
    }
}
