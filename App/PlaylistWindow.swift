import AppKit
import PlayerDomain
import ThemeKit
import UniformTypeIdentifiers

@MainActor
final class PlaylistWindow: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let player: PlayerController
    private let metadata: TrackMetadataIndex
    private let table = PlaylistTable()
    private let scroll = NSScrollView()
    private let columnHeader = NSTableHeaderView()
    private let files = NSPopUpButton(frame: .zero, pullsDown: true)
    private weak var content: NSView?
    private weak var nativeControls: GlassNativeRow?
    private var glassControlPlate: NSView?
    private var nativeConstraints: [NSLayoutConstraint] = []
    private var playlistTop: NSLayoutConstraint?
    private var playlistFooterLeading: NSLayoutConstraint?
    private var playlistFooterTrailing: NSLayoutConstraint?
    private var playlistFooterBottom: NSLayoutConstraint?
    private var classicView: ClassicPlaylistView?
    private var skinID: UUID?
    private(set) var modernView: ModernSkinView?
    var onModernTransport: ((ModernSkin.Action) -> Void)?
    private let footer = NSTextField(labelWithString: "")
    private let add = NSButton()
    private let remove = NSButton()
    private let clear = NSButton()
    private var entries: [QueueEntry] = []
    private var groups: [Int] = []
    private var activeID: UUID?
    private var playbackIndicator: PlaybackIndicator = .stopped

    private enum PlaybackIndicator: String {
        case playing, paused, stopped

        var symbol: String {
            switch self {
            case .playing: "play.fill"
            case .paused: "pause.fill"
            case .stopped: "stop.fill"
            }
        }
    }

    private var hoveredTrack: UUID?
    private var hoverTask: Task<Void, Never>?
    private var metadataPopover: NSPopover?
    private var palette = ThemePalette.graphite
    private var glassAppearance = false
    private var footerTextWidth: CGFloat = 0
    private var footerUsesIcons = false
    private var measuredAddTitleWidth: CGFloat = 0
    private static let glassRowHeight: CGFloat = 23
    private struct ImportBatch: Sendable {
        let entries: [QueueEntry]
        var skipped: Int = 0
    }

    private var importTask: Task<ImportBatch, any Error>?
    private let rowType = NSPasteboard.PasteboardType("local.retroamp.playlist-entry")

    init(player: PlayerController, metadata: TrackMetadataIndex) {
        self.player = player
        self.metadata = metadata
        let window = RetroAmpPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 300),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = localized("playlist")
        window.appearance = NSAppearance(named: .darkAqua)
        window.acceptsMouseMovedEvents = true
        window.minSize = NSSize(width: 510, height: 220)
        window.isReleasedWhenClosed = false
        configureWindow(window)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func configureWindow(_ window: NSWindow) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("track"))
        column.title = localized("playlist.fields")
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityIdentifier("playlist.table")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playClicked)
        table.onDelete = { [weak self] in self?.removeSelection() }
        table.onPlay = { [weak self] in self?.play(row: self?.table.selectedRow ?? -1) }
        table.onHover = { [weak self] row, point in self?.hover(row: row, at: point) }
        table.onStopHover = { [weak self] in self?.stopHover() }
        table.registerForDraggedTypes([rowType, .fileURL])
        table.setDraggingSourceOperationMask(.move, forLocal: true)

        table.headerView = columnHeader
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        configure(add, key: "add", action: #selector(addFiles))
        configure(remove, key: "remove", action: #selector(removeSelection))
        configure(clear, key: "clear", action: #selector(clearQueue))
        footer.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        footer.textColor = .secondaryLabelColor

        files.addItem(withTitle: localized("playlist.files"))
        files.setAccessibilityIdentifier("playlist.files")
        files.setAccessibilityLabel(localized("playlist.files"))
        files.toolTip = localized("playlist.files")
        files.autoenablesItems = false
        for (key, action) in [
            ("playlist.import", #selector(importPlaylist)),
            ("playlist.relink", #selector(locateSelectedFile)),
            ("playlist.exportM3U8", #selector(exportM3U8)),
            ("playlist.exportPLS", #selector(exportPLS))
        ] {
            let item = NSMenuItem(title: localized(key), action: action, keyEquivalent: "")
            item.target = self
            files.menu?.addItem(item)
        }
        let controls = NSStackView(views: [add, remove, clear, files, NSView(), footer])
        controls.alignment = .centerY
        controls.spacing = 8
        controls.clipsToBounds = true
        let footerRow = GlassNativeRow(controls: controls)
        footerRow.onScale = { [weak self] scale in self?.setFooterControlFonts(scale: scale) }
        footerRow.onWidth = { [weak self] width in self?.fitFooter(in: width) }
        let content = NSView()
        window.contentView = content
        self.content = content
        nativeControls = footerRow
        for view in [scroll, footerRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let top = scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 14)
        let leading = footerRow.leadingAnchor.constraint(equalTo: scroll.leadingAnchor)
        let trailing = footerRow.trailingAnchor.constraint(equalTo: scroll.trailingAnchor)
        let bottom = footerRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        playlistTop = top
        playlistFooterLeading = leading
        playlistFooterTrailing = trailing
        playlistFooterBottom = bottom
        nativeConstraints = [
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            top,
            scroll.bottomAnchor.constraint(equalTo: footerRow.topAnchor, constant: -12),
            leading,
            trailing,
            bottom
        ]
        NSLayoutConstraint.activate(nativeConstraints)
    }

    private func configure(_ button: NSButton, key: String, action: Selector) {
        button.title = localized(key)
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier("playlist." + key)
        button.setAccessibilityLabel(button.title)
        button.toolTip = button.title
    }

    func applyPalette(_ palette: ThemePalette) {
        self.palette = palette
        table.backgroundColor = modernView == nil ? palette.panel.appKit : .clear
        table.usesAlternatingRowBackgroundColors = false
        table.gridStyleMask = classicView == nil && modernView == nil ? .solidHorizontalGridLineMask : []
        scroll.backgroundColor = palette.panel.appKit
        table.gridColor = palette.foreground.appKit.withAlphaComponent(0.1)
        let selected = table.selectedRowIndexes
        table.reloadData()
        table.selectRowIndexes(selected, byExtendingSelection: false)
    }

    func setGlassAppearance(_ glass: Bool) {
        playlistTop?.constant = glass ? 31 : 14
        playlistFooterLeading?.constant = glass ? 15 : 0
        playlistFooterTrailing?.constant = glass ? -14 : 0
        playlistFooterBottom?.constant = glass ? -20 : -14
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = glass ? 12 : 0
        scroll.layer?.masksToBounds = glass
        if classicView == nil, modernView == nil {
            scroll.borderType = glass ? .noBorder : .bezelBorder
            table.headerView = glass ? nil : columnHeader
        }
        if #available(macOS 26, *), glass, glassControlPlate == nil, let nativeControls, let content {
            glassControlPlate = GlassControlPlate(behind: nativeControls, in: content)
        }
        glassControlPlate?.isHidden = !glass
        if let nativeControls, let window = window as? RetroAmpPanelWindow {
            window.placeNativeGlassRow(nativeControls, enabled: glass)
        }
        if glassAppearance != glass {
            if !glass { setFooterControlFonts(scale: nil) }
            let selected = table.selectedRowIndexes
            glassAppearance = glass
            if classicView == nil, modernView == nil { table.rowHeight = glass ? Self.glassRowHeight : 17 }
            table.reloadData()
            table.selectRowIndexes(selected, byExtendingSelection: false)
        }
    }

    private func setFooterControlFonts(scale: CGFloat?) {
        setFooterIcons(false)
        let size = scale.map { max(10, 12 * $0) } ?? 13
        let compact = size < 12
        for button in [add, remove, clear, files] as [NSButton] {
            button.controlSize = compact ? .mini : .regular
            button.font = .systemFont(ofSize: size, weight: scale == nil ? .regular : .medium)
            button.cell?.lineBreakMode = compact ? .byTruncatingTail : .byClipping
            button.setContentCompressionResistancePriority(compact ? .defaultLow : .defaultHigh, for: .horizontal)
        }
        footer.setContentCompressionResistancePriority(scale == nil ? .defaultHigh : .required, for: .horizontal)
        footer.font = .monospacedDigitSystemFont(ofSize: scale.map { max(10, 12 * $0) } ?? 12, weight: .regular)
        let spacing = scale.map { max(3, 6 * $0) } ?? 8
        nativeControls?.controls.spacing = spacing
        footerTextWidth = [add, remove, clear, files].reduce(5 * spacing) { $0 + $1.intrinsicContentSize.width }
        measuredAddTitleWidth = addTitleWidth
    }

    private var addTitleWidth: CGFloat {
        (add.title as NSString).size(withAttributes: [.font: add.font ?? NSFont.systemFont(ofSize: 10)]).width
    }

    private func fitFooter(in width: CGFloat) {
        let extra = max(0, addTitleWidth - measuredAddTitleWidth)
        setFooterIcons(ceil(footerTextWidth + extra + footer.intrinsicContentSize.width) + 2 > width)
    }

    private func setFooterIcons(_ useIcons: Bool) {
        guard footerUsesIcons != useIcons else { return }
        footerUsesIcons = useIcons
        for (button, symbol) in [(add, "plus"), (remove, "minus"), (clear, "trash")] {
            let name = button === add && importTask != nil ? "xmark" : symbol
            button.image = useIcons ? NSImage(systemSymbolName: name, accessibilityDescription: nil) : nil
            button.imagePosition = useIcons ? .imageOnly : .noImage
        }
        files.item(at: 0)?.image = useIcons ? NSImage(systemSymbolName: "music.note.list", accessibilityDescription: nil) : nil
        files.imagePosition = useIcons ? .imageOnly : .noImage
    }

    func applySkin(_ theme: ThemeManifest?) -> PanelArtwork? {
        guard let content, let nativeControls, theme?.id != skinID else { return nil }
        skinID = theme?.id
        let classic = theme?.classicBitmaps.flatMap { $0["PLEDIT.BMP"] }
            .flatMap { ClassicPlaylistView(bitmap: $0, scroll: scroll) }
        let modern = theme?.modernPlaylist.flatMap { ModernSkinView(skin: $0, accessibilityID: "playlist.modern") }
        let previous = artwork
        guard previous != .native || classic != nil || modern != nil else { return nil }

        let hadFocus = window?.firstResponder === table
        let anchor = table.rows(in: scroll.contentView.bounds).location
        NSLayoutConstraint.deactivate(nativeConstraints)
        scroll.removeFromSuperview()
        classicView?.removeFromSuperview()
        modernView?.removeFromSuperview()
        classicView = classic
        modernView = modern
        nativeControls.isHidden = classic != nil || modern != nil
        nativeControls.controls.isHidden = nativeControls.isHidden
        table.headerView = nativeControls.isHidden ? nil : columnHeader
        table.rowHeight = classic == nil ? (glassAppearance && modern == nil ? Self.glassRowHeight : 17) : 13
        table.intercellSpacing = classic == nil ? NSSize(width: 3, height: 2) : .zero
        scroll.hasVerticalScroller = classic == nil
        scroll.borderType = nativeControls.isHidden ? .noBorder : .bezelBorder
        scroll.drawsBackground = modern == nil
        scroll.contentView.drawsBackground = modern == nil
        table.menu = modern == nil ? nil : makePlaylistMenu()

        if let classic {
            classic.frame = content.bounds
            content.addSubview(classic)
            scroll.translatesAutoresizingMaskIntoConstraints = true
            classic.addSubview(scroll, positioned: .below, relativeTo: classic.subviews.first)
            classic.needsLayout = true
            classic.onAction = { [weak self] action, anchor in self?.performClassic(action, from: anchor) }
        } else if let modern, let area = modern.playlistArea {
            content.addSubview(modern)
            scroll.translatesAutoresizingMaskIntoConstraints = true
            scroll.frame = area.bounds
            scroll.autoresizingMask = [.width, .height]
            area.clipsToBounds = true
            area.addSubview(scroll)
            modern.menu = makePlaylistMenu()
            modern.onAction = { [weak self] action, anchor in self?.performModern(action, from: anchor) }
        } else {
            scroll.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(scroll, positioned: .below, relativeTo: nativeControls)
            NSLayoutConstraint.activate(nativeConstraints)
        }

        applyPalette(palette)
        content.layoutSubtreeIfNeeded()
        if entries.indices.contains(anchor) {
            let clip = scroll.contentView
            let top = table.rect(ofRow: anchor).minY
            let extent = max(0, table.frame.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: min(top, extent)))
            scroll.reflectScrolledClipView(clip)
        }
        if hadFocus { window?.makeFirstResponder(table) }
        refresh()
        return artwork == previous ? nil : artwork
    }

    private var artwork: PanelArtwork {
        if let modernView { return .modern(modernView.frame.size) }
        return classicView == nil ? .native : .classic
    }

    private func performModern(_ action: ModernSkin.Action, from anchor: NSView) {
        switch action {
        case .playlistAdd, .open: performClassic(.add, from: anchor)
        case .playlistRemove: performClassic(.remove, from: anchor)
        case .playlistSelect: performClassic(.selection, from: anchor)
        case .playlistDetails: performClassic(.details, from: anchor)
        case .playlistFiles: performClassic(.files, from: anchor)
        case .playlistMenu:
            makePlaylistMenu().popUp(positioning: nil, at: CGPoint(x: 0, y: anchor.bounds.maxY), in: anchor)
        case .close: performClassic(.close, from: anchor)
        case .minimize: window?.performMiniaturize(nil)
        default: onModernTransport?(action)
        }
    }

    private func makePlaylistMenu() -> NSMenu {
        let menu = NSMenu()
        for control in [add, remove, clear] {
            let item = NSMenuItem(title: control.title, action: control.action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for entry in files.itemArray.dropFirst() {
            let item = NSMenuItem(title: entry.title, action: entry.action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    private func performClassic(_ action: ClassicPlaylistView.Action, from anchor: NSView) {
        let choices: [(String, Selector, Bool)]
        switch action {
        case .add:
            addFiles()
            return
        case .remove:
            choices = [
                ("remove", #selector(removeSelection), !selectedIDs.isEmpty),
                ("clear", #selector(clearQueue), !entries.isEmpty || importTask != nil)
            ]
        case .selection:
            choices = [
                ("classic.playlist.selectAll", #selector(selectAllTracks), !entries.isEmpty),
                ("classic.playlist.selectNone", #selector(deselectAllTracks), !selectedIDs.isEmpty)
            ]
        case .details:
            choices = [("playlist.relink", #selector(locateSelectedFile), selectedIDs.count == 1)]
        case .files:
            choices = files.itemArray.dropFirst().compactMap { item in
                item.action.map { (item.title, $0, item.isEnabled) }
            }
        case .close:
            window?.performClose(nil)
            return
        case .previous:
            player.perform { $0.previous() }
            return
        case .play:
            player.perform { $0.play() }
            return
        case .pause:
            player.perform { $0.pause() }
            return
        case .stop:
            player.perform { $0.stop() }
            return
        case .next:
            player.perform { $0.next() }
            return
        case .scrollUp, .scrollDown:
            return
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, selector, enabled) in choices {
            let item = NSMenuItem(title: action == .files ? title : localized(title), action: selector, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: .zero, in: anchor)
    }

    @objc private func selectAllTracks() { table.selectAll(nil) }

    @objc private func deselectAllTracks() { table.deselectAll(nil) }

    func refresh() {
        let state = player.state
        let currentID = state.active?.id
        let changedTrack = activeID != currentID
        let indicator: PlaybackIndicator = switch state.phase {
        case .playing: .playing
        case .paused: .paused
        case .loading, .seeking: changedTrack ? .stopped : playbackIndicator
        case .idle, .ready, .stopped, .failed: .stopped
        }
        let changedIndicator = playbackIndicator != indicator
        playbackIndicator = indicator
        if entries != state.entries || changedTrack {
            let selection = selectedIDs
            if entries.map(\.id) != state.entries.map(\.id) { stopHover() }
            entries = state.entries
            activeID = currentID
            reloadRows(keeping: selection)
        } else if changedIndicator, let row = entries.firstIndex(where: { $0.id == currentID }) {
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }
        let duration = state.durationSummary
        let total = Int(duration.known.rounded(.down))
        let time = String(format: "%d:%02d", total / 60, total % 60)
        let summary = "\(entries.count) · \(time)\(duration.isIncomplete ? "+" : "")"
        if footer.stringValue != summary {
            footer.stringValue = summary
            (window as? RetroAmpPanelWindow)?.refreshGlassRendering()
        }
        let summaryLabel = String(
            format: localized(duration.isIncomplete ? "playlist.partialSummary" : "playlist.summary"),
            entries.count, time
        )
        footer.setAccessibilityLabel(summaryLabel)
        classicView?.refresh(summary: footer.stringValue, accessibilityLabel: summaryLabel,
                             color: palette.foreground.appKit)
        updateButtons()
    }

    func refreshMetadata() {
        guard !entries.isEmpty else { return }
        reloadRows(keeping: selectedIDs)
    }

    private func reloadRows(keeping selection: Set<UUID>) {
        groups = PlaylistGroups.indices(for: entries.map(\.url)) { self.metadata[$0].album }
        table.reloadData()
        table.selectRowIndexes(IndexSet(entries.indices.filter { selection.contains(entries[$0].id) }),
                               byExtendingSelection: false)
    }

    private func hover(row: Int?, at point: CGPoint) {
        guard let row, entries.indices.contains(row) else {
            hoveredTrack = nil
            hoverTask?.cancel()
            guard metadataPopover?.isShown == true else { return }
            hoverTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(230))
                guard !Task.isCancelled, let self else { return }
                let frame = self.metadataPopover?.contentViewController?.view.window?.frame
                if frame?.contains(NSEvent.mouseLocation) != true { self.stopHover() }
            }
            return
        }
        let id = entries[row].id
        guard hoveredTrack != id else { return }
        stopHover()
        hoveredTrack = id
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, self.hoveredTrack == id, self.window?.isVisible == true,
                  self.entries.indices.contains(row), self.entries[row].id == id else { return }
            self.showMetadata(for: self.entries[row], at: point, row: row)
        }
    }

    private func stopHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hoveredTrack = nil
        metadataPopover?.close()
        metadataPopover = nil
    }

    private func showMetadata(for entry: QueueEntry, at point: CGPoint, row: Int) {
        let tags = metadata[entry.url]
        let title = tags.title ?? entry.title ?? entry.url.deletingPathExtension().lastPathComponent
        var values = tags.details
        values["title"] = title
        values["artist"] = tags.artist
        values["album"] = tags.album
        if let duration = entry.duration {
            values["duration"] = Duration.seconds(duration).formatted(
                .units(allowed: [.minutes, .seconds], width: .abbreviated).locale(AppLanguage.locale)
            )
            values.removeValue(forKey: "approximate duration in seconds")
        }
        let leading = ["artist", "album", "title"]
        let keys = leading + values.keys.filter { !leading.contains($0) }.sorted()
        let text = NSMutableAttributedString()
        for key in keys {
            guard let value = values[key] else { continue }
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            let lookup = "playlist.metadata." + key.replacingOccurrences(of: " ", with: ".")
            let translation = localized(lookup)
            let label = translation == lookup ? key.capitalized : translation
            text.append(NSAttributedString(string: label + "  ", attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor
            ]))
            text.append(NSAttributedString(string: value, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor
            ]))
        }
        let width: CGFloat = 344
        let measured = text.boundingRect(with: CGSize(width: width - 34, height: CGFloat.greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        let height = ceil(measured) + 22
        let size = CGSize(width: width, height: min(300, max(42, height)))
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: width, height: max(size.height, height)))
        editor.setAccessibilityIdentifier("playlist.metadataTooltip")
        editor.isEditable = false
        editor.isSelectable = false
        editor.drawsBackground = false
        editor.textContainerInset = CGSize(width: 11, height: 10)
        editor.textContainer?.widthTracksTextView = true
        editor.autoresizingMask = [.width]
        editor.textStorage?.setAttributedString(text)
        let scroll = MetadataTooltipScrollView(frame: CGRect(origin: .zero, size: size))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = height > size.height
        scroll.documentView = editor
        scroll.onExit = { [weak self] in self?.stopHover() }
        let controller = NSViewController()
        controller.view = scroll
        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.animates = false
        popover.contentViewController = controller
        popover.contentSize = size
        metadataPopover = popover
        let rowFrame = table.rect(ofRow: row)
        let target = CGRect(x: point.x - 6, y: rowFrame.minY, width: 12, height: rowFrame.height)
        popover.show(relativeTo: target, of: table, preferredEdge: .maxY)
    }

    private var selectedIDs: Set<UUID> {
        Set(table.selectedRowIndexes.compactMap { entries.indices.contains($0) ? entries[$0].id : nil })
    }

    private func updateButtons() {
        remove.isEnabled = !selectedIDs.isEmpty
        let importing = importTask != nil
        let cancelling = importTask?.isCancelled == true
        let addTitle = localized(cancelling ? "playlist.cancelling" : importing ? "cancel" : "add")
        if add.title != addTitle {
            add.title = addTitle
            add.setAccessibilityLabel(addTitle)
            add.toolTip = addTitle
            if footerUsesIcons {
                add.image = NSImage(systemSymbolName: importing ? "xmark" : "plus", accessibilityDescription: nil)
            }
            (window as? RetroAmpPanelWindow)?.refreshGlassRendering()
        }
        add.isEnabled = !cancelling
        clear.isEnabled = !entries.isEmpty || importing
        files.itemArray.first { $0.action == #selector(importPlaylist) }?.isEnabled = !importing
        classicView?.setImportState(importing: importing, cancelling: cancelling)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let tags = metadata[entry.url]
        let active = entry.id == activeID
        let name = tags.title ?? entry.title ?? entry.url.deletingPathExtension().lastPathComponent
        let title = entry.isUnavailable ? String(format: localized("playlist.unavailable"), name) : name

        let font: NSFont
        if classicView != nil {
            font = palette.playlistFontName.flatMap { NSFont(name: $0, size: 9) } ?? .systemFont(ofSize: 9)
        } else if glassAppearance {
            font = NSFont(name: "Menlo-Regular", size: 17) ?? .monospacedSystemFont(ofSize: 17, weight: .regular)
        } else {
            font = .systemFont(ofSize: NSFont.systemFontSize)
        }
        let skinColors = modernView?.playlistColors
        let baseInk = (skinColors?.text ?? palette.foreground).appKit
        let currentInk = (skinColors?.current ?? (classicView != nil ? palette.playing : palette.foreground)).appKit
        let (artistInk, albumInk) = playlistTagInks(for: baseInk)
        let titleInk = entry.isUnavailable ? NSColor.secondaryLabelColor : (active ? currentInk : baseInk)
        let line = NSMutableAttributedString()
        func append(_ value: String, ink: NSColor) {
            line.append(NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: ink]))
        }
        var accessible: [String] = []
        if let artist = tags.artist {
            append(artist, ink: artistInk)
            append(" — ", ink: baseInk.withAlphaComponent(0.64))
            accessible.append(String(format: localized("playlist.artistValue"), artist))
        }
        if let album = tags.album {
            append(album, ink: albumInk)
            append(" — ", ink: baseInk.withAlphaComponent(0.64))
            accessible.append(String(format: localized("playlist.albumValue"), album))
        }
        append(title, ink: titleInk)
        accessible.append(active ? String(format: localized("playlist.current"), title) : title)
        if active { accessible.append(localized(playbackIndicator.rawValue)) }
        let label = NSTextField(labelWithAttributedString: line)
        label.setAccessibilityIdentifier("playlist.track")
        label.setAccessibilityLabel(accessible.joined(separator: ", "))
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        label.allowsExpansionToolTips = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSView()
        cell.clipsToBounds = true
        cell.addSubview(label)
        let scrollbarGutter = modernView != nil && scroll.scrollerStyle == .overlay
            ? NSScroller.scrollerWidth(for: scroll.verticalScroller?.controlSize ?? .regular, scrollerStyle: .overlay)
            : 0
        let leading = if active {
            addPlaybackIndicator(to: cell, pointSize: font.pointSize, color: currentInk)
        } else {
            cell.leadingAnchor
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leading, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4 - scrollbarGutter),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        if glassAppearance { (window as? RetroAmpPanelWindow)?.refreshGlassRendering() }
        return cell
    }

    private func addPlaybackIndicator(to cell: NSView, pointSize: CGFloat, color: NSColor) -> NSLayoutXAxisAnchor {
        let indicator = NSImageView()
        indicator.image = NSImage(systemSymbolName: playbackIndicator.symbol, accessibilityDescription: nil)
        indicator.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize * 0.8, weight: .semibold)
        indicator.imageScaling = .scaleProportionallyDown
        indicator.contentTintColor = color
        indicator.setAccessibilityElement(false)
        indicator.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(indicator)
        NSLayoutConstraint.activate([
            indicator.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            indicator.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            indicator.widthAnchor.constraint(equalToConstant: ceil(pointSize)),
            indicator.heightAnchor.constraint(equalTo: indicator.widthAnchor)
        ])
        return indicator.trailingAnchor
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let selection = modernView?.playlistColors?.selection?.appKit ??
            (classicView == nil ? nil : (palette.playlistSelection ?? palette.accent).appKit)
        let group = groups.indices.contains(row) ? groups[row] : 0
        let beginsGroup = row > 0 && groups.indices.contains(row) && group != groups[row - 1]
        return PlaylistGroupRow(group: group, beginsGroup: beginsGroup, selection: selection)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }

    @objc private func addFiles() {
        if let importTask {
            importTask.cancel()
            updateButtons()
            return
        }
        guard let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.importFiles(panel.urls) }
        }
    }

    @objc private func importPlaylist() {
        guard importTask == nil, let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.m3uPlaylist, UTType(filenameExtension: "m3u8") ?? .plainText,
                                     UTType(filenameExtension: "pls") ?? .plainText]
        let encoding = NSPopUpButton()
        encoding.addItems(withTitles: ["UTF-8", "UTF-8 / Windows-1251", "UTF-8 / Windows-1252"])
        encoding.setAccessibilityLabel(localized("playlist.encoding"))
        encoding.sizeToFit()
        panel.accessoryView = encoding
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            let legacy: String.Encoding? = switch encoding.indexOfSelectedItem {
            case 1: .windowsCP1251
            case 2: .windowsCP1252
            default: nil
            }
            self?.readPlaylist(url, legacy: legacy)
        }
    }

    private func readPlaylist(_ url: URL, legacy: String.Encoding?) {
        guard importTask == nil else { return }
        let format = PlaylistFile.Format(rawValue: url.pathExtension.lowercased())
        guard let format else {
            showError("playlist.readError")
            return
        }
        runImport(failure: "playlist.readError") {
            let access = LocalFileAccess(selectedURL: url)
            let records = try withExtendedLifetime(access) {
                try Task.checkCancellation()
                let file = try FileHandle(forReadingFrom: access.url)
                defer { try? file.close() }
                let data = try file.read(upToCount: PlaylistFile.maxBytes + 1) ?? Data()
                return try PlaylistFile.parse(data, from: access.url, format: format, legacyEncoding: legacy)
            }
            let entries = try records.compactMap { record -> QueueEntry? in
                try Task.checkCancellation()
                guard let fileURL = record.url else { return nil }
                return selectedAudioFile(fileURL, title: record.title, duration: record.duration,
                                         isUnavailable: !FileManager.default.isReadableFile(atPath: fileURL.path))
            }
            return ImportBatch(entries: entries, skipped: records.count - entries.count)
        }
    }

    @objc private func exportM3U8() { exportPlaylist(as: .m3u8) }
    @objc private func exportPLS() { exportPlaylist(as: .pls) }

    private func exportPlaylist(as format: PlaylistFile.Format) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = applicationName + "." + format.rawValue
        if let type = UTType(filenameExtension: format.rawValue) {
            panel.allowedContentTypes = [type]
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let destination = panel.url else { return }
            self.writePlaylist(self.player.state.entries, as: format, to: destination)
        }
    }

    private func writePlaylist(_ entries: [QueueEntry], as format: PlaylistFile.Format, to destination: URL) {
        Task { [weak self] in
            do {
                try await Task.detached {
                    let access = LocalFileAccess(selectedURL: destination)
                    try withExtendedLifetime(access) {
                        try PlaylistFile.export(entries, format: format).write(to: access.url, options: .atomic)
                    }
                }.value
            } catch {
                self?.showError("playlist.writeError")
            }
        }
    }

    @objc private func locateSelectedFile() {
        guard let window, table.selectedRowIndexes.count == 1,
              let entry = entries.first(where: { $0.id == selectedIDs.first }) else {
            showError("playlist.selectOne")
            return
        }
        if player.state.active?.id == entry.id, !entry.isUnavailable {
            showError("playlist.relinkUnavailableOnly")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let replacement = selectedAudioFile(url, id: entry.id, title: entry.title)
            self.player.perform {
                $0.relink(replacement)
                return []
            }
        }
    }

    @objc private func removeSelection() {
        let ids = selectedIDs
        player.perform {
            $0.remove(ids)
            return []
        }
    }

    @objc private func clearQueue() {
        importTask?.cancel()
        player.perform { $0.clear() }
    }

    @objc private func playClicked() { play(row: table.clickedRow) }

    private func play(row: Int) {
        guard entries.indices.contains(row) else { return }
        let id = entries[row].id
        player.perform { $0.open(id, autoplay: true) }
    }

    private func importFiles(_ urls: [URL]) {
        runImport(failure: "importError", empty: "noAudioFiles") {
            let entries = try urls.flatMap { url in
                try Task.checkCancellation()
                let access = LocalFileAccess(selectedURL: url)
                return try withExtendedLifetime(access) {
                    try Self.audioFiles(in: [access.url]).map { file in
                        try Task.checkCancellation()
                        return selectedAudioFile(file)
                    }
                }
            }
            return ImportBatch(entries: entries)
        }
    }

    private func runImport(failure: String, empty: String? = nil,
                           work: @escaping @Sendable () throws -> ImportBatch) {
        guard importTask == nil else { return }
        let task = Task.detached(priority: .userInitiated, operation: work)
        importTask = task
        updateButtons()
        Task { [weak self] in
            let result = await task.result
            guard let self else { return }
            self.importTask = nil
            self.updateButtons()
            guard !task.isCancelled else { return }
            switch result {
            case let .success(batch):
                if !batch.entries.isEmpty {
                    self.player.perform {
                        $0.append(batch.entries)
                        return []
                    }
                } else if let empty {
                    self.showError(empty)
                }
                if batch.skipped > 0 {
                    let details = String(format: localized("playlist.skipped"), batch.skipped)
                    self.showError("playlist.unsupported", detail: details)
                }
            case .failure(is CancellationError):
                return
            case .failure:
                self.showError(failure)
            }
        }
    }

    nonisolated static func audioFiles(in inputs: [URL], limit: Int = .max) throws -> [URL] {
        var result: [URL] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        for input in inputs where input.isFileURL {
            try Task.checkCancellation()
            let info = try input.resourceValues(forKeys: keys)
            guard info.isSymbolicLink != true else { continue }
            if info.isDirectory == true {
                var failure: (any Error)?
                guard let files = FileManager.default.enumerator(
                    at: input, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles],
                    errorHandler: { _, error in failure = error; return false }
                ) else { throw CocoaError(.fileReadUnknown) }
                var matches: [URL] = []
                for case let file as URL in files {
                    try Task.checkCancellation()
                    let properties = try file.resourceValues(forKeys: keys)
                    if properties.isSymbolicLink == true {
                        files.skipDescendants()
                    } else if properties.isRegularFile == true, isAudio(file) {
                        matches.append(file)
                        if matches.count + result.count > limit { throw CocoaError(.fileReadTooLarge) }
                    }
                }
                if let failure { throw failure }
                result.append(contentsOf: matches.sorted { $0.path < $1.path })
            } else if info.isRegularFile == true, isAudio(input) {
                result.append(input)
                if result.count > limit { throw CocoaError(.fileReadTooLarge) }
            }
        }
        return result
    }

    nonisolated private static func isAudio(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
    }

    private func showError(_ key: String, detail: String = "") {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = localized(key)
        alert.informativeText = detail
        alert.addButton(withTitle: localized("ok"))
        alert.beginSheetModal(for: window)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = NSPasteboardItem()
        item.setString(entries[row].id.uuidString, forType: rowType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        if info.draggingSource as? NSTableView === tableView {
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }
        guard importTask == nil, !droppedFiles(info).isEmpty else { return [] }
        tableView.setDropRow(entries.count, dropOperation: .above)
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        if info.draggingSource as? NSTableView === tableView {
            let ids = Set((info.draggingPasteboard.pasteboardItems ?? []).compactMap {
                $0.string(forType: rowType).flatMap(UUID.init(uuidString:))
            })
            let moving = entries.filter { ids.contains($0.id) }
            guard !moving.isEmpty else { return false }
            let before = min(max(row, 0), entries.count)
            let offset = entries.prefix(before).filter { !ids.contains($0.id) }.count
            var ordered = entries.filter { !ids.contains($0.id) }
            ordered.insert(contentsOf: moving, at: offset)
            player.perform {
                $0.reorder(ordered.map(\.id))
                return []
            }
            return true
        }
        let urls = droppedFiles(info)
        guard !urls.isEmpty, importTask == nil else { return false }
        importFiles(urls)
        return true
    }

    private func droppedFiles(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }
}

private final class PlaylistTable: NSTableView {
    var onDelete: (() -> Void)?
    var onPlay: (() -> Void)?
    var onHover: ((Int?, CGPoint) -> Void)?
    var onStopHover: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverTrackingArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { updateHover(event) }
    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseExited(with event: NSEvent) { onHover?(nil, .zero) }

    override func scrollWheel(with event: NSEvent) {
        onStopHover?()
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onStopHover?()
        super.mouseDown(with: event)
    }

    private func updateHover(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = row(at: point)
        onHover?(index < 0 || !visibleRect.contains(point) ? nil : index, point)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case "\u{7F}", "\u{F728}": onDelete?()
        case "\r": onPlay?()
        default: super.keyDown(with: event)
        }
    }
}


private final class MetadataTooltipScrollView: NSScrollView {
    var onExit: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverTrackingArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseExited(with event: NSEvent) { onExit?() }
}

private final class PlaylistGroupRow: NSTableRowView {
    private let tint: NSColor
    private let beginsGroup: Bool
    private let selectionColor: NSColor?

    init(group: Int, beginsGroup: Bool, selection: NSColor?) {
        tint = group.isMultiple(of: 2)
            ? NSColor(srgbRed: 0.29, green: 0.59, blue: 0.84, alpha: 1)
            : NSColor(srgbRed: 0.65, green: 0.42, blue: 0.81, alpha: 1)
        self.beginsGroup = beginsGroup
        selectionColor = selection
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        tint.withAlphaComponent(0.14).setFill()
        dirtyRect.intersection(bounds).fill()
        if beginsGroup {
            tint.withAlphaComponent(0.68).setFill()
            let y = isFlipped ? bounds.minY : bounds.maxY - 1
            CGRect(x: bounds.minX, y: y, width: bounds.width, height: 1).intersection(dirtyRect).fill()
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard let selectionColor else {
            super.drawSelection(in: dirtyRect)
            return
        }
        selectionColor.setFill()
        dirtyRect.fill()
    }
}
