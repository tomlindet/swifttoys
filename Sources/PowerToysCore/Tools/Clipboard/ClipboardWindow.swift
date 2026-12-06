import AppKit
import Foundation

private enum ClipboardTab {
    case history
    case pinned
}

private final class ClipboardCellView: NSTableCellView {
    var onHoverChanged: ((Bool) -> Void)?
    var onPinClicked: ((NSView) -> Void)?
    var onDeleteClicked: (() -> Void)?

    private let highlightLayerView = NSView()
    private let colorSwatchView = NSView()
    private let thumbnailView = NSImageView()
    private let primaryLabel = NSTextField(wrappingLabelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let pinBadgeLabel = NSTextField(labelWithString: "")
    private let pinButton = NSButton()
    private let deleteButton = NSButton()

    private var trackingArea: NSTrackingArea?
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
        highlightLayerView.wantsLayer = true
        highlightLayerView.layer?.cornerRadius = 8
        addSubview(highlightLayerView)

        colorSwatchView.wantsLayer = true
        colorSwatchView.layer?.cornerRadius = 5
        colorSwatchView.layer?.borderWidth = 1
        colorSwatchView.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        colorSwatchView.isHidden = true
        addSubview(colorSwatchView)

        thumbnailView.wantsLayer = true
        thumbnailView.layer?.cornerRadius = 5
        thumbnailView.layer?.masksToBounds = true
        thumbnailView.layer?.borderWidth = 0.5
        thumbnailView.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        thumbnailView.imageScaling = .scaleProportionallyUpOrDown
        thumbnailView.isHidden = true
        addSubview(thumbnailView)

        primaryLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        primaryLabel.textColor = .white
        primaryLabel.maximumNumberOfLines = 2
        primaryLabel.lineBreakMode = .byTruncatingTail
        primaryLabel.isEditable = false
        primaryLabel.isSelectable = false
        primaryLabel.drawsBackground = false
        primaryLabel.isBezeled = false
        addSubview(primaryLabel)

        metaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        metaLabel.textColor = NSColor.white.withAlphaComponent(0.5)
        metaLabel.isEditable = false
        metaLabel.isSelectable = false
        metaLabel.drawsBackground = false
        metaLabel.isBezeled = false
        addSubview(metaLabel)

        pinBadgeLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        pinBadgeLabel.textColor = NSColor.systemBlue.blended(withFraction: 0.35, of: .white) ?? .systemBlue
        pinBadgeLabel.alignment = .right
        pinBadgeLabel.isEditable = false
        pinBadgeLabel.isSelectable = false
        pinBadgeLabel.drawsBackground = false
        pinBadgeLabel.isBezeled = false
        addSubview(pinBadgeLabel)

        configureActionButton(pinButton, symbol: "pin", tooltip: "Pin / Unpin", action: #selector(handlePinTap))
        configureActionButton(deleteButton, symbol: "xmark", tooltip: "Remove", action: #selector(handleDeleteTap))
        addSubview(pinButton)
        addSubview(deleteButton)
    }

    private func configureActionButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.setButtonType(.momentaryChange)
        button.refusesFirstResponder = true
        button.toolTip = tooltip
        button.wantsLayer = true
        button.layer?.cornerRadius = 5
        button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        button.contentTintColor = NSColor.white.withAlphaComponent(0.88)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) {
            button.image = img.withSymbolConfiguration(.init(pointSize: 10.5, weight: .medium))
        }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.isHidden = true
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
        if let img = NSImage(systemSymbolName: pinSymbol, accessibilityDescription: "Pin") {
            pinButton.image = img.withSymbolConfiguration(.init(pointSize: 10.5, weight: .medium))
        }
        pinButton.contentTintColor = entry.isPinned ? .systemOrange : NSColor.white.withAlphaComponent(0.88)

        if let pin = entry.pin {
            pinBadgeLabel.stringValue = "★ \(pin.badgeText())"
            pinBadgeLabel.isHidden = false
        } else {
            pinBadgeLabel.stringValue = ""
            pinBadgeLabel.isHidden = true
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
                colorSwatchView.isHidden = false
                colorSwatchView.layer?.backgroundColor = detectedColor.cgColor
            } else {
                colorSwatchView.isHidden = true
            }

        case .image(_, let w, let h):
            colorSwatchView.isHidden = true
            thumbnailView.isHidden = false
            thumbnailView.image = image
            primaryLabel.stringValue = "Image"
            metaLabel.stringValue = "\(w) × \(h) px"
        }

        needsLayout = true
        updateHighlightAndButtons()
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        highlightLayerView.frame = NSRect(x: 4, y: 2, width: max(0, w - 8), height: max(0, h - 4))

        let buttonSize: CGFloat = 22
        let rightPad: CGFloat = 10
        deleteButton.frame = NSRect(x: w - rightPad - buttonSize, y: (h - buttonSize) / 2, width: buttonSize, height: buttonSize)
        pinButton.frame = NSRect(x: deleteButton.frame.minX - 5 - buttonSize, y: (h - buttonSize) / 2, width: buttonSize, height: buttonSize)

        let trailingReserved: CGFloat = isHovered ? (buttonSize * 2 + 20) : (pinBadgeLabel.isHidden ? 12 : 68)
        pinBadgeLabel.frame = NSRect(x: w - 68, y: (h - 14) / 2, width: 56, height: 14)

        var leadingX: CGFloat = 12
        if !thumbnailView.isHidden {
            thumbnailView.frame = NSRect(x: leadingX, y: (h - 32) / 2, width: 44, height: 32)
            leadingX += 52
        } else if !colorSwatchView.isHidden {
            colorSwatchView.frame = NSRect(x: leadingX, y: (h - 12) / 2, width: 12, height: 12)
            leadingX += 18
        }

        let textWidth = max(40, w - leadingX - trailingReserved)
        if !thumbnailView.isHidden {
            primaryLabel.frame = NSRect(x: leadingX, y: h / 2 - 1, width: textWidth, height: 16)
            metaLabel.frame = NSRect(x: leadingX, y: h / 2 - 16, width: textWidth, height: 14)
        } else {
            let singleLine = primaryLabel.stringValue.count < 42
            if singleLine {
                primaryLabel.frame = NSRect(x: leadingX, y: h - 24, width: textWidth, height: 16)
                metaLabel.frame = NSRect(x: leadingX, y: 6, width: textWidth, height: 13)
            } else {
                primaryLabel.frame = NSRect(x: leadingX, y: 17, width: textWidth, height: h - 22)
                metaLabel.frame = NSRect(x: leadingX, y: 4, width: textWidth, height: 13)
            }
        }
    }

    private func updateHighlightAndButtons() {
        if isKeyboardSelected || isHovered {
            highlightLayerView.layer?.backgroundColor = NSColor.white.withAlphaComponent(isKeyboardSelected ? 0.17 : 0.10).cgColor
        } else {
            highlightLayerView.layer?.backgroundColor = NSColor.clear.cgColor
        }

        pinButton.isHidden = !isHovered
        deleteButton.isHidden = !isHovered
        pinBadgeLabel.isHidden = isHovered || pinBadgeLabel.stringValue.isEmpty
        needsLayout = true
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

    private let glassView = NSGlassEffectView()
    private let container = NSView()
    private let tabControl = NSSegmentedControl()
    private let searchField = NSTextField()
    private let extractionBanner = NSView()
    private let extractionSpinner = NSProgressIndicator()
    private let extractionLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "↵ Paste trimmed  ·  ⌥↵ Raw  ·  Tab Pinned  ·  ⌘⌫ Delete")

    private let panelWidth: CGFloat = 350
    private let panelHeight: CGFloat = 430

    public init(store: ClipboardStore, anchorPoint: NSPoint, activeExtractionCount: Int = 0) {
        self.store = store
        self.activeExtractionCount = max(0, activeExtractionCount)

        let frame = Self.anchoredFrame(size: NSSize(width: panelWidth, height: panelHeight), near: anchorPoint)
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.animationBehavior = .none
        self.level = .floating
        self.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        self.isMovableByWindowBackground = false
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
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

    private static func anchoredFrame(size: NSSize, near point: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 10

        var x = point.x + 12
        var y = point.y - size.height - 12

        if x + size.width + margin > visible.maxX {
            x = point.x - size.width - 12
        }
        if y < visible.minY + margin {
            y = point.y + 12
        }

        x = max(visible.minX + margin, min(x, visible.maxX - size.width - margin))
        y = max(visible.minY + margin, min(y, visible.maxY - size.height - margin))
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func setupUI() {
        let bounds = NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight)
        glassView.frame = bounds
        glassView.style = .regular
        glassView.cornerRadius = 14
        glassView.tintColor = NSColor(white: 0.08, alpha: 0.68)
        glassView.appearance = NSAppearance(named: .darkAqua)

        container.frame = bounds
        glassView.contentView = container
        self.contentView = glassView

        // Top tabs: History | Pinned
        tabControl.segmentCount = 2
        tabControl.setLabel("History", forSegment: 0)
        tabControl.setLabel("Pinned", forSegment: 1)
        tabControl.selectedSegment = 0
        tabControl.segmentStyle = .rounded
        tabControl.target = self
        tabControl.action = #selector(tabChanged)
        tabControl.frame = NSRect(x: 12, y: panelHeight - 36, width: panelWidth - 24, height: 24)
        container.addSubview(tabControl)

        // Minimal inline filter field (always focused so typing filters immediately)
        searchField.placeholderString = "Type to filter…"
        searchField.font = NSFont.systemFont(ofSize: 12.5)
        searchField.textColor = .white
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = true
        searchField.backgroundColor = NSColor.white.withAlphaComponent(0.10)
        searchField.focusRingType = .none
        searchField.wantsLayer = true
        searchField.layer?.cornerRadius = 7
        searchField.delegate = self
        searchField.frame = NSRect(x: 12, y: panelHeight - 68, width: panelWidth - 24, height: 24)
        container.addSubview(searchField)

        // Subtle divider
        let divider = NSView(frame: NSRect(x: 12, y: panelHeight - 75, width: panelWidth - 24, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        container.addSubview(divider)

        // Live extraction progress banner (shown only while Text Extractor OCR jobs are active)
        extractionBanner.frame = NSRect(x: 10, y: panelHeight - 107, width: panelWidth - 20, height: 26)
        extractionBanner.wantsLayer = true
        extractionBanner.layer?.cornerRadius = 7
        extractionBanner.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.24).cgColor
        extractionBanner.isHidden = true

        extractionSpinner.frame = NSRect(x: 8, y: 6, width: 14, height: 14)
        extractionSpinner.style = .spinning
        extractionSpinner.controlSize = .small
        extractionSpinner.isIndeterminate = true
        extractionSpinner.appearance = NSAppearance(named: .darkAqua)
        extractionBanner.addSubview(extractionSpinner)

        extractionLabel.frame = NSRect(x: 28, y: 5, width: extractionBanner.bounds.width - 36, height: 16)
        extractionLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        extractionLabel.textColor = .white
        extractionBanner.addSubview(extractionLabel)
        container.addSubview(extractionBanner)

        // Scrollable list
        let footerH: CGFloat = 24
        scrollView.frame = NSRect(x: 4, y: footerH + 4, width: panelWidth - 8, height: panelHeight - 82 - footerH)
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.width = scrollView.frame.width
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.rowHeight = 52
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableRowClicked)

        scrollView.documentView = tableView
        container.addSubview(scrollView)

        // Empty state label
        emptyLabel.font = NSFont.systemFont(ofSize: 12.5)
        emptyLabel.textColor = NSColor.white.withAlphaComponent(0.5)
        emptyLabel.alignment = .center
        emptyLabel.frame = NSRect(x: 20, y: panelHeight / 2 - 20, width: panelWidth - 40, height: 20)
        container.addSubview(emptyLabel)

        // Footer hint
        footerLabel.font = NSFont.systemFont(ofSize: 10)
        footerLabel.textColor = NSColor.white.withAlphaComponent(0.45)
        footerLabel.alignment = .center
        footerLabel.frame = NSRect(x: 10, y: 6, width: panelWidth - 20, height: 14)
        container.addSubview(footerLabel)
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
        let footerH: CGFloat = 24
        if activeExtractionCount > 0 {
            extractionLabel.stringValue = activeExtractionCount == 1
                ? "Extracting text…"
                : "Extracting text (\(activeExtractionCount) queued)…"
            extractionBanner.isHidden = false
            extractionSpinner.startAnimation(nil)
            scrollView.frame = NSRect(x: 4, y: footerH + 4, width: panelWidth - 8, height: panelHeight - 114 - footerH)
        } else {
            extractionSpinner.stopAnimation(nil)
            extractionBanner.isHidden = true
            scrollView.frame = NSRect(x: 4, y: footerH + 4, width: panelWidth - 8, height: panelHeight - 82 - footerH)
        }
    }

    // MARK: - Data Reload & Selection

    private func reloadData(preserveSelection: Bool) {
        let query = searchField.stringValue
        let pinnedAll = store.pinnedEntries()
        tabControl.setLabel(pinnedAll.isEmpty ? "Pinned" : "Pinned (\(pinnedAll.count))", forSegment: 1)

        switch currentTab {
        case .history:
            visibleEntries = store.historyEntries(matching: query)
            emptyLabel.stringValue = query.isEmpty ? "Clipboard history is empty" : "No matching history items"
        case .pinned:
            visibleEntries = store.pinnedEntries(matching: query)
            emptyLabel.stringValue = query.isEmpty ? "No pinned items yet" : "No matching pinned items"
        }

        emptyLabel.isHidden = !visibleEntries.isEmpty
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

    @objc private func tabChanged() {
        currentTab = (tabControl.selectedSegment == 1) ? .pinned : .history
        reloadData(preserveSelection: false)
        focusSearch()
    }

    private func toggleTab() {
        currentTab = (currentTab == .history) ? .pinned : .history
        tabControl.selectedSegment = (currentTab == .pinned) ? 1 : 0
        reloadData(preserveSelection: false)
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
