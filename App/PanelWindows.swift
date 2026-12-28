import AppKit
import PlayerDomain

private enum ResizeDirection {
    case diagonal, horizontal, vertical
}

@MainActor
private func resizeLocation(_ event: NSEvent, in window: NSWindow) -> CGPoint {
    event.cgEvent?.unflippedLocation ?? window.convertPoint(toScreen: event.locationInWindow)
}

@MainActor
final class RetroAmpPanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isMovingGlassGroup = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        isMovingGlassGroup ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    func resizeUsing(_ event: NSEvent) {
        let zoomView = contentView as? PanelZoomView
        zoomView?.onResize?(event, resizeLocation(event, in: self))
    }

    func refreshGlassRendering() {
        (contentView as? PanelZoomView)?.scheduleGlassRedraw()
    }

    func placeNativeGlassRow(_ row: GlassNativeRow, enabled: Bool) {
        (contentView as? PanelZoomView)?.placeNativeRow(row, enabled: enabled)
    }

    override func miniaturize(_ sender: Any?) {
        guard styleMask.contains(.miniaturizable) else { return }
        super.miniaturize(sender)
    }

    override func performMiniaturize(_ sender: Any?) {
        guard styleMask.contains(.miniaturizable) else { return }
        if styleMask.contains(.titled) {
            super.performMiniaturize(sender)
        } else {
            miniaturize(sender)
        }
    }

    override func performClose(_ sender: Any?) {
        if styleMask.contains(.titled) {
            super.performClose(sender)
        } else if delegate?.windowShouldClose?(self) != false {
            close()
        }
    }
}

enum PanelArtwork: Equatable {
    case native, classic, modern(CGSize)
}

@MainActor
final class PanelWindows: NSObject {
    static let glassPanelSize = CGSize(width: 660, height: 289)
    private static let glassPlaylistMinimum = CGSize(width: 510, height: 170)

    private typealias Panel = WindowDocking.Panel

    private struct Drag {
        let panel: Panel
        let original: CGRect
        var detached: Bool
    }

    private struct GlassDrag {
        let panel: Panel
        let originals: [Panel: CGRect]
        let cursor: CGPoint
        var didMove = false
        var detached: Bool
        var blockedAttachment: WindowDocking.Attachment?
        var snap: WindowDocking.Snap?
    }

    private struct Resize {
        let panel: Panel
        let mouse: CGPoint
        let frame: CGRect
        let screen: CGRect
        let logicalSize: CGSize
        let scale: CGFloat
        let freely: Bool
    }

    private struct GlassResize {
        let source: Panel
        let logicalSize: CGSize
        let mouse: CGPoint
        let anchor: CGRect
        let screen: CGRect
        let scale: CGFloat
        let detachedFrames: [Panel: CGRect]
    }

    private struct GlassPlaylistResize {
        let direction: ResizeDirection
        let mouse: CGPoint
        let frame: CGRect
        let screen: CGRect
        let scale: CGFloat
    }

    private var docking = WindowDocking()
    private var glassAttachments = WindowDocking()
    private var equalizerDrawerOrigin: CGPoint?
    private var windows: [Panel: NSWindow] = [:]
    private var zoomViews: [Panel: PanelZoomView] = [:]
    private var nativeStyles: [Panel: NSWindow.StyleMask] = [:]
    private var minimumContent: [Panel: NSSize] = [:]
    private var nativePlaylistMinimum: NSSize?
    private(set) var zoom: CGFloat = 1
    private var panelScales: [Panel: CGFloat] = [:]
    var onScaleChange: (() -> Void)?
    var hasCustomScale: Bool {
        zoomViews[.player]?.glass == true ? glassScale != nil : !panelScales.isEmpty
    }
    var preferredGlassScale: Double? { glassScale.map(Double.init) }
    private var glassScale: CGFloat?
    private var defaultGlassScale: CGFloat { zoom * PanelScaling.glassDefault }
    private var glassResize: GlassResize?
    private var glassPlaylistResize: GlassPlaylistResize?
    var glassPlaylistSize: CGSize?
    private(set) var playlistWasResized = false
    private var resize: Resize?
    private var positions: [Panel: CGRect] = [:]
    private var manualPanels: Set<Panel> = []
    private let stackOrder: [Panel] = [.equalizer, .playlist]
    private var panelsBeforeMinimize: Set<Panel>?
    private var panelsBeforeMiniPlayer: Set<Panel>?
    var isInMiniPlayerMode: Bool { panelsBeforeMiniPlayer != nil }
    private var drag: Drag?
    private var glassDrag: GlassDrag?
    private var settleTimer: Timer?
    private var isAdjusting = false

    private var isResizingPanel: Bool {
        resize != nil || glassResize != nil || glassPlaylistResize != nil
    }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(recoverWindows),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    func register(_ window: NSWindow, as panel: WindowDocking.Panel) {
        windows[panel] = window
        nativeStyles[panel] = window.styleMask
        if let content = window.contentView {
            let minimum = window.styleMask.contains(.resizable)
                ? window.contentRect(forFrameRect: NSRect(origin: .zero, size: window.minSize)).size
                : content.frame.size
            minimumContent[panel] = minimum
            if panel == .playlist { nativePlaylistMinimum = minimum }
            let view = PanelZoomView(content: content, allowsMinimize: panel == .player)
            view.onMove = { [weak self] event, point in self?.dragGlassPanel(panel, event: event, at: point) }
            view.onResize = { [weak self] event, point in self?.resizePanel(panel, event: event, at: point) }
            if panel == .playlist {
                view.onPlaylistEdgeResize = { [weak self] direction, event, point in
                    self?.resizeGlassPlaylist(direction, event: event, at: point)
                }
            }
            window.contentView = view
            zoomViews[panel] = view
            applyZoom(to: panel)
        }
        positions[panel] = window.frame
        NotificationCenter.default.addObserver(self, selector: #selector(windowMoved(_:)),
                                               name: NSWindow.didMoveNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowResized(_:)),
                                               name: NSWindow.didResizeNotification, object: window)
        if panel == .player {
            NotificationCenter.default.addObserver(self, selector: #selector(playerWillMinimize(_:)),
                                                   name: NSWindow.willMiniaturizeNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(playerDidRestore(_:)),
                                                   name: NSWindow.didDeminiaturizeNotification, object: window)
        } else {
            NotificationCenter.default.addObserver(self, selector: #selector(secondaryWindowClosing(_:)),
                                                   name: NSWindow.willCloseNotification, object: window)
        }
    }

    func isOpen(_ panel: WindowDocking.Panel) -> Bool {
        if let hidden = panelsBeforeMiniPlayer ?? panelsBeforeMinimize {
            return panel == .player || hidden.contains(panel)
        }
        return windows[panel]?.isVisible == true
    }

    func reopenPlayer() {
        guard !isInMiniPlayerMode, let player = windows[.player] else { return }
        if player.isMiniaturized { player.deminiaturize(nil) }
        player.makeKeyAndOrderFront(nil)
    }

    func hideForMiniPlayer() {
        guard !isInMiniPlayerMode else { return }
        let open = panelsBeforeMinimize ?? Set(stackOrder.filter { windows[$0]?.isVisible == true })
        panelsBeforeMiniPlayer = open
        panelsBeforeMinimize = nil
        hideSecondaryPanels(open)
        windows[.player]?.orderOut(nil)
        updateResizeGrips()
    }

    func restoreFromMiniPlayer() {
        guard let open = panelsBeforeMiniPlayer else { return }
        panelsBeforeMiniPlayer = nil
        reopenPlayer()
        for panel in stackOrder where open.contains(panel) { windows[panel]?.orderFront(nil) }
        layoutDefaultPanels()
        windows[.player]?.makeKeyAndOrderFront(nil)
    }

    @objc private func playerWillMinimize(_ notification: Notification) {
        guard !isInMiniPlayerMode, panelsBeforeMinimize == nil else { return }
        let open = Set(stackOrder.filter { windows[$0]?.isVisible == true })
        panelsBeforeMinimize = open
        updateResizeGrips()
        hideSecondaryPanels(open)
    }

    private func hideSecondaryPanels(_ panels: Set<Panel>) {
        for panel in stackOrder where panels.contains(panel) {
            guard let window = windows[panel] else { continue }
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
        }
    }

    @objc private func playerDidRestore(_ notification: Notification) {
        if isInMiniPlayerMode {
            windows[.player]?.orderOut(nil)
            return
        }
        guard let restore = panelsBeforeMinimize else { return }
        panelsBeforeMinimize = nil
        for panel in stackOrder where restore.contains(panel) {
            windows[panel]?.orderFront(nil)
        }
        layoutDefaultPanels()
    }

    func isManuallyPlaced(_ panel: WindowDocking.Panel) -> Bool {
        manualPanels.contains(panel)
    }

    func preferredScale(for panel: WindowDocking.Panel) -> Double? {
        panelScales[panel].map(Double.init)
    }

    func restoreGlassScale(_ scale: Double?) {
        guard let scale, PanelScaling.isValid(CGFloat(scale), minimum: PanelScaling.glassMinimum), scale <= 4 else { return }
        glassScale = CGFloat(scale)
    }

    func restoreScale(_ scale: Double?, for panel: WindowDocking.Panel) {
        guard let scale, PanelScaling.isValid(CGFloat(scale)) else { return }
        panelScales[panel] = CGFloat(scale)
    }

    func restoreFrame(_ saved: CGRect, for panel: WindowDocking.Panel, manuallyPlaced: Bool = false,
                      manuallySized: Bool = false) {
        guard let window = windows[panel], let fallback = NSScreen.main else { return }
        if manuallyPlaced { manualPanels.insert(panel) }
        if panel == .playlist { playlistWasResized = manuallySized }
        let screen = NSScreen.screens.filter { $0.visibleFrame.intersects(saved) }.max {
            let first = $0.visibleFrame.intersection(saved)
            let second = $1.visibleFrame.intersection(saved)
            return first.width * first.height < second.width * second.height
        } ?? fallback
        let available = screen.visibleFrame
        applyZoom(to: panel, on: available)
        var frame = CGRect(origin: saved.origin, size: window.frame.size)
        if window.styleMask.contains(.resizable), zoomViews[panel]?.glass != true || manuallySized {
            frame.size.width = min(available.width, max(window.minSize.width, saved.width))
            frame.size.height = min(available.height, max(window.minSize.height, saved.height))
        }
        isAdjusting = true
        window.setFrame(WindowDocking.fit(frame, within: available), display: false)
        positions[panel] = window.frame
        isAdjusting = false
    }

    func setEqualizerDrawer(_ origin: CGPoint?) {
        guard equalizerDrawerOrigin != origin else { return }
        if let window = windows[.equalizer] { window.parent?.removeChildWindow(window) }
        docking.detach(.equalizer)
        equalizerDrawerOrigin = origin
    }

    private func layoutEqualizerDrawer(excluding closing: Panel? = nil) {
        guard let drawer = windows[.equalizer] else { return }
        guard let origin = equalizerDrawerOrigin, closing != .equalizer, drawer.isVisible,
              let player = windows[.player], let visible = (player.screen ?? NSScreen.main)?.visibleFrame,
              let base = minimumContent[.player], let body = minimumContent[.equalizer],
              let playerView = zoomViews[.player] else {
            drawer.parent?.removeChildWindow(drawer)
            return
        }
        let logical = CGRect(origin: .zero, size: base).union(CGRect(origin: origin, size: body))
        let requested = panelScales[.player] ?? zoom
        let scale = PanelScaling.fitted(requested, logicalSize: logical.size, within: visible.size)
        if playerView.zoom != scale {
            applySize(to: .player, logical: base, scale: scale, from: player.frame, within: visible)
        }
        func drawerFrame() -> CGRect {
            CGRect(x: player.frame.minX + origin.x * scale,
                   y: player.frame.maxY - (origin.y + body.height) * scale,
                   width: body.width * scale, height: body.height * scale)
        }
        let combined = player.frame.union(drawerFrame())
        let fit = WindowDocking.fit(combined, within: visible)
        if fit.origin != combined.origin {
            setOrigin(CGPoint(x: player.frame.minX + fit.minX - combined.minX,
                              y: player.frame.minY + fit.minY - combined.minY), for: .player)
        }
        isAdjusting = true
        zoomViews[.equalizer]?.zoom = scale
        let frame = drawerFrame()
        drawer.contentMinSize = frame.size
        drawer.setFrame(frame, display: true)
        if drawer.parent !== player { player.addChildWindow(drawer, ordered: .below) }
        positions[.equalizer] = drawer.frame
        isAdjusting = false
    }

    func layoutDefaultPanels(excluding closing: WindowDocking.Panel? = nil) {
        guard glassDrag == nil else { return }
        defer { updateResizeGrips(excluding: closing) }
        guard panelsBeforeMinimize == nil, !isInMiniPlayerMode,
              let player = windows[.player], let screen = player.screen ?? NSScreen.main else { return }
        layoutEqualizerDrawer(excluding: closing)
        let visible = screen.visibleFrame
        if layoutGlassPanels(below: player.frame, within: visible, excluding: closing) { return }
        let automatic = stackOrder.filter { !manualPanels.contains($0) && !($0 == .equalizer && equalizerDrawerOrigin != nil) }
        for panel in automatic { docking.detach(panel) }
        let stack = automatic.filter { $0 != closing && windows[$0]?.isVisible == true }
        guard !stack.isEmpty else { return }
        var sizes = stack.compactMap { windows[$0]?.frame.size }

        if !playlistWasResized, stack.last == .playlist, let playlist = windows[.playlist],
           zoomViews[.playlist]?.glass != true, playlist.styleMask.contains(.resizable) {
            let availableHeight = visible.height - player.frame.height - sizes.dropLast().reduce(0) { $0 + $1.height }
            sizes[sizes.count - 1].height = min(playlist.frame.height, max(playlist.minSize.height, availableHeight))
        }

        let vertical = WindowDocking.verticalStack(below: player.frame, sizes: sizes, within: visible)
        let columns = vertical == nil ? sizes.last.flatMap {
            WindowDocking.columns(below: player.frame, lower: Array(sizes.dropLast()), beside: $0, within: visible)
        } : nil
        if let frames = vertical ?? columns {
            let ordered = [Panel.player] + stack
            for (index, panel) in ordered.enumerated() {
                setFrame(frames[index], for: panel)
                if index > 0 {
                    let parent = columns != nil && index == ordered.count - 1 ? .player : ordered[index - 1]
                    docking.attach(panel, to: parent)
                }
            }
        } else {
            var occupied = windows.filter { $0.key != closing && !stack.contains($0.key) && $0.value.isVisible }
                .map { $0.value.frame }
            for panel in stack {
                guard let window = windows[panel] else { continue }
                let anchor = player.frame
                let size = window.frame.size
                let origins = [
                    CGPoint(x: anchor.minX, y: anchor.minY - size.height),
                    CGPoint(x: anchor.maxX, y: anchor.maxY - size.height),
                    CGPoint(x: anchor.minX - size.width, y: anchor.maxY - size.height),
                    CGPoint(x: anchor.minX, y: anchor.maxY)
                ]
                let candidates = origins.map { WindowDocking.fit(CGRect(origin: $0, size: size), within: visible) }
                let frame = candidates.first { proposal in !occupied.contains { $0.intersects(proposal) } }
                    ?? candidates[0]
                setFrame(frame, for: panel)
                occupied.append(frame)
            }
        }
    }

    private func glassLogicalSize(_ panel: Panel) -> CGSize {
        panel == .playlist ? glassPlaylistSize ?? Self.glassPanelSize : Self.glassPanelSize
    }

    func restoreGlassAttachment(_ attachment: WindowDocking.Attachment?, for panel: WindowDocking.Panel,
                                manuallyPlaced: Bool) {
        if manuallyPlaced { manualPanels.insert(panel) }
        guard let attachment else { return }
        glassAttachments.attach(panel, to: attachment.target, side: attachment.side)
    }

    func glassAttachment(for panel: WindowDocking.Panel) -> WindowDocking.Attachment? {
        glassAttachments.attachment(of: panel)
    }

    private func glassLayout(for open: [Panel]) -> WindowDocking {
        var graph = WindowDocking()
        let visible = Set(open)
        for panel in open where panel != .player {
            guard let saved = glassAttachments.attachment(of: panel) else { continue }
            var target = saved.target
            while !visible.contains(target), let parent = glassAttachments.parent(of: target) { target = parent }
            if visible.contains(target) {
                graph.attach(panel, to: target, side: saved.side)
            } else if !manualPanels.contains(target) {
                graph.attach(panel, to: .player, side: saved.side)
            }
        }

        var tail = Panel.player
        for panel in open where panel != .player && !manualPanels.contains(panel) && graph.parent(of: panel) == nil {
            while let child = open.first(where: { graph.attachment(of: $0) == .init(target: tail, side: .below) }) {
                tail = child
            }
            guard graph.root(of: tail) != panel else { continue }
            graph.attach(panel, to: tail)
        }
        return graph
    }

    @discardableResult
    private func layoutGlassPanels(below player: CGRect, within visible: CGRect, excluding closing: Panel? = nil,
                                   detachedFrames: [Panel: CGRect] = [:],
                                   dropScreen: (root: Panel, bounds: CGRect)? = nil) -> Bool {
        guard zoomViews[.player]?.glass == true else { return false }
        let open = [.player] + visibleGlassPanels(excluding: closing).filter { $0 != .player }
        docking = glassLayout(for: open)
        let roots = open.filter { docking.parent(of: $0) == nil }
        let baseSizes = Dictionary(uniqueKeysWithValues: open.map { ($0, Self.glassPanelSize) })
        let screens = Dictionary(uniqueKeysWithValues: roots.map { root in
            let bounds = root == .player ? visible : windows[root]?.screen?.visibleFrame ?? visible
            return (root, dropScreen?.root == root ? dropScreen?.bounds ?? bounds : bounds)
        })
        var scale = glassScale ?? defaultGlassScale
        for (root, screen) in screens {
            let base = boundingFrame(docking.frames(from: root, sizes: baseSizes, topLeft: .zero))
            scale = PanelScaling.fitted(scale, logicalSize: base.size, within: screen.size)
        }

        var sizes = Dictionary(uniqueKeysWithValues: open.map { panel in
            let logical = glassLogicalSize(panel)
            return (panel, CGSize(width: (logical.width * scale).nextUp.rounded(.down),
                                  height: (logical.height * scale).nextUp.rounded(.down)))
        })
        for root in roots {
            guard let window = windows[root] else { continue }
            let original = root == .player ? player : detachedFrames[root] ?? window.frame
            let screen = screens[root] ?? visible
            let anchor = CGPoint(x: original.minX, y: original.maxY)
            var frames = docking.frames(from: root, sizes: sizes, topLeft: anchor)
            var bounds = boundingFrame(frames)
            if var playlist = sizes[.playlist], frames[.playlist] != nil {
                playlist.width -= max(0, bounds.width - screen.width)
                playlist.height -= max(0, bounds.height - screen.height)
                sizes[.playlist] = playlist
                frames = docking.frames(from: root, sizes: sizes, topLeft: anchor)
                bounds = boundingFrame(frames)
            }
            let fitted = WindowDocking.fit(bounds, within: screen)
            for (panel, frame) in frames {
                let minimum = panel == .playlist ? Self.glassPlaylistMinimum : Self.glassPanelSize
                windows[panel]?.contentMinSize = CGSize(width: (minimum.width * scale).rounded(.down),
                                                        height: (minimum.height * scale).rounded(.down))
                if let view = zoomViews[panel], view.zoom != scale { view.zoom = scale }
                setFrame(frame.offsetBy(dx: fitted.minX - bounds.minX, dy: fitted.minY - bounds.minY), for: panel)
            }
        }
        return true
    }

    private func boundingFrame(_ frames: [Panel: CGRect]) -> CGRect {
        frames.values.reduce(CGRect.null) { $0.union($1) }
    }

    private func visibleGlassPanels(excluding closing: Panel? = nil) -> [Panel] {
        guard panelsBeforeMinimize == nil, !isInMiniPlayerMode else { return [] }
        return ([.player] + stackOrder).filter {
            $0 != closing && windows[$0]?.isVisible == true && zoomViews[$0]?.glass == true
        }
    }

    private func updateResizeGrips(excluding closing: Panel? = nil) {
        let lowest = visibleGlassPanels(excluding: closing).last
        for (panel, view) in zoomViews { view.setResizeGripVisible(panel == lowest) }
    }

    @objc private func secondaryWindowClosing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let panel = stackOrder.first(where: { windows[$0] === window }) else { return }
        panelsBeforeMinimize?.remove(panel)
        panelsBeforeMiniPlayer?.remove(panel)
        layoutDefaultPanels(excluding: panel)
    }

    func setBackground(_ color: NSColor, for panel: WindowDocking.Panel) {
        zoomViews[panel]?.setBackground(color)
    }

    func setGlassAppearance(_ enabled: Bool, for panel: WindowDocking.Panel, size: NSSize? = nil) {
        guard let view = zoomViews[panel], view.glass != enabled else { return }
        let fixedSize = enabled ? Self.glassPanelSize : size
        setGraphicMode(enabled, for: panel, fixedSize: fixedSize, glass: enabled)
    }

    func applyArtwork(_ artwork: PanelArtwork, for panel: WindowDocking.Panel) {
        switch artwork {
        case .native:
            setGraphicMode(false, for: panel, fixedSize: panel == .equalizer ? EqualizerWindow.nativeSize : nil)
        case .classic:
            setGraphicMode(true, for: panel, fixedSize: panel == .equalizer ? ClassicPlayerView.logicalSize : nil)
        case .modern(let size):
            setGraphicMode(true, for: panel, fixedSize: size, modern: true)
        }
    }

    func setGraphicMode(_ graphic: Bool, for panel: WindowDocking.Panel, fixedSize: NSSize? = nil,
                        modern: Bool = false, glass: Bool = false) {
        guard let window = windows[panel], let view = zoomViews[panel], let nativeStyle = nativeStyles[panel],
              let screen = window.screen ?? NSScreen.main else { return }
        let original = window.frame
        let oldSize = view.logicalBodySize
        let wasKey = window.isKeyWindow
        let minimum = fixedSize ?? (graphic && !glass ? ClassicPlaylistView.minimumSize : nativePlaylistMinimum ?? oldSize)
        let logicalSize = NSSize(width: max(minimum.width, oldSize.width),
                                 height: max(minimum.height, oldSize.height))
        let bodySize = glass ? glassLogicalSize(panel) : fixedSize ?? logicalSize
        var style = nativeStyle
        if graphic { style.remove(.titled) }
        if modern || glass { style.remove(.resizable) }

        isAdjusting = true
        window.styleMask = style
        window.hasShadow = !graphic || glass
        window.isOpaque = !(modern || glass)
        window.backgroundColor = modern || glass ? .clear : .windowBackgroundColor
        window.isMovableByWindowBackground = false
        view.glass = glass
        view.transparent = modern || glass
        view.logicalGripSize = panel == .playlist && graphic && !modern && !glass ? 19 : nil
        let available = screen.visibleFrame
        let limit = window.contentRect(forFrameRect: NSRect(origin: .zero, size: available.size)).size
        let preferred = view.glass ? glassScale ?? defaultGlassScale : panelScales[panel] ?? zoom
        let target = PanelScaling.fitted(preferred, logicalSize: minimum, within: limit)
        let wanted = view.contentSize(forBody: bodySize, at: target)
        let size = NSSize(width: min(wanted.width, limit.width), height: min(wanted.height, limit.height))
        let frameSize = window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
        let frame = NSRect(x: original.minX, y: original.maxY - frameSize.height,
                           width: frameSize.width, height: frameSize.height)
        view.zoom = target
        minimumContent[panel] = minimum
        window.contentMinSize = view.contentSize(forBody: minimum, at: target)
        window.setFrame(WindowDocking.fit(frame, within: available), display: true)
        if wasKey { window.makeKey() }
        positions[panel] = window.frame
        isAdjusting = false
        undockResize(panel)
    }

    func setZoom(_ value: CGFloat) {
        guard (1...4).contains(value), value != zoom || hasCustomScale else { return }
        zoom = value
        glassScale = nil
        panelScales.removeAll()
        recoverWindows()
        onScaleChange?()
    }

    private func applyZoom(to panel: Panel, on destination: CGRect? = nil) {
        guard let window = windows[panel], let view = zoomViews[panel], let minimum = minimumContent[panel],
              let bounds = destination ?? (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let limit = window.contentRect(forFrameRect: CGRect(origin: .zero, size: bounds.size)).size
        let preferred = view.glass ? glassScale ?? defaultGlassScale : panelScales[panel] ?? zoom
        let target = PanelScaling.fitted(preferred, logicalSize: minimum, within: limit)
        guard target != view.zoom || window.frame.width > bounds.width || window.frame.height > bounds.height else { return }
        let logical = view.glass ? glassLogicalSize(panel)
            : window.styleMask.contains(.resizable) ? view.logicalBodySize : minimum
        applySize(to: panel, logical: logical, scale: target, from: window.frame, within: bounds)
        undockResize(panel)
    }

    private func applySize(to panel: Panel, logical: CGSize, scale: CGFloat, from frame: CGRect, within visible: CGRect) {
        guard let window = windows[panel], let view = zoomViews[panel], let minimum = minimumContent[panel] else { return }
        let limit = window.contentRect(forFrameRect: CGRect(origin: .zero, size: visible.size)).size
        let width = min(logical.width * scale, limit.width)
        let height = min(logical.height * scale, limit.height)
        let size = window.frameRect(forContentRect: CGRect(x: 0, y: 0, width: width, height: height)).size
        let resized = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        isAdjusting = true
        view.zoom = scale
        window.contentMinSize = view.contentSize(forBody: minimum, at: scale)
        window.setFrame(WindowDocking.fit(resized, within: visible), display: window.isVisible && !isResizingPanel)
        positions[panel] = window.frame
        isAdjusting = false
    }

    private func resizePanel(_ source: Panel, event: NSEvent, at mouse: CGPoint) {
        if zoomViews[source]?.glass == true {
            resizeGlassStack(source, event: event, at: mouse)
            return
        }
        let panel: Panel = source == .equalizer && equalizerDrawerOrigin != nil ? .player : source
        guard let window = windows[panel], let view = zoomViews[panel],
              let minimum = minimumContent[panel] else { return }
        switch event.type {
        case .leftMouseDown:
            guard let screen = window.screen ?? NSScreen.main else { return }
            window.makeKeyAndOrderFront(nil)
            let resizable = window.styleMask.contains(.resizable)
            resize = Resize(panel: panel, mouse: mouse, frame: window.frame, screen: screen.visibleFrame,
                            logicalSize: resizable ? view.logicalBodySize : minimum, scale: view.zoom,
                            freely: resizable && !event.modifierFlags.contains(.option))
        case .leftMouseDragged:
            guard let resize, resize.panel == panel else { return }
            let delta = CGPoint(x: mouse.x - resize.mouse.x, y: mouse.y - resize.mouse.y)
            let limit = window.contentRect(forFrameRect: CGRect(origin: .zero, size: resize.screen.size)).size
            if resize.freely {
                let size = CGSize(width: max(minimum.width, resize.logicalSize.width + delta.x / resize.scale),
                                  height: max(minimum.height, resize.logicalSize.height - delta.y / resize.scale))
                applySize(to: panel, logical: size, scale: resize.scale, from: resize.frame, within: resize.screen)
            } else {
                let requested = PanelScaling.dragged(from: resize.scale, logicalSize: resize.logicalSize, by: delta)
                let scale = PanelScaling.fitted(requested, logicalSize: resize.logicalSize, within: limit)
                let preferred = max(PanelScaling.minimum, scale)
                panelScales[panel] = preferred == zoom ? nil : preferred
                applySize(to: panel, logical: resize.logicalSize, scale: scale, from: resize.frame, within: resize.screen)
                if panel == .player, equalizerDrawerOrigin != nil { layoutEqualizerDrawer() }
            }
        case .leftMouseUp:
            guard let resize, resize.panel == panel else { return }
            self.resize = nil
            if window.frame.size != resize.frame.size {
                if panel == .playlist { playlistWasResized = true }
                undockResize(panel)
                layoutDefaultPanels()
            }
            onScaleChange?()
        default: break
        }
    }

    private func resizeGlassStack(_ source: Panel, event: NSEvent, at mouse: CGPoint) {
        switch event.type {
        case .leftMouseDown:
            let ordered = visibleGlassPanels()
            guard ordered.first == .player, ordered.last == source,
                  let player = windows[.player], let view = zoomViews[.player],
                  let screen = player.screen ?? NSScreen.main else { return }
            let detachedFrames = windows.filter { manualPanels.contains($0.key) }.mapValues(\.frame)
            let sizes = Dictionary(uniqueKeysWithValues: ordered.map { ($0, glassLogicalSize($0)) })
            let root = docking.root(of: source)
            let group = boundingFrame(docking.frames(from: root, sizes: sizes, topLeft: .zero))
            let logicalSize = CGSize(width: glassLogicalSize(source).width, height: group.height)
            glassResize = GlassResize(source: source, logicalSize: logicalSize, mouse: mouse, anchor: player.frame,
                                      screen: screen.visibleFrame, scale: view.zoom, detachedFrames: detachedFrames)
        case .leftMouseDragged:
            guard let resize = glassResize, resize.source == source else { return }
            let delta = CGPoint(x: mouse.x - resize.mouse.x, y: mouse.y - resize.mouse.y)
            let requested = min(4, PanelScaling.dragged(from: resize.scale, logicalSize: resize.logicalSize, by: delta,
                                                       minimum: PanelScaling.glassMinimum))
            glassScale = abs(requested - defaultGlassScale) < 0.001 ? nil : requested
            _ = layoutGlassPanels(below: resize.anchor, within: resize.screen, detachedFrames: resize.detachedFrames)
        case .leftMouseUp:
            guard glassResize?.source == source else { return }
            glassResize = nil
            onScaleChange?()
        default: break
        }
    }

    private func resizeGlassPlaylist(_ direction: ResizeDirection, event: NSEvent, at mouse: CGPoint) {
        guard direction != .diagonal, let window = windows[.playlist],
              let view = zoomViews[.playlist], view.glass else { return }
        switch event.type {
        case .leftMouseDown:
            guard let screen = window.screen ?? NSScreen.main else { return }
            glassPlaylistResize = GlassPlaylistResize(direction: direction, mouse: mouse, frame: window.frame,
                                                      screen: screen.visibleFrame, scale: view.zoom)
        case .leftMouseDragged:
            guard let resize = glassPlaylistResize, resize.direction == direction else { return }
            var frame = resize.frame
            var logical = glassLogicalSize(.playlist)
            if direction == .horizontal {
                let maxWidth = max(frame.width, floor(resize.screen.maxX - frame.minX))
                let minWidth = min(frame.width, ceil(Self.glassPlaylistMinimum.width * resize.scale))
                frame.size.width = min(maxWidth, max(minWidth, (frame.width + mouse.x - resize.mouse.x).rounded()))
                if frame.width != window.frame.width { logical.width = frame.width / resize.scale }
            }
            if direction == .vertical {
                let maxHeight = max(frame.height, floor(frame.maxY - resize.screen.minY))
                let minHeight = min(frame.height, ceil(Self.glassPlaylistMinimum.height * resize.scale))
                frame.size.height = min(maxHeight, max(minHeight, (frame.height - mouse.y + resize.mouse.y).rounded()))
                frame.origin.y = resize.frame.maxY - frame.height
                if frame.height != window.frame.height { logical.height = frame.height / resize.scale }
            }
            guard frame != window.frame else { return }
            glassPlaylistSize = logical
            if let parent = docking.attachment(of: .playlist), parent.side != .below {
                layoutDefaultPanels()
            } else {
                setFrame(frame, for: .playlist)
                if docking.branch(from: .playlist).count > 1 { layoutDefaultPanels() }
            }
        case .leftMouseUp:
            guard glassPlaylistResize?.direction == direction else { return }
            glassPlaylistResize = nil
            onScaleChange?()
        default:
            break
        }
    }

    @objc private func windowMoved(_ notification: Notification) {
        guard !isAdjusting, !isResizingPanel, let window = notification.object as? NSWindow,
              let panel = windows.first(where: { $0.value === window })?.key,
              let last = positions[panel], last.origin != window.frame.origin else { return }
        let current = window.frame
        positions[panel] = current
        if panel == .equalizer, equalizerDrawerOrigin != nil { return }
        guard zoomViews[panel]?.glass != true else { return }
        guard NSEvent.pressedMouseButtons & 1 != 0 || drag?.panel == panel else { return }
        if drag?.panel != panel {
            drag = Drag(panel: panel, original: last, detached: docking.parent(of: panel) == nil)
        }

        var offset = CGPoint(x: current.minX - last.minX, y: current.minY - last.minY)
        if let active = drag, !active.detached {
            let distance = hypot(current.minX - active.original.minX, current.minY - active.original.minY)
            if distance >= WindowDocking.detachDistance {
                docking.detach(panel)
                drag?.detached = true
                offset = CGPoint(x: current.minX - active.original.minX, y: current.minY - active.original.minY)
            } else {
                scheduleSettle()
                return
            }
        }
        let branch = docking.branch(from: panel)
        if panel != .player { manualPanels.formUnion(branch) }
        translate(branch.subtracting([panel]), by: offset)
        scheduleSettle()
    }

    private func dragGlassPanel(_ panel: Panel, event: NSEvent, at cursor: CGPoint) {
        switch event.type {
        case .leftMouseDown:
            guard glassDrag == nil, !isResizingPanel else { return }
            let open = visibleGlassPanels()
            guard open.contains(panel) else { return }
            let branch = panel == .player ? Set(open) : docking.branch(from: panel)
            let originals = windows.filter { open.contains($0.key) && branch.contains($0.key) }.mapValues(\.frame)
            let attached = docking.attachment(of: panel)
            glassDrag = GlassDrag(panel: panel, originals: originals, cursor: cursor,
                                  detached: attached == nil, blockedAttachment: attached)
            for member in originals.keys { (windows[member] as? RetroAmpPanelWindow)?.isMovingGlassGroup = true }
        case .leftMouseDragged:
            guard glassDrag?.panel == panel else { return }
            moveGlassDrag(to: cursor)
        case .leftMouseUp:
            guard glassDrag?.panel == panel else { return }
            if glassDrag?.didMove == true { moveGlassDrag(to: cursor) }
            finishGlassDrag(at: cursor)
        default:
            break
        }
    }

    private func moveGlassDrag(to cursor: CGPoint) {
        guard var drag = glassDrag, let original = drag.originals[drag.panel] else { return }
        let delta = CGPoint(x: (cursor.x - drag.cursor.x).rounded(), y: (cursor.y - drag.cursor.y).rounded())
        guard drag.didMove || delta != .zero else { return }
        if drag.panel == .player {
            drag.didMove = true
            glassDrag = drag
            for (panel, frame) in docking.movedFrames(from: drag.originals, by: delta) {
                setOrigin(frame.origin, for: panel)
            }
            return
        }

        let branch = Set(drag.originals.keys)
        if !drag.detached {
            guard hypot(delta.x, delta.y) >= WindowDocking.detachDistance else { return }
            for child in branch where child != drag.panel {
                guard let link = docking.attachment(of: child) else { continue }
                glassAttachments.attach(child, to: link.target, side: link.side)
            }
            glassAttachments.detach(drag.panel)
            docking.detach(drag.panel)
            drag.detached = true
        }
        manualPanels.formUnion(branch)
        let proposed = original.offsetBy(dx: delta.x, dy: delta.y)
        let candidates = windows.filter { $0.value.isVisible && zoomViews[$0.key]?.glass == true }.mapValues(\.frame)
        if let blocked = drag.blockedAttachment,
           docking.closestSnap(for: drag.panel, frame: proposed, visible: candidates,
                               accepts: { $0 == blocked }) == nil {
            drag.blockedAttachment = nil
        }
        drag.snap = docking.closestSnap(for: drag.panel, frame: proposed, visible: candidates, alignEdges: true) { link in
            link != drag.blockedAttachment && !candidates.keys.contains { child in
                !branch.contains(child) && docking.attachment(of: child) == link
            }
        }
        let destination = drag.snap?.frame.origin ?? proposed.origin
        let offset = CGPoint(x: destination.x - original.minX, y: destination.y - original.minY)
        drag.didMove = true
        glassDrag = drag
        for (panel, frame) in docking.movedFrames(from: drag.originals, by: offset) {
            setOrigin(frame.origin, for: panel)
        }
    }

    private func finishGlassDrag(at cursor: CGPoint) {
        guard let drag = glassDrag else { return }
        glassDrag = nil
        defer {
            for panel in drag.originals.keys { (windows[panel] as? RetroAmpPanelWindow)?.isMovingGlassGroup = false }
        }
        guard drag.didMove, let player = windows[.player], let visible = (player.screen ?? NSScreen.main)?.visibleFrame else {
            return
        }
        if let snap = drag.snap {
            glassAttachments.attach(drag.panel, to: snap.attachment.target, side: snap.attachment.side)
        }
        let destination = drag.snap == nil ? NSScreen.screens.first(where: { $0.frame.contains(cursor) }) : nil
        layoutGlassPanels(below: player.frame, within: visible, dropScreen: destination.map { (drag.panel, $0.visibleFrame) })
        updateResizeGrips()
    }

    @objc private func windowResized(_ notification: Notification) {
        guard !isAdjusting, !isResizingPanel, let window = notification.object as? NSWindow,
              let panel = windows.first(where: { $0.value === window })?.key,
              let old = positions[panel],
              abs(old.width - window.frame.width) > 0.5 || abs(old.height - window.frame.height) > 0.5 else { return }
        positions[panel] = window.frame
        guard zoomViews[panel]?.glass != true else { return }
        undockResize(panel)
    }

    private func undockResize(_ panel: Panel) {
        docking.detach(panel)
        for child in WindowDocking.Panel.allCases where docking.parent(of: child) == panel {
            docking.detach(child)
        }
    }

    private func scheduleSettle() {
        settleTimer?.invalidate()
        let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.settleTimer != nil else { return }
                self.settleDrag()
            }
        }
        settleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func settleDrag() {
        guard !isResizingPanel, NSEvent.pressedMouseButtons & 1 == 0 else { return }
        settleTimer?.invalidate()
        settleTimer = nil
        guard let drag, let window = windows[drag.panel] else { return }
        self.drag = nil
        let branch = docking.branch(from: drag.panel)
        if !drag.detached {
            setOrigin(drag.original.origin, for: drag.panel)
            return
        }
        if drag.panel == .player {
            if zoomViews[.player]?.glass != true {
                let visible = window.screen?.visibleFrame
                for panel in branch { applyZoom(to: panel, on: visible) }
            }
            layoutDefaultPanels()
            return
        }
        manualPanels.formUnion(branch)
        let previousZoom = zoomViews[drag.panel]?.zoom
        applyZoom(to: drag.panel)
        if zoomViews[drag.panel]?.zoom != previousZoom { return }
        let candidates = windows.filter { $0.value.isVisible }.mapValues(\.frame)
        if let snap = docking.closestSnap(for: drag.panel, frame: window.frame, visible: candidates) {
            let delta = CGPoint(x: snap.frame.minX - window.frame.minX, y: snap.frame.minY - window.frame.minY)
            translate(branch, by: delta)
            docking.attach(drag.panel, to: snap.target)
        }
    }

    private func translate(_ panels: Set<Panel>, by offset: CGPoint) {
        guard offset != .zero else { return }
        for panel in panels {
            guard let frame = windows[panel]?.frame else { continue }
            setOrigin(CGPoint(x: frame.minX + offset.x, y: frame.minY + offset.y), for: panel)
        }
    }

    private func setOrigin(_ point: CGPoint, for panel: Panel) {
        guard let window = windows[panel] else { return }
        isAdjusting = true
        window.setFrameOrigin(point)
        positions[panel] = window.frame
        isAdjusting = false
    }

    private func setFrame(_ frame: CGRect, for panel: Panel) {
        guard let window = windows[panel], frame != window.frame else { return }
        isAdjusting = true
        window.setFrame(frame, display: window.isVisible && !isResizingPanel)
        positions[panel] = window.frame
        isAdjusting = false
    }

    @objc private func recoverWindows() {
        guard let screen = NSScreen.main else { return }
        if zoomViews[.player]?.glass == true {
            layoutDefaultPanels()
            return
        }
        for panel in WindowDocking.Panel.allCases { applyZoom(to: panel) }
        var recovered = Set<Panel>()
        for panel in WindowDocking.Panel.allCases where !recovered.contains(panel) {
            guard docking.parent(of: panel) == nil, let window = windows[panel] else { continue }
            let branch = docking.branch(from: panel)
            recovered.formUnion(branch)
            let frames = branch.compactMap { windows[$0]?.frame }
            let screens = NSScreen.screens.map(\.visibleFrame)
            guard !frames.allSatisfy({ frame in screens.contains { $0.contains(frame) } }) else { continue }
            let visible = (window.screen ?? screen).visibleFrame
            let group = frames.reduce(CGRect.null) { $0.union($1) }
            if group.width <= visible.width, group.height <= visible.height {
                let fit = WindowDocking.fit(group, within: visible)
                translate(branch, by: CGPoint(x: fit.minX - group.minX, y: fit.minY - group.minY))
            } else {
                for member in branch {
                    guard let item = windows[member] else { continue }
                    docking.detach(member)
                    let bounds = (item.screen ?? screen).visibleFrame
                    setOrigin(WindowDocking.fit(item.frame, within: bounds).origin, for: member)
                }
            }
        }
        layoutDefaultPanels()
    }
}

@MainActor
private final class PanelZoomView: NSView {
    private let content: NSView
    private let scaledCoordinates = NSView()
    private let handle = PanelResizeHandle(direction: .diagonal)
    private let rightEdge = PanelResizeHandle(direction: .horizontal)
    private let bottomEdge = PanelResizeHandle(direction: .vertical)
    private let shell = GlassPanelShell(frame: .zero)
    private let windowControls = NSStackView()
    private let allowsMinimize: Bool
    private var glassRedrawScheduled = false
    private var nativeRows: [GlassNativeRow] = []
    var glass = false {
        didSet {
            shell.isHidden = !glass
            windowControls.isHidden = !glass
            handle.glassStyle = glass
            handle.isHidden = glass
            updatePlaylistEdges()
            updateContentFrame()
            if glass {
                scheduleGlassRedraw()
            } else if oldValue, let window {
                applyRasterScale(window.backingScaleFactor)
            }
        }
    }
    private var background: NSColor?
    var transparent = false {
        didSet { updateBackground() }
    }

    var onMove: ((NSEvent, CGPoint) -> Void)?
    var onResize: ((NSEvent, CGPoint) -> Void)? {
        didSet { handle.onResize = onResize }
    }
    var onPlaylistEdgeResize: ((ResizeDirection, NSEvent, CGPoint) -> Void)? {
        didSet {
            rightEdge.onResize = { [weak self] event, point in self?.onPlaylistEdgeResize?(.horizontal, event, point) }
            bottomEdge.onResize = { [weak self] event, point in self?.onPlaylistEdgeResize?(.vertical, event, point) }
            updatePlaylistEdges()
        }
    }

    private func updatePlaylistEdges() {
        rightEdge.isHidden = !(glass && onPlaylistEdgeResize != nil)
        bottomEdge.isHidden = rightEdge.isHidden
    }

    var logicalGripSize: CGFloat? {
        didSet { updateContentFrame() }
    }
    var zoom: CGFloat = 1 {
        didSet {
            updateContentFrame()
            if oldValue != zoom { scheduleGlassRedraw() }
        }
    }

    init(content: NSView, allowsMinimize: Bool) {
        self.content = content
        self.allowsMinimize = allowsMinimize
        super.init(frame: content.frame)
        content.autoresizingMask = []
        addSubview(scaledCoordinates)
        scaledCoordinates.addSubview(shell)
        scaledCoordinates.addSubview(content)
        scaledCoordinates.addSubview(windowControls)
        rightEdge.setAccessibilityIdentifier("playlist.resize.width")
        bottomEdge.setAccessibilityIdentifier("playlist.resize.height")
        handle.setAccessibilityIdentifier("panel.resize.corner")
        addSubview(rightEdge)
        addSubview(bottomEdge)
        addSubview(handle)
        updatePlaylistEdges()
        for (symbol, label, action, id) in [
            ("minus", "classic.minimize", #selector(minimizeGlassWindow), "glass.minimize"),
            ("xmark", "classic.close", #selector(closeGlassWindow), "glass.close")
        ] where allowsMinimize || id != "glass.minimize" {
            let button: NSButton = id == "glass.close" ? GlassCloseButton() : NSButton()
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: localized(label))
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            button.isBordered = false
            button.contentTintColor = GlassCloseButton.normalColor
            button.toolTip = localized(label)
            button.setAccessibilityLabel(localized(label))
            button.setAccessibilityIdentifier(id)
            button.widthAnchor.constraint(equalToConstant: 25).isActive = true
            windowControls.addArrangedSubview(button)
        }
        windowControls.spacing = 2
        windowControls.alignment = .centerY
        shell.isHidden = true
        windowControls.isHidden = true
        updateContentFrame()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let target = super.hitTest(point)
        guard glass, let hit = target else { return target }
        var ancestor: NSView? = hit
        while let view = ancestor, view !== self {
            if view is NSScrollView || view is PanelResizeHandle { return hit }
            if let control = view as? NSControl {
                // Read-only labels are part of the draggable background.
                guard let field = control as? NSTextField, !field.isSelectable, !field.isEditable else { return hit }
            }
            ancestor = view.superview
        }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        glass || super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) { move(with: event) }
    override func mouseDragged(with event: NSEvent) { move(with: event) }
    override func mouseUp(with event: NSEvent) { move(with: event) }

    private func move(with event: NSEvent) {
        guard glass, let window else {
            switch event.type {
            case .leftMouseDown: super.mouseDown(with: event)
            case .leftMouseDragged: super.mouseDragged(with: event)
            case .leftMouseUp: super.mouseUp(with: event)
            default: break
            }
            return
        }
        onMove?(event, resizeLocation(event, in: window))
    }

    var logicalBodySize: NSSize {
        NSSize(width: bounds.width / zoom, height: bounds.height / zoom)
    }

    @objc private func closeGlassWindow() { window?.performClose(nil) }
    @objc private func minimizeGlassWindow() { window?.performMiniaturize(nil) }

    func contentSize(forBody size: NSSize, at scale: CGFloat) -> NSSize {
        NSSize(width: size.width * scale, height: size.height * scale)
    }

    func setResizeGripVisible(_ visible: Bool) {
        handle.isHidden = glass && !visible
    }

    func setBackground(_ color: NSColor) {
        background = color
        updateBackground()
    }

    private func updateBackground() {
        content.wantsLayer = true
        content.layer?.backgroundColor = transparent ? nil : background?.cgColor
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        updateContentFrame()
        if !nativeRows.isEmpty { scheduleGlassRedraw() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleGlassRedraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        scheduleGlassRedraw()
    }

    func placeNativeRow(_ row: GlassNativeRow, enabled: Bool) {
        let index = nativeRows.firstIndex { $0 === row }
        if enabled, index == nil {
            nativeRows.append(row)
            row.moveControls(to: self)
            scheduleGlassRedraw()
        } else if !enabled, let index {
            row.moveControls(to: nil)
            nativeRows.remove(at: index)
        }
    }

    func scheduleGlassRedraw() {
        guard glass, !glassRedrawScheduled else { return }
        glassRedrawScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.glassRedrawScheduled = false
            guard self.glass, let window = self.window else { return }
            for row in self.nativeRows { row.prepareLayout(for: self.zoom) }
            // Native controls can create their text and symbol layers during layout.
            self.layoutSubtreeIfNeeded()
            for row in self.nativeRows {
                row.alignControls(in: self)
                row.controls.layoutSubtreeIfNeeded()
            }
            // The wrapper scales logical points before they reach the display.
            let density = window.backingScaleFactor
            self.applyRasterScale(density * self.zoom, nativeScale: density)
        }
    }

    private func applyRasterScale(_ scale: CGFloat, nativeScale: CGFloat? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        updateRasterScale(scale, in: scaledCoordinates)
        if let nativeScale {
            for row in nativeRows { updateRasterScale(nativeScale, in: row.controls) }
        }
    }

    private func updateRasterScale(_ scale: CGFloat, in view: NSView) {
        if #available(macOS 26.0, *), view is GlassControlPlate { return }
        if let layer = view.layer, abs(layer.contentsScale - scale) > 0.001 {
            layer.contentsScale = scale
            view.needsDisplay = true
            layer.setNeedsDisplay()
        }
        for child in view.subviews { updateRasterScale(scale, in: child) }
    }

    private func updateContentFrame() {
        scaledCoordinates.frame = bounds
        let handleSize = max(15, (logicalGripSize ?? 0) * zoom)
        let handleRightInset = glass ? 7 * zoom : 0
        let handleBottomInset = glass ? 3 * zoom : 0
        handle.frame = CGRect(x: bounds.maxX - handleSize - handleRightInset, y: bounds.minY + handleBottomInset,
                              width: handleSize, height: handleSize)
        let edgeDepth = max(7, 8 * zoom)
        rightEdge.frame = CGRect(x: bounds.maxX - edgeDepth, y: bounds.height * 0.17,
                                 width: edgeDepth, height: bounds.height * 0.23)
        bottomEdge.frame = CGRect(x: bounds.width * 0.15, y: bounds.minY,
                                  width: bounds.width * 0.70, height: edgeDepth)
        window?.invalidateCursorRects(for: handle)
        window?.invalidateCursorRects(for: rightEdge)
        window?.invalidateCursorRects(for: bottomEdge)
        let logicalSize = logicalBodySize
        scaledCoordinates.setBoundsSize(logicalSize)
        content.frame = NSRect(origin: .zero, size: logicalSize)
        shell.frame = content.frame
        let controlsWidth: CGFloat = allowsMinimize ? 52 : 25
        windowControls.frame = CGRect(x: max(0, logicalSize.width - 32 - controlsWidth),
                                      y: max(0, logicalSize.height - 25), width: controlsWidth, height: 21)
        content.needsLayout = true
        content.needsDisplay = true
    }
}

@MainActor
final class GlassNativeRow: NSView {
    let controls: NSStackView
    var onScale: ((CGFloat) -> Void)?
    var onWidth: ((CGFloat) -> Void)?
    private var embeddedConstraints: [NSLayoutConstraint] = []
    private lazy var overlayHeight = heightAnchor.constraint(equalToConstant: 24)
    private lazy var overlayWidth = widthAnchor.constraint(equalToConstant: 0)
    private let sizeToControls: Bool
    private var appliedScale: CGFloat?

    init(controls: NSStackView, sizeToControls: Bool = false) {
        self.controls = controls
        self.sizeToControls = sizeToControls
        super.init(frame: .zero)
        moveControls(to: nil)
    }

    required init?(coder: NSCoder) { nil }

    func moveControls(to surface: NSView?) {
        NSLayoutConstraint.deactivate(embeddedConstraints)
        embeddedConstraints = []
        controls.removeFromSuperview()
        overlayHeight.isActive = surface != nil
        overlayWidth.isActive = surface != nil && sizeToControls
        appliedScale = nil
        if let surface {
            controls.translatesAutoresizingMaskIntoConstraints = true
            surface.addSubview(controls)
        } else {
            controls.translatesAutoresizingMaskIntoConstraints = false
            addSubview(controls)
            embeddedConstraints = [
                controls.leadingAnchor.constraint(equalTo: leadingAnchor),
                controls.trailingAnchor.constraint(equalTo: trailingAnchor),
                controls.topAnchor.constraint(equalTo: topAnchor),
                controls.bottomAnchor.constraint(equalTo: bottomAnchor)
            ]
            NSLayoutConstraint.activate(embeddedConstraints)
        }
    }

    func invalidateOverlaySize() {
        appliedScale = nil
    }

    func prepareLayout(for scale: CGFloat) {
        guard appliedScale != scale else { return }
        appliedScale = scale
        onScale?(scale)
        let size = controls.fittingSize
        overlayHeight.constant = ceil(size.height / scale)
        if sizeToControls { overlayWidth.constant = ceil(size.width / scale) }
    }

    func alignControls(in surface: NSView) {
        let target = surface.backingAlignedRect(convert(bounds, to: surface), options: .alignAllEdgesNearest)
        onWidth?(target.width)
        controls.frame = target
    }
}

@MainActor
private final class GlassCloseButton: NSButton {
    static let normalColor = NSColor(srgbRed: 0.71, green: 0.86, blue: 1, alpha: 1)
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways],
                                      owner: self, userInfo: nil)
        addTrackingArea(tracking)
        area = tracking
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        contentTintColor = .systemRed
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        contentTintColor = Self.normalColor
    }

    override func viewDidHide() {
        super.viewDidHide()
        contentTintColor = Self.normalColor
    }
}

@available(macOS 26.0, *)
@MainActor
final class GlassControlPlate: NSView {
    init(behind controls: NSView, in container: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        let glass = NSGlassEffectView(frame: bounds)
        glass.cornerRadius = 11
        glass.tintColor = NSColor(srgbRed: 0.20, green: 0.37, blue: 0.59, alpha: 0.22)
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(false)
        container.addSubview(self, positioned: .below, relativeTo: controls)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: -5),
            trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: 5),
            topAnchor.constraint(equalTo: controls.topAnchor, constant: -3),
            bottomAnchor.constraint(equalTo: controls.bottomAnchor, constant: 3)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
final class GlassPanelShell: NSView {
    enum Shape {
        case panel, chamfered
    }

    var shape: Shape = .panel {
        didSet { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        guard !rect.isEmpty else { return }
        let outline: NSBezierPath
        switch shape {
        case .panel:
            guard rect.width > 224, rect.height > 145 else { return }
            outline = panelOutline(in: rect)
        case .chamfered:
            let cut = min(16, min(rect.width, rect.height) / 2)
            outline = NSBezierPath()
            outline.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            outline.line(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
            outline.line(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
            outline.line(to: CGPoint(x: rect.maxX, y: rect.minY))
            outline.line(to: CGPoint(x: rect.minX + cut, y: rect.minY))
            outline.line(to: CGPoint(x: rect.minX, y: rect.minY + cut))
            outline.close()
        }

        let highlight = NSColor(srgbRed: 0.25, green: 0.44, blue: 0.67, alpha: 0.97)
        let deepBlue = NSColor(srgbRed: 0.06, green: 0.14, blue: 0.25, alpha: 0.98)
        let edgeBlue = NSColor(srgbRed: 0.14, green: 0.29, blue: 0.46, alpha: 0.98)
        NSGradient(colorsAndLocations: (edgeBlue, 0), (deepBlue, 0.32), (deepBlue, 0.73), (highlight, 1))?
            .draw(in: outline, angle: 75)
        NSColor(srgbRed: 0.48, green: 0.76, blue: 1, alpha: 0.78).setStroke()
        outline.lineWidth = 1.5
        outline.stroke()
    }

    private func panelOutline(in rect: CGRect) -> NSBezierPath {
        let left = rect.minX, right = rect.maxX, bottom = rect.minY, top = rect.maxY
        let outline = NSBezierPath()
        outline.move(to: CGPoint(x: left + 42, y: top))
        let shoulder = min(10, rect.height * 0.04)
        outline.line(to: CGPoint(x: rect.midX - 63, y: top))
        outline.curve(to: CGPoint(x: rect.midX - 34, y: top - shoulder),
                      controlPoint1: CGPoint(x: rect.midX - 51, y: top),
                      controlPoint2: CGPoint(x: rect.midX - 46, y: top - shoulder))
        outline.line(to: CGPoint(x: rect.midX + 34, y: top - shoulder))
        outline.curve(to: CGPoint(x: rect.midX + 63, y: top),
                      controlPoint1: CGPoint(x: rect.midX + 46, y: top - shoulder),
                      controlPoint2: CGPoint(x: rect.midX + 51, y: top))
        outline.line(to: CGPoint(x: right - 48, y: top))
        outline.curve(to: CGPoint(x: right - 27, y: top - 8),
                      controlPoint1: CGPoint(x: right - 37, y: top),
                      controlPoint2: CGPoint(x: right - 31, y: top - 4))
        outline.line(to: CGPoint(x: right - 5, y: top - 30))
        outline.curve(to: CGPoint(x: right, y: top - 44),
                      controlPoint1: CGPoint(x: right - 1, y: top - 34),
                      controlPoint2: CGPoint(x: right, y: top - 38))
        outline.line(to: CGPoint(x: right, y: rect.midY + 27))
        outline.curve(to: CGPoint(x: right - 9, y: rect.midY),
                      controlPoint1: CGPoint(x: right, y: rect.midY + 13),
                      controlPoint2: CGPoint(x: right - 9, y: rect.midY + 10))
        outline.curve(to: CGPoint(x: right, y: rect.midY - 27),
                      controlPoint1: CGPoint(x: right - 9, y: rect.midY - 10),
                      controlPoint2: CGPoint(x: right, y: rect.midY - 13))
        outline.line(to: CGPoint(x: right, y: bottom + 29))
        outline.curve(to: CGPoint(x: right - 26, y: bottom),
                      controlPoint1: CGPoint(x: right, y: bottom + 11),
                      controlPoint2: CGPoint(x: right - 9, y: bottom))
        outline.line(to: CGPoint(x: left + 43, y: bottom))
        outline.curve(to: CGPoint(x: left + 23, y: bottom + 8),
                      controlPoint1: CGPoint(x: left + 33, y: bottom),
                      controlPoint2: CGPoint(x: left + 28, y: bottom + 3))
        outline.line(to: CGPoint(x: left + 5, y: bottom + 26))
        outline.curve(to: CGPoint(x: left, y: bottom + 40),
                      controlPoint1: CGPoint(x: left + 1, y: bottom + 30),
                      controlPoint2: CGPoint(x: left, y: bottom + 35))
        outline.line(to: CGPoint(x: left, y: top - 37))
        outline.curve(to: CGPoint(x: left + 42, y: top),
                      controlPoint1: CGPoint(x: left, y: top - 15),
                      controlPoint2: CGPoint(x: left + 19, y: top))
        outline.close()
        return outline
    }
}

@MainActor
private final class PanelResizeHandle: NSView {
    var onResize: ((NSEvent, CGPoint) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var highlighted = false
    var glassStyle = false {
        didSet { needsDisplay = true }
    }

    private let direction: ResizeDirection

    init(direction: ResizeDirection) {
        self.direction = direction
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    private var resizeCursor: NSCursor {
        if #available(macOS 15, *) {
            switch direction {
            case .horizontal: return .frameResize(position: .right, directions: .all)
            case .vertical: return .frameResize(position: .bottom, directions: .all)
            case .diagonal: return .frameResize(position: .bottomRight, directions: .all)
            }
        }
        switch direction {
        case .horizontal: return .resizeLeftRight
        case .vertical: return .resizeUpDown
        case .diagonal: return Self.legacyDiagonalCursor
        }
    }

    private static let legacyDiagonalCursor: NSCursor = {
        let horizontal = NSCursor.resizeLeftRight
        let size = NSSize(width: 28, height: 28)
        let image = NSImage(size: size, flipped: false) { bounds in
            let transform = NSAffineTransform()
            transform.translateX(by: bounds.midX, yBy: bounds.midY)
            transform.rotate(byDegrees: -45)
            transform.concat()
            horizontal.image.draw(at: CGPoint(x: -horizontal.hotSpot.x,
                                               y: horizontal.hotSpot.y - horizontal.image.size.height),
                                  from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: size.width / 2, y: size.height / 2))
    }()

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizeCursor)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { showGrip(true) }
    override func mouseExited(with event: NSEvent) { showGrip(false) }

    override func mouseDown(with event: NSEvent) { forward(event) }
    override func mouseDragged(with event: NSEvent) {
        resizeCursor.set()
        forward(event)
    }
    override func mouseUp(with event: NSEvent) { forward(event) }

    override func draw(_ dirtyRect: NSRect) {
        guard direction == .diagonal else { return }
        if glassStyle {
            NSColor(srgbRed: 0.62, green: 0.83, blue: 1, alpha: highlighted ? 0.92 : 0.47).setStroke()
            let lines = NSBezierPath()
            lines.lineWidth = 1
            lines.lineCapStyle = .round
            for (x, y) in [(4.5, 3.5), (4.5, 7.0)] {
                lines.move(to: CGPoint(x: bounds.maxX - x - 4, y: y))
                lines.line(to: CGPoint(x: bounds.maxX - x, y: y + 4))
            }
            lines.stroke()
            return
        }
        guard highlighted else { return }
        let shape = NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2)
        NSColor.black.withAlphaComponent(0.66).setFill()
        shape.fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let lines = NSBezierPath()
        lines.lineWidth = 1
        for length in [CGFloat(5), CGFloat(9)] {
            lines.move(to: CGPoint(x: bounds.maxX - 3 - length, y: 3))
            lines.line(to: CGPoint(x: bounds.maxX - 3, y: 3 + length))
        }
        lines.stroke()
    }

    private func forward(_ event: NSEvent) {
        guard let window else { return }
        onResize?(event, resizeLocation(event, in: window))
    }

    private func showGrip(_ value: Bool) {
        highlighted = value
        needsDisplay = true
    }
}
