import AppKit
import AVFoundation
import PlayerDomain

private struct LocalNowPlayingContent: Sendable {
    var artwork: Data?
    var lyrics: String?

    static func load(for entry: QueueEntry, folderBookmark: Data?) async -> Self {
        guard let access = try? entry.openPlaybackAccess() else { return Self() }
        let folderAccess = folderBookmark.flatMap { try? LocalFileAccess.openBookmark($0, scoped: true) }
        let asset = AVURLAsset(url: access.url)
        var content = Self()
        var items = (try? await asset.load(.commonMetadata)) ?? []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                guard !Task.isCancelled else { return Self() }
                items += (try? await asset.loadMetadata(for: format)) ?? []
            }
        }
        for item in items {
            guard !Task.isCancelled else { return Self() }
            let common = item.commonKey?.rawValue.lowercased() ?? ""
            let raw = (item.key as? String)?.lowercased() ?? ""
            if content.artwork == nil, common == "artwork" || ["apic", "covr"].contains(raw),
               let data = try? await item.load(.dataValue), data.count <= 10_000_000 {
                content.artwork = data
            }
            if content.lyrics == nil, common == "lyrics" || ["uslt", "©lyr", "lyrics"].contains(raw),
               let text = try? await item.load(.stringValue) {
                content.lyrics = clean(text)
            }
        }
        let fileFolder = access.url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        if let names = try? FileManager.default.contentsOfDirectory(atPath: fileFolder.path) {
            for name in ["Cover.jpg", "Folder.jpg", "Cover.png"] {
                guard let match = names.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
                let image = fileFolder.appendingPathComponent(match)
                if let size = try? image.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   size <= 10_000_000, let data = try? Data(contentsOf: image) {
                    content.artwork = data
                    break
                }
            }
        }
        if content.lyrics == nil {
            for ext in ["lrc", "txt"] {
                guard !Task.isCancelled else { return Self() }
                let sidecar = access.url.deletingPathExtension().appendingPathExtension(ext)
                guard let size = try? sidecar.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= 256_000, let text = try? String(contentsOf: sidecar, encoding: .utf8) else { continue }
                content.lyrics = clean(ext == "lrc" ? stripLRCTiming(text) : text)
                if content.lyrics != nil { break }
            }
        }
        withExtendedLifetime(access) {}
        withExtendedLifetime(folderAccess) {}
        return content
    }

    private static func clean(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : String(value.prefix(100_000))
    }

    static func stripLRCTiming(_ text: String) -> String {
        text.components(separatedBy: .newlines).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            while line.first == "[", let end = line.firstIndex(of: "]") {
                let marker = line[line.index(after: line.startIndex)..<end]
                guard marker.first?.isNumber == true else { break }
                line = String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            }
            return line.isEmpty || line.hasPrefix("[") ? nil : line
        }.joined(separator: "\n")
    }
}

@MainActor
private final class NowPlayingCanvas: NSView {
    var onLayout: ((NSRect) -> Void)?

    override func layout() {
        super.layout()
        onLayout?(bounds)
    }
}

@MainActor
final class NowPlayingWindow: NSWindowController {
    private let artwork = NSImageView()
    private let artworkPlaceholder = NSTextField(labelWithString: "")
    private let lyrics = NSTextView()
    private let chooseFolder = NSButton()
    private let closeButton = NSButton()
    private let cover = NSView()
    private let heading = NSTextField(labelWithString: localized("nowPlaying.lyrics"))
    private let scroll = PlaylistScrollView()
    private lazy var tickScroller = PlaylistTickScroller(frame: NSRect(x: 0, y: 0, width: 15, height: 100))
    private let shell = GlassPanelShell(frame: .zero)
    private var activeID: UUID?
    private var readTask: Task<Void, Never>?
    private var folderBookmark: Data?
    var onChooseFolder: (() -> Void)?

    init(size: NSSize, folderBookmark: Data?) {
        self.folderBookmark = folderBookmark
        let window = RetroAmpPanelWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = localized("nowPlaying.title")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 225, height: 180)
        window.appearance = NSAppearance(named: .darkAqua)
        configure(window)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        clear()
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ window: NSWindow) {
        let root = NowPlayingCanvas(frame: window.contentView?.bounds ?? .zero)
        root.autoresizingMask = [.width, .height]
        window.contentView = root
        shell.autoresizingMask = [.width, .height]
        root.addSubview(shell)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: localized("close"))
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = NSColor(srgbRed: 0.71, green: 0.86, blue: 1, alpha: 1)
        closeButton.target = self
        closeButton.action = #selector(closePanel)
        closeButton.toolTip = localized("close")
        closeButton.setAccessibilityIdentifier("nowPlaying.close")
        root.addSubview(closeButton)
        chooseFolder.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: localized("nowPlaying.chooseFolder"))
        chooseFolder.isBordered = false
        chooseFolder.imagePosition = .imageOnly
        chooseFolder.contentTintColor = closeButton.contentTintColor
        chooseFolder.target = self
        chooseFolder.action = #selector(selectFolder)
        chooseFolder.toolTip = localized("nowPlaying.chooseFolder")
        chooseFolder.setAccessibilityIdentifier("nowPlaying.chooseFolder")
        root.addSubview(chooseFolder)
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.setAccessibilityIdentifier("nowPlaying.artwork")
        artworkPlaceholder.stringValue = localized("nowPlaying.noArtwork")
        artworkPlaceholder.alignment = .center
        artworkPlaceholder.textColor = .secondaryLabelColor
        cover.wantsLayer = true
        cover.layer?.cornerRadius = 10
        cover.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.4).cgColor
        cover.addSubview(artwork)
        cover.addSubview(artworkPlaceholder)
        root.addSubview(cover)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        root.addSubview(heading)
        lyrics.isEditable = false
        lyrics.isSelectable = true
        lyrics.drawsBackground = false
        lyrics.font = .systemFont(ofSize: 13)
        lyrics.textColor = .labelColor
        lyrics.textContainerInset = NSSize(width: 6, height: 6)
        lyrics.isVerticallyResizable = true
        lyrics.autoresizingMask = [.width]
        lyrics.textContainer?.widthTracksTextView = true
        lyrics.setAccessibilityIdentifier("nowPlaying.lyrics")
        scroll.hasVerticalScroller = false
        scroll.scrollerStyle = .legacy
        tickScroller.setAccessibilityIdentifier("nowPlaying.lyricsScroller")
        scroll.verticalScroller = tickScroller
        scroll.drawsBackground = false
        scroll.documentView = lyrics
        root.addSubview(scroll)
        root.onLayout = { [weak self] bounds in self?.layoutContent(in: bounds) }
        layoutContent(in: root.bounds)
    }

    private func layoutContent(in bounds: NSRect) {
        let width = max(0, bounds.width - 40)
        let controlScale = bounds.width / (PanelWindows.glassPanelSize.width * 0.75)
        let controlSymbols = NSImage.SymbolConfiguration(
            pointSize: glassPointSize(12, scale: controlScale, minimum: 8), weight: .medium)
        closeButton.symbolConfiguration = controlSymbols
        chooseFolder.symbolConfiguration = controlSymbols
        let top = bounds.maxY - 43
        let coverHeight = min(bounds.height * 0.43, max(60, bounds.height - 125))
        shell.frame = bounds
        closeButton.frame = NSRect(x: bounds.maxX - 42, y: bounds.maxY - 38, width: 24, height: 24)
        chooseFolder.frame = NSRect(x: bounds.maxX - 72, y: bounds.maxY - 38, width: 24, height: 24)
        cover.frame = NSRect(x: 20, y: top - coverHeight, width: width, height: coverHeight)
        artwork.frame = cover.bounds.insetBy(dx: 8, dy: 8)
        artworkPlaceholder.frame = artwork.frame
        heading.frame = NSRect(x: 20, y: cover.frame.minY - 26, width: width, height: 20)
        scroll.frame = NSRect(x: 20, y: 18, width: width, height: max(30, heading.frame.minY - 26))
    }

    func update(for entry: QueueEntry?) {
        guard activeID != entry?.id else { return }
        activeID = entry?.id
        readTask?.cancel()
        clear()
        guard let entry else { return }
        let id = entry.id
        let folderBookmark = self.folderBookmark
        readTask = Task { [weak self] in
            let content = await LocalNowPlayingContent.load(for: entry, folderBookmark: folderBookmark)
            guard !Task.isCancelled, let self, self.activeID == id else { return }
            self.artwork.image = content.artwork.flatMap(NSImage.init(data:))
            self.artworkPlaceholder.isHidden = self.artwork.image != nil
            self.lyrics.string = content.lyrics ?? localized("nowPlaying.noLyrics")
            self.scroll.hasVerticalScroller = content.lyrics != nil
        }
    }

    func setFolderBookmark(_ bookmark: Data, for entry: QueueEntry?) {
        folderBookmark = bookmark
        activeID = nil
        update(for: entry)
    }

    @objc private func closePanel() { window?.performClose(nil) }
    @objc private func selectFolder() { onChooseFolder?() }

    private func clear() {
        artwork.image = nil
        artworkPlaceholder.isHidden = false
        lyrics.string = localized("nowPlaying.noLyrics")
        scroll.hasVerticalScroller = false
    }
}

// The information panel is an independent NSWindow, so the three-panel docking
// graph cannot move it. Keep its right-hand attachment in desktop coordinates.
@MainActor
final class NowPlayingDocking: NSObject {
    private weak var player: NSWindow?
    private weak var information: NSWindow?
    private let nearbyPanels: () -> [NSWindow]
    private var attached: Bool
    private var hiddenWithPlayer = false
    private var adjusting = false
    private var settleTimer: Timer?
    var onAttachmentChange: (() -> Void)?
    var isAttached: Bool { attached }
    var isOpen: Bool { information?.isVisible == true || hiddenWithPlayer }

    init(player: NSWindow, information: NSWindow, attached: Bool,
         nearbyPanels: @escaping () -> [NSWindow]) {
        self.player = player
        self.information = information
        self.nearbyPanels = nearbyPanels
        self.attached = attached
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(playerMoved(_:)),
                                               name: NSWindow.didMoveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(playerMoved(_:)),
                                               name: NSWindow.didResizeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(informationMoved(_:)),
                                               name: NSWindow.didMoveNotification, object: information)
        NotificationCenter.default.addObserver(self, selector: #selector(playerWillMinimize(_:)),
                                               name: NSWindow.willMiniaturizeNotification, object: player)
        NotificationCenter.default.addObserver(self, selector: #selector(playerDidRestore(_:)),
                                               name: NSWindow.didDeminiaturizeNotification, object: player)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func hideWithPlayer() {
        guard information?.isVisible == true else { return }
        hiddenWithPlayer = true
        information?.orderOut(nil)
    }

    func restoreWithPlayer() {
        guard hiddenWithPlayer else { return }
        hiddenWithPlayer = false
        information?.orderFront(nil)
        alignIfAttached()
    }

    @objc private func playerWillMinimize(_ notification: Notification) { hideWithPlayer() }
    @objc private func playerDidRestore(_ notification: Notification) { restoreWithPlayer() }

    func alignIfAttached() {
        guard attached, let player, let information, information.isVisible else { return }
        let target = attachmentFrame(for: information, beside: player)
        guard information.frame.origin != target.origin else { return }
        adjusting = true
        information.setFrameOrigin(target.origin)
        adjusting = false
    }

    private func attachmentFrame(for information: NSWindow, beside player: NSWindow) -> NSRect {
        let alignedPanels = nearbyPanels().filter {
            $0.isVisible && abs($0.frame.minX - player.frame.minX) <= WindowDocking.detachDistance
        }
        let rightEdge = alignedPanels.reduce(player.frame.maxX) { max($0, $1.frame.maxX) }
        return NSRect(x: rightEdge + WindowDocking.gap, y: player.frame.maxY - information.frame.height,
                      width: information.frame.width, height: information.frame.height)
    }

    @objc private func playerMoved(_ notification: Notification) {
        guard let moved = notification.object as? NSWindow, let player,
              moved === player || nearbyPanels().contains(where: { $0 === moved }) else { return }
        alignIfAttached()
    }

    @objc private func informationMoved(_ notification: Notification) {
        guard !adjusting, let player, let information, information.isVisible else { return }
        let target = attachmentFrame(for: information, beside: player)
        if attached {
            let distance = hypot(information.frame.minX - target.minX,
                                 information.frame.minY - target.minY)
            if distance >= WindowDocking.detachDistance {
                attached = false
                onAttachmentChange?()
            }
        }
        settleTimer?.invalidate()
        settleTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.settle() }
        }
    }

    private func canSnap(_ frame: NSRect, beside player: NSRect, at edge: CGFloat) -> Bool {
        let verticalOverlap = min(frame.maxY, player.maxY) - max(frame.minY, player.minY)
        return abs(frame.minX - edge) <= WindowDocking.snapDistance
            && verticalOverlap >= min(32, min(frame.height, player.height))
    }

    private func settle() {
        if NSEvent.pressedMouseButtons & 1 != 0 {
            settleTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in self?.settle() }
            }
            return
        }
        settleTimer = nil
        guard let player, let information, information.isVisible else { return }
        let target = attachmentFrame(for: information, beside: player)
        if canSnap(information.frame, beside: player.frame, at: target.minX) {
            if !attached {
                attached = true
                onAttachmentChange?()
            }
            alignIfAttached()
        } else if attached {
            alignIfAttached()
        }
    }
}
