import AppKit
import BandcampKit

/// Explicit, user-driven browser for the Bandcamp fan collection (ADR-014).
/// Nothing touches the network until the user signs in or searches.
@MainActor
final class BandcampWindow: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class Node: NSObject {
        enum Kind {
            case album(BandcampAlbum)
            case song(BandcampSong)
        }

        let kind: Kind
        var children: [Node]?
        var isLoading = false

        init(_ kind: Kind) { self.kind = kind }
    }

    /// Cached local files ready for the playlist; `autoplay` starts the first one.
    var onDeliver: (([URL], _ autoplay: Bool) -> Void)?

    private static let pageSize = 100
    /// Set on a successful sign-in, cleared by an explicit Disconnect, so a manual disconnect stays offline.
    private static let autoConnectKey = "BandcampAutoConnect"

    private let store: any BandcampCredentialStore
    private let cache: BandcampCache
    private let username = NSTextField()
    private let password = NSSecureTextField()
    private let connectButton = NSButton()
    private let search = NSSearchField()
    private let outline = NSOutlineView()
    private let status = NSTextField(labelWithString: "")
    private let playButton = NSButton()
    private let addButton = NSButton()
    private let moreButton = NSButton()
    private let clearButton = NSButton()
    private let cancelButton = NSButton()
    private let spinner = NSProgressIndicator()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let settingsButton = NSButton()
    private let forgetButton = NSButton()
    private var hasSavedLogin = false

    private var client: SubsonicClient?
    private var roots: [Node] = []
    private var nextOffset = 0
    private var canLoadMore = false
    private var work: Task<Void, Never>?
    private var isBusy: Bool { work != nil }

    init(store: any BandcampCredentialStore = KeychainCredentialStore(), cache: BandcampCache) {
        self.store = store
        self.cache = cache
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = localized("bandcamp.window")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 480, height: 460)
        window.setFrameAutosaveName("BandcampWindow")
        window.center()
        build(in: window)
        updateControls()
    }

    required init?(coder: NSCoder) { nil }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        guard client == nil, !isBusy else { return }
        if let saved = store.load() {
            hasSavedLogin = true
            if username.stringValue.isEmpty { username.stringValue = saved.username }
            if password.stringValue.isEmpty { password.stringValue = saved.password }
            if UserDefaults.standard.bool(forKey: Self.autoConnectKey) { connect() }
        } else {
            hasSavedLogin = false
        }
        updateControls()
    }

    // MARK: - Layout

    private func build(in window: NSWindow) {
        configureField(username, placeholder: "bandcamp.username", identifier: "bandcamp.username")
        configureField(password, placeholder: "bandcamp.password", identifier: "bandcamp.password")
        connectButton.bezelStyle = .rounded
        connectButton.target = self
        connectButton.action = #selector(connectClicked)
        connectButton.setAccessibilityIdentifier("bandcamp.connect")

        let credentials = NSStackView(views: [username, password, connectButton])
        credentials.spacing = 8
        credentials.distribution = .fill
        username.widthAnchor.constraint(equalTo: password.widthAnchor).isActive = true

        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.setAccessibilityIdentifier("bandcamp.hint")
        configure(settingsButton, "bandcamp.openSettings", #selector(openSettingsClicked))
        configure(forgetButton, "bandcamp.forget", #selector(forgetClicked))
        let guideButtons = NSStackView(views: [settingsButton, forgetButton])
        guideButtons.spacing = 8
        let guide = NSStackView(views: [hint, guideButtons])
        guide.orientation = .vertical
        guide.alignment = .leading
        guide.spacing = 6

        search.placeholderString = localized("bandcamp.search")
        search.sendsWholeSearchString = true
        search.target = self
        search.action = #selector(searchSubmitted)
        search.setAccessibilityIdentifier("bandcamp.search")
        search.setAccessibilityLabel(localized("bandcamp.search"))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bandcamp.item"))
        column.title = localized("bandcamp.window")
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.allowsMultipleSelection = true
        outline.rowHeight = 22
        outline.usesAlternatingRowBackgroundColors = true
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(playClicked)
        outline.setAccessibilityIdentifier("bandcamp.collection")
        outline.setAccessibilityLabel(localized("bandcamp.window"))
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        configure(playButton, "bandcamp.play", #selector(playClicked))
        configure(addButton, "bandcamp.add", #selector(addClicked))
        configure(moreButton, "bandcamp.more", #selector(moreClicked))
        configure(clearButton, "bandcamp.clearCache", #selector(clearCacheClicked))
        configure(cancelButton, "bandcamp.cancel", #selector(cancelClicked))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        status.lineBreakMode = .byTruncatingTail
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.setAccessibilityIdentifier("bandcamp.status")
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let actions = NSStackView(views: [playButton, addButton, moreButton, clearButton, spacer, cancelButton])
        actions.spacing = 8
        let statusRow = NSStackView(views: [spinner, status])
        statusRow.spacing = 6

        let root = NSStackView(views: [credentials, guide, search, scroll, actions, statusRow])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 12, right: 14)
        root.translatesAutoresizingMaskIntoConstraints = false
        for row in [credentials, guide, search, scroll, actions, statusRow] {
            row.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -28).isActive = true
        }
        hint.widthAnchor.constraint(equalTo: guide.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        let content = NSView()
        content.addSubview(root)
        window.contentView = content
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
    }

    private func configureField(_ field: NSTextField, placeholder: String, identifier: String) {
        field.placeholderString = localized(placeholder)
        field.setAccessibilityIdentifier(identifier)
        field.setAccessibilityLabel(localized(placeholder))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func configure(_ button: NSButton, _ key: String, _ action: Selector) {
        button.title = localized(key)
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(key)
    }

    // MARK: - State

    private func updateControls() {
        let signedIn = client != nil
        let hasSelection = !outline.selectedRowIndexes.isEmpty
        hint.stringValue = localized(signedIn ? "bandcamp.hint.connected" : "bandcamp.hint")
        settingsButton.isHidden = signedIn
        forgetButton.isHidden = signedIn || !hasSavedLogin
        forgetButton.isEnabled = !isBusy
        connectButton.title = localized(signedIn ? "bandcamp.disconnect" : "bandcamp.connect")
        connectButton.isEnabled = !isBusy || signedIn
        username.isEnabled = !signedIn
        password.isEnabled = !signedIn
        search.isEnabled = signedIn && !isBusy
        playButton.isEnabled = signedIn && hasSelection && !isBusy
        addButton.isEnabled = signedIn && hasSelection && !isBusy
        moreButton.isEnabled = signedIn && canLoadMore && !isBusy
        clearButton.isEnabled = !isBusy
        cancelButton.isHidden = !isBusy
        if isBusy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func setStatus(_ text: String) {
        status.stringValue = text
    }

    private func message(for error: Error) -> String {
        switch error {
        case SubsonicError.authenticationFailed: return localized("bandcamp.error.auth")
        case SubsonicError.insecureServer: return localized("bandcamp.error.insecure")
        case SubsonicError.invalidResponse: return localized("bandcamp.error.response")
        case let SubsonicError.http(code) where code >= 500: return String(format: localized("bandcamp.error.serverDown"), code)
        case let SubsonicError.http(code): return String(format: localized("bandcamp.error.http"), code)
        case let SubsonicError.server(code, text): return String(format: localized("bandcamp.error.server"), code, text)
        case is URLError: return localized("bandcamp.error.network")
        default: return localized("bandcamp.error.unknown")
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        work = Task { [weak self] in
            do {
                try await operation()
            } catch is CancellationError {
                self?.setStatus(localized("bandcamp.status.cancelled"))
            } catch {
                self?.setStatus(self?.message(for: error) ?? "")
            }
            self?.work = nil
            self?.updateControls()
        }
        updateControls()
    }

    // MARK: - Actions

    @objc private func openSettingsClicked() {
        NSWorkspace.shared.open(Self.fanSettingsURL)
    }

    private static let fanSettingsURL = URL(string: "https://bandcamp.com/settings?pane=fan")!

    @objc private func connectClicked() {
        if client != nil { disconnect() } else { connect() }
    }

    private func connect() {
        let login = username.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password.stringValue
        guard !login.isEmpty, !secret.isEmpty else {
            setStatus(localized("bandcamp.error.missing"))
            return
        }
        let candidate = SubsonicClient(credentials: .init(username: login, password: secret))
        setStatus(localized("bandcamp.status.connecting"))
        run { [weak self] in
            guard let self else { return }
            // Bandcamp's ping answers 200 for any credentials, so sign-in counts only
            // after a real collection request succeeds.
            try await candidate.ping()
            try await self.loadAlbums(reset: true, using: candidate)
            if (try? self.store.save(.init(username: login, password: secret))) != nil { self.hasSavedLogin = true }
            UserDefaults.standard.set(true, forKey: Self.autoConnectKey)
            self.client = candidate
        }
    }

    private func disconnect() {
        // The login stays in the Keychain and in the fields, so reconnecting is one click.
        work?.cancel()
        UserDefaults.standard.set(false, forKey: Self.autoConnectKey)
        client = nil
        roots = []
        canLoadMore = false
        search.stringValue = ""
        outline.reloadData()
        setStatus(localized("bandcamp.status.disconnected"))
        updateControls()
    }

    @objc private func forgetClicked() {
        store.delete()
        hasSavedLogin = false
        UserDefaults.standard.set(false, forKey: Self.autoConnectKey)
        username.stringValue = ""
        password.stringValue = ""
        setStatus(localized("bandcamp.status.forgotten"))
        updateControls()
    }

    private func loadAlbums(reset: Bool, using signingIn: SubsonicClient? = nil) async throws {
        guard let client = signingIn ?? self.client else { return }
        if reset {
            nextOffset = 0
            roots = []
        }
        let page = try await client.albums(offset: nextOffset, size: Self.pageSize)
        try Task.checkCancellation()
        nextOffset += page.count
        canLoadMore = page.count == Self.pageSize
        roots += page.map { Node(.album($0)) }
        outline.reloadData()
        setStatus(String(format: localized("bandcamp.status.albums"), roots.count))
    }

    @objc private func moreClicked() {
        run { [weak self] in try await self?.loadAlbums(reset: false) }
    }

    @objc private func searchSubmitted() {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        setStatus(localized("bandcamp.status.loading"))
        run { [weak self] in
            guard let self, let client = self.client else { return }
            if query.isEmpty {
                try await self.loadAlbums(reset: true)
                return
            }
            let result = try await client.search(query)
            try Task.checkCancellation()
            self.canLoadMore = false
            self.roots = result.albums.map { Node(.album($0)) } + result.songs.map { Node(.song($0)) }
            self.outline.reloadData()
            self.setStatus(String(format: localized("bandcamp.status.results"), self.roots.count))
        }
    }

    @objc private func playClicked() { deliver(autoplay: true) }
    @objc private func addClicked() { deliver(autoplay: false) }
    @objc private func cancelClicked() { work?.cancel() }

    @objc private func clearCacheClicked() {
        run { [weak self] in
            guard let self else { return }
            try await self.cache.clear()
            self.setStatus(localized("bandcamp.status.cacheCleared"))
        }
    }

    private func deliver(autoplay: Bool) {
        let nodes = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? Node }
        guard !nodes.isEmpty, let client else { return }
        run { [weak self] in
            guard let self else { return }
            let songs = try await self.songs(for: nodes, using: client)
            var files: [URL] = []
            for (index, song) in songs.enumerated() {
                try Task.checkCancellation()
                self.setStatus(String(format: localized("bandcamp.status.downloading"), index + 1, songs.count, song.title))
                files.append(try await self.cache.file(for: song, using: client))
            }
            try Task.checkCancellation()
            self.setStatus(String(format: localized("bandcamp.status.ready"), files.count))
            if !files.isEmpty { self.onDeliver?(files, autoplay) }
        }
    }

    private func songs(for nodes: [Node], using client: SubsonicClient) async throws -> [BandcampSong] {
        var result: [BandcampSong] = []
        var seen = Set<String>()
        func add(_ song: BandcampSong) {
            if seen.insert(song.id).inserted { result.append(song) }
        }
        for node in nodes {
            switch node.kind {
            case let .song(song):
                add(song)
            case let .album(album):
                let songs: [BandcampSong]
                if let loaded = node.children {
                    songs = loaded.compactMap { if case let .song(song) = $0.kind { song } else { nil } }
                } else {
                    songs = try await client.songs(inAlbum: album.id)
                }
                songs.forEach(add)
            }
        }
        return result
    }

    // MARK: - Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? Node else { return roots.count }
        return node.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? Node, let children = node.children else { return roots[index] }
        return children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? Node, case .album = node.kind else { return false }
        return true
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? Node, case let .album(album) = node.kind,
              node.children == nil, !node.isLoading, let client else { return }
        node.isLoading = true
        Task { [weak self] in
            defer { node.isLoading = false }
            do {
                node.children = try await client.songs(inAlbum: album.id).map { Node(.song($0)) }
                self?.outline.reloadItem(node, reloadChildren: true)
                self?.outline.expandItem(node)
            } catch {
                self?.setStatus(self?.message(for: error) ?? "")
            }
        }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("bandcamp.cell")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let view = NSTableCellView()
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
            view.textField = label
            view.identifier = identifier
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: view.centerYAnchor)
            ])
            return view
        }()
        cell.textField?.stringValue = Self.title(for: node)
        cell.textField?.setAccessibilityLabel(cell.textField?.stringValue)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        updateControls()
    }

    static func title(for node: Node) -> String {
        switch node.kind {
        case let .album(album):
            let base = [album.artist, album.name].compactMap { $0 }.joined(separator: " — ")
            return album.songCount.map { "\(base) (\($0))" } ?? base
        case let .song(song):
            let number = song.track.map { String(format: "%02d. ", $0) } ?? ""
            let length = song.duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }.map { seconds -> String in
                let total = Int(seconds)
                return String(format: "  %d:%02d", total / 60, total % 60)
            } ?? ""
            return number + song.title + length
        }
    }
}
