import AppKit
import Foundation

private enum ClipboardTab {
    case history
    case pinned
}

/// Pure positioning logic for the Clipboard panel (Spotlight-centered default + persisted dragged origin).
public enum ClipboardWindowLayout {
    private static let originXKey = "PowerToys.ClipboardWindow.savedOriginX"
    private static let originYKey = "PowerToys.ClipboardWindow.savedOriginY"
    private static let hasSavedKey = "PowerToys.ClipboardWindow.hasSavedPosition"

    /// Default Spotlight-like placement: horizontally centered on the active screen,
    /// with the visible search bar sitting ~18% down from the top of the visible frame.
    public static func defaultFrame(
        windowSize: NSSize,
        visibleFrame: NSRect,
        padding: CGFloat = LiquidGlassStyle.windowPadding
    ) -> NSRect {
        let visibleContentHeight = windowSize.height - padding * 2
        let topInset = max(36, round(visibleFrame.height * 0.16))
        let contentTopY = visibleFrame.maxY - topInset
        let contentOriginY = contentTopY - visibleContentHeight

        let x = visibleFrame.midX - windowSize.width / 2
        let y = contentOriginY - padding
        return clampedFrame(
            origin: NSPoint(x: x, y: y),
            windowSize: windowSize,
            visibleFrame: visibleFrame,
            padding: padding
        )
    }

    /// Resolves the window frame, restoring a saved user-dragged origin if it belongs to a connected screen,
    /// or falling back to the Spotlight-centered default on the active screen.
    public static func resolvedFrame(
        windowSize: NSSize,
        savedOrigin: NSPoint?,
        screenVisibleFrames: [NSRect],
        activeVisibleFrame: NSRect,
        padding: CGFloat = LiquidGlassStyle.windowPadding
    ) -> NSRect {
        if let saved = savedOrigin {
            let contentCenter = NSPoint(
                x: saved.x + windowSize.width / 2,
                y: saved.y + windowSize.height / 2
            )
            if let matchingVisible = screenVisibleFrames.first(where: { $0.insetBy(dx: -80, dy: -80).contains(contentCenter) }) {
                return clampedFrame(
                    origin: saved,
                    windowSize: windowSize,
                    visibleFrame: matchingVisible,
                    padding: padding
                )
            }
        }
        return defaultFrame(windowSize: windowSize, visibleFrame: activeVisibleFrame, padding: padding)
    }

    /// Clamps the window frame so its visible glass content stays comfortably inside `visibleFrame`.
    public static func clampedFrame(
        origin: NSPoint,
        windowSize: NSSize,
        visibleFrame: NSRect,
        padding: CGFloat = LiquidGlassStyle.windowPadding
    ) -> NSRect {
        let margin: CGFloat = 10
        let minX = visibleFrame.minX + margin - padding
        let maxX = visibleFrame.maxX - margin - windowSize.width + padding
        let minY = visibleFrame.minY + margin - padding
        let maxY = visibleFrame.maxY - margin - windowSize.height + padding

        let clampedX = minX <= maxX ? max(minX, min(origin.x, maxX)) : minX
        let clampedY = minY <= maxY ? max(minY, min(origin.y, maxY)) : minY
        return NSRect(x: round(clampedX), y: round(clampedY), width: windowSize.width, height: windowSize.height)
    }

    public static func loadSavedOrigin(defaults: UserDefaults = .standard) -> NSPoint? {
        guard defaults.bool(forKey: hasSavedKey) else { return nil }
        let x = defaults.double(forKey: originXKey)
        let y = defaults.double(forKey: originYKey)
        return NSPoint(x: x, y: y)
    }

    public static func saveOrigin(_ origin: NSPoint, defaults: UserDefaults = .standard) {
        defaults.set(Double(round(origin.x)), forKey: originXKey)
        defaults.set(Double(round(origin.y)), forKey: originYKey)
        defaults.set(true, forKey: hasSavedKey)
    }

    public static func clearSavedOrigin(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: originXKey)
        defaults.removeObject(forKey: originYKey)
        defaults.set(false, forKey: hasSavedKey)
    }
}

/// Compact capsule tab switcher tucked cleanly into the trailing end of the Spotlight search pill.
private final class ClipboardModeCapsuleView: NSView {
    var onSelectTab: ((ClipboardTab) -> Void)?

    private let trackView = NSView()
    private let activePillView = NSView()
    private let historyButton = NSButton()
    private let pinnedButton = NSButton()

    private(set) var selectedTab: ClipboardTab = .history
    private var pinnedCount: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        trackView.wantsLayer = true
        addSubview(trackView)

        activePillView.wantsLayer = true
        trackView.addSubview(activePillView)

        configureSegmentButton(historyButton, title: "History", action: #selector(selectHistory))
        configureSegmentButton(pinnedButton, title: "Pinned", action: #selector(selectPinned))
        trackView.addSubview(historyButton)
        trackView.addSubview(pinnedButton)

        updateAppearance(animated: false)
    }

    private func configureSegmentButton(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.setButtonType(.momentaryChange)
        button.refusesFirstResponder = true
        button.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        button.alignment = .center
        button.target = self
        button.action = action
    }

    func setSelectedTab(_ tab: ClipboardTab, animated: Bool) {
        selectedTab = tab
        updateAppearance(animated: animated)
    }

    func setPinnedCount(_ count: Int) {
        pinnedCount = max(0, count)
        pinnedButton.title = pinnedCount > 0 ? "Pinned \(pinnedCount)" : "Pinned"
        needsLayout = true
    }

    override var fittingSize: NSSize {
        let historyW: CGFloat = 58
        let pinnedText = pinnedButton.title as NSString
        let pinnedTextW = ceil(pinnedText.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium)]).width)
        let pinnedW = max(58, pinnedTextW + 18)
        return NSSize(width: historyW + pinnedW + 6, height: 30)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        trackView.frame = bounds
        trackView.layer?.cornerRadius = h / 2

        let inset: CGFloat = 2
        let historyW: CGFloat = 58
        let pinnedW = max(44, w - inset * 2 - historyW)

        historyButton.frame = NSRect(x: inset, y: inset, width: historyW, height: h - inset * 2)
        pinnedButton.frame = NSRect(x: inset + historyW, y: inset, width: pinnedW, height: h - inset * 2)

        let targetFrame = (selectedTab == .history) ? historyButton.frame : pinnedButton.frame
        activePillView.frame = targetFrame
        activePillView.layer?.cornerRadius = targetFrame.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateAppearance(animated: Bool) {
        updateColors()
        let targetFrame = (selectedTab == .history) ? historyButton.frame : pinnedButton.frame
        if animated && !targetFrame.isEmpty {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                activePillView.animator().frame = targetFrame
            }
        } else {
            needsLayout = true
        }
    }

    private func updateColors() {
        trackView.layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(0.065),
            for: self
        )
        activePillView.layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(0.14),
            for: self
        )
        setButtonStyle(historyButton, selected: selectedTab == .history)
        setButtonStyle(pinnedButton, selected: selectedTab == .pinned)
    }

    private func setButtonStyle(_ button: NSButton, selected: Bool) {
        let color: NSColor = selected ? .labelColor : .secondaryLabelColor
        let weight: NSFont.Weight = selected ? .semibold : .medium
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
                .foregroundColor: color,
                .paragraphStyle: style
            ]
        )
    }

    @objc private func selectHistory() {
        guard selectedTab != .history else {
            onSelectTab?(.history)
            return
        }
        setSelectedTab(.history, animated: true)
        onSelectTab?(.history)
    }

    @objc private func selectPinned() {
        guard selectedTab != .pinned else {
            onSelectTab?(.pinned)
            return
        }
        setSelectedTab(.pinned, animated: true)
        onSelectTab?(.pinned)
    }
}

private final class ClipboardCellView: NSTableCellView {
    var onHoverChanged: ((Bool) -> Void)?
    var onPinClicked: ((NSView) -> Void)?
    var onDeleteClicked: (() -> Void)?

    private let highlightLayerView = NSView()
    private let colorSwatchView = NSView()
    private let thumbnailView = NSImageView()
    private let primaryLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let pinBadgeLabel = NSTextField(labelWithString: "")
    private let pinButton = GlassCircleIconButton(
        frame: NSRect(x: 0, y: 0, width: 24, height: 24),
        symbol: "pin",
        pointSize: 10.5,
        weight: .medium,
        tooltip: "Pin / Unpin"
    )
    private let deleteButton = GlassCircleIconButton(
        frame: NSRect(x: 0, y: 0, width: 24, height: 24),
        symbol: "xmark",
        pointSize: 10.5,
        weight: .semibold,
        tooltip: "Remove"
    )

    private var trackingArea: NSTrackingArea?
    private var hasColorSwatch = false
    private var isHovered = false {
        didSet { updateHighlightAndButtons() }
    }
    var isKeyboardSelected = false {
        didSet { updateHighlightAndButtons() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        clipsToBounds = true
        highlightLayerView.wantsLayer = true
        highlightLayerView.layer?.cornerRadius = 12
        addSubview(highlightLayerView)

        colorSwatchView.wantsLayer = true
        colorSwatchView.layer?.cornerRadius = 8
        colorSwatchView.layer?.borderWidth = 1
        colorSwatchView.isHidden = true
        addSubview(colorSwatchView)

        thumbnailView.wantsLayer = true
        thumbnailView.layer?.cornerRadius = 7
        thumbnailView.layer?.masksToBounds = true
        thumbnailView.layer?.borderWidth = 0.5
        thumbnailView.imageScaling = .scaleProportionallyUpOrDown
        thumbnailView.isHidden = true
        addSubview(thumbnailView)

        primaryLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        primaryLabel.textColor = .labelColor
        primaryLabel.maximumNumberOfLines = 1
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.cell?.usesSingleLineMode = true
        primaryLabel.cell?.isScrollable = false
        primaryLabel.cell?.truncatesLastVisibleLine = true
        primaryLabel.isEditable = false
        primaryLabel.isSelectable = false
        primaryLabel.drawsBackground = false
        primaryLabel.isBezeled = false
        addSubview(primaryLabel)

        metaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.maximumNumberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.cell?.usesSingleLineMode = true
        metaLabel.cell?.isScrollable = false
        metaLabel.cell?.truncatesLastVisibleLine = true
        metaLabel.isEditable = false
        metaLabel.isSelectable = false
        metaLabel.drawsBackground = false
        metaLabel.isBezeled = false
        addSubview(metaLabel)

        pinBadgeLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        pinBadgeLabel.textColor = .systemOrange
        pinBadgeLabel.alignment = .right
        pinBadgeLabel.isEditable = false
        pinBadgeLabel.isSelectable = false
        pinBadgeLabel.drawsBackground = false
        pinBadgeLabel.isBezeled = false
        addSubview(pinBadgeLabel)

        pinButton.target = self
        pinButton.action = #selector(handlePinTap)
        pinButton.isHidden = true
        addSubview(pinButton)

        deleteButton.target = self
        deleteButton.action = #selector(handleDeleteTap)
        deleteButton.isHidden = true
        addSubview(deleteButton)

        updateAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHoverChanged?(false)
    }

    func configure(with entry: ClipboardEntry, image: NSImage?) {
        let pinSymbol = entry.isPinned ? "pin.fill" : "pin"
        pinButton.setSymbol(pinSymbol, pointSize: 10.5, weight: .medium, accessibilityDescription: "Pin")
        pinButton.customTintColor = entry.isPinned ? .systemOrange : nil

        if let pin = entry.pin {
            pinBadgeLabel.stringValue = "★ \(pin.badgeText())"
        } else {
            pinBadgeLabel.stringValue = ""
        }

        switch entry.payload {
        case .text(let raw):
            thumbnailView.isHidden = true
            thumbnailView.image = nil

            let display = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ↵ ")
            primaryLabel.stringValue = display.isEmpty ? "(whitespace)" : display

            let lineCount = raw.components(separatedBy: .newlines).count
            let charCount = raw.count
            metaLabel.stringValue = lineCount > 1 ? "\(charCount) chars · \(lineCount) lines" : "\(charCount) chars"

            if let detectedColor = HexColorDetector.detectColor(in: raw) {
                hasColorSwatch = true
                colorSwatchView.layer?.backgroundColor = detectedColor.cgColor
            } else {
                hasColorSwatch = false
            }

        case .image(_, let w, let h):
            hasColorSwatch = false
            thumbnailView.isHidden = false
            thumbnailView.image = image
            primaryLabel.stringValue = "Image"
            metaLabel.stringValue = "\(w) × \(h) px"
        }

        updateHighlightAndButtons()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        highlightLayerView.frame = NSRect(x: 8, y: 1, width: max(0, w - 16), height: max(0, h - 2))

        let buttonSize: CGFloat = 24
        let rightPad: CGFloat = 16
        deleteButton.frame = NSRect(x: w - rightPad - buttonSize, y: (h - buttonSize) / 2, width: buttonSize, height: buttonSize)
        pinButton.frame = NSRect(x: deleteButton.frame.minX - 6 - buttonSize, y: (h - buttonSize) / 2, width: buttonSize, height: buttonSize)

        let swatchSize: CGFloat = 16
        colorSwatchView.frame = NSRect(x: w - rightPad - swatchSize, y: (h - swatchSize) / 2, width: swatchSize, height: swatchSize)

        let pinBadgeRight = (!colorSwatchView.isHidden ? colorSwatchView.frame.minX - 8 : w - rightPad)
        pinBadgeLabel.frame = NSRect(x: pinBadgeRight - 66, y: (h - 14) / 2, width: 66, height: 14)

        var trailingReserved: CGFloat = 18
        if isHovered {
            trailingReserved = rightPad + buttonSize * 2 + 16
        } else {
            if !colorSwatchView.isHidden {
                trailingReserved += swatchSize + 10
            }
            if !pinBadgeLabel.isHidden {
                trailingReserved += 70
            }
        }

        // Keep left text alignment completely consistent across all text rows (no swatch shifting text)
        var leadingX: CGFloat = 20
        if !thumbnailView.isHidden {
            thumbnailView.frame = NSRect(x: 16, y: (h - 36) / 2, width: 48, height: 36)
            leadingX = 74
        }

        let textWidth = max(40, w - leadingX - trailingReserved)
        primaryLabel.frame = NSRect(x: leadingX, y: round(h / 2) + 1, width: textWidth, height: 17)
        metaLabel.frame = NSRect(x: leadingX, y: round(h / 2) - 16, width: textWidth, height: 14)
    }

    private func updateHighlightAndButtons() {
        updateAppearanceColors()
        pinButton.isHidden = !isHovered
        deleteButton.isHidden = !isHovered
        colorSwatchView.isHidden = isHovered || !hasColorSwatch
        pinBadgeLabel.isHidden = isHovered || pinBadgeLabel.stringValue.isEmpty
        needsLayout = true
    }

    private func updateAppearanceColors() {
        let alpha: CGFloat
        if isKeyboardSelected {
            alpha = 0.11
        } else if isHovered {
            alpha = 0.06
        } else {
            alpha = 0.0
        }
        highlightLayerView.layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(alpha),
            for: self
        )
        colorSwatchView.layer?.borderColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(0.22),
            for: self
        )
        thumbnailView.layer?.borderColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.labelColor.withAlphaComponent(0.14),
            for: self
        )
    }

    @objc private func handlePinTap() {
        onPinClicked?(pinButton)
    }

    @objc private func handleDeleteTap() {
        onDeleteClicked?()
    }
}

@MainActor
public final class ClipboardWindow: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let store: ClipboardStore
    public var onSelectEntry: ((ClipboardEntry, Bool) -> Void)?
    public var onDismiss: (() -> Void)?

    private var currentTab: ClipboardTab = .history
    private var visibleEntries: [ClipboardEntry] = []
    private var selectedRowIndex: Int = 0
    private var isShowingPinMenu = false
    private var activeExtractionCount: Int = 0
    private var hasPresented = false
    private var isResettingPosition = false

    private let rootView = NSView()
    private let animatedHostView = NSView()
    private let glassContainer = NSGlassEffectContainerView()
    private let glassContent = NSView()

    // Top floating search & mode pill (Spotlight-style)
    private let searchPillGlass: NSGlassEffectView
    private let searchPillContent = NSView()
    private let searchIconView = NSImageView()
    private let searchField = NSTextField()
    private let clearSearchButton = GlassCircleIconButton(
        frame: NSRect(x: 0, y: 0, width: 18, height: 18),
        symbol: "xmark",
        pointSize: 8.5,
        weight: .bold,
        tooltip: "Clear filter"
    )
    private let modeCapsule = ClipboardModeCapsuleView()

    // Bottom floating clips glass card
    private let resultsCardGlass: NSGlassEffectView
    private let resultsCardContent = NSView()
    private let extractionBanner = NSView()
    private let extractionSpinner = NSProgressIndicator()
    private let extractionLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyStackView = NSView()
    private let emptyIconView = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerDivider = NSView()
    private let footerLabel = NSTextField(labelWithString: "")
    private let resetPositionButton = GlassCircleIconButton(
        frame: NSRect(x: 0, y: 0, width: 22, height: 22),
        symbol: "arrow.counterclockwise",
        pointSize: 10,
        weight: .semibold,
        tooltip: "Reset position to center"
    )

    private let contentWidth: CGFloat = 408
    private let searchPillHeight: CGFloat = 46
    private let stackGap: CGFloat = 10
    private let resultsCardHeight: CGFloat = 396
    private let footerHeight: CGFloat = 34

    private var totalContentHeight: CGFloat {
        searchPillHeight + stackGap + resultsCardHeight
    }

    public init(store: ClipboardStore, activeExtractionCount: Int = 0) {
        self.store = store
        self.activeExtractionCount = max(0, activeExtractionCount)

        let pad = LiquidGlassStyle.windowPadding
        let windowSize = NSSize(
            width: 408 + pad * 2,
            height: (46 + 10 + 396) + pad * 2
        )

        self.searchPillGlass = LiquidGlassStyle.makeGlassView(
            frame: NSRect(x: 0, y: 396 + 10, width: 408, height: 46),
            cornerRadius: 23,
            interactive: true
        )
        self.resultsCardGlass = LiquidGlassStyle.makeGlassView(
            frame: NSRect(x: 0, y: 0, width: 408, height: 396),
            cornerRadius: LiquidGlassStyle.cardCornerRadius,
            interactive: false
        )

        let frame = Self.computeInitialFrame(windowSize: windowSize)
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        LiquidGlassStyle.configureFloatingPanel(self, movableByBackground: true)
        self.delegate = self

        setupUI()
        updateExtractionBanner()
        reloadData(preserveSelection: false)
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func windowDidResignKey(_ notification: Notification) {
        guard !isShowingPinMenu else { return }
        dismiss()
    }

    public func windowDidMove(_ notification: Notification) {
        guard hasPresented, !isResettingPosition else { return }
        ClipboardWindowLayout.saveOrigin(frame.origin)
        updateResetPositionButtonVisibility()
    }

    private static func computeInitialFrame(windowSize: NSSize) -> NSRect {
        let mousePoint = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mousePoint, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let activeVisible = activeScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let allVisible = NSScreen.screens.map(\.visibleFrame)
        let saved = ClipboardWindowLayout.loadSavedOrigin()

        return ClipboardWindowLayout.resolvedFrame(
            windowSize: windowSize,
            savedOrigin: saved,
            screenVisibleFrames: allVisible,
            activeVisibleFrame: activeVisible
        )
    }

    private func setupUI() {
        let pad = LiquidGlassStyle.windowPadding
        let winBounds = NSRect(x: 0, y: 0, width: contentWidth + pad * 2, height: totalContentHeight + pad * 2)
        rootView.frame = winBounds
        self.contentView = rootView

        animatedHostView.frame = NSRect(x: pad, y: pad, width: contentWidth, height: totalContentHeight)
        animatedHostView.wantsLayer = true
        rootView.addSubview(animatedHostView)

        glassContainer.frame = animatedHostView.bounds
        glassContainer.spacing = 0
        glassContent.frame = glassContainer.bounds
        glassContainer.contentView = glassContent
        animatedHostView.addSubview(glassContainer)

        setupSearchPill()
        setupResultsCard()
        updateChromeColors()
    }

    private func setupSearchPill() {
        searchPillContent.frame = searchPillGlass.bounds
        searchPillGlass.contentView = searchPillContent
        glassContent.addSubview(searchPillGlass)

        // Magnifying glass icon (also acts as a natural drag handle via window background)
        searchIconView.frame = NSRect(x: 16, y: (searchPillHeight - 18) / 2, width: 18, height: 18)
        if let img = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Filter") {
            searchIconView.image = img.withSymbolConfiguration(.init(pointSize: 14.5, weight: .medium))
        }
        searchIconView.contentTintColor = .secondaryLabelColor
        searchPillContent.addSubview(searchIconView)

        // Vertically centered Spotlight-style inline search field
        let cell = VerticallyCenteredTextFieldCell(textCell: "")
        cell.isEditable = true
        cell.isSelectable = true
        cell.isScrollable = true
        cell.usesSingleLineMode = true
        cell.lineBreakMode = .byTruncatingTail
        cell.placeholderString = "Filter clipboard…"
        searchField.cell = cell
        searchField.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        searchField.textColor = .labelColor
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.delegate = self
        searchPillContent.addSubview(searchField)

        // Clear filter button (visible only while query is non-empty)
        clearSearchButton.target = self
        clearSearchButton.action = #selector(clearSearchQuery)
        clearSearchButton.isHidden = true
        searchPillContent.addSubview(clearSearchButton)

        // Trailing compact capsule switcher (History | Pinned)
        modeCapsule.onSelectTab = { [weak self] tab in
            guard let self else { return }
            self.currentTab = tab
            self.reloadData(preserveSelection: false)
            self.focusSearch()
        }
        searchPillContent.addSubview(modeCapsule)
        layoutSearchPillControls()
    }

    private func layoutSearchPillControls() {
        let capsuleSize = modeCapsule.fittingSize
        let capsuleX = contentWidth - 8 - capsuleSize.width
        modeCapsule.frame = NSRect(
            x: capsuleX,
            y: round((searchPillHeight - capsuleSize.height) / 2),
            width: capsuleSize.width,
            height: capsuleSize.height
        )

        let clearSize: CGFloat = 18
        let clearX = capsuleX - 8 - clearSize
        clearSearchButton.frame = NSRect(
            x: clearX,
            y: round((searchPillHeight - clearSize) / 2),
            width: clearSize,
            height: clearSize
        )

        let fieldX: CGFloat = 41
        let fieldRight = clearSearchButton.isHidden ? (capsuleX - 8) : (clearX - 6)
        searchField.frame = NSRect(
            x: fieldX,
            y: 4,
            width: max(60, fieldRight - fieldX),
            height: searchPillHeight - 8
        )
    }

    private func setupResultsCard() {
        resultsCardContent.frame = resultsCardGlass.bounds
        resultsCardContent.wantsLayer = true
        resultsCardContent.layer?.cornerRadius = LiquidGlassStyle.cardCornerRadius
        resultsCardContent.layer?.masksToBounds = true
        resultsCardGlass.contentView = resultsCardContent
        glassContent.addSubview(resultsCardGlass)

        // Live extraction progress banner (shown only while Text Extractor OCR jobs are active)
        extractionBanner.frame = NSRect(x: 12, y: resultsCardHeight - 38, width: contentWidth - 24, height: 28)
        extractionBanner.wantsLayer = true
        extractionBanner.layer?.cornerRadius = 10
        extractionBanner.isHidden = true

        extractionSpinner.frame = NSRect(x: 9, y: 7, width: 14, height: 14)
        extractionSpinner.style = .spinning
        extractionSpinner.controlSize = .small
        extractionSpinner.isIndeterminate = true
        extractionBanner.addSubview(extractionSpinner)

        extractionLabel.frame = NSRect(x: 30, y: 6, width: extractionBanner.bounds.width - 38, height: 16)
        extractionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        extractionLabel.textColor = .labelColor
        extractionBanner.addSubview(extractionLabel)
        resultsCardContent.addSubview(extractionBanner)

        // Scrollable list strictly bounded ABOVE the footer divider and locked to vertical-only scrolling
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .none
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        scrollView.contentView.clipsToBounds = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.minWidth = 100
        column.maxWidth = contentWidth
        column.width = contentWidth
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.style = .plain
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.rowHeight = 52
        tableView.autoresizingMask = [.width]
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableRowClicked)

        scrollView.documentView = tableView
        resultsCardContent.addSubview(scrollView)

        // Empty state
        emptyStackView.frame = NSRect(x: 24, y: footerHeight + (resultsCardHeight - footerHeight) / 2 - 28, width: contentWidth - 48, height: 56)
        emptyIconView.frame = NSRect(x: (emptyStackView.bounds.width - 26) / 2, y: 28, width: 26, height: 26)
        emptyIconView.contentTintColor = .tertiaryLabelColor
        emptyStackView.addSubview(emptyIconView)

        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 0, y: 4, width: emptyStackView.bounds.width, height: 18)
        emptyStackView.addSubview(emptyLabel)
        resultsCardContent.addSubview(emptyStackView)

        // Hairline divider separating list from dedicated footer band
        footerDivider.frame = NSRect(x: 16, y: footerHeight, width: contentWidth - 32, height: 1)
        footerDivider.wantsLayer = true
        resultsCardContent.addSubview(footerDivider)

        // Clean keyboard legend in dedicated footer strip
        footerLabel.attributedStringValue = makeFooterLegend()
        footerLabel.alignment = .center
        footerLabel.frame = NSRect(x: 14, y: 9, width: contentWidth - 28, height: 16)
        resultsCardContent.addSubview(footerLabel)

        // Small reset-position button (shown only when the panel has been moved from default center)
        resetPositionButton.showsRestBackground = false
        resetPositionButton.frame = NSRect(
            x: contentWidth - 12 - 22,
            y: round((footerHeight - 22) / 2),
            width: 22,
            height: 22
        )
        resetPositionButton.target = self
        resetPositionButton.action = #selector(resetPositionToCenter)
        resultsCardContent.addSubview(resetPositionButton)
        updateResetPositionButtonVisibility()
    }

    private func updateResetPositionButtonVisibility() {
        resetPositionButton.isHidden = (ClipboardWindowLayout.loadSavedOrigin() == nil)
    }

    @objc private func resetPositionToCenter() {
        ClipboardWindowLayout.clearSavedOrigin()
        updateResetPositionButtonVisibility()

        let currentVisible = (self.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetFrame = ClipboardWindowLayout.defaultFrame(
            windowSize: frame.size,
            visibleFrame: currentVisible
        )

        isResettingPosition = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.animator().setFrame(targetFrame, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.isResettingPosition = false
                self?.focusSearch()
            }
        })
    }

    private func makeFooterLegend() -> NSAttributedString {
        let attr = NSMutableAttributedString()
        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let labelAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.quaternaryLabelColor
        ]

        let items: [(String, String)] = [
            ("↵", "Paste"),
            ("⌥↵", "Raw"),
            ("⇥", "Pinned"),
            ("⌘⌫", "Delete")
        ]
        for (idx, item) in items.enumerated() {
            if idx > 0 {
                attr.append(NSAttributedString(string: "   ·   ", attributes: sepAttrs))
            }
            attr.append(NSAttributedString(string: item.0, attributes: keyAttrs))
            attr.append(NSAttributedString(string: " \(item.1)", attributes: labelAttrs))
        }
        return attr
    }

    private func updateChromeColors() {
        extractionBanner.layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.systemBlue.withAlphaComponent(0.18),
            for: resultsCardContent
        )
        footerDivider.layer?.backgroundColor = LiquidGlassStyle.resolvedCGColor(
            NSColor.separatorColor.withAlphaComponent(0.42),
            for: resultsCardContent
        )
    }

    public func presentAnimated() {
        makeKeyAndOrderFront(nil)
        focusSearch()
        hasPresented = true
        LiquidGlassStyle.animateSpotlightAppear(view: animatedHostView)
    }

    public func focusSearch() {
        makeFirstResponder(searchField)
    }

    public func refreshFromStore() {
        reloadData(preserveSelection: false)
    }

    public func setActiveExtractionCount(_ count: Int) {
        activeExtractionCount = max(0, count)
        updateExtractionBanner()
    }

    private func updateExtractionBanner() {
        let listBottom = footerHeight + 2
        if activeExtractionCount > 0 {
            extractionLabel.stringValue = activeExtractionCount == 1
                ? "Extracting text…"
                : "Extracting text (\(activeExtractionCount) queued)…"
            extractionBanner.isHidden = false
            extractionSpinner.startAnimation(nil)
            scrollView.frame = NSRect(
                x: 0,
                y: listBottom,
                width: contentWidth,
                height: resultsCardHeight - 44 - listBottom
            )
        } else {
            extractionSpinner.stopAnimation(nil)
            extractionBanner.isHidden = true
            scrollView.frame = NSRect(
                x: 0,
                y: listBottom,
                width: contentWidth,
                height: resultsCardHeight - 4 - listBottom
            )
        }
        let fitWidth = scrollView.contentSize.width
        tableView.frame = NSRect(x: 0, y: 0, width: fitWidth, height: max(tableView.frame.height, scrollView.contentSize.height))
        if let col = tableView.tableColumns.first {
            col.maxWidth = fitWidth
            col.width = fitWidth
        }
        tableView.sizeLastColumnToFit()
    }

    // MARK: - Data Reload & Selection

    private func reloadData(preserveSelection: Bool) {
        let query = searchField.stringValue
        clearSearchButton.isHidden = query.isEmpty

        let pinnedAll = store.pinnedEntries()
        modeCapsule.setPinnedCount(pinnedAll.count)
        layoutSearchPillControls()

        switch currentTab {
        case .history:
            visibleEntries = store.historyEntries(matching: query)
            emptyLabel.stringValue = query.isEmpty ? "Clipboard history is empty" : "No matching history items"
            setEmptyIcon(query.isEmpty ? "doc.on.clipboard" : "magnifyingglass")
        case .pinned:
            visibleEntries = store.pinnedEntries(matching: query)
            emptyLabel.stringValue = query.isEmpty ? "No pinned items yet" : "No matching pinned items"
            setEmptyIcon(query.isEmpty ? "pin" : "magnifyingglass")
        }

        emptyStackView.isHidden = !visibleEntries.isEmpty
        if visibleEntries.isEmpty {
            selectedRowIndex = -1
        } else if preserveSelection {
            selectedRowIndex = max(0, min(selectedRowIndex, visibleEntries.count - 1))
        } else {
            selectedRowIndex = 0
        }

        tableView.reloadData()
        updateSelectedRowVisuals()
    }

    private func setEmptyIcon(_ symbol: String) {
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            emptyIconView.image = img.withSymbolConfiguration(.init(pointSize: 21, weight: .light))
        }
    }

    private func updateSelectedRowVisuals() {
        for row in 0..<tableView.numberOfRows {
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? ClipboardCellView {
                cell.isKeyboardSelected = (row == selectedRowIndex)
            }
        }
        if selectedRowIndex >= 0 && selectedRowIndex < visibleEntries.count {
            tableView.scrollRowToVisible(selectedRowIndex)
        }
    }

    private func toggleTab() {
        currentTab = (currentTab == .history) ? .pinned : .history
        modeCapsule.setSelectedTab(currentTab, animated: true)
        reloadData(preserveSelection: false)
    }

    @objc private func clearSearchQuery() {
        searchField.stringValue = ""
        reloadData(preserveSelection: false)
        focusSearch()
    }

    @objc private func tableRowClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < visibleEntries.count else { return }
        let raw = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
        selectAndPaste(entry: visibleEntries[row], forceRaw: raw)
    }

    private func selectAndPaste(entry: ClipboardEntry, forceRaw: Bool) {
        orderOut(nil)
        onSelectEntry?(entry, forceRaw)
    }

    private func dismiss() {
        orderOut(nil)
        onDismiss?()
    }

    // MARK: - NSTableViewDataSource & Delegate

    public func numberOfRows(in tableView: NSTableView) -> Int {
        visibleEntries.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < visibleEntries.count else { return nil }
        let entry = visibleEntries[row]
        let identifier = NSUserInterfaceItemIdentifier("ClipboardCellView")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? ClipboardCellView)
            ?? ClipboardCellView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width, height: 52))
        cell.identifier = identifier

        let thumb = entry.payload.isImage ? store.nsImage(for: entry) : nil
        cell.configure(with: entry, image: thumb)
        cell.isKeyboardSelected = (row == selectedRowIndex)

        cell.onPinClicked = { [weak self] anchorButton in
            self?.showPinMenu(for: entry, relativeTo: anchorButton)
        }
        cell.onDeleteClicked = { [weak self] in
            self?.store.remove(id: entry.id)
            self?.reloadData(preserveSelection: true)
        }
        return cell
    }

    private func showPinMenu(for entry: ClipboardEntry, relativeTo anchor: NSView) {
        let menu = NSMenu()
        let entryID = entry.id

        let permItem = NSMenuItem(title: "Pin Permanently", action: #selector(pinPermanently(_:)), keyEquivalent: "")
        permItem.target = self
        permItem.representedObject = entryID
        if case .permanent = entry.pin { permItem.state = .on }
        menu.addItem(permItem)

        let hourItem = NSMenuItem(title: "Pin for 1 Hour", action: #selector(pinOneHour(_:)), keyEquivalent: "")
        hourItem.target = self
        hourItem.representedObject = entryID
        if case .oneHour = entry.pin { hourItem.state = .on }
        menu.addItem(hourItem)

        let rebootItem = NSMenuItem(title: "Pin Until Reboot", action: #selector(pinUntilReboot(_:)), keyEquivalent: "")
        rebootItem.target = self
        rebootItem.representedObject = entryID
        if case .untilReboot = entry.pin { rebootItem.state = .on }
        menu.addItem(rebootItem)

        if entry.isPinned {
            menu.addItem(.separator())
            let unpinItem = NSMenuItem(title: "Unpin", action: #selector(unpinEntry(_:)), keyEquivalent: "")
            unpinItem.target = self
            unpinItem.representedObject = entryID
            menu.addItem(unpinItem)
        }

        isShowingPinMenu = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
        isShowingPinMenu = false
        makeKeyAndOrderFront(nil)
        focusSearch()
    }

    @objc private func pinPermanently(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.setPin(.permanent, for: id)
        reloadData(preserveSelection: true)
    }

    @objc private func pinOneHour(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.setPin(.oneHour(expiresAt: Date().addingTimeInterval(3600)), for: id)
        reloadData(preserveSelection: true)
    }

    @objc private func pinUntilReboot(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.setPin(.untilReboot(bootTime: SystemBootTime.currentBootTime()), for: id)
        reloadData(preserveSelection: true)
    }

    @objc private func unpinEntry(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        store.setPin(nil, for: id)
        reloadData(preserveSelection: true)
    }

    // MARK: - Search & Keyboard Navigation

    public func controlTextDidChange(_ obj: Notification) {
        reloadData(preserveSelection: false)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            guard !visibleEntries.isEmpty else { return true }
            selectedRowIndex = min(visibleEntries.count - 1, selectedRowIndex + 1)
            updateSelectedRowVisuals()
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            guard !visibleEntries.isEmpty else { return true }
            selectedRowIndex = max(0, selectedRowIndex - 1)
            updateSelectedRowVisuals()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) ||
           commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            guard selectedRowIndex >= 0, selectedRowIndex < visibleEntries.count else { return true }
            let raw = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
            selectAndPaste(entry: visibleEntries[selectedRowIndex], forceRaw: raw)
            return true
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            toggleTab()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !searchField.stringValue.isEmpty {
                searchField.stringValue = ""
                reloadData(preserveSelection: false)
            } else {
                dismiss()
            }
            return true
        }
        return false
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            if !searchField.stringValue.isEmpty {
                searchField.stringValue = ""
                reloadData(preserveSelection: false)
            } else {
                dismiss()
            }
            return true
        }

        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Cmd + Backspace deletes selected entry
        if mods == .command && (event.keyCode == 51 || event.keyCode == 117) {
            if selectedRowIndex >= 0, selectedRowIndex < visibleEntries.count {
                let targetID = visibleEntries[selectedRowIndex].id
                store.remove(id: targetID)
                reloadData(preserveSelection: true)
            }
            return true
        }

        // Option + Enter pastes raw untrimmed text
        if mods == .option && (event.keyCode == 36 || event.keyCode == 76) {
            if selectedRowIndex >= 0, selectedRowIndex < visibleEntries.count {
                selectAndPaste(entry: visibleEntries[selectedRowIndex], forceRaw: true)
            }
            return true
        }

        return super.performKeyEquivalent(with: event)
    }
}
