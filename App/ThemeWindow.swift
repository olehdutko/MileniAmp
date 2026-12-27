import AppKit
import ThemeKit

struct ThemeChoice: Identifiable {
    let id: String
    let title: String
    let palette: ThemePalette
    let importedID: UUID?
    let formatKey: String?
    var compatibilityKey: String? = nil
}

@MainActor
final class ThemeWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    var onImport: (() -> Void)?
    var onReport: (() -> Void)?
    var onDrop: (([URL]) -> Void)?
    var onApply: ((String) -> Void)?
    var onRemove: ((UUID) -> Void)?

    private let table = ThemeTable()
    private let install = NSButton()
    private let apply = NSButton()
    private let remove = NSButton()
    private let hint = NSTextField(labelWithString: "")
    private let report = NSButton()
    private var choices: [ThemeChoice] = []
    private var activeID: String?
    private var canImport = false
    private var isImporting = false

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 332),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = localized("themes.window")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 410, height: 246)
        window.center()
        configure(window)
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ window: NSWindow) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("theme"))
        column.title = localized("theme.menu")
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 30
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityIdentifier("themes.table")
        table.setAccessibilityLabel(localized("themes.window"))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(applyClicked)
        table.onFiles = { [weak self] urls in self?.onDrop?(urls) }
        table.onReturn = { [weak self] in self?.applySelected() }

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setAccessibilityIdentifier("themes.status")
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configure(report, "themes.report", id: "themes.report", action: #selector(showReport))
        let information = NSStackView(views: [hint, NSView(), report])
        information.alignment = .centerY
        information.spacing = 8
        configure(install, "themes.install", id: "themes.import", action: #selector(chooseFiles))
        configure(remove, "remove", id: "themes.remove", action: #selector(removeSelected))
        configure(apply, "themes.apply", id: "themes.apply", action: #selector(applySelected))
        let actions = NSStackView(views: [install, remove, NSView(), apply])
        actions.alignment = .centerY
        actions.spacing = 8

        let content = NSView()
        window.contentView = content
        for view in [scroll, information, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: information.topAnchor, constant: -10),
            information.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            information.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            information.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -10),
            actions.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            actions.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
        window.initialFirstResponder = table
    }

    private func configure(_ button: NSButton, _ key: String, id: String, action: Selector) {
        button.title = localized(key)
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(id)
    }

    func refresh(_ choices: [ThemeChoice], active: String, canImport: Bool,
                 importing: Bool, hasReport: Bool, select id: String? = nil) {
        let previous = selected()?.id ?? active
        self.choices = choices
        activeID = active
        self.canImport = canImport
        isImporting = importing
        report.isHidden = !hasReport
        report.isEnabled = !importing
        table.allowsDrop = canImport && !importing
        table.reloadData()
        if let index = choices.firstIndex(where: { $0.id == (id ?? previous) })
            ?? choices.firstIndex(where: { $0.id == active }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            if id != nil { table.scrollRowToVisible(index) }
        }
        updateButtons()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { choices.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = NSTableRowView()
        view.setAccessibilityIdentifier("themes.row." + choices[row].id)
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = choices[row]
        let name = NSTextField(labelWithString: item.title)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let colors = [item.palette.background, item.palette.foreground, item.palette.accent]
        let swatches = colors.map { color in
            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = color.appKit.cgColor
            swatch.layer?.cornerRadius = 3
            swatch.layer?.borderWidth = 1
            swatch.layer?.borderColor = NSColor.separatorColor.cgColor
            swatch.widthAnchor.constraint(equalToConstant: 11).isActive = true
            swatch.heightAnchor.constraint(equalToConstant: 11).isActive = true
            return swatch
        }
        let kind = item.formatKey.map { localized($0) } ?? ""
        let format = NSTextField(labelWithString: kind)
        format.textColor = .secondaryLabelColor
        let active = item.id == activeID
        let badge = NSTextField(labelWithString: active ? localized("themes.active") : "")
        badge.textColor = .secondaryLabelColor
        name.setAccessibilityLabel(active ? String(format: localized("themes.activeName"), item.title) : item.title)
        let cell = NSStackView(views: swatches + [name, NSView(), format, badge])
        cell.alignment = .centerY
        cell.spacing = 7
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    private func selected() -> ThemeChoice? {
        choices.indices.contains(table.selectedRow) ? choices[table.selectedRow] : nil
    }

    private func updateButtons() {
        install.isEnabled = canImport && !isImporting
        apply.isEnabled = selected().map { $0.id != activeID } ?? false
        remove.isEnabled = !isImporting && selected()?.importedID != nil
        let status = if !canImport { "themes.unavailable" }
        else if isImporting { "themes.importing" }
        else { selected()?.compatibilityKey ?? "themes.dropHint" }
        hint.stringValue = localized(status)
        hint.toolTip = hint.stringValue
    }

    @objc private func showReport() { onReport?() }

    @objc private func chooseFiles() { onImport?() }

    @objc private func applySelected() {
        guard let choice = selected(), choice.id != activeID else { return }
        onApply?(choice.id)
    }

    @objc private func applyClicked() {
        guard choices.indices.contains(table.clickedRow) else { return }
        onApply?(choices[table.clickedRow].id)
    }

    @objc private func removeSelected() {
        if let id = selected()?.importedID { onRemove?(id) }
    }
}

private final class ThemeTable: NSTableView {
    var allowsDrop = false
    var onFiles: (([URL]) -> Void)?
    var onReturn: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        allowsDrop && !themeFiles(sender).isEmpty ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        allowsDrop && !themeFiles(sender).isEmpty ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = themeFiles(sender)
        guard allowsDrop, !urls.isEmpty else { return false }
        onFiles?(urls)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\r" {
            onReturn?()
        } else {
            super.keyDown(with: event)
        }
    }

    private func themeFiles(_ sender: any NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return urls.filter { ["wsz", "wal", "zip"].contains($0.pathExtension.lowercased()) }
    }
}
