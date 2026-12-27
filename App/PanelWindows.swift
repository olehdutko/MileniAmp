import AppKit
import PlayerDomain

@MainActor
final class RetroAmpPanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func resizeUsing(_ event: NSEvent) {
        let zoomView = contentView as? PanelZoomView
        zoomView?.onResize?(event, convertPoint(toScreen: event.locationInWindow))
    }

    override func performMiniaturize(_ sender: Any?) {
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
    private typealias Panel = WindowDocking.Panel

    private struct Drag {
        let panel: Panel
        let original: CGRect
        var detached: Bool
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

    private var docking = WindowDocking()
    private var equalizerDrawerOrigin: CGPoint?
    private var windows: [Panel: NSWindow] = [:]
    private var zoomViews: [Panel: PanelZoomView] = [:]
    private var nativeStyles: [Panel: NSWindow.StyleMask] = [:]
    private var minimumContent: [Panel: NSSize] = [:]
    private var nativePlaylistMinimum: NSSize?
    private(set) var zoom: CGFloat = 1
    private var panelScales: [Panel: CGFloat] = [:]
    var onScaleChange: (() -> Void)?
    var hasCustomScale: Bool { !panelScales.isEmpty }
    private(set) var playlistWasResized = false
    private var resize: Resize?
    private var positions: [Panel: CGRect] = [:]
    private var manualPanels: Set<Panel> = []
    private let stackOrder: [Panel] = [.equalizer, .playlist]
    private var drag: Drag?
    private var settleTimer: Timer?
    private var isAdjusting = false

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
            let view = PanelZoomView(content: content)
            view.onResize = { [weak self] event, point in self?.resizePanel(panel, event: event, at: point) }
            window.contentView = view
            zoomViews[panel] = view
            applyZoom(to: panel)
        }
        positions[panel] = window.frame
        NotificationCenter.default.addObserver(self, selector: #selector(windowMoved(_:)),
                                               name: NSWindow.didMoveNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(windowResized(_:)),
                                               name: NSWindow.didResizeNotification, object: window)
        if panel != .player {
            NotificationCenter.default.addObserver(self, selector: #selector(secondaryWindowClosing(_:)),
                                                   name: NSWindow.willCloseNotification, object: window)
        }
    }

    func isManuallyPlaced(_ panel: WindowDocking.Panel) -> Bool {
        manualPanels.contains(panel)
    }

    func preferredScale(for panel: WindowDocking.Panel) -> Double? {
        panelScales[panel].map(Double.init)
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
        if window.styleMask.contains(.resizable) {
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
        guard let player = windows[.player], let screen = player.screen ?? NSScreen.main else { return }
        layoutEqualizerDrawer(excluding: closing)
        let automatic = stackOrder.filter { !manualPanels.contains($0) && !($0 == .equalizer && equalizerDrawerOrigin != nil) }
        for panel in automatic { docking.detach(panel) }

        let visible = screen.visibleFrame
        let stack = automatic.filter { $0 != closing && windows[$0]?.isVisible == true }
        guard !stack.isEmpty else { return }
        var sizes = stack.compactMap { windows[$0]?.frame.size }

        if !playlistWasResized, stack.last == .playlist, let playlist = windows[.playlist],
           playlist.styleMask.contains(.resizable) {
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

    @objc private func secondaryWindowClosing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let panel = stackOrder.first(where: { windows[$0] === window }) else { return }
        layoutDefaultPanels(excluding: panel)
    }

    func setBackground(_ color: NSColor, for panel: WindowDocking.Panel) {
        zoomViews[panel]?.setBackground(color)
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
                        modern: Bool = false) {
        guard let window = windows[panel], let view = zoomViews[panel], let nativeStyle = nativeStyles[panel],
              let screen = window.screen ?? NSScreen.main else { return }
        let original = window.frame
        let oldSize = view.logicalBodySize
        let wasKey = window.isKeyWindow
        let minimum = fixedSize ?? (graphic ? ClassicPlaylistView.minimumSize : nativePlaylistMinimum ?? oldSize)
        let logicalSize = NSSize(width: max(minimum.width, oldSize.width),
                                 height: max(minimum.height, oldSize.height))
        let bodySize = fixedSize ?? logicalSize
        var style = nativeStyle
        if graphic { style.remove(.titled) }
        if modern { style.remove(.resizable) }

        isAdjusting = true
        window.styleMask = style
        window.hasShadow = !graphic
        window.isOpaque = !modern
        window.backgroundColor = modern ? .clear : .windowBackgroundColor
        view.transparent = modern
        view.logicalGripSize = panel == .playlist && graphic && !modern ? 19 : nil
        let available = screen.visibleFrame
        let limit = window.contentRect(forFrameRect: NSRect(origin: .zero, size: available.size)).size
        let target = PanelScaling.fitted(panelScales[panel] ?? zoom, logicalSize: minimum, within: limit)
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
        panelScales.removeAll()
        recoverWindows()
        onScaleChange?()
    }

    private func applyZoom(to panel: Panel, on destination: CGRect? = nil) {
        guard let window = windows[panel], let view = zoomViews[panel], let minimum = minimumContent[panel],
              let bounds = destination ?? (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let limit = window.contentRect(forFrameRect: CGRect(origin: .zero, size: bounds.size)).size
        let target = PanelScaling.fitted(panelScales[panel] ?? zoom, logicalSize: minimum, within: limit)
        guard target != view.zoom || window.frame.width > bounds.width || window.frame.height > bounds.height else { return }
        let logical = window.styleMask.contains(.resizable) ? view.logicalBodySize : minimum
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
        window.setFrame(WindowDocking.fit(resized, within: visible), display: window.isVisible)
        positions[panel] = window.frame
        isAdjusting = false
    }

    private func resizePanel(_ source: Panel, event: NSEvent, at mouse: CGPoint) {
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

    @objc private func windowMoved(_ notification: Notification) {
        guard !isAdjusting, let window = notification.object as? NSWindow,
              let panel = windows.first(where: { $0.value === window })?.key,
              let last = positions[panel], last.origin != window.frame.origin else { return }
        let current = window.frame
        positions[panel] = current
        if panel == .equalizer, equalizerDrawerOrigin != nil { return }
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
        translate(docking.branch(from: panel).subtracting([panel]), by: offset)
        scheduleSettle()
    }

    @objc private func windowResized(_ notification: Notification) {
        guard !isAdjusting, let window = notification.object as? NSWindow,
              let panel = windows.first(where: { $0.value === window })?.key,
              let old = positions[panel],
              abs(old.width - window.frame.width) > 0.5 || abs(old.height - window.frame.height) > 0.5 else { return }
        positions[panel] = window.frame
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
        guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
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
            let visible = window.screen?.visibleFrame
            for panel in branch { applyZoom(to: panel, on: visible) }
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
        window.setFrame(frame, display: window.isVisible)
        positions[panel] = window.frame
        isAdjusting = false
    }

    @objc private func recoverWindows() {
        guard let screen = NSScreen.main else { return }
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
    private let handle = PanelResizeHandle(frame: .zero)
    private var background: NSColor?
    var transparent = false {
        didSet { updateBackground() }
    }

    var onResize: ((NSEvent, CGPoint) -> Void)? {
        didSet { handle.onResize = onResize }
    }
    var logicalGripSize: CGFloat? {
        didSet { updateContentFrame() }
    }
    var zoom: CGFloat = 1 {
        didSet { updateContentFrame() }
    }

    init(content: NSView) {
        self.content = content
        super.init(frame: content.frame)
        content.autoresizingMask = []
        addSubview(scaledCoordinates)
        scaledCoordinates.addSubview(content)
        addSubview(handle)
        updateContentFrame()
    }

    required init?(coder: NSCoder) { nil }

    var logicalBodySize: NSSize {
        NSSize(width: bounds.width / zoom, height: bounds.height / zoom)
    }

    func contentSize(forBody size: NSSize, at scale: CGFloat) -> NSSize {
        NSSize(width: size.width * scale, height: size.height * scale)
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
    }

    private func updateContentFrame() {
        scaledCoordinates.frame = bounds
        let handleSize = max(15, (logicalGripSize ?? 0) * zoom)
        handle.frame = CGRect(x: bounds.maxX - handleSize, y: bounds.minY, width: handleSize, height: handleSize)
        let logicalSize = logicalBodySize
        scaledCoordinates.setBoundsSize(logicalSize)
        content.frame = NSRect(origin: .zero, size: logicalSize)
        content.needsLayout = true
        content.needsDisplay = true
    }
}

@MainActor
private final class PanelResizeHandle: NSView {
    var onResize: ((NSEvent, CGPoint) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var highlighted = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { showGrip(true) }
    override func mouseExited(with event: NSEvent) { showGrip(false) }

    override func mouseDown(with event: NSEvent) { forward(event) }
    override func mouseDragged(with event: NSEvent) { forward(event) }
    override func mouseUp(with event: NSEvent) { forward(event) }

    override func draw(_ dirtyRect: NSRect) {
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
        onResize?(event, window.convertPoint(toScreen: event.locationInWindow))
    }

    private func showGrip(_ value: Bool) {
        highlighted = value
        needsDisplay = true
    }
}
