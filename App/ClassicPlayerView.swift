import AppKit
import ImageIO
import PlayerDomain
import ThemeKit

@MainActor
final class ClassicPlayerView: NSView {
    static let logicalSize = NSSize(width: 275, height: 116)
    private static let titleBounds = NSRect(x: 111, y: 24, width: 150, height: 11)

    enum Action {
        case previous, play, pause, stop, next, open, shuffle, repeatMode, equalizer, playlist, time, skins, minimize, close
    }

    enum Slider {
        case position, volume, balance
    }

    private struct State: Equatable {
        var title = ""
        var message: String?
        var time = ""
        var phase = Player.Phase.idle
        var position: Double?
        var volume = 1.0
        var balance = 0.0
        var shuffle = false
        var repeatEnabled = false
        var equalizer = false
        var playlist = false
    }

    private let sprites: ClassicSprites
    private var state = State()
    private let position = SpriteSlider()
    private let volume = SpriteSlider()
    private let balance = SpriteSlider()
    private var toggles: [Action: NSButton] = [:]
    private let trackAccessibility = NSAccessibilityElement()
    private weak var timeButton: NSButton?
    var displayInk = NSColor.labelColor

    var onAction: ((Action) -> Void)?
    var onSlider: ((Slider, Double) -> Void)?

    override var isFlipped: Bool { true }

    init?(bitmaps: [String: Data]) {
        sprites = ClassicSprites(bitmaps)
        guard sprites.crop("MAIN", NSRect(x: 0, y: 0, width: 275, height: 116)) != nil,
              sprites.crop("CBUTTONS", NSRect(x: 0, y: 0, width: 136, height: 36)) != nil else { return nil }
        super.init(frame: NSRect(origin: .zero, size: Self.logicalSize))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("player.classic")
        configureControls()
        trackAccessibility.setAccessibilityElement(true)
        trackAccessibility.setAccessibilityRole(.staticText)
        trackAccessibility.setAccessibilityParent(self)
        trackAccessibility.setAccessibilityIdentifier("classic.player.track")
        trackAccessibility.setAccessibilityFrameInParentSpace(Self.titleBounds)
        setAccessibilityChildren([trackAccessibility] + subviews)
    }

    required init?(coder: NSCoder) { nil }

    func refresh(_ player: Player, title: String, message: String?, time: String, canSeek: Bool,
                 equalizer: Bool, playlist: Bool) {
        let fraction = player.active?.duration.flatMap { $0 > 0 && canSeek ? player.position / $0 : nil }
        let next = State(title: title, message: message, time: time, phase: player.phase, position: fraction,
                         volume: Double(player.volume), balance: Double(player.balance),
                         shuffle: player.shuffleEnabled, repeatEnabled: player.repeatMode != .off,
                         equalizer: equalizer, playlist: playlist)
        guard next != state else { return }
        if next.shuffle != state.shuffle { updateToggle(.shuffle, enabled: next.shuffle) }
        if next.repeatEnabled != state.repeatEnabled { updateToggle(.repeatMode, enabled: next.repeatEnabled) }
        if next.equalizer != state.equalizer { updateToggle(.equalizer, enabled: next.equalizer) }
        if next.playlist != state.playlist { updateToggle(.playlist, enabled: next.playlist) }
        if next.title != state.title || next.message != state.message {
            let announcement = [message, title].compactMap { $0 }.joined(separator: " ")
            trackAccessibility.setAccessibilityLabel(announcement)
            toolTip = announcement
        }
        if next.time != state.time { timeButton?.setAccessibilityValue(time) }
        state = next
        position.isEnabled = fraction != nil
        if !position.tracking { position.doubleValue = fraction ?? 0 }
        if !volume.tracking { volume.doubleValue = next.volume }
        if !balance.tracking { balance.doubleValue = (next.balance + 1) / 2 }
        needsDisplay = true
    }

    private func configureControls() {
        let transport: [(Action, String)] = [
            (.previous, "previous"), (.play, "play"), (.pause, "pause"), (.stop, "stop"), (.next, "next")
        ]
        for (index, item) in transport.enumerated() {
            let width = index == 4 ? 22 : 23
            let source = NSRect(x: index * 23, y: 0, width: width, height: 18)
            addButton(item.0, label: item.1, x: 16 + index * 23, y: 88,
                      sheet: "CBUTTONS", source: source, pressed: source.offsetBy(dx: 0, dy: 18))
        }
        addButton(.open, label: "open", x: 136, y: 89, sheet: "CBUTTONS",
                  source: NSRect(x: 114, y: 0, width: 22, height: 16),
                  pressed: NSRect(x: 114, y: 16, width: 22, height: 16))
        for (action, label, frame) in [
            (Action.shuffle, "shuffle", NSRect(x: 164, y: 89, width: 47, height: 15)),
            (.repeatMode, "classic.repeat", NSRect(x: 210, y: 89, width: 28, height: 15)),
            (.equalizer, "equalizer", NSRect(x: 219, y: 58, width: 23, height: 12)),
            (.playlist, "playlist", NSRect(x: 242, y: 58, width: 23, height: 12))
        ] {
            toggles[action] = addButton(action, label: label, frame: frame)
            updateToggle(action, enabled: false)
        }
        timeButton = addButton(.time, label: "timeMode", frame: NSRect(x: 39, y: 26, width: 59, height: 13))
        addButton(.skins, label: "themes.manage", x: 6, y: 3, sheet: "TITLEBAR",
                  source: NSRect(x: 0, y: 0, width: 9, height: 9),
                  pressed: NSRect(x: 0, y: 9, width: 9, height: 9))
        addButton(.minimize, label: "classic.minimize", x: 244, y: 3, sheet: "TITLEBAR",
                  source: NSRect(x: 9, y: 0, width: 9, height: 9),
                  pressed: NSRect(x: 9, y: 9, width: 9, height: 9))
        addButton(.close, label: "classic.close", x: 264, y: 3, sheet: "TITLEBAR",
                  source: NSRect(x: 18, y: 0, width: 9, height: 9),
                  pressed: NSRect(x: 18, y: 9, width: 9, height: 9))
        for (control, kind, key, frame) in [
            (position, Slider.position, "position", NSRect(x: 16, y: 72, width: 248, height: 10)),
            (volume, .volume, "volume", NSRect(x: 107, y: 57, width: 65, height: 13)),
            (balance, .balance, "balance", NSRect(x: 177, y: 57, width: 38, height: 13))
        ] {
            control.frame = frame
            control.minValue = 0
            control.maxValue = 1
            control.isContinuous = kind != .position
            control.setAccessibilityLabel(localized(key))
            control.setAccessibilityIdentifier("classic." + key)
            control.onChange = { [weak self] value in
                self?.onSlider?(kind, value)
                self?.needsDisplay = true
            }
            addSubview(control)
        }
        volume.doubleValue = 1
        balance.doubleValue = 0.5
        position.isEnabled = false
    }

    @discardableResult
    private func addButton(_ action: Action, label: String, frame: NSRect) -> NSButton {
        let button = SpriteButton(action: action, frame: frame)
        button.target = self
        button.action = #selector(performAction(_:))
        button.setAccessibilityLabel(localized(label))
        button.setAccessibilityIdentifier("classic." + label)
        addSubview(button)
        return button
    }

    private func addButton(_ action: Action, label: String, x: Int, y: Int, sheet: String,
                           source: NSRect, pressed: NSRect) {
        let frame = NSRect(origin: NSPoint(x: x, y: y), size: source.size)
        setImages(addButton(action, label: label, frame: frame), sheet: sheet, source: source, pressed: pressed)
    }

    private func setImages(_ button: NSButton, sheet: String, source: NSRect, pressed: NSRect) {
        button.image = sprites.crop(sheet, source).map { NSImage(cgImage: $0, size: source.size) }
        button.alternateImage = sprites.crop(sheet, pressed).map { NSImage(cgImage: $0, size: pressed.size) }
        button.isTransparent = button.image == nil
    }

    private func updateToggle(_ action: Action, enabled: Bool) {
        guard let button = toggles[action] else { return }
        let source: NSRect
        let pressed: NSRect
        switch action {
        case .shuffle, .repeatMode:
            source = NSRect(x: action == .shuffle ? 28 : 0, y: enabled ? 30 : 0,
                            width: button.frame.width, height: 15)
            pressed = source.offsetBy(dx: 0, dy: 15)
        default:
            source = NSRect(x: action == .equalizer ? 0 : 23, y: enabled ? 73 : 61,
                            width: 23, height: 12)
            pressed = source.offsetBy(dx: 46, dy: 0)
        }
        setImages(button, sheet: "SHUFREP", source: source, pressed: pressed)
        button.setAccessibilityValue(enabled ? 1 : 0)
    }

    @objc private func performAction(_ sender: SpriteButton) { onAction?(sender.classicAction) }

    override func mouseDown(with event: NSEvent) {
        if convert(event.locationInWindow, from: nil).y < 14 {
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .none
        draw("MAIN", 0, 0, 275, 116, at: .zero, in: context)
        draw("TITLEBAR", 27, window?.isKeyWindow == true ? 0 : 15, 275, 14, at: .zero, in: context)
        draw("TITLEBAR", 312, 0, 8, 43, at: NSPoint(x: 10, y: 22), in: context)
        draw("MONOSTER", 29, 12, 27, 12, at: NSPoint(x: 212, y: 41), in: context)
        draw("MONOSTER", 0, 12, 29, 12, at: NSPoint(x: 239, y: 41), in: context)

        let indicator = state.phase == .playing ? 0 : state.phase == .paused ? 9 : 18
        draw("PLAYPAUS", indicator, 0, 9, 9, at: NSPoint(x: 26, y: 28), in: context)
        drawTitle(in: context)
        drawTime(in: context)
        draw("POSBAR", 0, 0, 248, 10, at: position.frame.origin, in: context)
        if let fraction = state.position {
            let offset = Int(((position.tracking ? position.doubleValue : fraction) * 219).rounded())
            draw("POSBAR", position.tracking ? 278 : 248, 0, 29, 10,
                 at: NSPoint(x: 16 + offset, y: 72), in: context)
        }
        drawLevel(volume, sheet: "VOLUME", sourceX: 0, frame: Int((volume.doubleValue * 27).rounded()),
                  travel: 51, in: context)
        let balanceFrame = 27 - Int((abs(balance.doubleValue * 2 - 1) * 27).rounded())
        let balanceSheet = sprites.contains("BALANCE") ? "BALANCE" : "VOLUME"
        drawLevel(balance, sheet: balanceSheet, sourceX: 9, frame: balanceFrame, travel: 24, in: context)
    }

    private func drawLevel(_ control: SpriteSlider, sheet: String, sourceX: Int, frame: Int,
                           travel: Int, in context: CGContext) {
        let width = sheet == "VOLUME" && sourceX == 0 ? min(68, sprites.width(of: sheet)) : 38
        draw(sheet, sourceX, frame * 15, width, 13, at: control.frame.origin, in: context)
        let offset = (control.doubleValue * Double(travel)).rounded()
        draw(sheet, control.tracking ? 0 : 15, 422, 14, 11,
             at: NSPoint(x: control.frame.minX + CGFloat(offset), y: control.frame.minY + 1), in: context)
    }

    private func drawTitle(in context: CGContext) {
        let rows = ["ABCDEFGHIJKLMNOPQRSTUVWXYZ\"@  ", "0123456789….:()-'!_+\\/[]^&%,=$#", "ÅÖÄ?*"]
        let lookup = rows.map(Array.init)
        let characters = state.title.uppercased().prefix(30)
        if state.message != nil || !sprites.contains("TEXT") ||
            !characters.allSatisfy({ character in lookup.contains { $0.contains(character) } }) {
            let text = state.message ?? state.title
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 7, weight: .medium),
                .foregroundColor: displayInk,
                .paragraphStyle: style
            ]).draw(in: Self.titleBounds)
            return
        }
        for (column, character) in characters.enumerated() {
            let row = lookup.firstIndex { $0.contains(character) } ?? 2
            let glyph = character == " " ? 30 : (lookup[row].firstIndex(of: character) ?? 3)
            draw("TEXT", glyph * 5, row * 6, 5, 6, at: NSPoint(x: 111 + column * 5, y: 27), in: context)
        }
    }

    private func drawTime(in context: CGContext) {
        let digits = state.time.compactMap(\.wholeNumberValue).suffix(4)
        guard !digits.isEmpty else { return }
        let sheet = sprites.contains("NUMS_EX") ? "NUMS_EX" : "NUMBERS"
        let offsets = [48, 60, 78, 90].suffix(digits.count)
        for (digit, x) in zip(digits, offsets) {
            draw(sheet, digit * 9, 0, 9, 13, at: NSPoint(x: x, y: 26), in: context)
        }
        if state.time.hasPrefix("−"), sheet == "NUMS_EX" {
            draw(sheet, 99, 0, 9, 13, at: NSPoint(x: 38, y: 26), in: context)
        }
    }

    private func draw(_ sheet: String, _ x: Int, _ y: Int, _ width: Int, _ height: Int,
                      at origin: NSPoint, in context: CGContext) {
        sprites.draw(sheet, NSRect(x: x, y: y, width: width, height: height), at: origin, in: context)
    }
}

@MainActor
final class ClassicSprites {
    private struct Key: Hashable {
        let sheet: String
        let rect: CGRect
        func hash(into hasher: inout Hasher) {
            hasher.combine(sheet)
            hasher.combine(rect.origin.x)
            hasher.combine(rect.origin.y)
            hasher.combine(rect.size.width)
            hasher.combine(rect.size.height)
        }
    }

    private let sheets: [String: CGImage]
    private var cropped: [Key: CGImage] = [:]

    init(_ bitmaps: [String: Data]) {
        sheets = bitmaps.compactMapValues { data in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...1024).contains(width), (1...1024).contains(height),
                  width * height <= 262_144 else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }

    func contains(_ sheet: String) -> Bool { sheets[sheet + ".BMP"] != nil }

    func width(of sheet: String) -> Int { sheets[sheet + ".BMP"]?.width ?? 0 }

    func draw(_ sheet: String, _ rect: NSRect, at origin: NSPoint, in context: CGContext) {
        guard let image = crop(sheet, rect) else { return }
        context.saveGState()
        context.interpolationQuality = .none
        context.translateBy(x: origin.x, y: origin.y + rect.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: NSRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    func crop(_ sheet: String, _ rect: NSRect) -> CGImage? {
        let key = Key(sheet: sheet, rect: rect)
        if let image = cropped[key] { return image }
        guard let bitmap = sheets[sheet + ".BMP"],
              NSRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height).contains(rect),
              let image = bitmap.cropping(to: rect) else { return nil }
        cropped[key] = image
        return image
    }
}

private final class SpriteButton: NSButton {
    let classicAction: ClassicPlayerView.Action

    init(action: ClassicPlayerView.Action, frame: NSRect) {
        classicAction = action
        super.init(frame: frame)
        setButtonType(.momentaryChange)
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        isBordered = false
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { nil }
}

final class SpriteSlider: NSSlider {
    var onChange: ((Double) -> Void)?
    var onTrackingChange: (() -> Void)?
    private(set) var tracking = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(changed)
        sliderType = .linear
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {}

    override func mouseDown(with event: NSEvent) {
        tracking = true
        onTrackingChange?()
        super.mouseDown(with: event)
        tracking = false
        onTrackingChange?()
        superview?.needsDisplay = true
    }

    @objc private func changed() { onChange?(doubleValue) }
}
