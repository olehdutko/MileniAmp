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

    private var glassBadge: NSWindow?
    var hasGlassBadge: Bool { glassBadge != nil }

    static func glassBadgeSide(at scale: CGFloat) -> CGFloat {
        (64 * scale / PanelScaling.glassDefault).rounded()
    }

    static func glassBadgeFrame(for panel: CGRect, at scale: CGFloat) -> CGRect {
        let side = glassBadgeSide(at: scale)
        let inset = GlassPanelShell.outlineInset
        let outlineHeight = panel.height / scale - 2 * inset
        let notchY = panel.maxY - (inset + GlassPanelShell.notchDepth(outlineHeight: outlineHeight)) * scale
        return CGRect(x: panel.midX - side / 2, y: notchY - side / 2, width: side, height: side)
    }

    func setGlassBadge(_ image: NSImage?) {
        guard let image else {
            if let glassBadge {
                if glassBadge.parent === self { removeChildWindow(glassBadge) }
                glassBadge.orderOut(nil)
                self.glassBadge = nil
            }
            return
        }
        guard glassBadge == nil else { return }
        // Keep the artwork above the panel without extending its draggable or docking bounds.
        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setAccessibilityElement(false)
        let badge = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        badge.isReleasedWhenClosed = false
        badge.isOpaque = false
        badge.backgroundColor = .clear
        badge.hasShadow = false
        badge.ignoresMouseEvents = true
        badge.animationBehavior = .none
        badge.collectionBehavior = [.ignoresCycle, .fullScreenAuxiliary]
        badge.contentView = imageView
        glassBadge = badge
        updateGlassBadgeFrame()
        addChildWindow(badge, ordered: .above)
    }

    func updateGlassBadgeFrame() {
        guard let glassBadge, let view = contentView as? PanelZoomView else { return }
        let rect = Self.glassBadgeFrame(for: frame, at: view.zoom)
        if glassBadge.frame != rect { glassBadge.setFrame(rect, display: true) }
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
                - CGFloat(sizes.count) * WindowDocking.gap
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
                    CGPoint(x: anchor.minX, y: anchor.minY - size.height - WindowDocking.gap),
                    CGPoint(x: anchor.maxX + WindowDocking.gap, y: anchor.maxY - size.height),
                    CGPoint(x: anchor.minX - size.width - WindowDocking.gap, y: anchor.maxY - size.height),
                    CGPoint(x: anchor.minX, y: anchor.maxY + WindowDocking.gap)
                ]
                let candidates = origins.map { WindowDocking.fit(CGRect(origin: $0, size: size), within: visible) }
                let frame = candidates.first { proposal in !occupied.contains { $0.intersects(proposal) } }
                    ?? candidates[0]
                setFrame(frame, for: panel)
                occupied.append(frame)
            }
        }
    }

    func resetPlaylistSize() {
        glassPlaylistSize = nil
        playlistWasResized = false
        guard let window = windows[.playlist] else { return }
        if zoomViews[.playlist]?.glass == true {
            layoutDefaultPanels()
        } else {
            let body = CGSize(width: 560, height: 300)
            let content = zoomViews[.playlist].map { $0.contentSize(forBody: body, at: $0.zoom) } ?? body
            let size = window.frameRect(forContentRect: CGRect(origin: .zero, size: content)).size
            setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - size.height,
                            width: size.width, height: size.height), for: .playlist)
            layoutDefaultPanels()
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

        // Older sessions can retain manually placed frames after losing their
        // attachment. Recover a near seam using the current snap tolerance.
        for panel in stackOrder where open.contains(panel) && manualPanels.contains(panel)
            && graph.parent(of: panel) == nil {
            let target: Panel = panel == .equalizer ? .player : (open.contains(.equalizer) ? .equalizer : .player)
            guard let frame = windows[panel]?.frame, let neighbor = windows[target]?.frame,
                  abs(frame.minX - neighbor.minX) <= WindowDocking.snapDistance,
                  abs(neighbor.minY - frame.maxY - WindowDocking.gap) <= WindowDocking.snapDistance else { continue }
            graph.attach(panel, to: target)
            glassAttachments.attach(panel, to: target)
            manualPanels.remove(panel)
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
            let layout = docking.frames(from: root, sizes: baseSizes, topLeft: .zero)
            let base = glassWindowBounds(layout, at: 1)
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
            var bounds = glassWindowBounds(frames, at: scale)
            if var playlist = sizes[.playlist], frames[.playlist] != nil {
                playlist.width -= max(0, bounds.width - screen.width)
                playlist.height -= max(0, bounds.height - screen.height)
                sizes[.playlist] = playlist
                frames = docking.frames(from: root, sizes: sizes, topLeft: anchor)
                bounds = glassWindowBounds(frames, at: scale)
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

    private func glassWindowBounds(_ frames: [Panel: CGRect], at scale: CGFloat) -> CGRect {
        let bounds = boundingFrame(frames)
        guard let player = frames[.player], (windows[.player] as? RetroAmpPanelWindow)?.hasGlassBadge == true else { return bounds }
        let top = RetroAmpPanelWindow.glassBadgeFrame(for: player, at: scale).maxY
        return CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
                      height: max(bounds.maxY, top) - bounds.minY)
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
    private lazy var windowControlsRow = GlassNativeRow(controls: windowControls, fillsHeight: true)
    private var windowButtonWidths: [NSLayoutConstraint] = []
    private let allowsMinimize: Bool
    private var glassRedrawScheduled = false
    private var nativeRows: [GlassNativeRow] = []
    var glass = false {
        didSet {
            shell.isHidden = !glass
            windowControlsRow.isHidden = !glass
            windowControls.isHidden = !glass
            placeNativeRow(windowControlsRow, enabled: glass)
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
        scaledCoordinates.addSubview(windowControlsRow)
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
            let button = GlassWindowButton()
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: localized(label))
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            button.isBordered = false
            button.contentTintColor = GlassWindowButton.normalColor
            button.toolTip = localized(label)
            button.setAccessibilityLabel(localized(label))
            button.setAccessibilityIdentifier(id)
            let width = button.widthAnchor.constraint(equalToConstant: 25)
            width.isActive = true
            windowButtonWidths.append(width)
            windowControls.addArrangedSubview(button)
        }
        windowControlsRow.onScale = { [weak self] scale in
            guard let self else { return }
            self.windowControls.spacing = 2 * scale
            for width in self.windowButtonWidths { width.constant = 24 * scale }
            for button in self.windowControls.arrangedSubviews.compactMap({ $0 as? NSButton }) {
                button.symbolConfiguration = .init(pointSize: glassPointSize(12, scale: scale, minimum: 8),
                                                    weight: .medium)
            }
        }
        windowControls.spacing = 2
        windowControls.alignment = .centerY
        shell.isHidden = true
        windowControlsRow.isHidden = true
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
            (window as? RetroAmpPanelWindow)?.updateGlassBadgeFrame()
            for row in self.nativeRows { row.prepareLayout(for: self.zoom) }
            // Native controls can create their text and symbol layers during layout.
            self.layoutSubtreeIfNeeded()
            for row in self.nativeRows {
                row.alignControls(in: self)
                row.controls.layoutSubtreeIfNeeded()
            }
            // The wrapper scales logical points before they reach the display.
            let density = window.backingScaleFactor
            self.applyRasterScale(density * self.zoom)
        }
    }

    private func applyRasterScale(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        updateRasterScale(scale, in: scaledCoordinates)
    }

    private func updateRasterScale(_ scale: CGFloat, in view: NSView) {
        if view is NSVisualEffectView { return }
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
        windowControlsRow.frame = CGRect(x: max(0, logicalSize.width - 32 - controlsWidth),
                                      y: max(0, logicalSize.height - 25), width: controlsWidth, height: 21)
        content.needsLayout = true
        content.needsDisplay = true
    }
}

func glassPointSize(_ base: CGFloat, scale: CGFloat, minimum: CGFloat = 9) -> CGFloat {
    max(minimum, (base * scale).rounded())
}

func glassUtilitySymbol(at scale: CGFloat) -> NSImage.SymbolConfiguration {
    .init(pointSize: glassPointSize(14, scale: scale, minimum: 11), weight: .semibold)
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
    private let fillsHeight: Bool
    private var appliedScale: CGFloat?

    init(controls: NSStackView, sizeToControls: Bool = false, fillsHeight: Bool = false) {
        self.controls = controls
        self.sizeToControls = sizeToControls
        self.fillsHeight = fillsHeight
        super.init(frame: .zero)
        moveControls(to: nil)
    }

    required init?(coder: NSCoder) { nil }

    func moveControls(to surface: NSView?) {
        NSLayoutConstraint.deactivate(embeddedConstraints)
        embeddedConstraints = []
        controls.removeFromSuperview()
        overlayHeight.isActive = surface != nil && !fillsHeight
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
        if !fillsHeight || sizeToControls {
            let size = controls.fittingSize
            if !fillsHeight { overlayHeight.constant = ceil(size.height / scale) }
            if sizeToControls { overlayWidth.constant = ceil(size.width / scale) }
        }
    }

    func alignControls(in surface: NSView) {
        let target = surface.backingAlignedRect(convert(bounds, to: surface), options: .alignAllEdgesNearest)
        onWidth?(target.width)
        controls.frame = target
    }
}

@MainActor
private final class GlassWindowButton: NSButton {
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

@MainActor
final class GlassPanelShell: NSView {
    enum Shape {
        case panel, chamfered
    }

    static let outlineInset: CGFloat = 0.75

    static func notchDepth(outlineHeight: CGFloat) -> CGFloat {
        min(10, max(0, outlineHeight) * 0.04)
    }

    private let material = NSVisualEffectView()
    private var materialSize: NSSize?
    var shape: Shape = .panel {
        didSet {
            materialSize = nil
            needsLayout = true
            needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        if #available(macOS 26, *) {
            material.material = .hudWindow
            material.blendingMode = .behindWindow
            material.state = .active
            addSubview(material)
            // Draw the highlight above the material without putting an opaque fill over it.
            let rim = GlassPanelRim(shell: self)
            rim.frame = bounds
            rim.autoresizingMask = [.width, .height]
            addSubview(rim)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard material.superview != nil, materialSize != bounds.size else { return }
        materialSize = bounds.size
        material.frame = bounds
        guard let outline = outline(), !bounds.isEmpty else {
            material.isHidden = true
            return
        }
        material.maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.white.setFill()
            outline.fill()
            return true
        }
        material.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        if material.superview == nil { drawSurface(translucent: false) }
    }

    fileprivate func drawSurface(translucent: Bool) {
        guard let outline = outline() else { return }
        let highlight = NSColor(srgbRed: 0.69, green: 0.83, blue: 0.96, alpha: translucent ? 0.28 : 0.92)
        let center = NSColor(srgbRed: 0.08, green: 0.15, blue: 0.23, alpha: translucent ? 0.17 : 0.96)
        let edge = NSColor(srgbRed: 0.25, green: 0.43, blue: 0.60, alpha: translucent ? 0.27 : 0.92)
        NSGradient(colorsAndLocations: (edge, 0), (center, 0.42), (center, 0.72), (highlight, 1))?
            .draw(in: outline, angle: 75)
        outline.lineWidth = 1.4
        NSColor(srgbRed: 0.80, green: 0.91, blue: 1, alpha: 0.64).setStroke()
        outline.stroke()
    }

    private func outline() -> NSBezierPath? {
        let rect = bounds.insetBy(dx: Self.outlineInset, dy: Self.outlineInset)
        guard !rect.isEmpty else { return nil }
        let outline: NSBezierPath
        switch shape {
        case .panel:
            guard rect.width > 224, rect.height > 145 else { return nil }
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

        return outline
    }

    private func panelOutline(in rect: CGRect) -> NSBezierPath {
        let left = rect.minX, right = rect.maxX, bottom = rect.minY, top = rect.maxY
        let outline = NSBezierPath()
        outline.move(to: CGPoint(x: left + 42, y: top))
        let shoulder = Self.notchDepth(outlineHeight: rect.height)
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
private final class GlassPanelRim: NSView {
    private weak var shell: GlassPanelShell?

    init(shell: GlassPanelShell) {
        self.shell = shell
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) { shell?.drawSurface(translucent: true) }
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

@MainActor
final class GlassSlider: NSSlider {
    weak var rippleHost: NSView?
    private var lastRippleValue: Double?
    private var lastRipple: CFTimeInterval = 0
    private var glassCell: GlassSliderCell? { cell as? GlassSliderCell }

    var usesGlass = false {
        didSet {
            guard oldValue != usesGlass else { return }
            glassCell?.usesGlass = usesGlass
            needsDisplay = true
        }
    }

    var isTrackingPointer: Bool { lastRippleValue != nil }

    init(value: Double = 0, minValue: Double = 0, maxValue: Double = 1,
         vertical: Bool = false, fillFromCenter: Bool = false) {
        let size = vertical ? NSSize(width: 26, height: 126) : NSSize(width: 100, height: 22)
        super.init(frame: NSRect(origin: .zero, size: size))
        let drawing = GlassSliderCell()
        drawing.isVertical = vertical
        drawing.fillFromCenter = fillFromCenter
        cell = drawing
        self.minValue = minValue
        self.maxValue = maxValue
        doubleValue = value
    }

    required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) {
        lastRippleValue = doubleValue
        defer { lastRippleValue = nil }
        super.mouseDown(with: event)
    }

    func showRippleDuringDrag() {
        guard usesGlass, let previous = lastRippleValue, abs(doubleValue - previous) > 0.01,
              isEnabled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let host = rippleHost, let glassCell else { return }
        let now = CACurrentMediaTime()
        guard now - lastRipple >= 0.085 else { return }
        lastRipple = now
        lastRippleValue = doubleValue
        host.wantsLayer = true
        guard let surface = host.layer else { return }
        let knob = glassCell.knobRect(flipped: isFlipped)
        let center = host.convertToLayer(host.convert(NSPoint(x: knob.midX, y: knob.midY), from: self))
        let radius = max(13, min(23, min(knob.width, knob.height) * 1.25))
        let duration = 0.38
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, alpha) in [0.64, 0.32].enumerated() {
            let ring = CAShapeLayer()
            ring.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
            ring.position = center
            ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1, dy: radius * 0.17), transform: nil)
            ring.fillColor = nil
            ring.strokeColor = NSColor(srgbRed: 0.62, green: 0.90, blue: 1, alpha: 1).cgColor
            ring.lineWidth = 0.85
            ring.opacity = 0
            surface.addSublayer(ring)

            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.30
            grow.toValue = 1
            grow.duration = duration
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = alpha
            fade.toValue = 0
            fade.duration = duration
            let wave = CAAnimationGroup()
            wave.animations = [grow, fade]
            wave.beginTime = ring.convertTime(now, from: nil) + Double(index) * 0.045
            wave.duration = duration
            wave.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(wave, forKey: "ripple")
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { [weak ring] in
                ring?.removeFromSuperlayer()
            }
        }
        CATransaction.commit()
    }
}

@MainActor
private final class GlassSliderCell: NSSliderCell {
    var usesGlass = false
    var fillFromCenter = false

    override func continueTracking(last lastPoint: NSPoint, current currentPoint: NSPoint, in controlView: NSView) -> Bool {
        let tracking = super.continueTracking(last: lastPoint, current: currentPoint, in: controlView)
        (controlView as? GlassSlider)?.showRippleDuringDrag()
        return tracking
    }

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        guard usesGlass else { super.drawBar(inside: rect, flipped: flipped); return }
        let available = isVertical ? rect.width : rect.height
        let width = min(5, max(3, available * 0.28))
        let track = isVertical
            ? NSRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: rect.height)
            : NSRect(x: rect.minX, y: rect.midY - width / 2, width: rect.width, height: width)
        let groove = NSBezierPath(roundedRect: track, xRadius: width / 2, yRadius: width / 2)
        NSColor.black.withAlphaComponent(isEnabled ? 0.26 : 0.14).setFill()
        groove.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        groove.lineWidth = 0.5
        groove.stroke()
        guard isEnabled else { return }

        let knob = knobRect(flipped: flipped)
        let fill: NSRect
        if isVertical {
            let origin = fillFromCenter ? track.midY : (flipped ? track.maxY : track.minY)
            let position = min(track.maxY, max(track.minY, knob.midY))
            fill = NSRect(x: track.minX, y: min(origin, position), width: width, height: abs(position - origin))
        } else {
            let rightToLeft = controlView?.userInterfaceLayoutDirection == .rightToLeft
            let origin = fillFromCenter ? track.midX : (rightToLeft ? track.maxX : track.minX)
            let position = min(track.maxX, max(track.minX, knob.midX))
            fill = NSRect(x: min(origin, position), y: track.minY, width: abs(position - origin), height: width)
        }
        guard fill.width > 0.5, fill.height > 0.5 else { return }
        NSColor(srgbRed: 0.33, green: 0.79, blue: 0.98, alpha: 0.86).setFill()
        NSBezierPath(roundedRect: fill, xRadius: width / 2, yRadius: width / 2).fill()
    }

    override func drawKnob(_ knobRect: NSRect) {
        guard usesGlass else { super.drawKnob(knobRect); return }
        let width = min(15, knobRect.width - 1, knobRect.height - 1)
        let height = width
        guard width > 0, height > 0 else { return }
        let rect = NSRect(x: knobRect.midX - width / 2, y: knobRect.midY - height / 2, width: width, height: height)
        let lens = NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: height / 2)
        let upper = NSColor(srgbRed: 0.88, green: 0.97, blue: 1, alpha: isEnabled ? 0.98 : 0.47)
        let lower = NSColor(srgbRed: 0.26, green: 0.61, blue: 0.79, alpha: isEnabled ? 0.94 : 0.40)
        NSGradient(starting: lower, ending: upper)?.draw(in: lens, angle: controlView?.isFlipped == true ? -90 : 90)
        NSColor.white.withAlphaComponent(isEnabled ? 0.72 : 0.28).setStroke()
        lens.lineWidth = 0.75
        lens.stroke()
    }
}
