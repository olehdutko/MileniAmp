import AppKit
import AudioKit
import CoreText
import ImageIO
import PlayerDomain
import ThemeKit

@MainActor
final class ModernSkinView: NSView {
    private var labels: [ModernTextView] = []
    private var closedEqualizerLayers: [NSView] = []
    private var resizingFromArtwork = false
    private(set) var playlistArea: NSView?
    let playlistColors: ModernSkin.PlaylistColors?
    private var bandControls: [(index: Int, control: ModernSliderControl)] = []
    private var fallbackSliders: [NSSlider] = []
    private var transportControls: [(ModernSkin.Transport, ModernSliderControl)] = []
    private var channelIndicators: [(ModernImageView, stereo: Bool)] = []
    private var statusIndicators: [(view: NSImageView, stop: NSImage?, play: NSImage?, pause: NSImage?)] = []
    private(set) var skinVisualizer: VisualizationView?
    var onTransportSlider: ((ModernSkin.Transport, Float) -> Void)?
    var onAction: ((ModernSkin.Action, NSView) -> Void)?
    var onGain: ((Int, Float) -> Void)?
    override var isFlipped: Bool { true }

    init?(skin: ModernSkin, accessibilityID: String) {
        playlistColors = skin.playlistColors
        super.init(frame: CGRect(origin: .zero, size: skin.size))
        setAccessibilityIdentifier(accessibilityID)
        wantsLayer = true
        layer?.masksToBounds = true

        let images = skin.images.filter { !$0.key.hasSuffix(".TTF") }.compactMapValues { data -> CGImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        func image(_ sprite: ModernSkin.Sprite) -> NSImage? {
            guard let cropped = images[sprite.path]?.cropping(to: sprite.rect) else { return nil }
            return NSImage(cgImage: cropped, size: sprite.rect.size)
        }
        var fonts: [String: CGFont] = [:]
        var regions: [(image: CGImage, frame: CGRect, opacity: CGFloat)] = []
        for item in skin.items {
            switch item.content {
            case let .subtractRegion(sprite):
                if let region = images[sprite.path]?.cropping(to: sprite.rect) {
                    regions.append((region, item.frame, CGFloat(item.opacity ?? 1)))
                }
                continue
            case let .text(text):
                guard text.display != .playlistTitle else { continue }
                if let path = text.trueTypePath, fonts[path] == nil, let data = skin.images[path],
                   let provider = CGDataProvider(data: data as CFData) {
                    fonts[path] = CGFont(provider)
                }
                let label = ModernTextView(frame: item.frame, text: text,
                                           atlas: text.bitmapFont.flatMap { images[$0.sprite.path] },
                                           font: text.trueTypePath.flatMap { fonts[$0] })
                addSubview(label)
                labels.append(label)
            case let .bitmap(sprite, pressed, action?):
                guard let normal = image(sprite) else { return nil }
                let button = ModernButton(frame: item.frame)
                button.command = action
                button.imagePosition = .imageOnly
                button.imageScaling = .scaleAxesIndependently
                button.image = normal
                button.alternateImage = pressed.flatMap(image)
                button.setButtonType(.momentaryChange)
                button.isBordered = false
                let labelKey = if item.equalizerClosedOnly == true && action == .equalizer {
                    "eq.showDrawer"
                } else if skin.drawerOrigin != nil && action == .equalizer {
                    "eq.hideDrawer"
                } else {
                    action.labelKey
                }
                let label = localized(labelKey)
                button.toolTip = label
                button.setAccessibilityLabel(label)
                button.setAccessibilityIdentifier("modern." + action.rawValue)
                button.target = self
                button.action = #selector(invoke(_:))
                addSubview(button)
            case .playlist:
                let area = NSView(frame: item.frame)
                playlistArea = area
                addSubview(area)
            case let .eqSlider(index, thumb, pressed, vertical):
                guard (0...EqualizerSettings.frequencies.count).contains(index),
                      let knob = image(thumb) else { return nil }
                let control = ModernSliderControl(frame: item.frame, knob: knob,
                                                 pressed: pressed.flatMap(image), vertical: vertical,
                                                 range: EqualizerSettings.gainRange)
                control.slider.setAccessibilityIdentifier("modern.eq.\(index)")
                control.slider.setAccessibilityLabel(gainLabel(index))
                control.onChange = { [weak self] gain in self?.onGain?(index, gain) }
                addSubview(control)
                bandControls.append((index, control))
            case let .eqFallback(indices):
                guard indices.allSatisfy({ (0...EqualizerSettings.frequencies.count).contains($0) }) else { return nil }
                addGainFooter(indices, frame: item.frame)
            case let .transportSlider(kind, thumb, pressed, vertical):
                guard let knob = image(thumb) else { return nil }
                let control = ModernSliderControl(frame: item.frame, knob: knob,
                                                  pressed: pressed.flatMap(image), vertical: vertical, range: 0...1)
                let label = switch kind {
                case .seek: "position"
                case .volume: "volume"
                case .pan: "balance"
                }
                control.slider.setAccessibilityIdentifier("modern.transport." + kind.rawValue)
                control.slider.setAccessibilityLabel(localized(label))
                control.onChange = { [weak self] value in self?.onTransportSlider?(kind, value) }
                transportControls.append((kind, control))
                addSubview(control)
            case let .status(stop, play, pause):
                let indicator = ModernImageView(frame: item.frame)
                indicator.imageScaling = .scaleAxesIndependently
                let state = (indicator, stop.flatMap(image), play.flatMap(image), pause.flatMap(image))
                indicator.image = state.1
                statusIndicators.append(state)
                addSubview(indicator)
            case let .channelLabel(sprite, stereo):
                guard let bitmap = image(sprite) else { return nil }
                let indicator = ModernImageView(frame: item.frame)
                indicator.image = bitmap
                indicator.imageScaling = .scaleAxesIndependently
                indicator.isHidden = true
                channelIndicators.append((indicator, stereo))
                addSubview(indicator)
            case let .visualization(colors):
                let visualizer = VisualizationView(frame: item.frame)
                visualizer.showsFrame = false
                if !colors.isEmpty { visualizer.colors = colors }
                visualizer.isHidden = true
                skinVisualizer = visualizer
                addSubview(visualizer)
            case let .bitmap(sprite, _, nil):
                guard let normal = image(sprite) else { return nil }
                let layer = ModernImageView(frame: item.frame)
                layer.image = normal
                layer.imageScaling = .scaleAxesIndependently
                layer.setAccessibilityElement(false)
                addSubview(layer)
            }
            if let layer = subviews.last {
                if let alpha = item.opacity { layer.alphaValue = CGFloat(alpha) }
                if item.equalizerClosedOnly == true { closedEqualizerLayers.append(layer) }
            }
        }
        if !regions.isEmpty, let canvas = CGContext(data: nil, width: Int(bounds.width), height: Int(bounds.height),
                                                   bitsPerComponent: 8, bytesPerRow: 0,
                                                   space: CGColorSpaceCreateDeviceRGB(),
                                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            canvas.setFillColor(CGColor(gray: 1, alpha: 1))
            canvas.fill(bounds)
            canvas.setBlendMode(.destinationOut)
            canvas.interpolationQuality = .none
            for (image, frame, opacity) in regions {
                let destination = CGRect(x: frame.minX, y: bounds.height - frame.maxY,
                                         width: frame.width, height: frame.height)
                canvas.setAlpha(opacity)
                canvas.draw(image, in: destination)
            }
            let mask = CALayer()
            mask.frame = bounds
            mask.contents = canvas.makeImage()
            layer?.mask = mask
        }
    }

    required init?(coder: NSCoder) { nil }

    func setEqualizerDrawerOpen(_ open: Bool) {
        for layer in closedEqualizerLayers where layer.isHidden != open {
            layer.isHidden = open
        }
    }

    func refresh(title: String, time: String, elapsed: String, remaining: String, length: String,
                 fileInfo: LocalPlayback.FileInfo?) {
        let kbps = fileInfo?.bitRate.map { String(Int((Double($0) / 1000).rounded())) } ?? ""
        let khz = fileInfo.map { String(format: "%.0f", $0.sampleRate / 1000) } ?? ""
        for label in labels {
            let value = switch label.text.display {
            case .literal, .playlistTitle: label.stringValue
            case .songname: label.text.showLength == true && length != "—" ? "\(title) (\(length))" : title
            case .time: time
            case .timeelapsed: elapsed
            case .timeremaining: remaining
            case .songbitrate: kbps
            case .songsamplerate: khz
            case .songlength: length
            }
            if label.stringValue != value { label.stringValue = value }
        }
        for (indicator, stereo) in channelIndicators {
            indicator.isHidden = fileInfo.map { ($0.channelCount > 1) != stereo } ?? true
        }
    }

    func refreshPlayback(_ player: Player, canSeek: Bool) {
        for (kind, control) in transportControls {
            switch kind {
            case .seek:
                let fraction = player.active?.duration.flatMap { $0 > 0 ? Float(player.position / $0) : nil }
                control.refresh(value: min(1, max(0, fraction ?? 0)), available: canSeek)
            case .volume:
                control.refresh(value: player.volume, available: true)
            case .pan:
                control.refresh(value: (player.balance + 1) / 2, available: true)
            }
        }
        for indicator in statusIndicators {
            let image = switch player.phase {
            case .playing: indicator.play
            case .paused: indicator.pause
            default: indicator.stop
            }
            if indicator.view.image !== image { indicator.view.image = image }
        }
    }

    private func gainLabel(_ index: Int) -> String {
        index == 0 ? localized("eq.preamp") : String(format: localized("eq.band"), Int(EqualizerSettings.frequencies[index - 1]))
    }

    private func addGainFooter(_ indices: [Int], frame: CGRect) {
        let footer = NSView(frame: frame)
        let columns = indices.map { index in
            let title = NSTextField(labelWithString: gainLabel(index))
            title.font = .systemFont(ofSize: 10)
            let slider = NSSlider(value: 0, minValue: Double(EqualizerSettings.gainRange.lowerBound),
                                  maxValue: Double(EqualizerSettings.gainRange.upperBound),
                                  target: self, action: #selector(changeFallbackGain(_:)))
            slider.tag = index
            slider.isContinuous = true
            slider.setAccessibilityIdentifier("modern.eq.\(index)")
            slider.setAccessibilityLabel(title.stringValue)
            fallbackSliders.append(slider)
            let column = NSStackView(views: [title, slider])
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 2
            slider.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            return column
        }
        let row = NSStackView(views: columns)
        row.distribution = .fillEqually
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: footer.centerYAnchor)
        ])
        addSubview(footer)
    }

    @objc private func changeFallbackGain(_ sender: NSSlider) {
        onGain?(sender.tag, sender.floatValue)
    }

    func refreshEqualizer(gains: [Float], enabled: Bool, available: [Bool]) {
        for (index, control) in bandControls {
            control.refresh(value: gains[index], available: enabled && available[index])
        }
        for slider in fallbackSliders {
            let index = slider.tag
            if slider.floatValue != gains[index] { slider.floatValue = gains[index] }
            slider.isEnabled = enabled && available[index]
        }
        for case let button as ModernButton in subviews where button.command == .eqToggle {
            let title = equalizerToggleTitle(isEnabled: enabled)
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.setAccessibilityValue(enabled ? 1 : 0)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.option), let panel = window as? RetroAmpPanelWindow {
            resizingFromArtwork = true
            panel.resizeUsing(event)
        } else if window?.parent == nil {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard resizingFromArtwork else { return }
        (window as? RetroAmpPanelWindow)?.resizeUsing(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard resizingFromArtwork else { return }
        resizingFromArtwork = false
        (window as? RetroAmpPanelWindow)?.resizeUsing(event)
    }

    @objc private func invoke(_ sender: ModernButton) {
        if let action = sender.command { onAction?(action, sender) }
    }
}

@MainActor
private final class ModernTextView: NSView {
    let text: ModernSkin.Text
    private let atlas: CGImage?
    private let fallback: NSTextField
    private let localFont: CTFont?
    private var glyphs: [Character: NSImage] = [:]
    private var usesBitmap = false

    override var isFlipped: Bool { true }

    var stringValue = "" {
        didSet { updateText() }
    }

    init(frame: CGRect, text: ModernSkin.Text, atlas: CGImage?, font: CGFont?) {
        self.text = text
        self.atlas = atlas
        localFont = font.map { CTFontCreateWithGraphicsFont($0, CGFloat(text.size), nil, nil) }
        fallback = NSTextField(labelWithString: "")
        super.init(frame: frame)
        fallback.frame = bounds
        fallback.autoresizingMask = [.width, .height]
        fallback.font = localFont.map { $0 as NSFont } ?? .systemFont(ofSize: CGFloat(text.size))
        fallback.textColor = text.color?.appKit ?? .white
        fallback.lineBreakMode = .byTruncatingTail
        fallback.alignment = switch text.alignment {
        case "center": .center
        case "right": .right
        default: .left
        }
        fallback.setAccessibilityElement(false)
        addSubview(fallback)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityIdentifier("modern.text." + text.display.rawValue)
        stringValue = text.value
        updateText()
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func updateText() {
        usesBitmap = atlas != nil && text.bitmapFont != nil && stringValue.prefix(256).allSatisfy {
            $0.isWhitespace || text.bitmapFont?.sourceRect(for: $0) != nil
        }
        fallback.isHidden = usesBitmap || localFont != nil
        fallback.stringValue = stringValue
        setAccessibilityLabel(stringValue)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !stringValue.isEmpty else { return }
        if let localFont {
            drawTrueType(localFont)
            return
        }
        guard usesBitmap, let font = text.bitmapFont, let atlas else { return }
        let scale = min(1, bounds.height / font.cell.height)
        let size = CGSize(width: font.cell.width * scale, height: font.cell.height * scale)
        let advance = max(1, (font.cell.width + CGFloat(font.spacing)) * scale)
        let width = size.width + CGFloat(max(0, stringValue.count - 1)) * advance
        var x: CGFloat = switch fallback.alignment {
        case .center: max(0, (bounds.width - width) / 2)
        case .right: max(0, bounds.width - width)
        default: 0
        }
        let y = (bounds.height - size.height) / 2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        NSGraphicsContext.current?.imageInterpolation = .none
        for character in stringValue.prefix(256) {
            guard x < bounds.maxX else { break }
            if let rect = font.sourceRect(for: character) {
                if glyphs[character] == nil, let bitmap = atlas.cropping(to: rect) {
                    glyphs[character] = NSImage(cgImage: bitmap, size: rect.size)
                }
                glyphs[character]?.draw(in: CGRect(origin: CGPoint(x: x, y: y), size: size),
                                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                                        hints: nil)
            }
            x += advance
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawTrueType(_ font: CTFont) {
        guard bounds.width > 0, bounds.height > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): fallback.textColor?.cgColor ?? NSColor.white.cgColor
        ]
        let fullLine = CTLineCreateWithAttributedString(NSAttributedString(string: stringValue, attributes: attributes))
        let fullInk = CTLineGetBoundsWithOptions(fullLine, .useGlyphPathBounds)
        guard !fullInk.isEmpty else { return }
        let scale = min(1, bounds.height / fullInk.height)
        let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let line = CTLineCreateTruncatedLine(fullLine, bounds.width / scale, .end, ellipsis) ?? fullLine
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let lineWidth = ink.width * scale
        let inset: CGFloat = switch fallback.alignment {
        case .center: (bounds.width - lineWidth) / 2
        case .right: bounds.width - lineWidth
        default: 0
        }
        context.saveGState()
        context.clip(to: bounds)
        context.translateBy(x: max(0, inset) - ink.minX * scale, y: bounds.midY + ink.midY * scale)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

@MainActor
private final class ModernSliderControl: NSView {
    let slider: SpriteSlider
    private let knobView = ModernImageView(frame: .zero)
    private let knob: NSImage
    private let pressed: NSImage?
    private let vertical: Bool
    var onChange: ((Float) -> Void)?

    override var isFlipped: Bool { true }

    init(frame: CGRect, knob: NSImage, pressed: NSImage?, vertical: Bool, range: ClosedRange<Float>) {
        self.knob = knob
        self.pressed = pressed
        self.vertical = vertical
        slider = SpriteSlider(frame: CGRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        slider.isVertical = vertical
        slider.minValue = Double(range.lowerBound)
        slider.maxValue = Double(range.upperBound)
        slider.doubleValue = 0
        slider.isContinuous = true
        slider.onChange = { [weak self] gain in
            self?.positionKnob()
            self?.onChange?(Float(gain))
        }
        slider.onTrackingChange = { [weak self] in self?.positionKnob() }
        addSubview(slider)
        addSubview(knobView)
        positionKnob()
    }

    required init?(coder: NSCoder) { nil }

    func refresh(value: Float, available: Bool) {
        if !slider.tracking { slider.floatValue = value }
        slider.isEnabled = available
        knobView.alphaValue = available ? 1 : 0.45
        positionKnob()
    }

    private func positionKnob() {
        let fraction = CGFloat((slider.doubleValue - slider.minValue) / (slider.maxValue - slider.minValue))
        let size = knob.size
        let origin = vertical
            ? CGPoint(x: (bounds.width - size.width) / 2, y: (1 - fraction) * (bounds.height - size.height))
            : CGPoint(x: fraction * (bounds.width - size.width), y: (bounds.height - size.height) / 2)
        knobView.image = slider.tracking ? pressed ?? knob : knob
        knobView.frame = CGRect(origin: origin, size: size)
    }
}

@MainActor
private final class ModernButton: NSButton {
    var command: ModernSkin.Action?
}

@MainActor
private final class ModernImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private extension ModernSkin.Action {
    var labelKey: String {
        switch self {
        case .open: "open"
        case .close: "classic.close"
        case .minimize: "classic.minimize"
        case .repeatMode: "classic.repeat"
        case .playlistAdd: "add"
        case .playlistRemove: "remove"
        case .playlistSelect: "classic.playlist.selection"
        case .playlistDetails: "classic.playlist.details"
        case .playlistFiles: "playlist.files"
        case .playlistMenu: "playlist.menu"
        case .eqToggle: "eq.enabled"
        case .eqPresets: "eq.preset"
        default: rawValue
        }
    }
}
