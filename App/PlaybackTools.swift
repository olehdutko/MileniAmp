import AppKit
import AudioKit
import AVFoundation
import AudioToolbox
import PlayerDomain
import StorageKit
import ThemeKit

func playlistTagInks(for base: NSColor) -> (artist: NSColor, album: NSColor) {
    let lightInk = base.usingColorSpace(.sRGB).map {
        $0.redComponent * 0.2126 + $0.greenComponent * 0.7152 + $0.blueComponent * 0.0722 >= 0.5
    } ?? true
    let artist = lightInk ? NSColor(srgbRed: 0.55, green: 0.82, blue: 1, alpha: 1)
        : NSColor(srgbRed: 0.09, green: 0.33, blue: 0.49, alpha: 1)
    let album = lightInk ? NSColor(srgbRed: 0.83, green: 0.70, blue: 0.97, alpha: 1)
        : NSColor(srgbRed: 0.42, green: 0.23, blue: 0.50, alpha: 1)
    return (base.blended(withFraction: 0.78, of: artist) ?? artist,
            base.blended(withFraction: 0.78, of: album) ?? album)
}

@MainActor
final class MiniPlayer: NSWindowController {
    private let player: PlayerController
    private let metadata: TrackMetadataIndex
    private let album = NSTextField(labelWithString: "")
    private var metadataInks: (artist: NSColor, album: NSColor)
    private let track = NSTextField(labelWithString: "")
    private let play = NSButton()
    private let previous = NSButton()
    private let next = NSButton()
    private let seek = GlassSlider()
    private let spectrum = VisualizationView()
    private static let spectrumHeight = (VisualizationView.glassHeight * PanelScaling.glassDefault / 2).rounded()
    private static let compactHeight: CGFloat = 76
    private static let transportHeight: CGFloat = 18
    var onShowFullPlayer: (() -> Void)?

    init(player: PlayerController, metadata: TrackMetadataIndex, metadataInks: (artist: NSColor, album: NSColor),
         visualizationMode: VisualizationMode, colors: [ThemeColor]) {
        self.player = player
        self.metadata = metadata
        self.metadataInks = metadataInks
        let panel = RetroAmpPanelWindow(contentRect: CGRect(x: 0, y: 0, width: 248, height: Self.compactHeight),
                                       styleMask: .borderless, backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = localized("mini.title")
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.center()
        let content = MiniPlayerContentView(frame: CGRect(origin: .zero, size: panel.frame.size))
        content.onDoubleClick = { [weak self] in self?.onShowFullPlayer?() }
        panel.contentView = content
        let shell = GlassPanelShell(frame: content.bounds)
        shell.shape = .chamfered
        shell.autoresizingMask = [.width, .height]
        content.addSubview(shell)

        album.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        album.alignment = .center
        album.lineBreakMode = .byTruncatingTail
        album.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        album.setAccessibilityIdentifier("mini.album")
        track.font = NSFont(name: "Menlo-Bold", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .semibold)
        track.textColor = ThemePalette.glass.foreground.appKit
        track.alignment = .center
        track.lineBreakMode = .byTruncatingTail
        track.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        track.setAccessibilityIdentifier("mini.track")
        configure(previous, symbol: "backward.end.fill", label: "previous", id: "mini.previous", action: #selector(goBack))
        configure(play, symbol: "play.fill", label: "play", id: "mini.playPause", action: #selector(togglePlayback))
        configure(next, symbol: "forward.end.fill", label: "next", id: "mini.next", action: #selector(goNext))
        let controls = NSStackView(views: [previous, play, next])
        controls.spacing = 4
        controls.alignment = .centerY
        seek.usesGlass = true
        seek.controlSize = .small
        seek.isContinuous = false
        seek.target = self
        seek.action = #selector(seekPlayback)
        seek.toolTip = localized("position")
        seek.setAccessibilityLabel(localized("position"))
        seek.setAccessibilityIdentifier("mini.seek")
        let timeline = NSStackView(views: [seek])
        seek.rippleHost = timeline
        spectrum.setAccessibilityIdentifier("mini.visualizer")

        let transport = NSStackView(views: [controls, NSView(), spectrum])
        transport.alignment = .centerY
        transport.spacing = 8
        let layout = NSStackView(views: [album, track, transport, timeline])
        layout.orientation = .vertical
        layout.alignment = .centerX
        layout.spacing = 1
        layout.setCustomSpacing(3, after: track)
        layout.setCustomSpacing(4, after: transport)
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 17),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -17),
            layout.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            album.widthAnchor.constraint(equalTo: layout.widthAnchor),
            track.widthAnchor.constraint(equalTo: layout.widthAnchor),
            timeline.widthAnchor.constraint(equalTo: layout.widthAnchor),
            transport.widthAnchor.constraint(equalTo: layout.widthAnchor),
            spectrum.widthAnchor.constraint(equalToConstant: 100),
            spectrum.heightAnchor.constraint(equalToConstant: Self.spectrumHeight)
        ])
        spectrum.colors = colors
        spectrum.isHidden = true
        setVisualizationMode(visualizationMode)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ button: NSButton, symbol: String, label: String, id: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.widthAnchor.constraint(equalToConstant: 28).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.transportHeight).isActive = true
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
        let tags = state.active.map { metadata.tags(for: $0) }
        let artistAndAlbum = [tags?.artist, tags?.album].compactMap { $0 }.joined(separator: ": ")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let heading = NSMutableAttributedString(string: artistAndAlbum, attributes: [
            .font: album.font ?? .monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: metadataInks.album,
            .paragraphStyle: paragraph
        ])
        if let artist = tags?.artist {
            heading.addAttribute(.foregroundColor, value: metadataInks.artist,
                                 range: NSRange(location: 0, length: artist.utf16.count))
        }
        if album.attributedStringValue != heading { album.attributedStringValue = heading }
        album.isHidden = artistAndAlbum.isEmpty
        track.stringValue = state.active.map { metadata.playerTitle(for: $0) ?? "—" } ?? localized("noTrack")
        play.image = NSImage(systemSymbolName: state.phase == .playing ? "pause.fill" : "play.fill", accessibilityDescription: nil)
        play.setAccessibilityLabel(label)
        play.toolTip = label
        play.isEnabled = !state.entries.isEmpty || state.active != nil
        previous.isEnabled = play.isEnabled
        next.isEnabled = play.isEnabled
        seek.isEnabled = state.active?.duration != nil && state.phase != .failed && state.phase != .loading
        seek.maxValue = state.active?.duration ?? 1
        if !seek.isTrackingPointer { seek.doubleValue = state.position }
    }

    func setMetadataInks(_ inks: (artist: NSColor, album: NSColor)) { metadataInks = inks }

    func setVisualizationMode(_ mode: VisualizationMode) {
        let wasHidden = spectrum.isHidden
        spectrum.mode = mode
        guard wasHidden != spectrum.isHidden, let window else { return }
        let height = Self.compactHeight + (spectrum.isHidden ? 0 : max(0, Self.spectrumHeight - Self.transportHeight))
        let frame = NSRect(x: window.frame.minX, y: window.frame.maxY - height, width: window.frame.width, height: height)
        let fitted = window.screen.map { WindowDocking.fit(frame, within: $0.visibleFrame) } ?? frame
        window.setFrame(fitted, display: window.isVisible)
    }

    func setSpectrumColors(_ colors: [ThemeColor]) { spectrum.colors = colors }
    func displaySpectrum(_ frame: [Float]?) { spectrum.display(frame) }
    func clearSpectrum() { spectrum.clear() }

    @objc private func seekPlayback() {
        seek.showRippleDuringDrag()
        player.perform { $0.seek(seek.doubleValue) }
    }

    @objc private func goBack() { player.perform { $0.previous() } }
    @objc private func goNext() { player.perform { $0.next() } }
    @objc private func togglePlayback() { player.perform { $0.phase == .playing ? $0.pause() : $0.play() } }
}

@MainActor
private final class MiniPlayerContentView: NSView {
    var onDoubleClick: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard var target = super.hitTest(point) else { return nil }
        while target !== self {
            if target is NSButton || target is NSSlider { return target }
            guard let parent = target.superview else { break }
            target = parent
        }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        } else if event.clickCount == 1 {
            window?.performDrag(with: event)
        }
    }
}

struct TrackMetadata: Sendable {
    var artist: String?
    var album: String?
    var title: String?
    var details: [String: String] = [:]

    var searchFields: [String] { [artist, album, title].compactMap { $0 } }
}

@MainActor
final class TrackMetadataIndex {
    private struct Source: Sendable, Equatable {
        let entry: QueueEntry

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.entry.url == rhs.entry.url && lhs.entry.bookmark == rhs.entry.bookmark
                && lhs.entry.bookmarkHasSecurityScope == rhs.entry.bookmarkHasSecurityScope
                && lhs.entry.requiresBookmark == rhs.entry.requiresBookmark
                && lhs.entry.cueFolderAccess == rhs.entry.cueFolderAccess
        }
    }

    private var sources: [URL: Source] = [:]
    private var orderedURLs: [URL] = []
    private var loaded: [URL: TrackMetadata] = [:]
    private(set) var playbackTags: [URL: PlaybackTags] = [:]
    private var reading: Task<Void, Never>?
    var onChange: (() -> Void)?

    subscript(url: URL) -> TrackMetadata { loaded[url] ?? TrackMetadata() }

    func tags(for entry: QueueEntry) -> TrackMetadata {
        var tags = self[entry.url]
        if let cue = entry.cueTrack {
            tags.title = entry.title
            tags.artist = cue.performer ?? tags.artist
            tags.album = cue.album ?? tags.album
            tags.details["genre"] = cue.genre ?? tags.details["genre"]
            tags.details["track number"] = String(cue.index)
            tags.details["duration"] = nil
            tags.details["approximate duration in seconds"] = nil
        }
        return tags
    }

    func genrePreset(for entry: QueueEntry, in queue: [QueueEntry]) -> GenreEQPreset? {
        let activeTags = tags(for: entry)
        if let preset = activeTags.details["genre"].flatMap(GenreEQPreset.matching) { return preset }
        let activeFolder = entry.url.deletingLastPathComponent()
        let activeArtist = activeTags.details["album artist"] ?? activeTags.artist
        for candidate in queue {
            let tags = tags(for: candidate)
            guard tags.album == activeTags.album else { continue }
            let sameFolder = candidate.url.deletingLastPathComponent() == activeFolder
            let artist = tags.details["album artist"] ?? tags.artist
            let sameTaggedAlbum = activeTags.album != nil && activeArtist != nil && activeArtist == artist
            guard sameFolder || sameTaggedAlbum else { continue }
            if let preset = tags.details["genre"].flatMap(GenreEQPreset.matching) { return preset }
        }
        return nil
    }

    func playerTitle(for entry: QueueEntry) -> String? {
        if entry.cueTrack != nil { return entry.title ?? entry.url.deletingPathExtension().lastPathComponent }
        guard let tags = loaded[entry.url] else { return nil }
        return tags.title ?? entry.url.deletingPathExtension().lastPathComponent
    }

    func update(_ entries: [QueueEntry], active: QueueEntry? = nil) {
        var next: [URL: Source] = [:]
        var order: [URL] = []
        for entry in entries {
            let url = entry.url
            if let existing = next[url] {
                if existing.entry.bookmark == nil && existing.entry.cueFolderAccess == nil &&
                    (entry.bookmark != nil || entry.cueFolderAccess != nil) { next[url] = Source(entry: entry) }
            } else {
                order.append(url)
                next[url] = Source(entry: entry)
            }
        }
        if let active {
            next[active.url] = next[active.url] ?? Source(entry: active)
            order.removeAll { $0 == active.url }
            order.insert(active.url, at: 0)
        }
        guard next != sources || order != orderedURLs else { return }
        let invalidated = Set(loaded.keys.filter { next[$0] == nil || next[$0] != sources[$0] })
        for url in invalidated {
            loaded.removeValue(forKey: url)
            playbackTags.removeValue(forKey: url)
        }
        sources = next
        orderedURLs = order
        if !invalidated.isEmpty { onChange?() }
        readNextBatch()
    }

    private func readNextBatch() {
        guard reading == nil else { return }
        let batch = Array(orderedURLs.lazy.filter { self.loaded[$0] == nil }.compactMap { self.sources[$0] }.prefix(24))
        guard !batch.isEmpty else { return }
        reading = Task.detached(priority: .utility) { [weak self] in
            var result: [(Source, TrackMetadata)] = []
            for source in batch {
                guard !Task.isCancelled else { return }
                result.append((source, await Self.read(source.entry)))
            }
            await self?.accept(result)
        }
    }

    private func accept(_ result: [(Source, TrackMetadata)]) {
        var updated = false
        for (source, tags) in result where sources[source.entry.url] == source {
            loaded[source.entry.url] = tags
            playbackTags[source.entry.url] = PlaybackTags(artist: tags.artist, albumArtist: tags.details["album artist"],
                                                           album: tags.album, genre: tags.details["genre"])
            updated = true
        }
        reading = nil
        if updated { onChange?() }
        readNextBatch()
    }

    private nonisolated static func read(_ entry: QueueEntry) async -> TrackMetadata {
        guard let access = try? entry.openPlaybackAccess() else { return TrackMetadata() }
        let asset = AVURLAsset(url: access.url)
        let items = (try? await asset.load(.commonMetadata)) ?? []
        var tags = await fill(TrackMetadata(), from: items)
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                guard let additional = try? await asset.loadMetadata(for: format) else { continue }
                tags = await fill(tags, from: additional)
            }
        }
        for (key, value) in fileDetails(access.url) {
            tags.details[key] = tags.details[key] ?? value
        }
        tags.artist = tags.artist ?? tags.details["artist"]
        tags.album = tags.album ?? tags.details["album"]
        tags.title = tags.title ?? tags.details["title"]
        withExtendedLifetime(access) {}
        return tags
    }

    private nonisolated static func fill(_ existing: TrackMetadata, from items: [AVMetadataItem]) async -> TrackMetadata {
        var tags = existing
        for item in items {
            guard let key = detailKey(for: item), key != "artwork", tags.details[key] == nil,
                  let value = await text(item) else { continue }
            tags.details[key] = value
        }
        return tags
    }

    private nonisolated static func detailKey(for item: AVMetadataItem) -> String? {
        if let key = item.commonKey { return normalizedKey(key.rawValue) }
        guard let raw = item.key as? String, !raw.isEmpty else { return nil }
        return normalizedKey(raw)
    }

    private nonisolated static func normalizedKey(_ raw: String) -> String {
        let key = raw.replacingOccurrences(of: "_", with: " ").lowercased()
        switch key {
        case "albumname", "talb", "©alb": return "album"
        case "tpe1", "©art": return "artist"
        case "tit2", "©nam": return "title"
        case "albumartist", "tpe2", "aart": return "album artist"
        case "tracknumber", "trck", "trkn": return "track number"
        case "discnumber", "tpos", "disk": return "disc number"
        case "tcon", "©gen": return "genre"
        case "tcom", "©wrt": return "composer"
        case "comm", "©cmt", "comment": return "comments"
        case "tdrc", "tyer", "©day", "creationdate": return "date"
        case "apic", "covr": return "artwork"
        default: return key
        }
    }

    private nonisolated static func fileDetails(_ url: URL) -> [String: String] {
        var file: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &file) == noErr, let file else { return [:] }
        defer { AudioFileClose(file) }
        var info: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: info))
        guard AudioFileGetProperty(file, kAudioFilePropertyInfoDictionary, &size, &info) == noErr,
              let pairs = info?.takeRetainedValue() as? [String: Any] else { return [:] }
        var details: [String: String] = [:]
        for (raw, value) in pairs {
            let key = normalizedKey(raw)
            if let string = value as? String, let clean = cleanText(string) {
                details[key] = clean
            } else if let number = value as? NSNumber {
                details[key] = number.stringValue
            }
        }
        return details
    }

    private nonisolated static func text(_ item: AVMetadataItem) async -> String? {
        if let value = try? await item.load(.stringValue), let clean = cleanText(value) { return clean }
        if let number = try? await item.load(.numberValue) { return number.stringValue }
        if let date = try? await item.load(.dateValue) { return date.formatted(date: .abbreviated, time: .omitted) }
        return nil
    }

    private nonisolated static func cleanText(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : String(cleaned.prefix(4096))
    }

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
    private let metadata: TrackMetadataIndex

    init(player: PlayerController, metadata: TrackMetadataIndex) {
        self.player = player
        self.metadata = metadata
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
    }

    func refreshMetadata() {
        if window?.isVisible == true { filter() }
    }

    private func filter() {
        let selected = results.indices.contains(table.selectedRow) ? results[table.selectedRow].id : nil
        results = contents.filter { $0.matchesSearch(search.stringValue, metadata: metadata.tags(for: $0).searchFields) }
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
        let label = NSTextField(labelWithString: metadata.tags(for: entry).title ?? entry.title ?? entry.url.deletingPathExtension().lastPathComponent)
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
