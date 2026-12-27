import AppKit

@MainActor
final class ClassicPlaylistView: NSView {
    enum Action: String {
        case add, remove, selection, details, files, close
        case previous, play, pause, stop, next
        case scrollUp, scrollDown
    }

    static let minimumSize = NSSize(width: 275, height: 116)

    private let sprites: ClassicSprites
    private weak var scroll: NSScrollView?
    private let thumb = SpriteSlider()
    private let summary = NSTextField(labelWithString: "")
    private var buttons: [Action: NSButton] = [:]
    var onAction: ((Action, NSView) -> Void)?

    override var isFlipped: Bool { true }

    init?(bitmap: Data, scroll: NSScrollView) {
        sprites = ClassicSprites(["PLEDIT.BMP": bitmap])
        guard sprites.crop("PLEDIT", NSRect(x: 0, y: 0, width: 276, height: 110)) != nil else { return nil }
        self.scroll = scroll
        super.init(frame: NSRect(origin: .zero, size: Self.minimumSize))
        autoresizingMask = [.width, .height]
        setAccessibilityIdentifier("playlist.classic")

        for (action, label) in [
            (Action.add, "add"), (.remove, "remove"), (.selection, "classic.playlist.selection"),
            (.details, "classic.playlist.details"), (.files, "playlist.files"), (.close, "classic.close"),
            (.previous, "previous"), (.play, "play"), (.pause, "pause"), (.stop, "stop"), (.next, "next"),
            (.scrollUp, "classic.playlist.scrollUp"), (.scrollDown, "classic.playlist.scrollDown")
        ] {
            let button = NSButton()
            button.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(localized(label))
            button.setAccessibilityIdentifier("classic.playlist." + action.rawValue)
            button.target = self
            button.action = #selector(performAction(_:))
            buttons[action] = button
            addSubview(button)
        }

        summary.font = .monospacedDigitSystemFont(ofSize: 8, weight: .regular)
        summary.alignment = .right
        summary.lineBreakMode = .byTruncatingHead
        summary.setAccessibilityIdentifier("classic.playlist.summary")
        addSubview(summary)

        thumb.minValue = 0
        thumb.maxValue = 1
        thumb.isContinuous = true
        thumb.setAccessibilityLabel(localized("classic.playlist.scroll"))
        thumb.setAccessibilityIdentifier("classic.playlist.scroll")
        thumb.onChange = { [weak self] value in self?.scrollTo(fraction: 1 - value) }
        addSubview(thumb)

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateScroll),
                                               name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
    }

    required init?(coder: NSCoder) { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        let center = NotificationCenter.default
        for (name, selector) in [
            (NSWindow.didBecomeKeyNotification, #selector(windowFocusChanged(_:))),
            (NSWindow.didResignKeyNotification, #selector(windowFocusChanged(_:)))
        ] {
            if let window { center.removeObserver(self, name: name, object: window) }
            if let newWindow { center.addObserver(self, selector: selector, name: name, object: newWindow) }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    @objc private func windowFocusChanged(_ notification: Notification) { needsDisplay = true }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width.rounded(.down)
        let height = bounds.height.rounded(.down)
        let footer = height - 38
        scroll?.frame = NSRect(x: 12, y: 23, width: max(0, width - 32), height: max(0, footer - 26))
        thumb.frame = NSRect(x: width - 15, y: 20, width: 8, height: max(18, footer - 20))
        for (action, x) in [(Action.add, 14), (.remove, 43), (.selection, 72), (.details, 101)] {
            buttons[action]?.frame = NSRect(x: CGFloat(x), y: height - 30, width: 22, height: 18)
        }
        buttons[.files]?.frame = NSRect(x: width - 44, y: height - 30, width: 22, height: 18)
        buttons[.close]?.frame = NSRect(x: width - 11, y: 3, width: 9, height: 9)
        for (index, action) in [Action.previous, .play, .pause, .stop, .next].enumerated() {
            buttons[action]?.frame = NSRect(x: width - 147 + CGFloat(index * 10), y: footer + 22, width: 10, height: 10)
        }
        buttons[.scrollUp]?.frame = NSRect(x: width - 15, y: footer + 2, width: 8, height: 5)
        buttons[.scrollDown]?.frame = NSRect(x: width - 15, y: footer + 8, width: 8, height: 5)
        summary.frame = NSRect(x: width - 144, y: footer + 7, width: 90, height: 12)
        updateScroll()
    }

    func refresh(summary value: String, accessibilityLabel: String, color: NSColor) {
        summary.stringValue = value
        summary.textColor = color
        summary.setAccessibilityLabel(accessibilityLabel)
        updateScroll()
    }

    func setImportState(importing: Bool, cancelling: Bool) {
        let label = localized(cancelling ? "playlist.cancelling" : importing ? "cancel" : "add")
        buttons[.add]?.setAccessibilityLabel(label)
        buttons[.add]?.toolTip = label
        buttons[.add]?.isEnabled = !cancelling
    }

    @objc private func performAction(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let action = Action(rawValue: id) else { return }
        if action == .scrollUp || action == .scrollDown {
            guard let scroll, let table = scroll.documentView as? NSTableView else { return }
            let row = table.rowHeight + table.intercellSpacing.height
            let delta = action == .scrollUp ? -row : row
            let extent = max(0, table.frame.height - scroll.contentView.bounds.height)
            guard extent > 0 else { return }
            scrollTo(fraction: min(1, max(0, (scroll.contentView.bounds.minY + delta) / extent)))
        } else {
            onAction?(action, sender)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        if point.y < 20 {
            window.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    @objc private func updateScroll() {
        guard let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let extent = max(0, document.frame.height - clip.bounds.height)
        thumb.isEnabled = extent > 0
        buttons[.scrollUp]?.isEnabled = clip.bounds.minY > 0
        buttons[.scrollDown]?.isEnabled = clip.bounds.minY < extent
        if !thumb.tracking {
            let ratio = extent > 0 ? clip.bounds.minY / extent : 0
            thumb.doubleValue = 1 - min(1, max(0, ratio))
        }
        needsDisplay = true
    }

    private func scrollTo(fraction: Double) {
        guard let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let extent = max(0, document.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: (extent * fraction).rounded()))
        scroll.reflectScrolledClipView(clip)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let width = Int(bounds.width.rounded(.down))
        let bottom = Int(bounds.height.rounded(.down)) - 38
        guard width >= Int(Self.minimumSize.width), bottom >= 20 else { return }
        let titleRow = window?.isKeyWindow == true ? 0 : 21
        let centered = (width - 100) / 2
        let draw: (Int, Int, Int, Int, Int, Int) -> Void = { sx, sy, w, h, x, y in
            self.sprites.draw("PLEDIT", NSRect(x: sx, y: sy, width: w, height: h),
                              at: NSPoint(x: x, y: y), in: context)
        }

        draw(0, titleRow, 25, 20, 0, 0)
        for x in stride(from: 25, to: width - 25, by: 25) {
            draw(127, titleRow, min(25, width - 25 - x), 20, x, 0)
        }
        draw(26, titleRow, 100, 20, centered, 0)
        draw(153, titleRow, 25, 20, width - 25, 0)

        for y in stride(from: 20, to: bottom, by: 29) {
            let height = min(29, bottom - y)
            draw(0, 42, 12, height, 0, y)
            draw(31, 42, 20, height, width - 20, y)
        }
        let trackTravel = max(0, bottom - 20 - 18)
        let thumbY = 20 + Int((Double(trackTravel) * (1 - thumb.doubleValue)).rounded())
        draw(thumb.tracking ? 61 : 52, 53, 8, 18, width - 15, thumbY)

        draw(0, 72, 125, 38, 0, bottom)
        for x in stride(from: 125, to: width - 150, by: 25) {
            draw(179, 0, min(25, width - 150 - x), 38, x, bottom)
        }
        draw(126, 72, 150, 38, width - 150, bottom)
    }
}
