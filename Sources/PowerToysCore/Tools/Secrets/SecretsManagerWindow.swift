import AppKit
import Foundation

private final class SecretRowCellView: NSTableCellView {
    private let nameLabel = NSTextField(labelWithString: "")
    private let shortcutBadge = NSTextField(labelWithString: "")
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        addSubview(nameLabel)

        shortcutBadge.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        shortcutBadge.textColor = .secondaryLabelColor
        shortcutBadge.alignment = .right
        addSubview(shortcutBadge)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        addSubview(statusDot)

        statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        addSubview(statusLabel)
    }

    func configure(entry: SecretEntryConfig, hasStoredSecret: Bool) {
        nameLabel.stringValue = entry.label.isEmpty ? "Untitled Password" : entry.label
        shortcutBadge.stringValue = entry.shortcut.displayString
        statusDot.layer?.backgroundColor = hasStoredSecret
            ? NSColor.systemGreen.cgColor
            : NSColor.systemOrange.cgColor
        statusLabel.stringValue = hasStoredSecret ? "Encrypted" : "Not set"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height

        shortcutBadge.frame = NSRect(x: w - 68, y: h - 22, width: 60, height: 16)
        nameLabel.frame = NSRect(x: 10, y: h - 23, width: max(40, w - 82), height: 18)
        statusDot.frame = NSRect(x: 10, y: 10, width: 7, height: 7)
        statusLabel.frame = NSRect(x: 22, y: 7, width: max(40, w - 32), height: 14)
    }
}

@MainActor
public final class SecretsManagerWindow: NSWindow, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    public var onConfigChanged: ((SecretsConfig) -> Void)?
    public var onClosed: (() -> Void)?

    private var config: SecretsConfig
    private let vault: SecretsVault
    private var selectedIndex: Int = -1
    private var recordedShortcut: ShortcutConfig = ShortcutConfig(key: "f11", modifiers: [])
    private var isRecordingShortcut = false
    private var keyMonitor: Any?

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let addButton = NSButton()
    private let removeButton = NSButton()

    private let editorContainer = NSView()
    private let emptyEditorLabel = NSTextField(labelWithString: "Select a password or click + to add one")
    private let nameField = NSTextField()
    private let shortcutButton = NSButton()
    private let shortcutHintLabel = NSTextField(labelWithString: "Click and press F11, F12, or any modifier shortcut")
    private let passwordField = NSSecureTextField()
    private let passwordStatusLabel = NSTextField(labelWithString: "")
    private let deliveryPopup = NSPopUpButton()
    private let pressEnterCheckbox = NSButton(checkboxWithTitle: "Press Return automatically after pasting", target: nil, action: nil)
    private let saveButton = NSButton()
    private let feedbackLabel = NSTextField(labelWithString: "")

    private let gracePopup = NSPopUpButton()
    private let footerInfoLabel = NSTextField(labelWithString: "Encrypted with AES-256-GCM · Vault key in macOS Login Keychain")

    private let graceOptions: [(String, Int)] = [
        ("Ask every time", 0),
        ("15 seconds", 15),
        ("30 seconds", 30),
        ("60 seconds", 60),
        ("2 minutes", 120)
    ]

    public init(config: SecretsConfig, vault: SecretsVault, initialSelectionID: String? = nil) {
        self.config = config
        self.vault = vault

        let size = NSSize(width: 640, height: 420)
        let screenVisible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: round(screenVisible.midX - size.width / 2),
            y: round(screenVisible.midY - size.height / 2)
        )

        super.init(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )

        self.title = "PowerToys — Password Helpers"
        self.isReleasedWhenClosed = false
        self.delegate = self

        setupUI()
        reload(config: config, selectingID: initialSelectionID)
    }

    public func reload(config: SecretsConfig, selectingID: String? = nil) {
        stopRecordingShortcut()
        self.config = config
        syncGracePopupSelection()
        tableView.reloadData()

        if let selectingID, let idx = config.entries.firstIndex(where: { $0.id == selectingID }) {
            selectRow(idx)
        } else if !config.entries.isEmpty {
            let clamped = max(0, min(selectedIndex < 0 ? 0 : selectedIndex, config.entries.count - 1))
            selectRow(clamped)
        } else {
            selectRow(-1)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        stopRecordingShortcut()
        passwordField.stringValue = ""
        onClosed?()
    }

    // MARK: - UI Construction

    private func setupUI() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        self.contentView = root

        let leftWidth: CGFloat = 225
        let footerHeight: CGFloat = 44

        // Left sidebar list
        scrollView.frame = NSRect(x: 16, y: footerHeight + 36, width: leftWidth, height: 420 - footerHeight - 52)
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("secret"))
        col.width = leftWidth - 4
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = false
        scrollView.documentView = tableView
        root.addSubview(scrollView)

        // + and - buttons under list
        addButton.frame = NSRect(x: 16, y: footerHeight + 6, width: 108, height: 24)
        addButton.bezelStyle = .rounded
        addButton.title = "Add Password"
        addButton.font = NSFont.systemFont(ofSize: 11.5)
        addButton.target = self
        addButton.action = #selector(addEntryClicked)
        root.addSubview(addButton)

        removeButton.frame = NSRect(x: 130, y: footerHeight + 6, width: 111, height: 24)
        removeButton.bezelStyle = .rounded
        removeButton.title = "Delete"
        removeButton.font = NSFont.systemFont(ofSize: 11.5)
        removeButton.target = self
        removeButton.action = #selector(removeEntryClicked)
        root.addSubview(removeButton)

        // Vertical divider
        let vDivider = NSBox(frame: NSRect(x: leftWidth + 28, y: footerHeight + 6, width: 1, height: 420 - footerHeight - 22))
        vDivider.boxType = .separator
        root.addSubview(vDivider)

        // Right editor container
        let editorX = leftWidth + 44
        let editorW = 640 - editorX - 20
        editorContainer.frame = NSRect(x: editorX, y: footerHeight + 6, width: editorW, height: 420 - footerHeight - 22)
        root.addSubview(editorContainer)

        emptyEditorLabel.frame = NSRect(x: editorX, y: 210, width: editorW, height: 20)
        emptyEditorLabel.alignment = .center
        emptyEditorLabel.textColor = .secondaryLabelColor
        emptyEditorLabel.font = NSFont.systemFont(ofSize: 13)
        root.addSubview(emptyEditorLabel)

        let topY = editorContainer.bounds.height - 26

        // Name field
        let nameTitle = makeFieldLabel("Name", frame: NSRect(x: 0, y: topY, width: editorW, height: 16))
        editorContainer.addSubview(nameTitle)

        nameField.frame = NSRect(x: 0, y: topY - 26, width: editorW, height: 24)
        nameField.placeholderString = "e.g. Main Password, Work SSO…"
        nameField.font = NSFont.systemFont(ofSize: 13)
        editorContainer.addSubview(nameField)

        // Shortcut recorder
        let shortcutTitle = makeFieldLabel("Shortcut", frame: NSRect(x: 0, y: topY - 56, width: editorW, height: 16))
        editorContainer.addSubview(shortcutTitle)

        shortcutButton.frame = NSRect(x: 0, y: topY - 84, width: 170, height: 26)
        shortcutButton.bezelStyle = .rounded
        shortcutButton.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium)
        shortcutButton.target = self
        shortcutButton.action = #selector(toggleRecordShortcut)
        editorContainer.addSubview(shortcutButton)

        shortcutHintLabel.frame = NSRect(x: 178, y: topY - 82, width: editorW - 178, height: 22)
        shortcutHintLabel.font = NSFont.systemFont(ofSize: 10.5)
        shortcutHintLabel.textColor = .secondaryLabelColor
        shortcutHintLabel.maximumNumberOfLines = 2
        editorContainer.addSubview(shortcutHintLabel)

        // Password secure field
        let passwordTitle = makeFieldLabel("Password", frame: NSRect(x: 0, y: topY - 116, width: 120, height: 16))
        editorContainer.addSubview(passwordTitle)

        passwordStatusLabel.frame = NSRect(x: 120, y: topY - 116, width: editorW - 120, height: 16)
        passwordStatusLabel.alignment = .right
        passwordStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        editorContainer.addSubview(passwordStatusLabel)

        passwordField.frame = NSRect(x: 0, y: topY - 144, width: editorW, height: 24)
        passwordField.font = NSFont.systemFont(ofSize: 13)
        editorContainer.addSubview(passwordField)

        // Delivery mode popup
        let deliveryTitle = makeFieldLabel("Delivery", frame: NSRect(x: 0, y: topY - 176, width: editorW, height: 16))
        editorContainer.addSubview(deliveryTitle)

        deliveryPopup.frame = NSRect(x: 0, y: topY - 204, width: 220, height: 26)
        for mode in SecretDeliveryMode.allCases {
            deliveryPopup.addItem(withTitle: mode.displayName)
        }
        editorContainer.addSubview(deliveryPopup)

        // Press Enter checkbox
        pressEnterCheckbox.frame = NSRect(x: 0, y: topY - 236, width: editorW, height: 20)
        pressEnterCheckbox.font = NSFont.systemFont(ofSize: 12.5)
        editorContainer.addSubview(pressEnterCheckbox)

        // Save button & feedback
        saveButton.frame = NSRect(x: editorW - 116, y: 8, width: 116, height: 28)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.title = "Save"
        saveButton.target = self
        saveButton.action = #selector(saveCurrentEntry)
        editorContainer.addSubview(saveButton)

        feedbackLabel.frame = NSRect(x: 0, y: 14, width: editorW - 126, height: 16)
        feedbackLabel.font = NSFont.systemFont(ofSize: 11.5)
        feedbackLabel.textColor = .secondaryLabelColor
        editorContainer.addSubview(feedbackLabel)

        // Horizontal footer divider
        let hDivider = NSBox(frame: NSRect(x: 16, y: footerHeight, width: 640 - 32, height: 1))
        hDivider.boxType = .separator
        root.addSubview(hDivider)

        // Footer: Touch ID grace selector + crypto note
        let graceTitle = NSTextField(labelWithString: "Touch ID grace:")
        graceTitle.frame = NSRect(x: 16, y: 13, width: 92, height: 16)
        graceTitle.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        graceTitle.textColor = .secondaryLabelColor
        root.addSubview(graceTitle)

        gracePopup.frame = NSRect(x: 110, y: 9, width: 132, height: 24)
        gracePopup.controlSize = .small
        gracePopup.font = NSFont.systemFont(ofSize: 11.5)
        for opt in graceOptions {
            gracePopup.addItem(withTitle: opt.0)
        }
        gracePopup.target = self
        gracePopup.action = #selector(gracePeriodChanged)
        root.addSubview(gracePopup)

        footerInfoLabel.frame = NSRect(x: 252, y: 13, width: 640 - 268, height: 16)
        footerInfoLabel.alignment = .right
        footerInfoLabel.font = NSFont.systemFont(ofSize: 10.5)
        footerInfoLabel.textColor = .tertiaryLabelColor
        root.addSubview(footerInfoLabel)
    }

    private func makeFieldLabel(_ text: String, frame: NSRect) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.frame = frame
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func syncGracePopupSelection() {
        if let idx = graceOptions.firstIndex(where: { $0.1 == config.touchIdGraceSeconds }) {
            gracePopup.selectItem(at: idx)
        } else {
            // Select closest option
            let closest = graceOptions.enumerated().min(by: {
                abs($0.element.1 - config.touchIdGraceSeconds) < abs($1.element.1 - config.touchIdGraceSeconds)
            })?.offset ?? 2
            gracePopup.selectItem(at: closest)
        }
    }

    // MARK: - Selection & Editor Population

    private func selectRow(_ index: Int) {
        stopRecordingShortcut()
        selectedIndex = index
        if index >= 0 && index < config.entries.count {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            populateEditor(with: config.entries[index])
            editorContainer.isHidden = false
            emptyEditorLabel.isHidden = true
            removeButton.isEnabled = true
        } else {
            tableView.deselectAll(nil)
            editorContainer.isHidden = true
            emptyEditorLabel.isHidden = false
            removeButton.isEnabled = false
        }
    }

    private func populateEditor(with entry: SecretEntryConfig) {
        nameField.stringValue = entry.label
        recordedShortcut = entry.shortcut
        shortcutButton.title = entry.shortcut.displayString
        passwordField.stringValue = ""

        let stored = vault.hasSecret(for: entry.id)
        if stored {
            passwordStatusLabel.stringValue = "● Stored (encrypted)"
            passwordStatusLabel.textColor = .systemGreen
            passwordField.placeholderString = "Leave blank to keep current password"
        } else {
            passwordStatusLabel.stringValue = "● Not set yet"
            passwordStatusLabel.textColor = .systemOrange
            passwordField.placeholderString = "Enter password to encrypt…"
        }

        if let modeIdx = SecretDeliveryMode.allCases.firstIndex(of: entry.delivery) {
            deliveryPopup.selectItem(at: modeIdx)
        }
        pressEnterCheckbox.state = entry.pressEnter ? .on : .off
        feedbackLabel.stringValue = ""
    }

    // MARK: - Actions

    @objc private func addEntryClicked() {
        stopRecordingShortcut()
        let nextShortcut = suggestUnusedShortcut()
        let newEntry = SecretEntryConfig(
            id: UUID().uuidString.lowercased(),
            label: "Password \(config.entries.count + 1)",
            shortcut: nextShortcut,
            delivery: .paste,
            pressEnter: false
        )
        config.entries.append(newEntry)
        onConfigChanged?(config)
        tableView.reloadData()
        selectRow(config.entries.count - 1)
        makeFirstResponder(nameField)
        nameField.selectText(nil)
        feedbackLabel.stringValue = "Name your password, type the secret, and click Save"
        feedbackLabel.textColor = .secondaryLabelColor
    }

    @objc private func removeEntryClicked() {
        guard selectedIndex >= 0, selectedIndex < config.entries.count else { return }
        stopRecordingShortcut()
        let entry = config.entries[selectedIndex]
        try? vault.removeSecret(for: entry.id)
        config.entries.remove(at: selectedIndex)
        onConfigChanged?(config)
        tableView.reloadData()
        if config.entries.isEmpty {
            selectRow(-1)
        } else {
            selectRow(min(selectedIndex, config.entries.count - 1))
        }
    }

    @objc private func saveCurrentEntry() {
        guard selectedIndex >= 0, selectedIndex < config.entries.count else { return }
        stopRecordingShortcut()

        let trimmedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            feedbackLabel.stringValue = "Please enter a name for this password."
            feedbackLabel.textColor = .systemOrange
            makeFirstResponder(nameField)
            return
        }

        var entry = config.entries[selectedIndex]
        entry.label = trimmedName
        entry.shortcut = recordedShortcut
        let modeIdx = deliveryPopup.indexOfSelectedItem
        if modeIdx >= 0 && modeIdx < SecretDeliveryMode.allCases.count {
            entry.delivery = SecretDeliveryMode.allCases[modeIdx]
        }
        entry.pressEnter = (pressEnterCheckbox.state == .on)

        let typedPassword = passwordField.stringValue
        if !typedPassword.isEmpty {
            do {
                try vault.setSecret(typedPassword, for: entry.id)
            } catch {
                feedbackLabel.stringValue = error.localizedDescription
                feedbackLabel.textColor = .systemRed
                return
            }
            passwordField.stringValue = ""
        }

        config.entries[selectedIndex] = entry
        onConfigChanged?(config)
        tableView.reloadData()
        tableView.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
        populateEditor(with: entry)

        if !typedPassword.isEmpty {
            feedbackLabel.stringValue = "Saved & encrypted \"\(entry.label)\" (\(entry.shortcut.displayString))"
            feedbackLabel.textColor = .systemGreen
        } else {
            feedbackLabel.stringValue = "Updated \"\(entry.label)\" (\(entry.shortcut.displayString))"
            feedbackLabel.textColor = .systemGreen
        }
    }

    @objc private func gracePeriodChanged() {
        let idx = gracePopup.indexOfSelectedItem
        guard idx >= 0 && idx < graceOptions.count else { return }
        config.touchIdGraceSeconds = graceOptions[idx].1
        onConfigChanged?(config)
    }

    private func suggestUnusedShortcut() -> ShortcutConfig {
        let candidates: [ShortcutConfig] = [
            ShortcutConfig(key: "f11", modifiers: []),
            ShortcutConfig(key: "f12", modifiers: []),
            ShortcutConfig(key: "f10", modifiers: []),
            ShortcutConfig(key: "f9", modifiers: []),
            ShortcutConfig(key: "1", modifiers: ["option", "command"]),
            ShortcutConfig(key: "2", modifiers: ["option", "command"]),
            ShortcutConfig(key: "3", modifiers: ["option", "command"])
        ]
        let used = Set(config.entries.map(\.shortcut.displayString))
        return candidates.first(where: { !used.contains($0.displayString) })
            ?? ShortcutConfig(key: "f12", modifiers: ["option"])
    }

    // MARK: - Shortcut Recorder

    @objc private func toggleRecordShortcut() {
        if isRecordingShortcut {
            stopRecordingShortcut()
        } else {
            startRecordingShortcut()
        }
    }

    private func startRecordingShortcut() {
        stopRecordingShortcut()
        isRecordingShortcut = true
        shortcutButton.title = "Press shortcut…"
        shortcutHintLabel.stringValue = "Press F1–F20 or a modifier combo (Esc to cancel)"

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecordingShortcut else { return event }
            if event.keyCode == 53 { // Escape cancels recording
                self.stopRecordingShortcut()
                return nil
            }
            if let captured = ShortcutConfig.from(event: event) {
                self.recordedShortcut = captured
                self.stopRecordingShortcut()
                self.feedbackLabel.stringValue = "Shortcut set to \(captured.displayString) — click Save to apply"
                self.feedbackLabel.textColor = .secondaryLabelColor
                return nil
            }
            NSSound.beep()
            return nil
        }
    }

    private func stopRecordingShortcut() {
        isRecordingShortcut = false
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        shortcutButton.title = recordedShortcut.displayString
        shortcutHintLabel.stringValue = "Click and press F11, F12, or any modifier shortcut"
    }

    // MARK: - NSTableViewDataSource & Delegate

    public func numberOfRows(in tableView: NSTableView) -> Int {
        config.entries.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < config.entries.count else { return nil }
        let entry = config.entries[row]
        let identifier = NSUserInterfaceItemIdentifier("SecretRowCellView")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? SecretRowCellView)
            ?? SecretRowCellView(frame: NSRect(x: 0, y: 0, width: tableView.bounds.width, height: 46))
        cell.identifier = identifier
        cell.configure(entry: entry, hasStoredSecret: vault.hasSecret(for: entry.id))
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row != selectedIndex else { return }
        selectRow(row)
    }
}
