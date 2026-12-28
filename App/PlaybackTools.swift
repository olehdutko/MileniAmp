import AppKit
import AVFoundation
import PlayerDomain
import StorageKit
import ThemeKit

@MainActor
final class MiniPlayer: NSWindowController {
    private let player: PlayerController
    private let track = NSTextField(labelWithString: "")
    private let play = NSButton()
    private let previous = NSButton()
    private let next = NSButton()
    private let pin = NSButton()
    var onShowFullPlayer: (() -> Void)?

    var isPinned: Bool { window?.level == .floating }

    init(player: PlayerController, pinned: Bool) {
        self.player = player
        let panel = RetroAmpPanelWindow(contentRect: CGRect(x: 0, y: 0, width: 344, height: 154),
                                       styleMask: .borderless, backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = localized("mini.title")
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.level = pinned ? .floating : .normal
        panel.center()
        let content = NSView(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = content
        let shell = GlassPanelShell(frame: content.bounds)
        shell.autoresizingMask = [.width, .height]
        content.addSubview(shell)

        track.font = NSFont(name: "Menlo-Bold", size: 16) ?? .monospacedSystemFont(ofSize: 16, weight: .semibold)
        track.textColor = ThemePalette.glass.foreground.appKit
        track.lineBreakMode = .byTruncatingTail
        track.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        track.setAccessibilityIdentifier("mini.track")
        configure(previous, symbol: "backward.end.fill", label: "previous", id: "mini.previous", action: #selector(goBack))
        configure(play, symbol: "play.fill", label: "play", id: "mini.playPause", action: #selector(togglePlayback))
        configure(next, symbol: "forward.end.fill", label: "next", id: "mini.next", action: #selector(goNext))
        configure(pin, symbol: "pin", label: "mini.pin", id: "mini.pin", action: #selector(togglePin))
        pin.setAccessibilityRole(.checkBox)
        let expand = NSButton()
        configure(expand, symbol: "arrow.up.left.and.arrow.down.right", label: "mini.fullPlayer",
                  id: "mini.fullPlayer", action: #selector(showFullPlayer))
        let titleRow = NSStackView(views: [track, NSView(), expand])
        titleRow.alignment = .centerY
        titleRow.spacing = 8
        let controls = NSStackView(views: [previous, play, next, NSView(), pin])
        controls.spacing = 8
        controls.alignment = .centerY
        let layout = NSStackView(views: [titleRow, controls])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 10
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        if #available(macOS 26, *) { _ = GlassControlPlate(behind: controls, in: layout) }
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -30),
            layout.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            titleRow.widthAnchor.constraint(equalTo: layout.widthAnchor),
            controls.widthAnchor.constraint(equalTo: layout.widthAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ button: NSButton, symbol: String, label: String, id: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.bezelStyle = .rounded
        button.contentTintColor = ThemePalette.glass.foreground.appKit
        button.toolTip = localized(label)
        button.setAccessibilityLabel(localized(label))
        button.setAccessibilityIdentifier(id)
        button.target = self
        button.action = action
    }

    func refresh() {
        let state = player.state
        let label = localized(state.phase == .playing ? "pause" : "play")
        track.stringValue = state.active?.title ?? state.active?.url.deletingPathExtension().lastPathComponent ?? localized("noTrack")
        play.image = NSImage(systemSymbolName: state.phase == .playing ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        play.setAccessibilityLabel(label)
        play.toolTip = label
        play.isEnabled = !state.entries.isEmpty || state.active != nil
        previous.isEnabled = play.isEnabled
        next.isEnabled = play.isEnabled
        pin.image = NSImage(systemSymbolName: isPinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        pin.contentTintColor = (isPinned ? ThemePalette.glass.accent : ThemePalette.glass.foreground).appKit
        pin.setAccessibilityValue(isPinned ? 1 : 0)
    }

    @objc private func togglePin() {
        window?.level = isPinned ? .normal : .floating
        refresh()
    }
    @objc private func showFullPlayer() { onShowFullPlayer?() }
    @objc private func goBack() { player.perform { $0.previous() } }
    @objc private func goNext() { player.perform { $0.next() } }
    @objc private func togglePlayback() { player.perform { $0.phase == .playing ? $0.pause() : $0.play() } }
}

@MainActor
final class QueueBrowser: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let player: PlayerController
    private let search = NSSearchField()
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private var folderID: UUID?
    private var contents: [QueueEntry] = []
    private var results: [QueueEntry] = []
    private var tags: [URL: [String]] = [:]
    private var indexing: Task<Void, Never>?

    init(player: PlayerController) {
        self.player = player
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 450, height: 325),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.minSize = CGSize(width: 310, height: 210)
        panel.center()
        let content = NSView()
        panel.contentView = content

        search.placeholderString = localized("queueSearch.placeholder")
        search.setAccessibilityLabel(localized("queueSearch.title"))
        search.setAccessibilityIdentifier("queueSearch.field")
        search.delegate = self
        let column = NSTableColumn(identifier: .init("queueSearch.track"))
        column.title = localized("track")
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(playClicked)
        table.setAccessibilityIdentifier("queueSearch.results")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        summary.textColor = .secondaryLabelColor

        let layout = NSStackView(views: [search, scroll, summary])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 8
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            layout.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            search.widthAnchor.constraint(equalTo: layout.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: layout.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func open(folderID: UUID? = nil, name: String? = nil) {
        self.folderID = folderID
        window?.title = name ?? localized("queueSearch.title")
        search.stringValue = ""
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(search)
        refresh()
        filter()
    }

    func refresh() {
        guard window?.isVisible == true else { return }
        let snapshot = player.state.entries
        let next = folderID.map { id in snapshot.filter { $0.watchedFolderID == id } } ?? snapshot
        if contents != next {
            contents = next
            filter()
        }
        guard indexing == nil else { return }
        var seen = Set<URL>()
        let files = next.filter { tags[$0.url] == nil && seen.insert($0.url).inserted }
        guard !files.isEmpty else { return }
        indexing = Task.detached(priority: .utility) { [weak self] in
            var batch: [URL: [String]] = [:]
            for entry in files {
                guard !Task.isCancelled else { return }
                batch[entry.url] = await Self.metadata(for: entry)
                if batch.count >= 16 {
                    await self?.accept(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
            await self?.accept(batch, done: true)
        }
    }

    private nonisolated static func metadata(for entry: QueueEntry) async -> [String] {
        guard let access = try? entry.openPlaybackAccess() else { return [] }
        let asset = AVURLAsset(url: access.url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        var strings: [String] = []
        for item in metadata where [.commonKeyTitle, .commonKeyArtist, .commonKeyAlbumName].contains(item.commonKey) {
            if let value = try? await item.load(.stringValue), !value.isEmpty { strings.append(value) }
        }
        withExtendedLifetime(access) {}
        return strings
    }

    private func accept(_ batch: [URL: [String]], done: Bool = false) {
        tags.merge(batch) { _, new in new }
        if !search.stringValue.isEmpty { filter() }
        if done {
            indexing = nil
            refresh()
        }
    }

    private func filter() {
        let selected = results.indices.contains(table.selectedRow) ? results[table.selectedRow].id : nil
        results = contents.filter { $0.matchesSearch(search.stringValue, metadata: tags[$0.url] ?? []) }
        table.reloadData()
        if let row = results.firstIndex(where: { $0.id == selected }) ?? results.indices.first {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        summary.stringValue = String(format: localized("queueSearch.count"), results.count)
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) {
            play(row: table.selectedRow)
            return true
        }
        if selector == #selector(NSResponder.moveDown(_:)) || selector == #selector(NSResponder.moveUp(_:)) {
            guard !results.isEmpty else { return true }
            let next = table.selectedRow + (selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            let row = min(max(0, next), results.count - 1)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
            return true
        }
        return false
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = results[row]
        let label = NSTextField(labelWithString: entry.title ?? entry.url.deletingPathExtension().lastPathComponent)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    @objc private func playClicked() { play(row: table.clickedRow) }

    private func play(row: Int) {
        guard results.indices.contains(row) else { return }
        let id = results[row].id
        player.perform { $0.open(id, autoplay: true) }
    }
}

@MainActor
final class FolderPlaylists {
    private let player: PlayerController
    private var worker: Task<Void, Never>?
    private var pending = false
    private(set) var sources: [FolderPlaylist] = []
    private(set) var unavailable: Set<UUID> = []
    var onStatusChange: (() -> Void)?

    init(player: PlayerController) { self.player = player }

    func restore(_ sources: [FolderPlaylist]) {
        self.sources = sources
    }

    func add(_ url: URL, securityScoped: Bool) throws {
        let standardized = url.standardizedFileURL
        if sources.contains(where: { source in
            let access = try? LocalFileAccess.openBookmark(source.bookmark, scoped: source.securityScoped)
            return access?.url.standardizedFileURL == standardized
        }) { return }
        guard sources.count < 32 else { throw CocoaError(.fileReadTooLarge) }
        let source = try FolderPlaylist(url: url, securityScoped: securityScoped)
        sources.append(source)
        onStatusChange?()
        refresh()
    }

    func remove(_ id: UUID) {
        sources.removeAll { $0.id == id }
        unavailable.remove(id)
        player.perform {
            $0.updateWatchedFolder(id, present: [], additions: [])
            return []
        }
        onStatusChange?()
    }

    func refresh() {
        guard !sources.isEmpty else { return }
        guard worker == nil else { pending = true; return }
        let sources = self.sources
        var existing: [UUID: Set<URL>] = [:]
        for entry in player.state.entries {
            guard let id = entry.watchedFolderID else { continue }
            existing[id, default: []].insert(entry.url.standardizedFileURL)
        }
        let existingFiles = existing
        worker = Task.detached(priority: .utility) { [weak self] in
            for source in sources {
                guard !Task.isCancelled else { return }
                do {
                    let access = try LocalFileAccess.openBookmark(source.bookmark, scoped: source.securityScoped)
                    let info = try access.url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard info.isDirectory == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadNoSuchFile) }
                    let files = try PlaylistWindow.audioFiles(in: [access.url], limit: 10_000)
                    var additions: [QueueEntry] = []
                    for file in files where existingFiles[source.id]?.contains(file.standardizedFileURL) != true {
                        try Task.checkCancellation()
                        var entry = QueueEntry.selectedFile(file, readOnlySecurityScope: source.securityScoped)
                        guard entry.bookmark != nil else { throw CocoaError(.fileReadNoPermission) }
                        entry.watchedFolderID = source.id
                        additions.append(entry)
                    }
                    await self?.apply(source.id, files: Set(files.map(\.standardizedFileURL)), additions: additions)
                    withExtendedLifetime(access) {}
                } catch is CancellationError {
                    return
                } catch {
                    await self?.markUnavailable(source.id)
                }
            }
            await self?.completed()
        }
    }

    private func apply(_ id: UUID, files: Set<URL>, additions: [QueueEntry]) {
        guard sources.contains(where: { $0.id == id }) else { return }
        if unavailable.remove(id) != nil { onStatusChange?() }
        let old = player.state.entries
        if additions.isEmpty && !old.contains(where: { $0.watchedFolderID == id && !files.contains($0.url.standardizedFileURL) }) { return }
        player.perform {
            $0.updateWatchedFolder(id, present: files, additions: additions)
            return []
        }
    }

    private func markUnavailable(_ id: UUID) {
        guard sources.contains(where: { $0.id == id }), unavailable.insert(id).inserted else { return }
        onStatusChange?()
    }

    private func completed() {
        worker = nil
        if pending {
            pending = false
            refresh()
        }
    }

    func stop() {
        pending = false
        worker?.cancel()
        worker = nil
    }
}
