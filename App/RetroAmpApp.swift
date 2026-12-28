import AppKit
import AudioKit
import PlayerDomain
import StorageKit
import ThemeKit
import UniformTypeIdentifiers

let applicationName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MileniAmp"

@MainActor
enum AppLanguage: String, CaseIterable {
    case system, uk, en

    static var selection: Self = .system
    private static let english = strings(code: "en")
    private static let ukrainian = strings(code: "uk")

    static var effective: Self {
        if selection != .system { return selection }
        return Bundle.main.preferredLocalizations.first == "uk" ? .uk : .en
    }

    static var locale: Locale {
        selection == .system ? .current : Locale(identifier: effective.rawValue)
    }

    var menuTitle: String {
        switch self {
        case .system: localized("language.system")
        case .uk: "Українська"
        case .en: "English"
        }
    }

    private static func strings(code: String) -> Bundle? {
        Bundle.main.url(forResource: code, withExtension: "lproj").flatMap(Bundle.init(url:))
    }

    static func string(_ key: String) -> String {
        let fallback = english?.localizedString(forKey: key, value: nil, table: nil) ?? key
        let bundle = effective == .uk ? ukrainian : english
        return bundle?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
    }
}

@MainActor
func localized(_ key: String) -> String {
    AppLanguage.string(key)
}

func selectedAudioFile(_ url: URL, id: UUID = UUID(), title: String? = nil,
                       duration: TimeInterval? = nil, isUnavailable: Bool = false) -> QueueEntry {
    QueueEntry.selectedFile(url, id: id, title: title, duration: duration, isUnavailable: isUnavailable,
                            readOnlySecurityScope: Bundle.main.object(forInfoDictionaryKey: "RetroAmpBookmarkMode") as? String == "scoped")
}

extension ThemeColor {
    var appKit: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255,
                blue: CGFloat(blue) / 255, alpha: 1)
    }
}

@main
@MainActor
final class RetroAmpApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let backend = LocalAudioBackend()
    private let panels = PanelWindows()
    private var palette = ThemePalette.glass
    private var themeID = "glass"
    private var autosave: SessionAutosave?
    private var loadedSession = SavedSession()
    private var observedSession: SavedSession?
    private var sessionWarning: String?
    private var isReadyToSave = false
    private var themeMenu: NSMenu?
    private var themeWindow: ThemeWindow?
    private var aboutWindow: AboutWindow?
    private var foundationLogoURL: URL?
    private var themeLibrary: ThemeLibrary?
    private var importingTheme = false
    private var visualizerMenuItems: [NSMenuItem] = []
    private var visualizerTimer: Timer?
    private var displayedGeneration: UInt64?
    private let visualizer = VisualizationView()
    private var visualizerMode = VisualizationMode.spectrum
    private lazy var player = PlayerController(backend: backend)
    private var media: SystemMediaControls?
    private var sleepObserver: (any NSObjectProtocol)?
    private var window: NSWindow?
    private weak var playerContent: NSView?
    private weak var nativePlayerLayout: NSView?
    private var nativePlayerSize = NSSize.zero
    private var classicPlayer: ClassicPlayerView?
    private var playerSkinID: String?
    private var playerButtons: [(button: NSButton, symbol: String)] = []
    private lazy var playSymbol = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
    private lazy var pauseSymbol = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)
    private var modernPlayer: ModernSkinView?
    private var playlist: PlaylistWindow?
    private var equalizer: EqualizerWindow?
    private var miniPlayer: MiniPlayer?
    private let trackMetadata = TrackMetadataIndex()
    private lazy var queueBrowser = QueueBrowser(player: player, metadata: trackMetadata)
    private lazy var folderPlaylists = FolderPlaylists(player: player)
    private var folderMenu: NSMenu?
    private var folderTimer: Timer?
    private let outputMonitor = OutputDeviceMonitor()
    private var outputUID: String?
    private var outputProfiles: [String: OutputEQProfile] = [:]
    private var defaultOutputProfile = OutputEQProfile(settings: .flat, enabled: false)
    private var timer: Timer?
    private var zoomMenuItems: [NSMenuItem] = []
    private var pendingURLs: [URL] = []
    private let title = NSTextField(labelWithString: "")
    private let trackDisplay = NSStackView()
    private let status = NSTextField(labelWithString: "")
    private let glassStatus = NSTextField(labelWithString: "")
    private weak var glassStatusRow: GlassNativeRow?
    private let glassHeader = NSView()
    private var glassHeaderClearance: NSLayoutConstraint?
    private var glassTrackHeight: NSLayoutConstraint?
    private let elapsed = NSButton()
    private let total = NSTextField(labelWithString: "")
    private weak var elapsedRow: GlassNativeRow?
    private weak var durationRow: GlassNativeRow?
    private var elapsedMinimumWidth: NSLayoutConstraint?
    private let seek = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let volume = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let play = NSButton()
    private let stop = NSButton()
    private let previous = NSButton()
    private let next = NSButton()
    private let balance = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let shuffle = NSButton()
    private let repeatMode = NSPopUpButton()
    private weak var playbackOptionsRow: GlassNativeRow?
    private var showsRemainingTime = false

    static func main() {
        let app = NSApplication.shared
        let delegate = RetroAmpApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureDockIcon()
        restoreSession()
        panels.onScaleChange = { [weak self] in self?.updateZoomMenu() }
        makeMenus()
        makeWindow()
        if loadedSession.windows["playlist"]?.visible == true { togglePlaylist() }
        if loadedSession.windows["equalizer"]?.visible == true { toggleEqualizer() }
        window?.makeKeyAndOrderFront(nil)
        panels.layoutDefaultPanels()
        updateZoomMenu()
        var baseline = snapshot()
        baseline.position = 0
        observedSession = baseline
        isReadyToSave = true
        media = SystemMediaControls(player: player)
        folderPlaylists.onStatusChange = { [weak self] in
            self?.rebuildFolderMenu()
            self?.observeSessionChanges()
        }
        folderPlaylists.refresh()
        folderTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.folderPlaylists.refresh() }
        }
        outputMonitor.start { [weak self] uid in self?.updateOutputProfile(uid) }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: NSWorkspace.shared, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.backend.prepareForSleep() }
        }
        trackMetadata.onChange = { [weak self] in
            self?.refresh()
            self?.playlist?.refreshMetadata()
            self?.queueBrowser.refreshMetadata()
        }
        trackMetadata.update(player.state.entries, active: player.state.active)
        player.onChange = { [weak self] in
            guard let self else { return }
            self.trackMetadata.update(self.player.state.entries, active: self.player.state.active)
            self.refresh()
            self.playlist?.refresh()
            self.queueBrowser.refresh()
            self.equalizer?.refresh()
            self.media?.update()
        }
        openDocuments(pendingURLs)
        pendingURLs.removeAll()
        refresh()
        // AppKit can fire a timer in a nested modal run loop.
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.timer != nil else { return }
                self.refresh()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if window == nil {
            pendingURLs.append(contentsOf: urls)
        } else {
            reopenActivePlayer()
            openDocuments(urls)
        }
    }

    private func openDocuments(_ urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        func isSkin(_ url: URL) -> Bool { ["wsz", "wal"].contains(url.pathExtension.lowercased()) }
        open(files.filter { !isSkin($0) })
        readThemes(files.filter(isSkin), activate: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        reopenActivePlayer()
        return true
    }

    private func reopenActivePlayer() {
        if panels.isInMiniPlayerMode {
            miniPlayer?.window?.makeKeyAndOrderFront(nil)
        } else {
            panels.reopenPlayer()
        }
    }

    private var activePlayerWindow: NSWindow? {
        panels.isInMiniPlayerMode ? miniPlayer?.window : window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === miniPlayer?.window {
            showFullPlayer()
            return false
        }
        guard sender === window else { return true }
        NSApp.terminate(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        folderTimer?.invalidate()
        folderTimer = nil
        folderPlaylists.stop()
        outputMonitor.stop()
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
        isReadyToSave = false
        player.samplePosition()
        do { try autosave?.flush(snapshot()) }
        catch { NSLog("%@ could not save its session: %@", applicationName, error.localizedDescription) }
        visualizerTimer?.invalidate()
        visualizerTimer = nil
        media?.finish()
        media = nil
        player.perform { $0.stop() }
    }

    private func restoreSession() {
        do {
            let location = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            var appSupport = location.appendingPathComponent("RetroAmp", isDirectory: true)
            #if DEBUG
            if let path = ProcessInfo.processInfo.environment["RETROAMP_UI_TEST_SESSION"] {
                appSupport = URL(fileURLWithPath: path, isDirectory: true)
            }
            #endif
            foundationLogoURL = appSupport.appendingPathComponent("StandByUkraineLogo.svg")
            themeLibrary = try? ThemeLibrary(location: appSupport.appendingPathComponent("Themes/manifest-v1.json"))
            let store = SessionStore(file: appSupport.appendingPathComponent("state-v1.json"))
            switch try store.load() {
            case let .restored(session): loadedSession = session
            case .missing: break
            case .recovered: sessionWarning = "session.recovered"
            }
            let autosave = SessionAutosave(store: store)
            autosave.onWriteFailure = { [weak self] in self?.sessionWarning = "session.writeError" }
            self.autosave = autosave
        } catch {
            sessionWarning = "session.readError"
        }
        let saved = loadedSession
        AppLanguage.selection = saved.language.flatMap(AppLanguage.init(rawValue:)) ?? .system
        themeID = palette(forTheme: saved.theme) == nil ? "glass" : saved.theme
        palette = palette(forTheme: themeID) ?? .glass
        visualizerMode = VisualizationMode(rawValue: saved.visualizer) ?? .spectrum
        showsRemainingTime = saved.remainingTime
        folderPlaylists.restore(saved.folderPlaylists ?? [])
        outputProfiles = saved.outputProfiles ?? [:]
        outputUID = outputMonitor.currentUID
        defaultOutputProfile = saved.outputFallback ??
            OutputEQProfile(settings: saved.equalizer, enabled: saved.equalizerEnabled)
        let profile = outputUID.flatMap { outputProfiles[$0] } ?? defaultOutputProfile
        backend.setEqualizer(profile.settings, enabled: profile.enabled)
        panels.setZoom(CGFloat(saved.zoom))
        panels.restoreGlassScale(saved.glassScale)
        panels.glassPlaylistSize = saved.glassPlaylistSize
        for panel in WindowDocking.Panel.allCases {
            panels.restoreScale(saved.windows[panel.rawValue]?.scale, for: panel)
            let savedPanel = saved.windows[panel.rawValue]
            panels.restoreGlassAttachment(savedPanel?.glassAttachment, for: panel, manuallyPlaced: savedPanel?.manuallyPlaced == true)
        }
        player.perform {
            $0.restore(saved.restoredQueue, selected: saved.selectedEntry, lastPosition: saved.position)
            $0.repeatMode = saved.repeatMode
            $0.setShuffle(saved.shuffle)
            return $0.setVolume(saved.volume) + $0.setBalance(saved.balance)
        }
        volume.floatValue = player.state.volume
        balance.floatValue = player.state.balance
    }

    private func snapshot() -> SavedSession {
        var session = SavedSession()
        session.language = AppLanguage.selection == .system ? nil : AppLanguage.selection.rawValue
        let state = player.state
        session.queue = state.entries
        if let current = state.active, state.entries.contains(where: { $0.id == current.id }) {
            session.selectedEntry = current.id
            session.position = state.position
        }
        session.volume = state.volume
        session.balance = state.balance
        session.repeatMode = state.repeatMode
        session.shuffle = state.shuffleEnabled
        let profile = currentOutputProfile
        session.equalizer = profile.settings
        session.equalizerEnabled = profile.enabled
        var profiles = outputProfiles
        if let uid = outputUID, profiles[uid] != nil || profiles.count < 128 { profiles[uid] = profile }
        session.outputProfiles = profiles.isEmpty ? nil : profiles
        session.outputFallback = outputUID == nil ? profile : defaultOutputProfile
        session.folderPlaylists = folderPlaylists.sources.isEmpty ? nil : folderPlaylists.sources
        session.theme = themeID
        session.visualizer = visualizerMode.rawValue
        session.zoom = Int(panels.zoom)
        session.glassScale = panels.preferredGlassScale
        session.glassPlaylistSize = panels.glassPlaylistSize
        session.remainingTime = showsRemainingTime
        session.windows = loadedSession.windows
        let currentWindows: [(WindowDocking.Panel, NSWindow?)] = [
            (.player, window), (.playlist, playlist?.window), (.equalizer, equalizer?.window)
        ]
        for (panel, window) in currentWindows {
            let key = panel.rawValue
            let scale = panels.preferredScale(for: panel)
            if let window {
                session.windows[key] = .init(frame: window.frame, visible: panels.isOpen(panel),
                                             manuallyPlaced: panels.isManuallyPlaced(panel) ? true : nil, scale: scale,
                                             manuallySized: panel == .playlist && panels.playlistWasResized ? true : nil,
                                             glassAttachment: panels.glassAttachment(for: panel))
            } else {
                session.windows[key]?.scale = scale
            }
        }
        return session
    }

    private func observeSessionChanges() {
        guard isReadyToSave, let autosave else { return }
        let current = snapshot()
        var signature = current
        if player.state.phase == .playing {
            signature.position = observedSession?.position ?? 0
        }
        guard signature != observedSession else { return }
        let queueChanged = signature.queue != observedSession?.queue
        observedSession = signature
        autosave.schedule(current, immediate: queueChanged)
    }

    private lazy var appIcon: NSImage? = {
        guard let resource = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = Bundle.main.url(forResource: resource, withExtension: nil) else { return nil }
        return NSImage(contentsOf: url)
    }()

    private func configureDockIcon() {
        guard let image = appIcon else { return }
        let tile = NSApp.dockTile
        tile.contentView = MileniAmpDockIconView(image: image, size: tile.size)
        tile.display()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleMiniPlayer) {
            menuItem.state = panels.isInMiniPlayerMode ? .on : .off
        }
        return menuItem.action != #selector(togglePlayback) || !(NSApp.keyWindow?.firstResponder is NSTextView)
    }

    private func makeMenus() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: applicationName)
        appItem.title = applicationName
        appMenu.addItem(menuItem("about.title", action: #selector(showAbout), key: ""))
        appMenu.addItem(.separator())
        let languageMenu = NSMenu(title: localized("language.menu"))
        for language in AppLanguage.allCases {
            let item = NSMenuItem(title: language.menuTitle, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = AppLanguage.selection == language ? .on : .off
            languageMenu.addItem(item)
        }
        let languageItem = NSMenuItem(title: languageMenu.title, action: nil, keyEquivalent: "")
        languageItem.submenu = languageMenu
        appMenu.addItem(languageItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: localized("quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: localized("file"))
        fileMenu.addItem(menuItem("open", action: #selector(chooseFile), key: "o"))
        let openAndPlay = menuItem("openAndPlay", action: #selector(chooseAndPlay), key: "o")
        openAndPlay.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(openAndPlay)
        let folderItem = NSMenuItem(title: localized("folders.title"), action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: folderItem.title)
        folderMenu = submenu
        rebuildFolderMenu()
        folderItem.submenu = submenu
        fileMenu.addItem(folderItem)
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)

        let playbackItem = NSMenuItem()
        let playbackMenu = NSMenu(title: localized("playback"))
        let toggle = menuItem("playPause", action: #selector(togglePlayback), key: " ")
        toggle.keyEquivalentModifierMask = []
        playbackMenu.addItem(toggle)
        playbackMenu.addItem(menuItem("stop", action: #selector(stopPlayback), key: "."))
        playbackMenu.addItem(menuItem("previous", action: #selector(previousTrack), key: "["))
        playbackMenu.addItem(menuItem("next", action: #selector(nextTrack), key: "]"))
        playbackMenu.addItem(.separator())
        playbackMenu.addItem(menuItem("shuffle", action: #selector(toggleShuffle), key: ""))
        playbackMenu.addItem(menuItem("repeat", action: #selector(cycleRepeat), key: ""))
        playbackMenu.addItem(menuItem("timeMode", action: #selector(toggleTimeMode), key: ""))
        playbackItem.submenu = playbackMenu
        menu.addItem(playbackItem)
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: localized("view"))
        viewMenu.addItem(menuItem("playlist", action: #selector(togglePlaylist), key: "l"))
        viewMenu.addItem(menuItem("equalizer", action: #selector(toggleEqualizer), key: "e"))
        viewMenu.addItem(menuItem("queueSearch.title", action: #selector(findInQueue), key: "f"))
        let mini = menuItem("mini.title", action: #selector(toggleMiniPlayer), key: "m")
        mini.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(mini)
        let zoomMenu = NSMenu(title: localized("windowZoom"))
        for value in 1...4 {
            let item = NSMenuItem(title: "\(value)×", action: #selector(changeZoom(_:)), keyEquivalent: "")
            item.target = self
            item.tag = value
            item.state = !panels.hasCustomScale && CGFloat(value) == panels.zoom ? .on : .off
            zoomMenu.addItem(item)
            zoomMenuItems.append(item)
        }
        let zoomItem = NSMenuItem(title: localized("windowZoom"), action: nil, keyEquivalent: "")
        zoomItem.submenu = zoomMenu
        viewMenu.addItem(zoomItem)
        let themeMenu = NSMenu(title: localized("theme.menu"))
        self.themeMenu = themeMenu
        rebuildThemeMenu()
        let themeItem = NSMenuItem(title: localized("theme.menu"), action: nil, keyEquivalent: "")
        themeItem.submenu = themeMenu
        viewMenu.addItem(themeItem)
        let manageSkins = menuItem("themes.manage", action: #selector(showThemes), key: "t")
        manageSkins.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(manageSkins)
        let visualizerMenu = NSMenu(title: localized("visualizer.menu"))
        for mode in VisualizationMode.allCases {
            let item = menuItem("visualizer." + mode.rawValue, action: #selector(selectVisualization(_:)), key: "")
            item.representedObject = mode.rawValue
            item.state = mode == visualizerMode ? .on : .off
            visualizerMenu.addItem(item)
            visualizerMenuItems.append(item)
        }
        let visualizerItem = NSMenuItem(title: localized("visualizer.menu"), action: nil, keyEquivalent: "")
        visualizerItem.submenu = visualizerMenu
        viewMenu.addItem(visualizerItem)
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: localized("window"))
        windowMenu.addItem(withTitle: localized("minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = menu
    }

    @objc private func showAbout() {
        if aboutWindow == nil {
            aboutWindow = AboutWindow(icon: appIcon, foundationLogo: foundationLogoURL.flatMap(NSImage.init(contentsOf:)))
        }
        aboutWindow?.showWindow(nil)
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard isReadyToSave, let code = sender.representedObject as? String,
              let language = AppLanguage(rawValue: code), language != AppLanguage.selection,
              let host = activePlayerWindow, host.attachedSheet == nil else { return }

        let alert = NSAlert()
        alert.messageText = localized("language.confirmTitle")
        alert.informativeText = localized("language.confirmMessage")
        alert.addButton(withTitle: localized("language.restart"))
        alert.addButton(withTitle: localized("cancel"))
        alert.beginSheetModal(for: host) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.relaunch(in: language) }
        }
    }

    private func relaunch(in language: AppLanguage) {
        guard let autosave else {
            themeAlert("session.writeError")
            return
        }
        player.samplePosition()
        var nextSession = snapshot()
        nextSession.language = language == .system ? nil : language.rawValue
        do {
            try autosave.flush(nextSession)
        } catch {
            themeAlert("session.writeError")
            return
        }

        isReadyToSave = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        #if DEBUG
        if let testSession = ProcessInfo.processInfo.environment["RETROAMP_UI_TEST_SESSION"] {
            configuration.environment = ["RETROAMP_UI_TEST_SESSION": testSession]
        }
        #endif
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { [weak self] app, error in
            let launched = app != nil && error == nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                if launched {
                    // The new process owns the saved session now.
                    self.autosave = nil
                    NSApp.terminate(nil)
                } else {
                    self.isReadyToSave = true
                    do { try autosave.flush(self.snapshot()) }
                    catch { self.sessionWarning = "session.writeError" }
                    self.themeAlert("language.restartError")
                }
            }
        }
    }

    private func menuItem(_ key: String, action: Selector, key equivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: localized(key), action: action, keyEquivalent: equivalent)
        item.target = self
        return item
    }

    private func makeWindow() {
        let size = NSRect(x: 0, y: 0, width: 610, height: 258)
        let window = RetroAmpPanelWindow(contentRect: size, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = applicationName
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let content = NSView(frame: size)
        content.wantsLayer = true
        content.layer?.backgroundColor = palette.background.appKit.cgColor
        window.contentView = content

        title.font = .systemFont(ofSize: 26, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setAccessibilityIdentifier("player.title")
        for label in [status, glassStatus] {
            label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setAccessibilityIdentifier("player.status")
        }
        glassStatus.alignment = .right
        elapsed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        elapsed.bezelStyle = .rounded
        elapsed.target = self
        elapsed.action = #selector(toggleTimeMode)
        elapsed.setAccessibilityLabel(localized("timeMode"))
        elapsed.setAccessibilityIdentifier("player.elapsed")
        let elapsedWidth = elapsed.widthAnchor.constraint(greaterThanOrEqualToConstant: 58)
        elapsedWidth.isActive = true
        elapsedMinimumWidth = elapsedWidth
        total.setAccessibilityIdentifier("player.duration")
        total.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        total.alignment = .right
        total.textColor = .secondaryLabelColor

        configure(play, "play", action: #selector(togglePlayback), id: "player.playPause")
        configure(stop, "stop", action: #selector(stopPlayback), id: "player.stop")
        configure(previous, "previous", action: #selector(previousTrack), id: "player.previous")
        configure(next, "next", action: #selector(nextTrack), id: "player.next")
        play.keyEquivalent = "\r"
        play.bezelColor = .systemBlue
        let openButton = NSButton()
        configure(openButton, "open", action: #selector(chooseFile), id: "player.open")

        seek.target = self
        seek.action = #selector(seekPlayback)
        seek.isContinuous = false
        seek.setAccessibilityLabel(localized("position"))
        seek.setAccessibilityIdentifier("player.seek")
        volume.target = self
        volume.action = #selector(changeVolume)
        volume.isContinuous = true
        volume.setAccessibilityLabel(localized("volume"))
        volume.setAccessibilityIdentifier("player.volume")
        volume.widthAnchor.constraint(equalToConstant: 88).isActive = true
        balance.target = self
        balance.action = #selector(changeBalance)
        balance.isContinuous = true
        balance.setAccessibilityLabel(localized("balance"))
        balance.setAccessibilityIdentifier("player.balance")
        balance.widthAnchor.constraint(equalToConstant: 80).isActive = true

        shuffle.setButtonType(.switch)
        shuffle.title = localized("shuffle")
        shuffle.setAccessibilityLabel(localized("shuffle"))
        shuffle.setAccessibilityIdentifier("player.shuffle")
        shuffle.setAccessibilityRole(.checkBox)
        shuffle.target = self
        shuffle.action = #selector(toggleShuffle)
        repeatMode.addItems(withTitles: Player.RepeatMode.allCases.map { localized("repeat." + $0.rawValue) })
        repeatMode.setAccessibilityLabel(localized("repeat"))
        repeatMode.setAccessibilityIdentifier("player.repeat")
        repeatMode.target = self
        repeatMode.action = #selector(selectRepeat)

        let elapsedRow = GlassNativeRow(controls: NSStackView(views: [elapsed]), sizeToControls: true)
        elapsedRow.onScale = { [weak self] scale in
            guard let self else { return }
            let font = Self.glassTimeFont(scale: scale)
            self.elapsed.controlSize = font.pointSize < 12 ? .mini : .regular
            self.elapsed.font = font
            elapsedWidth.constant = max(39, 58 * scale)
        }
        let durationRow = GlassNativeRow(controls: NSStackView(views: [total]), sizeToControls: true)
        durationRow.onScale = { [weak self] scale in
            self?.total.font = Self.glassTimeFont(scale: scale)
        }
        self.elapsedRow = elapsedRow
        self.durationRow = durationRow
        let timeRow = NSStackView(views: [elapsedRow, seek, durationRow])
        timeRow.spacing = 10
        timeRow.alignment = .centerY
        let controls = NSStackView(views: [
            previous, play, stop, next, NSView(), openButton
        ])
        controls.spacing = 8
        controls.alignment = .centerY
        let playlistButton = NSButton()
        configure(playlistButton, "playlist", action: #selector(togglePlaylist), id: "player.playlist")
        controls.addArrangedSubview(playlistButton)
        let eqButton = NSButton()
        configure(eqButton, "eq.short", action: #selector(toggleEqualizer), id: "player.equalizer")
        controls.addArrangedSubview(eqButton)
        playerButtons = [(previous, "backward.end.fill"), (play, "play.fill"), (stop, "stop.fill"),
                         (next, "forward.end.fill"), (openButton, "eject.fill"),
                         (playlistButton, "music.note.list"), (eqButton, "slider.vertical.3")]

        let playbackOptions = NSStackView(views: [shuffle, repeatMode])
        playbackOptions.alignment = .centerY
        playbackOptions.spacing = 8
        let playbackRow = GlassNativeRow(controls: playbackOptions, sizeToControls: true)
        playbackRow.onScale = { [weak self] scale in self?.setPlaybackOptionFonts(scale: scale) }
        playbackOptionsRow = playbackRow
        let options = NSStackView(views: [
            NSTextField(labelWithString: localized("volume")), volume,
            NSTextField(labelWithString: localized("balance")), balance,
            NSView(), playbackRow
        ])
        options.spacing = 8
        options.alignment = .centerY
        let divider = NSBox()
        divider.boxType = .separator
        visualizer.mode = visualizerMode
        visualizer.widthAnchor.constraint(equalToConstant: 146).isActive = true
        visualizer.heightAnchor.constraint(equalToConstant: 35).isActive = true
        for view in [title, NSView(), visualizer] { trackDisplay.addArrangedSubview(view) }
        trackDisplay.alignment = .centerY
        trackDisplay.spacing = 12
        trackDisplay.wantsLayer = true
        let layout = NSStackView(views: [status, trackDisplay, timeRow, divider, controls, options])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 12
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        let centerLayout = layout.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        centerLayout.priority = .defaultLow
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            centerLayout,
            status.widthAnchor.constraint(lessThanOrEqualTo: layout.widthAnchor),
            trackDisplay.widthAnchor.constraint(equalTo: layout.widthAnchor),
            timeRow.widthAnchor.constraint(equalTo: layout.widthAnchor),
            controls.widthAnchor.constraint(equalTo: layout.widthAnchor),
            options.widthAnchor.constraint(equalTo: layout.widthAnchor),
            divider.widthAnchor.constraint(equalTo: layout.widthAnchor)
        ])
        let logo = NSImageView()
        logo.image = appIcon
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.setAccessibilityElement(false)
        let statusControls = NSStackView(views: [NSView(), glassStatus])
        statusControls.alignment = .centerY
        statusControls.spacing = 0
        let statusRow = GlassNativeRow(controls: statusControls)
        statusRow.onScale = { [weak self] scale in
            self?.glassStatus.font = .monospacedSystemFont(ofSize: max(10, 12 * scale), weight: .medium)
        }
        glassStatusRow = statusRow
        glassHeader.isHidden = true
        glassHeader.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(glassHeader)
        for view in [logo, statusRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            glassHeader.addSubview(view)
        }
        NSLayoutConstraint.activate([
            glassHeader.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            glassHeader.leadingAnchor.constraint(equalTo: layout.leadingAnchor),
            glassHeader.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -96),
            glassHeader.heightAnchor.constraint(equalToConstant: 56),
            logo.leadingAnchor.constraint(equalTo: glassHeader.leadingAnchor),
            logo.centerYAnchor.constraint(equalTo: glassHeader.centerYAnchor),
            logo.widthAnchor.constraint(equalTo: glassHeader.heightAnchor),
            logo.heightAnchor.constraint(equalTo: glassHeader.heightAnchor),
            statusRow.trailingAnchor.constraint(equalTo: glassHeader.trailingAnchor),
            statusRow.topAnchor.constraint(equalTo: glassHeader.topAnchor, constant: 6),
            statusRow.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 12)
        ])
        glassHeaderClearance = layout.topAnchor.constraint(greaterThanOrEqualTo: glassHeader.bottomAnchor, constant: 5)
        glassTrackHeight = trackDisplay.heightAnchor.constraint(greaterThanOrEqualToConstant: 43)
        let controlWidth = max(controls.fittingSize.width, options.fittingSize.width) + 44
        nativePlayerSize = NSSize(width: max(size.width, controlWidth), height: size.height)
        nativePlayerLayout = layout
        playerContent = content
        window.setContentSize(nativePlayerSize)
        self.window = window
        window.center()
        panels.register(window, as: .player)
        applyPalette()
        applyPlayerSkin()
        if let frame = loadedSession.windows["player"]?.frame { panels.restoreFrame(frame, for: .player) }
        window.makeKeyAndOrderFront(nil)
    }

    private func configure(_ button: NSButton, _ key: String, action: Selector, id: String) {
        button.title = localized(key)
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.target = self
        button.action = action
        button.setAccessibilityLabel(button.title)
        button.setAccessibilityIdentifier(id)
    }

    @objc private func chooseFile() { chooseFiles(autoplay: false) }
    @objc private func chooseAndPlay() { chooseFiles(autoplay: true) }

    private func chooseFiles(autoplay: Bool) {
        guard let window = activePlayerWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { self?.open(panel.urls, autoplay: autoplay) }
        }
    }

    private func open(_ urls: [URL], autoplay: Bool = false) {
        let entries = urls.filter(\.isFileURL).map { selectedAudioFile($0) }
        guard let first = entries.first else { return }
        player.perform {
            $0.append(entries)
            return $0.open(first.id, autoplay: autoplay)
        }
    }

    @objc private func togglePlayback() {
        player.perform { $0.phase == .playing ? $0.pause() : $0.play() }
    }

    @objc private func stopPlayback() { player.perform { $0.stop() } }
    @objc private func nextTrack() { player.perform { $0.next() } }
    @objc private func previousTrack() { player.perform { $0.previous() } }
    @objc private func seekPlayback() { player.perform { $0.seek(seek.doubleValue) } }
    @objc private func changeVolume() { player.perform { $0.setVolume(volume.floatValue) } }
    @objc private func changeBalance() { player.perform { $0.setBalance(balance.floatValue) } }

    @objc private func toggleShuffle() {
        player.perform {
            $0.setShuffle(!$0.shuffleEnabled)
            return []
        }
    }

    @objc private func selectRepeat() {
        let modes = Player.RepeatMode.allCases
        guard modes.indices.contains(repeatMode.indexOfSelectedItem) else { return }
        setRepeat(modes[repeatMode.indexOfSelectedItem])
    }

    @objc private func cycleRepeat() {
        let modes = Player.RepeatMode.allCases
        let index = modes.firstIndex(of: player.state.repeatMode) ?? 0
        setRepeat(modes[(index + 1) % modes.count])
    }

    private func setRepeat(_ mode: Player.RepeatMode) {
        player.perform {
            $0.repeatMode = mode
            return []
        }
        (window as? RetroAmpPanelWindow)?.refreshGlassRendering()
    }

    @objc private func findInQueue() { queueBrowser.open() }

    @objc private func toggleMiniPlayer() {
        if panels.isInMiniPlayerMode {
            showFullPlayer()
            return
        }
        guard activePlayerWindow?.attachedSheet == nil else { return }
        if miniPlayer == nil {
            let controller = MiniPlayer(player: player, metadata: trackMetadata, albumInk: playlistAlbumInk)
            controller.window?.delegate = self
            controller.onShowFullPlayer = { [weak self] in self?.showFullPlayer() }
            if let mini = controller.window, let window, let screen = window.screen ?? NSScreen.main {
                let frame = CGRect(x: window.frame.minX, y: window.frame.maxY - mini.frame.height,
                                   width: mini.frame.width, height: mini.frame.height)
                mini.setFrameOrigin(WindowDocking.fit(frame, within: screen.visibleFrame).origin)
            }
            miniPlayer = controller
        }
        panels.hideForMiniPlayer()
        miniPlayer?.window?.makeKeyAndOrderFront(nil)
        miniPlayer?.refresh()
    }

    private func showFullPlayer() {
        guard panels.isInMiniPlayerMode, miniPlayer?.window?.attachedSheet == nil else { return }
        miniPlayer?.window?.orderOut(nil)
        panels.restoreFromMiniPlayer()
    }

    private var currentOutputProfile: OutputEQProfile {
        OutputEQProfile(settings: backend.eqSettings, enabled: backend.isEQEnabled)
    }

    private func updateOutputProfile(_ uid: String?) {
        guard outputUID != uid else { return }
        if let previous = outputUID {
            if outputProfiles[previous] != nil || outputProfiles.count < 128 {
                outputProfiles[previous] = currentOutputProfile
            }
        } else {
            defaultOutputProfile = currentOutputProfile
        }
        outputUID = uid
        let next = uid.flatMap { outputProfiles[$0] } ?? defaultOutputProfile
        backend.setEqualizer(next.settings, enabled: next.enabled)
        equalizer?.outputProfileDidChange()
        observeSessionChanges()
    }

    private func rebuildFolderMenu() {
        guard let folderMenu else { return }
        folderMenu.removeAllItems()
        folderMenu.addItem(menuItem("folders.add", action: #selector(addFolderPlaylist), key: ""))
        let sources = folderPlaylists.sources
        guard !sources.isEmpty else { return }
        folderMenu.addItem(menuItem("folders.refresh", action: #selector(refreshFolderPlaylists), key: ""))
        folderMenu.addItem(.separator())
        for source in sources {
            let title = folderPlaylists.unavailable.contains(source.id)
                ? String(format: localized("folders.unavailable"), source.name) : source.name
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            for (key, action) in [("folders.open", #selector(openFolderPlaylist(_:))),
                                  ("folders.remove", #selector(removeFolderPlaylist(_:)))] {
                let choice = menuItem(key, action: action, key: "")
                choice.representedObject = source.id
                submenu.addItem(choice)
            }
            item.submenu = submenu
            folderMenu.addItem(item)
        }
    }

    @objc private func addFolderPlaylist() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.prompt = localized("folders.add")
        picker.begin { [weak self] result in
            guard let self, result == .OK, let url = picker.url else { return }
            do {
                let scoped = Bundle.main.object(forInfoDictionaryKey: "RetroAmpBookmarkMode") as? String == "scoped"
                try self.folderPlaylists.add(url, securityScoped: scoped)
            } catch {
                let alert = NSAlert()
                alert.messageText = localized("folders.error")
                NSLog("%@ could not watch the selected folder: %@", applicationName, error.localizedDescription)
                alert.addButton(withTitle: localized("ok"))
                alert.runModal()
            }
        }
    }

    @objc private func refreshFolderPlaylists() { folderPlaylists.refresh() }

    @objc private func openFolderPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let source = folderPlaylists.sources.first(where: { $0.id == id }) else { return }
        queueBrowser.open(folderID: id, name: source.name)
    }

    @objc private func removeFolderPlaylist(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        folderPlaylists.remove(id)
    }

    @objc private func togglePlaylist() {
        if panels.isInMiniPlayerMode {
            showFullPlayer()
            if panels.isInMiniPlayerMode || playlist?.window?.isVisible == true { return }
        }
        if window?.isMiniaturized == true { panels.reopenPlayer() }
        if playlist?.window?.isVisible == true {
            playlist?.window?.orderOut(nil)
            panels.layoutDefaultPanels()
            return
        }
        let isFirstOpen = playlist == nil
        if isFirstOpen {
            let controller = PlaylistWindow(player: player, metadata: trackMetadata)
            if let window = controller.window {
                panels.register(window, as: .playlist)
            }
            playlist = controller
            controller.onModernTransport = { [weak self] action in self?.performModernAction(action) }
            applyPalette()
        }
        playlist?.showWindow(nil)
        if isFirstOpen, let saved = loadedSession.windows["playlist"] {
            panels.restoreFrame(saved.frame, for: .playlist, manuallyPlaced: saved.manuallyPlaced == true,
                                manuallySized: saved.manuallySized == true)
        }
        panels.layoutDefaultPanels()
        playlist?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleEqualizer() {
        if panels.isInMiniPlayerMode {
            showFullPlayer()
            if panels.isInMiniPlayerMode || equalizer?.window?.isVisible == true { return }
        }
        if window?.isMiniaturized == true { panels.reopenPlayer() }
        defer { refreshModernEqualizerDrawer() }
        if equalizer?.window?.isVisible == true {
            equalizer?.window?.orderOut(nil)
            panels.layoutDefaultPanels()
            return
        }
        let isFirstOpen = equalizer == nil
        if isFirstOpen {
            let controller = EqualizerWindow(backend: backend)
            if let window = controller.window {
                panels.register(window, as: .equalizer)
                }
            equalizer = controller
            controller.onModernTransport = { [weak self] action in self?.performModernAction(action) }
            applyPalette()
        }
        _ = backend.takePeak()
        equalizer?.refresh()
        equalizer?.showWindow(nil)
        if isFirstOpen, let saved = loadedSession.windows["equalizer"] {
            panels.restoreFrame(saved.frame, for: .equalizer, manuallyPlaced: saved.manuallyPlaced == true)
        }
        equalizer?.window?.makeKeyAndOrderFront(nil)
        panels.layoutDefaultPanels()
    }

    private func refreshModernEqualizerDrawer() {
        let drawer = equalizer?.window
        modernPlayer?.setEqualizerDrawerOpen(drawer?.isVisible == true && drawer?.parent === window)
    }

    @objc private func changeZoom(_ sender: NSMenuItem) {
        setPanelZoom(CGFloat(sender.tag))
    }

    private func setPanelZoom(_ zoom: CGFloat) {
        panels.setZoom(zoom)
    }

    private func updateZoomMenu() {
        for item in zoomMenuItems {
            item.state = !panels.hasCustomScale && CGFloat(item.tag) == panels.zoom ? .on : .off
        }
    }

    private func palette(forTheme id: String) -> ThemePalette? {
        switch id {
        case "glass": return .glass
        case "graphite": return .graphite
        case "plum": return .plum
        case "retro": return .retro
        default: return themeLibrary?.themes.first { $0.id.uuidString == id }?.palette
        }
    }

    private var themeChoices: [ThemeChoice] {
        let presets = ["glass", "graphite", "plum", "retro"].compactMap { id -> ThemeChoice? in
            guard let palette = palette(forTheme: id) else { return nil }
            return ThemeChoice(id: id, title: localized("theme." + id), palette: palette, importedID: nil, formatKey: nil)
        }
        let imported = (themeLibrary?.themes ?? []).map { (theme: ThemeManifest) -> ThemeChoice in
            let compatibility: String? = switch (
                theme.modernPlayer != nil, theme.modernPlaylist != nil, theme.modernEqualizer != nil
            ) {
            case (true, false, false): "themes.nativeAuxiliary"
            case (true, false, true): "themes.nativePlaylist"
            case (true, true, false): "themes.nativeEqualizer"
            default: nil
            }
            let format = theme.modernPlayer != nil ? "themes.modern"
                : theme.classicBitmaps != nil ? "themes.graphics" : "themes.palette"
            return ThemeChoice(id: theme.id.uuidString, title: theme.name, palette: theme.palette,
                               importedID: theme.id, formatKey: format, compatibilityKey: compatibility)
        }
        return presets + imported
    }

    private func rebuildThemeMenu(select id: String? = nil) {
        let choices = themeChoices
        themeWindow?.refresh(choices, active: themeID, canImport: themeLibrary != nil,
                             importing: importingTheme, hasReport: lastThemeReport != nil, select: id)
        guard let themeMenu else { return }
        themeMenu.removeAllItems()
        for choice in choices {
            let item = NSMenuItem(title: choice.title, action: #selector(selectTheme(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.id
            item.state = choice.id == themeID ? .on : .off
            themeMenu.addItem(item)
        }
        themeMenu.addItem(.separator())
        let choose = menuItem("theme.import", action: #selector(importTheme), key: "")
        choose.identifier = NSUserInterfaceItemIdentifier("themes.import")
        let remove = menuItem("theme.remove", action: #selector(removeActiveTheme), key: "")
        remove.identifier = NSUserInterfaceItemIdentifier("themes.remove")
        themeMenu.autoenablesItems = false
        choose.isEnabled = !importingTheme
        remove.isEnabled = !importingTheme && UUID(uuidString: themeID) != nil
        themeMenu.addItem(choose)
        themeMenu.addItem(remove)
        let report = menuItem("themes.report.menu", action: #selector(openThemeReport), key: "")
        report.isEnabled = !importingTheme && lastThemeReport != nil
        themeMenu.addItem(report)
    }

    @objc private func showThemes() {
        if themeWindow == nil {
            let manager = ThemeWindow()
            manager.onImport = { [weak self, weak manager] in
                guard let parent = manager?.window else { return }
                self?.chooseThemeFiles(for: parent, activate: false)
            }
            manager.onReport = { [weak self, weak manager] in self?.showThemeReport(parent: manager?.window) }
            manager.onDrop = { [weak self, weak manager] urls in
                self?.readThemes(urls, activate: false, parent: manager?.window)
            }
            manager.onApply = { [weak self] id in self?.activateTheme(id) }
            manager.onRemove = { [weak self, weak manager] id in
                self?.removeTheme(id, parent: manager?.window)
            }
            themeWindow = manager
        }
        rebuildThemeMenu()
        themeWindow?.showWindow(nil)
    }

    @objc private func selectTheme(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { activateTheme(id) }
    }

    private func activateTheme(_ id: String) {
        guard let selection = palette(forTheme: id) else { return }
        themeID = id
        palette = selection
        rebuildThemeMenu()
        applyPalette()
        applyPlayerSkin()
        panels.layoutDefaultPanels()
        refresh()
    }

    @objc private func importTheme() {
        guard let window = activePlayerWindow else { return }
        chooseThemeFiles(for: window, activate: true)
    }

    private func chooseThemeFiles(for parent: NSWindow, activate: Bool) {
        guard !importingTheme, parent.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip] + ["wsz", "wal"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = !activate
        panel.message = localized("theme.localRights")
        panel.beginSheetModal(for: parent) { [weak self, weak parent] result in
            guard result == .OK else { return }
            self?.readThemes(panel.urls, activate: activate, parent: parent)
        }
    }

    private struct ThemeReport {
        let heading: String
        let lines: [String]
    }

    private var lastThemeReport: ThemeReport?

    private struct ThemeRead: Sendable {
        let filename: String
        let report: WSZImportReport?
        let errorKey: String?
    }

    private nonisolated static func readThemeFile(_ url: URL) -> ThemeRead {
        let filename = url.lastPathComponent
        let errorKey: String
        do {
            let access = LocalFileAccess(selectedURL: url)
            let report = try withExtendedLifetime(access) { try WSZImporter.read(file: access.url) }
            return ThemeRead(filename: filename, report: report, errorKey: nil)
        } catch let error as WSZImportError {
            switch error {
            case .encrypted: errorKey = "theme.encrypted"
            case .limitExceeded: errorKey = "theme.limit"
            case .unsafePath, .duplicateName: errorKey = "theme.unsafe"
            case .noSupportedResources: errorKey = url.pathExtension.lowercased() == "wal" ? "theme.modernUnsupported" : "theme.noResources"
            case .invalidArchive, .corruptEntry: errorKey = "theme.corrupt"
            }
        } catch {
            errorKey = "theme.readError"
        }
        return ThemeRead(filename: filename, report: nil, errorKey: errorKey)
    }

    private func readThemes(_ urls: [URL], activate: Bool, parent: NSWindow? = nil) {
        let files = urls.filter { $0.isFileURL && ["wsz", "wal", "zip"].contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty, !importingTheme else { return }
        guard themeLibrary != nil else {
            themeAlert("theme.cacheError", parent: parent)
            return
        }
        importingTheme = true
        rebuildThemeMenu()
        Task { [weak self, weak parent] in
            let reads = await Task.detached(priority: .userInitiated) {
                files.map(Self.readThemeFile)
            }.value
            guard let self else { return }
            self.importingTheme = false
            let manifests = reads.compactMap { $0.report?.theme }
            do {
                try self.themeLibrary?.install(manifests)
            } catch {
                self.rebuildThemeMenu()
                self.themeAlert("theme.cacheError", parent: parent)
                return
            }
            if activate, let first = manifests.first {
                self.activateTheme(first.id.uuidString)
            }
            self.recordThemeResults(reads, installed: manifests.count, parent: parent)
            self.rebuildThemeMenu(select: (activate ? manifests.first : manifests.last)?.id.uuidString)
        }
    }

    private func recordThemeResults(_ reads: [ThemeRead], installed: Int, parent: NSWindow?) {
        let failures = reads.compactMap { item -> String? in
            item.errorKey.map { item.filename + " — " + localized($0) }
        }
        var legacyWarnings: [String] = []
        let warnings = reads.flatMap { item -> [String] in
            guard let report = item.report else { return [] }
            let lines = report.diagnostics.map { diagnostic in
                let message = switch diagnostic {
                case let .missing(file): String(format: localized("theme.missing"), file)
                case let .unsupported(file): String(format: localized("theme.unsupported"), file)
                case let .invalidResource(file): String(format: localized("theme.invalidResource"), file)
                }
                return reads.count == 1 ? message : item.filename + " — " + message
            }
            if report.theme.modernPlayer == nil { legacyWarnings += lines }
            return lines
        }
        let heading = switch installed {
        case 0: "themes.failed"
        case reads.count: reads.count == 1 ? "theme.imported" : "themes.installed"
        default: "themes.partial"
        }
        lastThemeReport = .init(heading: heading, lines: failures + warnings)

        let immediate = failures.isEmpty ? legacyWarnings : failures
        guard !immediate.isEmpty else { return }
        var visible = Array(immediate.prefix(12))
        if immediate.count > visible.count {
            visible.append(String(format: localized("theme.more"), immediate.count - visible.count))
        }
        themeAlert(heading, details: visible.joined(separator: "\n"), parent: parent)
    }

    @objc private func openThemeReport() {
        showThemeReport(parent: themeWindow?.window)
    }

    private func showThemeReport(parent: NSWindow?) {
        guard let report = lastThemeReport,
              let host = (parent?.isVisible == true ? parent : window), host.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = localized("themes.report.title")
        alert.informativeText = localized(report.heading)
        alert.addButton(withTitle: localized("ok"))
        if !report.lines.isEmpty {
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 380, height: 190))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let text = NSTextView(frame: scroll.contentView.bounds)
            text.isEditable = false
            text.isRichText = false
            text.isVerticallyResizable = true
            text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
            text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            text.autoresizingMask = [.width]
            text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
            text.textContainer?.widthTracksTextView = true
            text.textContainerInset = NSSize(width: 6, height: 6)
            text.font = .systemFont(ofSize: NSFont.systemFontSize)
            text.setAccessibilityLabel(localized("themes.report.title"))
            text.string = report.lines.joined(separator: "\n")
            scroll.documentView = text
            alert.accessoryView = scroll
        }
        alert.beginSheetModal(for: host)
    }

    @objc private func removeActiveTheme() {
        if let id = UUID(uuidString: themeID) { removeTheme(id, parent: window) }
    }

    private func removeTheme(_ id: UUID, parent: NSWindow?) {
        guard !importingTheme, let parent, parent.attachedSheet == nil,
              let theme = themeLibrary?.themes.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = String(format: localized("theme.removeConfirm"), theme.name)
        alert.informativeText = localized("theme.removeCache")
        alert.addButton(withTitle: localized("cancel"))
        alert.addButton(withTitle: localized("remove"))
        alert.beginSheetModal(for: parent) { [weak self, weak parent] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            do {
                try self.themeLibrary?.remove(id)
                if self.themeID == id.uuidString { self.activateTheme("glass") }
                else { self.rebuildThemeMenu() }
            } catch {
                self.themeAlert("theme.cacheError", parent: parent)
            }
        }
    }

    private func themeAlert(_ message: String, details: String = "", parent: NSWindow? = nil) {
        guard let host = (parent?.isVisible == true ? parent : window) else { return }
        let alert = NSAlert()
        alert.messageText = localized(message)
        alert.informativeText = details
        alert.addButton(withTitle: localized("ok"))
        alert.beginSheetModal(for: host)
    }

    private func applyPlayerSkin() {
        guard let content = playerContent, let layout = nativePlayerLayout else { return }
        guard playerSkinID != themeID else { return }
        let imported = themeLibrary?.themes.first { $0.id.uuidString == themeID }
        let oldSize = classicPlayer?.frame.size ?? modernPlayer?.frame.size
        let wasGlass = playerSkinID == "glass"
        let glass = themeID == "glass"
        let wasModern = modernPlayer != nil
        classicPlayer?.removeFromSuperview()
        modernPlayer?.removeFromSuperview()
        classicPlayer = imported?.classicBitmaps.flatMap(ClassicPlayerView.init(bitmaps:))
        modernPlayer = imported?.modernPlayer.flatMap { ModernSkinView(skin: $0, accessibilityID: "player.modern") }
        let size = classicPlayer?.frame.size ?? modernPlayer?.frame.size
        playerSkinID = themeID
        layout.isHidden = size != nil
        let isModern = modernPlayer != nil
        if oldSize != size || wasModern != isModern || wasGlass != glass {
            panels.setGraphicMode(size != nil || glass, for: .player,
                                  fixedSize: size ?? (glass ? PanelWindows.glassPanelSize : nativePlayerSize),
                                  modern: isModern, glass: glass)
        }
        if let modernPlayer {
            modernPlayer.onAction = { [weak self] action, _ in self?.performModernAction(action) }
            modernPlayer.onTransportSlider = { [weak self] kind, value in self?.performModernSlider(kind, value) }
            content.addSubview(modernPlayer)
        }
        guard let classicPlayer else { return }
        classicPlayer.displayInk = palette.foreground.appKit
        classicPlayer.onAction = { [weak self] action in self?.performClassicAction(action) }
        classicPlayer.onSlider = { [weak self] kind, value in
            guard let self else { return }
            switch kind {
            case .position:
                if let duration = self.player.state.active?.duration {
                    self.player.perform { $0.seek(duration * value) }
                }
            case .volume:
                self.volume.doubleValue = value
                self.changeVolume()
            case .balance:
                self.balance.doubleValue = value * 2 - 1
                self.changeBalance()
            }
        }
        content.addSubview(classicPlayer)
    }

    private func performModernSlider(_ kind: ModernSkin.Transport, _ value: Float) {
        switch kind {
        case .seek:
            if let duration = player.state.active?.duration { player.perform { $0.seek(duration * Double(value)) } }
        case .volume:
            volume.floatValue = value
            changeVolume()
        case .pan:
            balance.floatValue = value * 2 - 1
            changeBalance()
        }
    }

    private func performModernAction(_ action: ModernSkin.Action) {
        let command: ClassicPlayerView.Action? = switch action {
        case .previous: .previous
        case .play: .play
        case .pause: .pause
        case .stop: .stop
        case .next: .next
        case .open: .open
        case .minimize: .minimize
        case .close: .close
        case .playlist: .playlist
        case .equalizer: .equalizer
        case .shuffle: .shuffle
        case .repeatMode: .repeatMode
        case .playlistAdd, .playlistRemove, .playlistSelect, .playlistDetails, .playlistFiles,
             .playlistMenu, .eqToggle, .eqPresets: nil
        }
        if let command { performClassicAction(command) }
    }

    private func performClassicAction(_ action: ClassicPlayerView.Action) {
        switch action {
        case .previous: previousTrack()
        case .play: player.perform { $0.play() }
        case .pause: player.perform { $0.pause() }
        case .stop: stopPlayback()
        case .next: nextTrack()
        case .open: chooseFile()
        case .shuffle: toggleShuffle()
        case .repeatMode: cycleRepeat()
        case .equalizer: toggleEqualizer()
        case .playlist: togglePlaylist()
        case .time: toggleTimeMode()
        case .skins: showThemes()
        case .minimize: window?.performMiniaturize(nil)
        case .close: window?.performClose(nil)
        }
        refresh()
    }

    private var playlistAlbumInk: NSColor {
        let theme = themeLibrary?.themes.first { $0.id.uuidString == themeID }
        let foreground = theme?.modernPlaylist?.playlistColors?.text ?? palette.foreground
        return playlistTagInks(for: foreground.appKit).album
    }

    private func applyPalette() {
        let glass = themeID == "glass"
        panels.setBackground(palette.background.appKit, for: .player)
        panels.setBackground(palette.panel.appKit, for: .equalizer)
        panels.setBackground(palette.panel.appKit, for: .playlist)
        title.textColor = palette.foreground.appKit
        glassHeader.isHidden = !glass
        if let glassStatusRow, let window = window as? RetroAmpPanelWindow {
            window.placeNativeGlassRow(glassStatusRow, enabled: glass)
        }
        glassHeaderClearance?.isActive = glass
        glassTrackHeight?.isActive = glass
        status.isHidden = glass
        let lcd = palette.displayBackground?.appKit
        title.font = if glass {
            NSFont(name: "Menlo-Bold", size: 20) ?? .monospacedSystemFont(ofSize: 20, weight: .semibold)
        } else {
            lcd == nil ? .systemFont(ofSize: 26, weight: .semibold) : .monospacedSystemFont(ofSize: 24, weight: .medium)
        }
        trackDisplay.edgeInsets = if glass {
            NSEdgeInsets(top: 9, left: 15, bottom: 9, right: 12)
        } else {
            lcd == nil ? NSEdgeInsets() : NSEdgeInsets(top: 5, left: 12, bottom: 5, right: 8)
        }
        trackDisplay.layer?.backgroundColor = lcd?.withAlphaComponent(glass ? 0.83 : 1).cgColor
        trackDisplay.layer?.cornerRadius = glass ? 14 : lcd == nil ? 0 : 7
        trackDisplay.layer?.borderWidth = lcd == nil ? 0 : 1
        trackDisplay.layer?.borderColor = palette.accent.appKit.withAlphaComponent(0.28).cgColor
        for (button, symbol) in playerButtons {
            button.bezelStyle = .rounded
            button.image = glass ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) : nil
            button.imagePosition = glass ? .imageOnly : .noImage
            let label = button.accessibilityLabel() ?? button.title
            button.title = glass ? "" : label
            button.toolTip = glass ? label : nil
            button.contentTintColor = glass ? palette.foreground.appKit : nil
        }
        shuffle.setButtonType(glass ? .pushOnPushOff : .switch)
        shuffle.bezelStyle = glass ? .rounded : .automatic
        shuffle.image = glass ? NSImage(systemSymbolName: "shuffle", accessibilityDescription: nil) : nil
        shuffle.imagePosition = glass ? .imageOnly : .imageLeading
        shuffle.toolTip = glass ? localized("shuffle") : nil
        shuffle.contentTintColor = nil
        if let playbackOptionsRow, let window = window as? RetroAmpPanelWindow {
            window.placeNativeGlassRow(playbackOptionsRow, enabled: glass)
            if !glass { setPlaybackOptionFonts(scale: nil) }
        }
        play.bezelColor = glass ? palette.playing.appKit : palette.accent.appKit
        play.contentTintColor = glass ? palette.playing.appKit : nil
        let sliders = [seek, volume, balance]
        for slider in sliders { slider.trackFillColor = glass ? palette.accent.appKit : nil }
        if let window = window as? RetroAmpPanelWindow {
            for row in [elapsedRow, durationRow].compactMap({ $0 }) {
                window.placeNativeGlassRow(row, enabled: glass)
            }
        }
        if !glass {
            elapsedMinimumWidth?.constant = 58
            elapsed.controlSize = .regular
            elapsed.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            total.font = elapsed.font
        }
        elapsed.contentTintColor = glass ? palette.playing.appKit : nil
        playlist?.applyPalette(palette)
        miniPlayer?.setAlbumInk(playlistAlbumInk)
        visualizer.colors = palette.visualizer
        let imported = themeLibrary?.themes.first { $0.id.uuidString == themeID }
        if let artwork = playlist?.applySkin(imported) { panels.applyArtwork(artwork, for: .playlist) }
        if let artwork = equalizer?.applySkin(imported) { panels.applyArtwork(artwork, for: .equalizer) }
        panels.setGlassAppearance(glass, for: .playlist)
        panels.setGlassAppearance(glass, for: .equalizer, size: EqualizerWindow.nativeSize)
        playlist?.setGlassAppearance(glass)
        equalizer?.setGlassAppearance(glass)
        panels.setEqualizerDrawer(equalizer?.modernView == nil ? nil : imported?.modernEqualizer?.drawerOrigin)
        equalizer?.modernView?.onTransportSlider = { [weak self] kind, value in self?.performModernSlider(kind, value) }
    }

    private static func glassTimeFont(scale: CGFloat) -> NSFont {
        .monospacedDigitSystemFont(ofSize: max(10, 15 * scale), weight: .semibold)
    }

    private func setPlaybackOptionFonts(scale: CGFloat?) {
        let size = scale.map { max(10, 13 * $0) } ?? NSFont.systemFontSize
        let controlSize: NSControl.ControlSize = size < 12 ? .mini : .regular
        for control in [shuffle, repeatMode] as [NSButton] {
            control.controlSize = controlSize
            control.font = .systemFont(ofSize: size, weight: scale == nil ? .regular : .medium)
        }
        playbackOptionsRow?.controls.spacing = scale.map { max(4, 8 * $0) } ?? 8
    }

    @objc private func selectVisualization(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let mode = VisualizationMode(rawValue: name) else { return }
        visualizerMode = mode
        visualizer.mode = mode
        for item in visualizerMenuItems { item.state = item === sender ? .on : .off }
        updateVisualization()
    }

    private func updateVisualization() {
        let visible = isReadyToSave && window?.isVisible == true &&
            window?.isMiniaturized != true && !NSApp.isHidden
        let activeMode = visible ? visualizerMode : .off
        if let skinVisualizer = modernPlayer?.skinVisualizer, skinVisualizer.mode != activeMode {
            skinVisualizer.mode = activeMode
        }
        backend.setVisualizationMode(activeMode)
        if activeMode == .off {
            if let visualizerTimer {
                visualizerTimer.invalidate()
                self.visualizerTimer = nil
                visualizer.clear()
            }
        } else if visualizerTimer == nil {
            visualizerTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.visualizerTimer != nil else { return }
                    self.refreshVisualization()
                }
            }
        }
    }

    private func refreshVisualization() {
        let generation = player.state.generation
        if displayedGeneration != generation {
            visualizer.clear()
            modernPlayer?.skinVisualizer?.clear()
            displayedGeneration = generation
        }
        let frame = backend.takeVisualization()
        visualizer.display(frame)
        modernPlayer?.skinVisualizer?.display(frame)
    }

    @objc private func toggleTimeMode() {
        showsRemainingTime.toggle()
        refresh()
    }

    private func refresh() {
        player.samplePosition()
        observeSessionChanges()
        updateVisualization()
        backend.setPeakMeterVisible(equalizer?.window?.isVisible == true &&
                                    equalizer?.window?.isMiniaturized != true && !NSApp.isHidden)
        equalizer?.refreshMeter()
        let state = player.state
        let playing = state.phase == .playing
        title.stringValue = state.active.map { trackMetadata.playerTitle(for: $0) ?? "—" } ?? localized("noTrack")
        title.toolTip = state.active == nil ? nil : title.stringValue
        let statusLabel = themeID == "glass" ? glassStatus : status
        statusLabel.stringValue = localized(state.failure?.rawValue ?? sessionWarning ?? state.phase.rawValue)
        statusLabel.textColor = state.failure != nil ? .systemRed : (playing ? palette.playing.appKit : palette.accent.appKit)
        let playLabel = localized(playing ? "pause" : "play")
        let playTitle = themeID == "glass" ? "" : playLabel
        if play.title != playTitle { play.title = playTitle }
        play.setAccessibilityLabel(playLabel)
        if themeID == "glass" {
            let symbol = playing ? pauseSymbol : playSymbol
            if play.image !== symbol {
                play.image = symbol
                (window as? RetroAmpPanelWindow)?.refreshGlassRendering()
            }
            play.toolTip = playLabel
        }
        play.isEnabled = !state.entries.isEmpty || state.active != nil
        stop.isEnabled = state.active != nil
        previous.isEnabled = play.isEnabled
        next.isEnabled = play.isEnabled
        seek.isEnabled = state.active?.duration != nil && state.phase != .failed && state.phase != .loading
        seek.maxValue = state.active?.duration ?? 1
        seek.doubleValue = state.position
        let elapsedTitle = state.active?.duration.map { duration in
            showsRemainingTime ? "−" + time(max(0, duration - state.position)) : time(state.position)
        } ?? "—"
        let durationTitle = state.active?.duration.map(time) ?? "—"
        let elapsedChanged = elapsed.title != elapsedTitle
        let durationChanged = total.stringValue != durationTitle
        if elapsedChanged {
            if elapsed.title.count != elapsedTitle.count { elapsedRow?.invalidateOverlaySize() }
            elapsed.title = elapsedTitle
        }
        if durationChanged {
            total.stringValue = durationTitle
            durationRow?.invalidateOverlaySize()
        }
        if elapsedChanged || durationChanged {
            (window as? RetroAmpPanelWindow)?.refreshGlassRendering()
        }
        let classicMessage = (state.failure?.rawValue ?? sessionWarning).map(localized)
        classicPlayer?.refresh(state, title: title.stringValue, message: classicMessage,
                               time: elapsed.title, canSeek: seek.isEnabled,
                               equalizer: equalizer?.window?.isVisible == true,
                               playlist: playlist?.window?.isVisible == true)
        refreshModernEqualizerDrawer()
        let modernViews = [modernPlayer, playlist?.modernView, equalizer?.modernView].compactMap { $0 }
        if !modernViews.isEmpty {
            let duration = state.active?.duration
            let played = duration == nil ? "—" : time(state.position)
            let remaining = duration.map { "−" + time(max(0, $0 - state.position)) } ?? "—"
            for view in modernViews {
                view.refresh(title: title.stringValue, time: elapsed.title, elapsed: played, remaining: remaining,
                             length: total.stringValue, fileInfo: backend.fileInfo)
                view.refreshPlayback(state, canSeek: seek.isEnabled)
            }
        }
        shuffle.state = state.shuffleEnabled ? .on : .off
        if themeID == "glass" {
            let tint = (state.shuffleEnabled ? palette.accent : palette.foreground).appKit
            if shuffle.contentTintColor != tint { shuffle.contentTintColor = tint }
        }
        shuffle.setAccessibilityValue(state.shuffleEnabled ? 1 : 0)
        let repeatIndex = Player.RepeatMode.allCases.firstIndex(of: state.repeatMode) ?? 0
        if repeatMode.indexOfSelectedItem != repeatIndex { repeatMode.selectItem(at: repeatIndex) }
        if miniPlayer?.window?.isVisible == true { miniPlayer?.refresh() }
    }

    private func time(_ seconds: TimeInterval) -> String {
        let wholeSeconds = Int(seconds)
        return String(format: "%d:%02d", wholeSeconds / 60, wholeSeconds % 60)
    }

}

@MainActor
private final class MileniAmpDockIconView: NSView {
    private let image: NSImage

    init(image: NSImage, size: CGSize) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: size))
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        // Trim only the outer transparent padding so the glass tile fills the Dock slot.
        let size = image.size
        let source = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.height * 0.04)
        image.draw(in: bounds, from: source, operation: .sourceOver, fraction: 1, respectFlipped: true,
                   hints: [.interpolation: NSImageInterpolation.high])
    }
}
