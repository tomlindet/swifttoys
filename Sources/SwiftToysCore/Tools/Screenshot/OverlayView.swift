import AppKit
import CoreGraphics
import Foundation

final class InlineAnnotationTextView: NSTextView {
    var onEscapePressed: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscapePressed?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }
}

public final class OverlayView: NSView, NSTextViewDelegate {
    private enum DragMode {
        case none
        case creatingSelection(anchor: CGPoint)
        case movingSelection(initialRect: CGRect, startPoint: CGPoint)
        case resizingSelection(handle: ResizeHandle, initialRect: CGRect, startPoint: CGPoint)
        case movingText(index: Int, initialRect: CGRect, startPoint: CGPoint, snapshot: [Annotation], didMove: Bool)
        case resizingText(index: Int, handle: ResizeHandle, initialRect: CGRect, startPoint: CGPoint, snapshot: [Annotation], didResize: Bool)
        case resizingActiveText(handle: ResizeHandle, initialRect: CGRect, startPoint: CGPoint)
        case drawing(tool: DrawingTool, startPoint: CGPoint)
    }

    public let capturedScreen: CapturedScreen
    public let config: ScreenshotConfig

    public var onRequestClose: (() -> Void)?
    public var onRequestSave: ((CGRect, [Annotation]) -> Void)?
    public var onRequestCopy: ((CGRect, [Annotation]) -> Void)?
    public var onRequestPin: ((CGRect, [Annotation]) -> Void)?
    public var onRequestOCR: ((CGRect, [Annotation]) -> Void)?

    private(set) public var selectionRect: CGRect?
    private(set) public var activeTool: DrawingTool?
    private(set) public var activeColorName: AnnotationColorName
    private(set) public var annotations: [Annotation] = []

    private var currentStrokeWidth: CGFloat
    private var currentPixelateBlockSize: CGFloat
    private var scrollDeltaAccumulator: CGFloat = 0

    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private var inProgressAnnotation: Annotation?
    private var dragMode: DragMode = .none
    private var showDimensionsBadge: Bool = false

    private var hoveredTextIndex: Int?

    // Transient HUD pill (e.g. "Stroke: 5 px" or "No text detected")
    private var hudMessage: String?
    private var hudDismissWorkItem: DispatchWorkItem?

    // Hold-Command shortcut peek pill
    private let shortcutPeekPill = ShortcutPeekPillView()
    private var commandPeekWorkItem: DispatchWorkItem?

    // Active inline text editing state
    private var activeTextView: InlineAnnotationTextView?
    private var activeTextOrigin: CGPoint = .zero
    private var activeTextMaxWidth: CGFloat = 200
    private var activeTextFontSize: CGFloat = 12.0
    private var activeTextHasCustomBox: Bool = false
    private var editingPreviousSnapshot: [Annotation]?

    private let toolbarView: ToolbarView
    private var trackingArea: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    private var sourceBackdrop: SourceBackdrop {
        SourceBackdrop(image: capturedScreen.image, displayPointSize: capturedScreen.frame.size)
    }

    public init(capturedScreen: CapturedScreen, config: ScreenshotConfig) {
        self.capturedScreen = capturedScreen
        self.config = config
        self.activeColorName = config.defaultColor
        self.currentStrokeWidth = config.strokeWidth
        self.currentPixelateBlockSize = config.pixelateBlockSize
        self.activeTextFontSize = config.fontSize
        self.toolbarView = ToolbarView(config: config, selectedColor: config.defaultColor)

        let frame = NSRect(origin: .zero, size: capturedScreen.frame.size)
        super.init(frame: frame)

        self.wantsLayer = true

        toolbarView.isHidden = true
        toolbarView.onSelectTool = { [weak self] tool in
            self?.selectTool(tool)
        }
        toolbarView.onSelectColor = { [weak self] colorName in
            self?.selectColor(colorName)
        }
        addSubview(toolbarView)

        shortcutPeekPill.isHidden = true
        shortcutPeekPill.alphaValue = 0
        addSubview(shortcutPeekPill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateCursor(for: currentMousePointInView())
    }

    /// Route clicks on the resize handles of the active text box back to OverlayView
    /// so the user can resize the box even while actively typing inside it.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        if let textView = activeTextView {
            if SelectionGeometry.hitTestHandle(at: localPoint, for: textView.frame, tolerance: 6.0) != nil {
                return self
            }
        }
        return super.hitTest(point)
    }

    // MARK: - Tool, Color & HUD State

    private var currentNSColor: NSColor {
        config.colors.nsColor(for: activeColorName)
    }

    private var canInteractWithTextBoxes: Bool {
        activeTool == nil || activeTool == .text
    }

    private func selectTool(_ tool: DrawingTool?) {
        commitActiveTextIfNeeded()
        activeTool = tool
        toolbarView.setSelectedTool(tool)
        hoveredTextIndex = nil
        scrollDeltaAccumulator = 0
        updateHoverAndCursor(for: currentMousePointInView())
        needsDisplay = true
    }

    private func toggleTool(_ tool: DrawingTool) {
        if activeTool == tool {
            selectTool(nil)
        } else {
            selectTool(tool)
        }
    }

    private func selectColor(_ colorName: AnnotationColorName) {
        activeColorName = colorName
        toolbarView.setSelectedColor(colorName)
        if let textView = activeTextView {
            let color = currentNSColor
            textView.textColor = color
            textView.insertionPointColor = color
            var typing = textView.typingAttributes
            typing[.foregroundColor] = color
            textView.typingAttributes = typing
        }
    }

    private func pushUndoSnapshot(_ snapshot: [Annotation]) {
        undoStack.append(snapshot)
        redoStack.removeAll()
    }

    public func showTransientHUD(_ message: String, duration: TimeInterval = 0.95) {
        hudDismissWorkItem?.cancel()
        hudMessage = message
        needsDisplay = true

        let work = DispatchWorkItem { [weak self] in
            self?.hudMessage = nil
            self?.needsDisplay = true
        }
        hudDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    // MARK: - Hold ⌘ Shortcut Peek

    public func handleFlagsChanged(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command, selectionRect != nil, !toolbarView.isHidden else {
            hideCommandPeek()
            return
        }

        // Already visible or scheduled
        if !shortcutPeekPill.isHidden || commandPeekWorkItem != nil {
            return
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.commandPeekWorkItem = nil
            guard self.selectionRect != nil, !self.toolbarView.isHidden else { return }
            self.positionCommandPeekPill()
            self.shortcutPeekPill.alphaValue = 0
            self.shortcutPeekPill.isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                self.shortcutPeekPill.animator().alphaValue = 1.0
            }
        }
        commandPeekWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func hideCommandPeek() {
        commandPeekWorkItem?.cancel()
        commandPeekWorkItem = nil
        if !shortcutPeekPill.isHidden {
            shortcutPeekPill.isHidden = true
            shortcutPeekPill.alphaValue = 0
        }
    }

    private func positionCommandPeekPill() {
        let size = shortcutPeekPill.fittingSize
        let margin: CGFloat = 6
        let screenMargin: CGFloat = 8
        let anchor = toolbarView.frame

        let preferredX = anchor.midX - size.width / 2
        let clampedX = max(bounds.minX + screenMargin, min(preferredX, bounds.maxX - size.width - screenMargin))

        let belowY = anchor.maxY + margin
        let aboveY = anchor.minY - size.height - margin
        let chosenY: CGFloat
        if belowY + size.height + screenMargin <= bounds.maxY {
            chosenY = belowY
        } else {
            chosenY = max(bounds.minY + screenMargin, aboveY)
        }

        shortcutPeekPill.frame = CGRect(x: round(clampedX), y: round(chosenY), width: size.width, height: size.height)
    }

    // MARK: - Keyboard Actions (called from OverlayWindow)

    /// Exact 4-step Esc hierarchy:
    /// 1. Typing in a text box -> commit & exit text editing
    /// 2. Tool selected -> deselect tool
    /// 3. Selection active (no tool) -> cancel selection & clear annotations -> back to full grey
    /// 4. Full grey (no selection) -> close overlay
    public func handleEscape() {
        hideCommandPeek()
        if activeTextView != nil {
            commitActiveTextIfNeeded()
            updateHoverAndCursor(for: currentMousePointInView())
            return
        }

        if activeTool != nil {
            selectTool(nil)
            return
        }

        if selectionRect != nil {
            selectionRect = nil
            annotations.removeAll()
            undoStack.removeAll()
            redoStack.removeAll()
            inProgressAnnotation = nil
            hoveredTextIndex = nil
            dragMode = .none
            showDimensionsBadge = false
            hudMessage = nil
            toolbarView.isHidden = true
            toolbarView.setSelectedTool(nil)
            updateHoverAndCursor(for: currentMousePointInView())
            needsDisplay = true
            return
        }

        onRequestClose?()
    }

    /// Returns true if undo was handled by the canvas, false if active text editor should handle it.
    public func handleUndo() -> Bool {
        if activeTextView != nil {
            return false
        }
        if let previous = undoStack.popLast() {
            redoStack.append(annotations)
            annotations = previous
            hoveredTextIndex = nil
            needsDisplay = true
            return true
        }
        guard !annotations.isEmpty else { return true }
        redoStack.append(annotations)
        annotations.removeLast()
        hoveredTextIndex = nil
        needsDisplay = true
        return true
    }

    /// Returns true if redo was handled by the canvas, false if active text editor should handle it.
    public func handleRedo() -> Bool {
        if activeTextView != nil {
            return false
        }
        guard let next = redoStack.popLast() else { return true }
        undoStack.append(annotations)
        annotations = next
        hoveredTextIndex = nil
        needsDisplay = true
        return true
    }

    public func handleSave() {
        hideCommandPeek()
        commitActiveTextIfNeeded()
        guard let rect = selectionRect, rect.width >= 1, rect.height >= 1 else { return }
        onRequestSave?(rect, annotations)
    }

    public func handleCopy() {
        hideCommandPeek()
        commitActiveTextIfNeeded()
        guard let rect = selectionRect, rect.width >= 1, rect.height >= 1 else { return }
        onRequestCopy?(rect, annotations)
    }

    public func handlePin() {
        hideCommandPeek()
        commitActiveTextIfNeeded()
        guard let rect = selectionRect, rect.width >= 1, rect.height >= 1 else { return }
        onRequestPin?(rect, annotations)
    }

    public func handleOCR() {
        hideCommandPeek()
        commitActiveTextIfNeeded()
        guard let rect = selectionRect, rect.width >= 1, rect.height >= 1 else { return }
        onRequestOCR?(rect, annotations)
    }

    /// Handles non-command keyboard shortcuts when not typing in a text box:
    /// - Single-key tool toggles: P, A, L, R, B, T
    /// - Single-key OCR: O
    /// - Physical key 1-4 (works on both AZERTY & QWERTY): color swatches
    /// - Arrow keys: 1pt nudge (Shift + Arrow: 1pt resize)
    public func handleKeyDown(_ event: NSEvent) -> Bool {
        guard activeTextView == nil, let rect = selectionRect else { return false }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Arrow-key 1pt nudging (plain) & 1pt resizing (Shift)
        if mods.isEmpty || mods == .shift {
            let isResize = (mods == .shift)
            switch event.keyCode {
            case 123: // Left
                applyArrowAdjustment(dx: -1, dy: 0, resize: isResize, to: rect)
                return true
            case 124: // Right
                applyArrowAdjustment(dx: 1, dy: 0, resize: isResize, to: rect)
                return true
            case 125: // Down
                applyArrowAdjustment(dx: 0, dy: 1, resize: isResize, to: rect)
                return true
            case 126: // Up
                applyArrowAdjustment(dx: 0, dy: -1, resize: isResize, to: rect)
                return true
            default:
                break
            }
        }

        // Ignore shortcuts if Cmd/Opt/Ctrl are held
        guard mods.isDisjoint(with: [.command, .option, .control]) else { return false }

        // Physical number row 1-4 (works cleanly on French AZERTY with or without Shift) + numpad 1-4
        switch event.keyCode {
        case 18, 83: // 1
            selectColor(.red)
            return true
        case 19, 84: // 2
            selectColor(.green)
            return true
        case 20, 85: // 3
            selectColor(.blue)
            return true
        case 21, 86: // 4
            selectColor(.black)
            return true
        default:
            break
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "p":
            toggleTool(.pen)
            return true
        case "a":
            toggleTool(.arrow)
            return true
        case "l":
            toggleTool(.line)
            return true
        case "r":
            toggleTool(.rectangle)
            return true
        case "b":
            toggleTool(.pixelate)
            return true
        case "t":
            toggleTool(.text)
            return true
        case "o":
            handleOCR()
            return true
        default:
            return false
        }
    }

    private func applyArrowAdjustment(dx: CGFloat, dy: CGFloat, resize: Bool, to rect: CGRect) {
        let updated: CGRect
        if resize {
            let handle: ResizeHandle = (dx != 0) ? .right : .bottom
            updated = SelectionGeometry.resizedRect(
                rect,
                handle: handle,
                delta: CGPoint(x: dx, y: dy),
                clampedTo: bounds
            )
        } else {
            updated = SelectionGeometry.movedRect(
                rect,
                delta: CGPoint(x: dx, y: dy),
                clampedTo: bounds
            )
        }
        selectionRect = updated
        if !toolbarView.isHidden {
            positionAndShowToolbar(for: updated)
        }
        let pixelW = Int((updated.width * capturedScreen.scaleFactor).rounded())
        let pixelH = Int((updated.height * capturedScreen.scaleFactor).rounded())
        showTransientHUD("\(pixelW) × \(pixelH)", duration: 0.7)
        needsDisplay = true
    }

    // MARK: - Scroll Wheel (Live Stroke Width / Pixelate Size)

    public override func scrollWheel(with event: NSEvent) {
        guard activeTextView == nil,
              selectionRect != nil,
              let tool = activeTool else {
            super.scrollWheel(with: event)
            return
        }

        let deltaY = event.scrollingDeltaY
        guard abs(deltaY) > 0.01 else { return }

        let stepDelta: CGFloat
        if event.hasPreciseScrollingDeltas {
            scrollDeltaAccumulator += deltaY
            let threshold: CGFloat = 10.0
            guard abs(scrollDeltaAccumulator) >= threshold else { return }
            stepDelta = scrollDeltaAccumulator > 0 ? 1.0 : -1.0
            scrollDeltaAccumulator = 0
        } else {
            stepDelta = deltaY > 0 ? 1.0 : -1.0
        }

        switch tool {
        case .pen, .arrow, .line, .rectangle:
            let updated = min(max(currentStrokeWidth + stepDelta, 1.0), 24.0)
            if updated != currentStrokeWidth {
                currentStrokeWidth = updated
                showTransientHUD("Stroke: \(Int(updated)) px")
            }
        case .pixelate:
            let updated = min(max(currentPixelateBlockSize + stepDelta * 2.0, 4.0), 36.0)
            if updated != currentPixelateBlockSize {
                currentPixelateBlockSize = updated
                showTransientHUD("Pixelate: \(Int(updated)) px")
            }
        case .text:
            break
        }
    }

    // MARK: - Text Annotation Hit Testing

    private func textRect(at index: Int) -> CGRect? {
        guard index >= 0, index < annotations.count else { return nil }
        if case let .text(rect, _, _, _, _) = annotations[index] {
            return rect
        }
        return nil
    }

    /// Finds the topmost committed text box whose resize handle or body contains `point`.
    private func hitTestCommittedText(at point: CGPoint) -> (index: Int, handle: ResizeHandle?)? {
        for idx in annotations.indices.reversed() {
            guard case let .text(rect, _, _, _, _) = annotations[idx] else { continue }
            if let handle = SelectionGeometry.hitTestHandle(at: point, for: rect, tolerance: 6.0) {
                return (idx, handle)
            }
            if rect.contains(point) {
                return (idx, nil)
            }
        }
        return nil
    }

    // MARK: - Mouse Events

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateHoverAndCursor(for: point)
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        // Never intercept clicks that belong to the floating toolbar
        if !toolbarView.isHidden && toolbarView.frame.contains(point) {
            return
        }

        // Case 0: Active inline text box handle resize
        if let textView = activeTextView {
            if let handle = SelectionGeometry.hitTestHandle(at: point, for: textView.frame, tolerance: 6.0) {
                dragMode = .resizingActiveText(handle: handle, initialRect: textView.frame, startPoint: point)
                cursor(for: handle).set()
                return
            }
            if textView.frame.contains(point) {
                return
            }
            commitActiveTextIfNeeded()
        }

        // Case 1: No selection yet -> start creating one
        guard let rect = selectionRect else {
            dragMode = .creatingSelection(anchor: point)
            selectionRect = CGRect(origin: point, size: .zero)
            showDimensionsBadge = true
            toolbarView.isHidden = true
            needsDisplay = true
            return
        }

        // Case 2: Hoverable/interactive text boxes (when no tool selected OR text tool active)
        if canInteractWithTextBoxes, let hit = hitTestCommittedText(at: point) {
            if event.clickCount == 2, hit.handle == nil {
                reopenTextAnnotationForEditing(at: hit.index, within: rect)
                return
            }
            guard let initialRect = textRect(at: hit.index) else { return }
            let snapshot = annotations
            hoveredTextIndex = hit.index
            if let handle = hit.handle {
                dragMode = .resizingText(
                    index: hit.index,
                    handle: handle,
                    initialRect: initialRect,
                    startPoint: point,
                    snapshot: snapshot,
                    didResize: false
                )
                cursor(for: handle).set()
            } else {
                dragMode = .movingText(
                    index: hit.index,
                    initialRect: initialRect,
                    startPoint: point,
                    snapshot: snapshot,
                    didMove: false
                )
                NSCursor.closedHand.set()
            }
            needsDisplay = true
            return
        }

        // Case 3: No drawing tool selected -> resize handle or move selection
        guard let tool = activeTool else {
            if let handle = SelectionGeometry.hitTestHandle(at: point, for: rect) {
                hideCommandPeek()
                dragMode = .resizingSelection(handle: handle, initialRect: rect, startPoint: point)
                showDimensionsBadge = true
                toolbarView.isHidden = true
                needsDisplay = true
                return
            }
            if rect.contains(point) {
                hideCommandPeek()
                dragMode = .movingSelection(initialRect: rect, startPoint: point)
                NSCursor.closedHand.set()
                showDimensionsBadge = true
                toolbarView.isHidden = true
                needsDisplay = true
                return
            }
            return
        }

        // Case 4: Drawing tool active inside selection
        guard rect.contains(point) else { return }

        switch tool {
        case .pen:
            dragMode = .drawing(tool: .pen, startPoint: point)
            inProgressAnnotation = .pen(
                points: [point],
                color: currentNSColor,
                lineWidth: currentStrokeWidth
            )
            needsDisplay = true

        case .line:
            dragMode = .drawing(tool: .line, startPoint: point)
            inProgressAnnotation = .line(
                start: point,
                end: point,
                color: currentNSColor,
                lineWidth: currentStrokeWidth
            )
            needsDisplay = true

        case .arrow:
            dragMode = .drawing(tool: .arrow, startPoint: point)
            inProgressAnnotation = .arrow(
                start: point,
                end: point,
                color: currentNSColor,
                lineWidth: currentStrokeWidth
            )
            needsDisplay = true

        case .rectangle:
            dragMode = .drawing(tool: .rectangle, startPoint: point)
            inProgressAnnotation = .rectangle(
                rect: CGRect(origin: point, size: .zero),
                color: currentNSColor,
                lineWidth: currentStrokeWidth
            )
            needsDisplay = true

        case .pixelate:
            dragMode = .drawing(tool: .pixelate, startPoint: point)
            inProgressAnnotation = .pixelate(
                rect: CGRect(origin: point, size: .zero),
                blockSize: currentPixelateBlockSize
            )
            needsDisplay = true

        case .text:
            beginNewTextAnnotation(at: point, within: rect)
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let shiftHeld = event.modifierFlags.contains(.shift)

        switch dragMode {
        case .none:
            return

        case let .creatingSelection(anchor):
            selectionRect = SelectionGeometry.normalizedRect(from: anchor, to: point, clampedTo: bounds)
            needsDisplay = true

        case let .movingSelection(initialRect, startPoint):
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            selectionRect = SelectionGeometry.movedRect(initialRect, delta: delta, clampedTo: bounds)
            needsDisplay = true

        case let .resizingSelection(handle, initialRect, startPoint):
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            selectionRect = SelectionGeometry.resizedRect(initialRect, handle: handle, delta: delta, clampedTo: bounds)
            needsDisplay = true

        case let .movingText(index, initialRect, startPoint, snapshot, _):
            guard let selRect = selectionRect,
                  index < annotations.count,
                  case let .text(_, content, color, fontName, fontSize) = annotations[index] else { return }
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            let moved = SelectionGeometry.movedRect(initialRect, delta: delta, clampedTo: selRect)
            annotations[index] = .text(
                rect: moved,
                content: content,
                color: color,
                fontName: fontName,
                fontSize: fontSize
            )
            dragMode = .movingText(
                index: index,
                initialRect: initialRect,
                startPoint: startPoint,
                snapshot: snapshot,
                didMove: true
            )
            NSCursor.closedHand.set()
            needsDisplay = true

        case let .resizingText(index, handle, initialRect, startPoint, snapshot, _):
            guard let selRect = selectionRect,
                  index < annotations.count,
                  case let .text(_, content, color, fontName, _) = annotations[index] else { return }
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            let resized = SelectionGeometry.resizedRect(
                initialRect,
                handle: handle,
                delta: delta,
                clampedTo: selRect,
                minWidth: TextLayout.minBoxWidth,
                minHeight: TextLayout.minBoxHeight
            )
            let fittedSize = TextLayout.fitFontSize(
                for: content,
                in: resized.size,
                fontName: fontName,
                fallback: config.fontSize
            )
            annotations[index] = .text(
                rect: resized,
                content: content,
                color: color,
                fontName: fontName,
                fontSize: fittedSize
            )
            dragMode = .resizingText(
                index: index,
                handle: handle,
                initialRect: initialRect,
                startPoint: startPoint,
                snapshot: snapshot,
                didResize: true
            )
            needsDisplay = true

        case let .resizingActiveText(handle, initialRect, startPoint):
            guard let selRect = selectionRect,
                  let textView = activeTextView else { return }
            let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
            let resized = SelectionGeometry.resizedRect(
                initialRect,
                handle: handle,
                delta: delta,
                clampedTo: selRect,
                minWidth: TextLayout.minBoxWidth,
                minHeight: TextLayout.minBoxHeight
            )
            activeTextHasCustomBox = true
            activeTextOrigin = resized.origin
            activeTextMaxWidth = resized.width
            textView.frame = resized
            textView.minSize = resized.size
            textView.maxSize = resized.size
            textView.textContainer?.containerSize = CGSize(width: resized.width, height: .greatestFiniteMagnitude)

            let fitted = TextLayout.fitFontSize(
                for: textView.string,
                in: resized.size,
                fontName: config.fontName,
                fallback: config.fontSize
            )
            applyFontSize(fitted, to: textView)
            needsDisplay = true

        case let .drawing(tool, startPoint):
            guard let rect = selectionRect else { return }
            let clamped = CGPoint(
                x: max(rect.minX, min(point.x, rect.maxX)),
                y: max(rect.minY, min(point.y, rect.maxY))
            )
            switch tool {
            case .pen:
                if case .pen(var pts, let color, let lw) = inProgressAnnotation {
                    if let last = pts.last, hypot(clamped.x - last.x, clamped.y - last.y) >= 1.5 {
                        pts.append(clamped)
                        inProgressAnnotation = .pen(points: pts, color: color, lineWidth: lw)
                    }
                }
            case .line:
                let rawEnd = shiftHeld ? AnnotationGeometry.snappedEndPoint(from: startPoint, to: clamped) : clamped
                let end = CGPoint(
                    x: max(rect.minX, min(rawEnd.x, rect.maxX)),
                    y: max(rect.minY, min(rawEnd.y, rect.maxY))
                )
                inProgressAnnotation = .line(
                    start: startPoint,
                    end: end,
                    color: currentNSColor,
                    lineWidth: currentStrokeWidth
                )
            case .arrow:
                let rawEnd = shiftHeld ? AnnotationGeometry.snappedEndPoint(from: startPoint, to: clamped) : clamped
                let end = CGPoint(
                    x: max(rect.minX, min(rawEnd.x, rect.maxX)),
                    y: max(rect.minY, min(rawEnd.y, rect.maxY))
                )
                inProgressAnnotation = .arrow(
                    start: startPoint,
                    end: end,
                    color: currentNSColor,
                    lineWidth: currentStrokeWidth
                )
            case .rectangle:
                let shapeRect = AnnotationGeometry.dragRect(from: startPoint, to: clamped, square: shiftHeld, clampedTo: rect)
                inProgressAnnotation = .rectangle(
                    rect: shapeRect,
                    color: currentNSColor,
                    lineWidth: currentStrokeWidth
                )
            case .pixelate:
                let blurRect = AnnotationGeometry.dragRect(from: startPoint, to: clamped, square: shiftHeld, clampedTo: rect)
                inProgressAnnotation = .pixelate(
                    rect: blurRect,
                    blockSize: currentPixelateBlockSize
                )
            case .text:
                break
            }
            needsDisplay = true
        }
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)

        switch dragMode {
        case .none:
            return

        case .creatingSelection:
            dragMode = .none
            showDimensionsBadge = false
            if let rect = selectionRect, rect.width >= 4, rect.height >= 4 {
                activeTool = nil
                toolbarView.setSelectedTool(nil)
                positionAndShowToolbar(for: rect)
            } else {
                selectionRect = nil
                toolbarView.isHidden = true
            }
            updateHoverAndCursor(for: point)
            needsDisplay = true

        case .movingSelection, .resizingSelection:
            dragMode = .none
            showDimensionsBadge = false
            if let rect = selectionRect {
                positionAndShowToolbar(for: rect)
            }
            updateHoverAndCursor(for: point)
            needsDisplay = true

        case let .movingText(_, _, _, snapshot, didMove):
            dragMode = .none
            if didMove {
                pushUndoSnapshot(snapshot)
            }
            updateHoverAndCursor(for: point)
            needsDisplay = true

        case let .resizingText(_, _, _, _, snapshot, didResize):
            dragMode = .none
            if didResize {
                pushUndoSnapshot(snapshot)
            }
            updateHoverAndCursor(for: point)
            needsDisplay = true

        case .resizingActiveText:
            dragMode = .none
            if let textView = activeTextView {
                window?.makeFirstResponder(textView)
            }
            updateHoverAndCursor(for: point)
            needsDisplay = true

        case .drawing:
            dragMode = .none
            if let finished = inProgressAnnotation {
                switch finished {
                case .pen(let pts, _, _):
                    if !pts.isEmpty {
                        pushUndoSnapshot(annotations)
                        annotations.append(finished)
                    }
                case .line(let s, let e, _, _), .arrow(let s, let e, _, _):
                    if hypot(e.x - s.x, e.y - s.y) >= 2.0 {
                        pushUndoSnapshot(annotations)
                        annotations.append(finished)
                    }
                case .rectangle(let r, _, _), .pixelate(let r, _):
                    if r.width >= 3.0 && r.height >= 3.0 {
                        pushUndoSnapshot(annotations)
                        annotations.append(finished)
                    }
                case .text:
                    break
                }
            }
            inProgressAnnotation = nil
            needsDisplay = true
        }
    }

    // MARK: - Inline Text Input

    private func beginNewTextAnnotation(at point: CGPoint, within selection: CGRect) {
        commitActiveTextIfNeeded()

        let font = TextLayout.resolveFont(name: config.fontName, size: config.fontSize)
        let minHeight = max(TextLayout.minBoxHeight, ceil(font.ascender - font.descender + font.leading) + 4)
        let originX = min(point.x, max(selection.minX, selection.maxX - 40))
        let originY = min(point.y, max(selection.minY, selection.maxY - minHeight))
        let availableWidth = max(40, selection.maxX - originX - 2)
        let initialRect = CGRect(x: originX, y: originY, width: min(140, availableWidth), height: minHeight)

        editingPreviousSnapshot = annotations
        spawnTextView(
            rect: initialRect,
            content: "",
            color: currentNSColor,
            fontSize: config.fontSize,
            maxWidth: availableWidth,
            maxHeight: max(minHeight, selection.maxY - originY),
            hasCustomBox: false
        )
    }

    private func reopenTextAnnotationForEditing(at index: Int, within selection: CGRect) {
        guard index < annotations.count,
              case let .text(rect, content, color, _, fontSize) = annotations[index] else { return }

        editingPreviousSnapshot = annotations
        annotations.remove(at: index)
        hoveredTextIndex = nil
        needsDisplay = true

        spawnTextView(
            rect: rect,
            content: content,
            color: color,
            fontSize: fontSize,
            maxWidth: rect.width,
            maxHeight: max(rect.height, selection.maxY - rect.minY),
            hasCustomBox: true
        )
    }

    private func spawnTextView(
        rect: CGRect,
        content: String,
        color: NSColor,
        fontSize: CGFloat,
        maxWidth: CGFloat,
        maxHeight: CGFloat,
        hasCustomBox: Bool
    ) {
        activeTextOrigin = rect.origin
        activeTextMaxWidth = maxWidth
        activeTextFontSize = fontSize
        activeTextHasCustomBox = hasCustomBox

        let font = TextLayout.resolveFont(name: config.fontName, size: fontSize)
        let textView = InlineAnnotationTextView(frame: rect)
        textView.delegate = self
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = content
        textView.font = font
        textView.textColor = color
        textView.insertionPointColor = color
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = !hasCustomBox
        textView.minSize = hasCustomBox ? rect.size : NSSize(width: 40, height: rect.height)
        textView.maxSize = hasCustomBox ? rect.size : NSSize(width: maxWidth, height: maxHeight)

        textView.wantsLayer = true
        textView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.10).cgColor

        textView.onEscapePressed = { [weak self] in
            self?.handleEscape()
        }

        addSubview(textView)
        activeTextView = textView
        window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: content.utf16.count, length: 0))
        needsDisplay = true
    }

    private func applyFontSize(_ size: CGFloat, to textView: NSTextView) {
        activeTextFontSize = size
        let font = TextLayout.resolveFont(name: config.fontName, size: size)
        textView.font = font
        var typing = textView.typingAttributes
        typing[.font] = font
        textView.typingAttributes = typing
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttribute(.font, value: font, range: NSRange(location: 0, length: storage.length))
        }
    }

    public func textDidChange(_ notification: Notification) {
        guard let textView = activeTextView,
              let selection = selectionRect else { return }

        if activeTextHasCustomBox {
            let fitted = TextLayout.fitFontSize(
                for: textView.string,
                in: textView.frame.size,
                fontName: config.fontName,
                fallback: config.fontSize
            )
            applyFontSize(fitted, to: textView)
        } else {
            resizeActiveTextViewNaturally(textView, within: selection)
        }
        needsDisplay = true
    }

    private func resizeActiveTextViewNaturally(_ textView: InlineAnnotationTextView, within selection: CGRect) {
        let font = TextLayout.resolveFont(name: config.fontName, size: activeTextFontSize)
        let minHeight = max(TextLayout.minBoxHeight, ceil(font.ascender - font.descender + font.leading) + 4)
        let measured = TextLayout.measureSize(
            for: textView.string,
            fontName: config.fontName,
            fontSize: activeTextFontSize,
            maxWidth: activeTextMaxWidth
        )
        let targetWidth = min(activeTextMaxWidth, max(80, measured.width + 12))
        let maxHeight = max(minHeight, selection.maxY - activeTextOrigin.y)
        let targetHeight = min(maxHeight, max(minHeight, measured.height + 4))

        textView.frame = CGRect(
            x: activeTextOrigin.x,
            y: activeTextOrigin.y,
            width: targetWidth,
            height: targetHeight
        )
    }

    private func commitActiveTextIfNeeded() {
        guard let textView = activeTextView else { return }
        let content = textView.string.trimmingCharacters(in: .newlines)
        let color = textView.textColor ?? currentNSColor
        let currentFrame = textView.frame
        let fontSize = activeTextFontSize
        let customBox = activeTextHasCustomBox
        let previousSnapshot = editingPreviousSnapshot

        textView.removeFromSuperview()
        activeTextView = nil
        editingPreviousSnapshot = nil
        window?.makeFirstResponder(self)

        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let finalRect: CGRect
            if customBox {
                finalRect = currentFrame
            } else {
                let tight = TextLayout.measureSize(
                    for: content,
                    fontName: config.fontName,
                    fontSize: fontSize,
                    maxWidth: currentFrame.width
                )
                let clampedW = min(currentFrame.width, tight.width + 4)
                let clampedH = max(tight.height, TextLayout.minBoxHeight)
                finalRect = CGRect(
                    x: currentFrame.minX,
                    y: currentFrame.minY,
                    width: max(TextLayout.minBoxWidth, clampedW),
                    height: clampedH
                )
            }

            if let snapshot = previousSnapshot {
                pushUndoSnapshot(snapshot)
            }
            annotations.append(
                .text(
                    rect: finalRect,
                    content: content,
                    color: color,
                    fontName: config.fontName,
                    fontSize: fontSize
                )
            )
        } else if let snapshot = previousSnapshot, snapshot != annotations {
            pushUndoSnapshot(snapshot)
        }

        needsDisplay = true
    }

    // MARK: - Toolbar Placement, Hover & Cursors

    private func positionAndShowToolbar(for rect: CGRect) {
        let size = toolbarView.fittingSize
        toolbarView.frame = SelectionGeometry.toolbarFrame(size: size, for: rect, in: bounds)
        toolbarView.isHidden = false
    }

    private func currentMousePointInView() -> CGPoint {
        guard let window else { return .zero }
        let mouseScreen = NSEvent.mouseLocation
        let mouseWindow = window.convertPoint(fromScreen: mouseScreen)
        return convert(mouseWindow, from: nil)
    }

    private func updateHoverAndCursor(for point: CGPoint) {
        let previousHover = hoveredTextIndex
        if activeTextView == nil,
           canInteractWithTextBoxes,
           selectionRect != nil,
           (toolbarView.isHidden || !toolbarView.frame.contains(point)),
           let hit = hitTestCommittedText(at: point) {
            hoveredTextIndex = hit.index
        } else {
            hoveredTextIndex = nil
        }

        if hoveredTextIndex != previousHover {
            needsDisplay = true
        }
        updateCursor(for: point)
    }

    private func updateCursor(for point: CGPoint) {
        if !toolbarView.isHidden && toolbarView.frame.contains(point) {
            NSCursor.arrow.set()
            return
        }

        if let textView = activeTextView {
            if let handle = SelectionGeometry.hitTestHandle(at: point, for: textView.frame, tolerance: 6.0) {
                cursor(for: handle).set()
                return
            }
            if textView.frame.contains(point) {
                NSCursor.iBeam.set()
                return
            }
        }

        guard let rect = selectionRect else {
            NSCursor.crosshair.set()
            return
        }

        if canInteractWithTextBoxes, let hit = hitTestCommittedText(at: point) {
            if let handle = hit.handle {
                cursor(for: handle).set()
            } else {
                NSCursor.openHand.set()
            }
            return
        }

        if let tool = activeTool {
            if rect.contains(point) {
                switch tool {
                case .text:
                    NSCursor.iBeam.set()
                case .pen, .arrow, .line, .rectangle, .pixelate:
                    NSCursor.crosshair.set()
                }
            } else {
                NSCursor.arrow.set()
            }
            return
        }

        // No tool selected: selection resize handles or move hand
        if let handle = SelectionGeometry.hitTestHandle(at: point, for: rect) {
            cursor(for: handle).set()
        } else if rect.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func cursor(for handle: ResizeHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight, .topRight, .bottomLeft:
            return .crosshair
        }
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Draw the frozen screenshot upright inside our flipped view
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(capturedScreen.image, in: bounds)
        ctx.restoreGState()

        // 2. Draw grey dimming scrim (with selection punched out via even-odd fill)
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(config.dimOpacity).cgColor)
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            dimPath.addRect(rect)
        }
        ctx.addPath(dimPath)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 3. Draw committed & in-progress annotations clipped to the selection area
        if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            let backdrop = sourceBackdrop
            ctx.saveGState()
            ctx.clip(to: rect)
            for annotation in annotations {
                AnnotationRenderer.draw(annotation, in: ctx, sourceBackdrop: backdrop)
            }
            if let inProgress = inProgressAnnotation {
                AnnotationRenderer.draw(inProgress, in: ctx, sourceBackdrop: backdrop)
                // Draw subtle guide border while dragging a pixelate box
                if case let .pixelate(blurRect, _) = inProgress, blurRect.width > 1, blurRect.height > 1 {
                    ctx.saveGState()
                    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
                    ctx.setLineWidth(1.0)
                    ctx.setLineDash(phase: 0, lengths: [3, 3])
                    ctx.stroke(blurRect)
                    ctx.restoreGState()
                }
            }
            ctx.restoreGState()

            // 3b. Draw hover/active chrome for interactive text boxes (never exported)
            if let textView = activeTextView {
                drawTextBoxChrome(for: textView.frame, in: ctx)
            } else if let hoveredIdx = hoveredTextIndex, let tRect = textRect(at: hoveredIdx) {
                drawTextBoxChrome(for: tRect, in: ctx)
            }

            // 4. Draw crisp Lightshot-style dashed border around selection
            drawSelectionBorder(rect, in: ctx)

            // 5. Draw subtle resize handles when no tool is active (and not dragging a new selection)
            if activeTool == nil, case .none = dragMode {
                drawResizeHandles(for: rect, in: ctx)
            }

            // 6. Draw live W × H pixel badge while creating/resizing/moving selection
            if showDimensionsBadge {
                drawDimensionsBadge(for: rect, in: ctx)
            }
        }

        // 7. Draw transient HUD pill (stroke size, nudge dimensions, OCR status)
        if let message = hudMessage {
            drawHUDMessage(message, in: ctx)
        }
    }

    private func drawTextBoxChrome(for rect: CGRect, in ctx: CGContext) {
        let crisp = rect.insetBy(dx: -0.5, dy: -0.5)

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(1.0)
        ctx.stroke(crisp)

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        ctx.stroke(crisp)

        let handleSize: CGFloat = 5.0
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        ctx.setLineWidth(1.0)

        for handle in ResizeHandle.allCases {
            let c = SelectionGeometry.handleCenter(handle, for: rect)
            let box = CGRect(
                x: round(c.x - handleSize / 2),
                y: round(c.y - handleSize / 2),
                width: handleSize,
                height: handleSize
            )
            ctx.fill(box)
            ctx.stroke(box)
        }
        ctx.restoreGState()
    }

    private func drawSelectionBorder(_ rect: CGRect, in ctx: CGContext) {
        let crispRect = rect.insetBy(dx: 0.5, dy: 0.5)

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.65).cgColor)
        ctx.setLineWidth(1.0)
        ctx.stroke(crispRect)

        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.stroke(crispRect)
        ctx.restoreGState()
    }

    private func drawResizeHandles(for rect: CGRect, in ctx: CGContext) {
        let handleSize: CGFloat = 6.0
        ctx.saveGState()
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(1.0)

        for handle in ResizeHandle.allCases {
            let center = SelectionGeometry.handleCenter(handle, for: rect)
            let box = CGRect(
                x: round(center.x - handleSize / 2),
                y: round(center.y - handleSize / 2),
                width: handleSize,
                height: handleSize
            )
            ctx.fill(box)
            ctx.stroke(box)
        }
        ctx.restoreGState()
    }

    private func drawDimensionsBadge(for rect: CGRect, in ctx: CGContext) {
        let pixelW = Int((rect.width * capturedScreen.scaleFactor).rounded())
        let pixelH = Int((rect.height * capturedScreen.scaleFactor).rounded())
        let label = "\(pixelW) × \(pixelH)"

        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: label, attributes: attrs)
        let textSize = attrStr.size()
        let paddingX: CGFloat = 7
        let paddingY: CGFloat = 3
        let badgeSize = CGSize(width: ceil(textSize.width) + paddingX * 2, height: ceil(textSize.height) + paddingY * 2)
        let badgeRect = SelectionGeometry.dimensionBadgeFrame(size: badgeSize, for: rect, in: bounds)

        ctx.saveGState()
        let bgPath = CGPath(roundedRect: badgeRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.78).cgColor)
        ctx.addPath(bgPath)
        ctx.fillPath()
        ctx.restoreGState()

        let textOrigin = CGPoint(x: badgeRect.minX + paddingX, y: badgeRect.minY + paddingY)
        attrStr.draw(at: textOrigin)
    }

    private func drawHUDMessage(_ message: String, in ctx: CGContext) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: message, attributes: attrs)
        let textSize = attrStr.size()
        let padX: CGFloat = 11
        let padY: CGFloat = 5
        let pillW = ceil(textSize.width) + padX * 2
        let pillH = ceil(textSize.height) + padY * 2

        let anchorRect = selectionRect ?? bounds
        let pillX = max(bounds.minX + 10, min(anchorRect.midX - pillW / 2, bounds.maxX - pillW - 10))
        let preferredY = anchorRect.minY - pillH - 10
        let pillY = (preferredY >= bounds.minY + 10) ? preferredY : min(bounds.maxY - pillH - 10, anchorRect.minY + 10)
        let pillRect = CGRect(x: round(pillX), y: round(pillY), width: pillW, height: pillH)

        ctx.saveGState()
        let path = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.82).cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.2).cgColor)
        ctx.setLineWidth(1.0)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        attrStr.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY))
    }
}
