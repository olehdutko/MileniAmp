import AppKit
import AudioKit
import ThemeKit

@MainActor
func equalizerToggleTitle(isEnabled: Bool) -> String {
    localized(isEnabled ? "eq.disable" : "eq.enabled")
}

@MainActor
final class EqualizerWindow: NSWindowController {
    private let backend: LocalAudioBackend
    private let enabled = NSButton()
    private let presetPicker = NSPopUpButton()
    private let save = PresetIconButton()
    private let remove = PresetIconButton()
    private let rangeLabel = NSTextField(labelWithString: "−12…+12 dB")
    private var firstUserPresetIndex: Int { 3 + GenreEQPreset.allCases.count }
    private let peak = NSLevelIndicator()
    private let clip = NSTextField(labelWithString: "")
    private let clock = ContinuousClock()
    private var clipUntil: ContinuousClock.Instant?
    private weak var bandsView: NSStackView?
    private weak var toolbarView: GlassNativeRow?
    private var nativeRows: [GlassNativeRow] = []
    private var bandLabels: [NSTextField] = []
    private var bandDimensions: [(width: NSLayoutConstraint, height: NSLayoutConstraint, column: NSLayoutConstraint)] = []
    private var toolbarWidth: NSLayoutConstraint?
    private var glassTitleClearance: NSLayoutConstraint?
    private var glassBottomClearance: NSLayoutConstraint?
    private var glassAppearance = false
    private var sliders: [GlassSlider] = []
    private var readouts: [NSTextField] = []
    private var presets: EqualizerPresets?
    private weak var content: NSView?
    private weak var layout: NSStackView?
    private var graphics: ClassicEqualizerView?
    private var graphicsID: UUID?
    private(set) var modernView: ModernSkinView?
    var onModernTransport: ((ModernSkin.Action) -> Void)?
    var onAutomaticGenreEQChange: (() -> Void)?
    static let nativeSize = NSSize(width: 660, height: 289)


    init(backend: LocalAudioBackend) {
        self.backend = backend
        let frame = NSRect(origin: .zero, size: Self.nativeSize)
        let window = RetroAmpPanelWindow(contentRect: frame, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = localized("equalizer")
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        configure(window)
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: false)
            presets = try EqualizerPresets(url: directory.appendingPathComponent("RetroAmp/EQPresets.json"))
        } catch {
            AppDialogCenter.shared.show("eq.presetReadError", kind: .error, in: window)
        }
        populatePresets()
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func configure(_ window: NSWindow) {
        let content = NSView()
        window.contentView = content
        self.content = content
        enabled.setButtonType(.switch)
        configureButton(enabled, key: "eq.enabled", action: #selector(toggleEQ))
        enabled.setContentCompressionResistancePriority(.required, for: .horizontal)
        configureButton(save, key: "eq.save", action: #selector(savePreset))
        configureButton(remove, key: "eq.delete", action: #selector(deletePreset))

        presetPicker.setAccessibilityLabel(localized("eq.preset"))
        presetPicker.setAccessibilityIdentifier("eq.preset")
        presetPicker.target = self
        presetPicker.action = #selector(selectPreset)
        rangeLabel.textColor = .secondaryLabelColor
        rangeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let toolbar = NSStackView(views: [enabled, NSView(), presetPicker, save, remove])
        toolbar.alignment = .centerY
        toolbar.spacing = 8
        let toolbarRow = GlassNativeRow(controls: toolbar)
        toolbarRow.onScale = { [weak self] scale in self?.setToolbarFonts(scale: scale) }
        toolbarView = toolbarRow

        let columns = [column(label: localized("eq.preamp"), id: "eq.preamp")] +
            EqualizerSettings.frequencies.enumerated().map { index, frequency in
                let label = frequency >= 1000
                    ? "\(Int(frequency / 1000))k"
                    : String(Int(frequency))
                return column(label: label, id: "eq.band.\(index)",
                              accessibility: String(format: localized("eq.band"), Int(frequency)))
            }
        let bands = NSStackView(views: columns)
        bands.distribution = .fill
        let standardBand = columns[1].widthAnchor
        NSLayoutConstraint.activate(columns.dropFirst(2).map { $0.widthAnchor.constraint(equalTo: standardBand) } +
                                    [columns[0].widthAnchor.constraint(equalTo: standardBand, multiplier: 1.30)])
        bands.spacing = 3
        bandsView = bands
        for slider in sliders { slider.rippleHost = bands }
        let bandsRow = GlassNativeRow(controls: bands)
        bandsRow.onScale = { [weak self] scale in self?.setBandFonts(scale: scale) }

        peak.levelIndicatorStyle = .continuousCapacity
        peak.minValue = 0
        peak.maxValue = 1
        peak.warningValue = 0.8
        peak.criticalValue = 1
        peak.setAccessibilityLabel(localized("eq.peak"))
        peak.setAccessibilityIdentifier("eq.peak")
        let peakWidth = peak.widthAnchor.constraint(equalToConstant: 110)
        peakWidth.isActive = true
        clip.textColor = .systemOrange
        clip.setAccessibilityIdentifier("eq.clip")
        let peakLabel = NSTextField(labelWithString: localized("eq.peak"))
        let footer = NSStackView(views: [rangeLabel, NSView(), clip, peakLabel, peak])
        footer.alignment = .centerY
        footer.spacing = 8

        let footerRow = GlassNativeRow(controls: footer)
        footerRow.onScale = { [weak self, weak footer, weak peakLabel] scale in
            let size = glassPointSize(13, scale: scale)
            self?.rangeLabel.font = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
            self?.clip.font = .systemFont(ofSize: size, weight: .semibold)
            peakLabel?.font = .systemFont(ofSize: size, weight: .medium)
            peakWidth.constant = 110 * scale
            footer?.spacing = max(4, 8 * scale)
        }
        nativeRows = [toolbarRow, bandsRow, footerRow]
        let layout = NSStackView(views: nativeRows)
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 18
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        self.layout = layout
        glassTitleClearance = layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 33)
        glassBottomClearance = layout.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -17)
        let centered = layout.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        centered.priority = .defaultHigh
        let toolbarWidth = toolbarRow.widthAnchor.constraint(equalTo: layout.widthAnchor)
        self.toolbarWidth = toolbarWidth
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            centered,
            toolbarWidth,
            bandsRow.widthAnchor.constraint(equalTo: layout.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: layout.widthAnchor)
        ])
    }

    private func configureButton(_ button: NSButton, key: String, action: Selector) {
        button.title = localized(key)
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier(key)
        button.setAccessibilityLabel(localized(key))
    }

    private func column(label: String, id: String, accessibility: String? = nil) -> NSStackView {
        let slider = GlassSlider(vertical: true, fillFromCenter: true)
        slider.minValue = Double(EqualizerSettings.gainRange.lowerBound)
        slider.maxValue = Double(EqualizerSettings.gainRange.upperBound)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changeSlider(_:))
        slider.setAccessibilityLabel(accessibility ?? label)
        slider.setAccessibilityIdentifier(id)
        let width = slider.widthAnchor.constraint(equalToConstant: 26)
        let height = slider.heightAnchor.constraint(equalToConstant: 126)
        sliders.append(slider)

        let readout = NSTextField(labelWithString: "")
        readout.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        readouts.append(readout)
        let name = NSTextField(labelWithString: label)
        name.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let stack = NSStackView(views: [readout, slider, name])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        let column = stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 46)
        NSLayoutConstraint.activate([width, height, column])
        bandLabels.append(name)
        bandDimensions.append((width, height, column))
        return stack
    }

    func setGlassAppearance(_ glass: Bool) {
        let accent = NSColor(srgbRed: 0.47, green: 0.80, blue: 1, alpha: 1)
        for slider in sliders { slider.usesGlass = glass }
        for readout in readouts { readout.textColor = glass ? accent : .labelColor }
        rangeLabel.textColor = glass ? .white : .secondaryLabelColor
        toolbarWidth?.constant = glass ? -52 : 0
        glassTitleClearance?.isActive = glass
        glassBottomClearance?.isActive = glass
        if let window = window as? RetroAmpPanelWindow {
            for row in nativeRows { window.placeNativeGlassRow(row, enabled: glass) }
        }
        if glassAppearance != glass {
            glassAppearance = glass
            if !glass {
                setToolbarFonts(scale: nil)
                setBandFonts(scale: 1)
                nativeRows.last?.onScale?(1)
            }
            enabled.setButtonType(glass ? .pushOnPushOff : .switch)
            enabled.isBordered = !glass
            enabled.imagePosition = .imageLeading
            enabled.setAccessibilityRole(.checkBox)
            enabled.state = backend.isEQEnabled ? .on : .off
        }
        updateEnableButtonAppearance()
        for (button, symbol) in [(save, "square.and.arrow.down"), (remove, "trash")] {
            button.bezelStyle = glass ? .rounded : .automatic
            button.isBordered = !glass
            button.imageScaling = glass ? .scaleNone : .scaleProportionallyDown
            button.image = glass ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) : nil
            button.imagePosition = glass ? .imageOnly : .noImage
            button.toolTip = glass ? button.title : nil
        }
    }

    private func setBandFonts(scale: CGFloat) {
        let room = min(1, max(0, (scale - 0.525) / 0.25))
        let size = glassPointSize(11, scale: scale, minimum: 8)
        layout?.spacing = glassAppearance ? 11 + 4 * room : 18
        for (index, dimensions) in bandDimensions.enumerated() {
            dimensions.width.constant = 26 * scale
            dimensions.height.constant = (glassAppearance ? 94 + 26 * room : 126) * scale
            dimensions.column.constant = 46 * scale
            sliders[index].controlSize = scale < 0.85 ? .small : .regular
            readouts[index].font = .monospacedDigitSystemFont(ofSize: size, weight: .medium)
            bandLabels[index].font = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
            (bandLabels[index].superview as? NSStackView)?.spacing = 6 * scale
        }
        bandsView?.spacing = 3 * scale
    }

    private func setToolbarFonts(scale: CGFloat?) {
        let size = scale.map { glassPointSize(13, scale: $0) } ?? NSFont.systemFontSize
        let compact = size < 12
        for control in [enabled, presetPicker, save, remove] as [NSButton] {
            control.controlSize = compact ? .mini : .regular
            control.font = .systemFont(ofSize: size, weight: scale == nil ? .regular : .medium)
            control.symbolConfiguration = scale.map(glassUtilitySymbol(at:))
        }
        if let scale {
            enabled.font = .systemFont(ofSize: size * 1.5, weight: .medium)
            enabled.symbolConfiguration = .init(pointSize: glassPointSize(15, scale: scale) * 1.5, weight: .medium)
            enabled.imageScaling = .scaleNone
        } else {
            enabled.imageScaling = .scaleProportionallyDown
        }
        presetPicker.cell?.lineBreakMode = .byTruncatingTail
        presetPicker.setContentCompressionResistancePriority(scale == nil ? .defaultHigh : .defaultLow, for: .horizontal)
        toolbarView?.controls.spacing = scale.map { max(4, 8 * $0) } ?? 8
    }

    private func updateEnableButtonAppearance() {
        let on = enabled.state == .on
        let title = equalizerToggleTitle(isEnabled: on)
        enabled.title = title
        enabled.toolTip = title
        enabled.setAccessibilityLabel(title)
        guard glassAppearance else {
            enabled.image = nil
            enabled.contentTintColor = nil
            enabled.setAccessibilityValue(nil)
            return
        }
        let symbol = NSImage(systemSymbolName: on ? "power.circle.fill" : "power.circle", accessibilityDescription: nil)
        enabled.image = symbol
        enabled.contentTintColor = on ? NSColor(srgbRed: 0.55, green: 0.84, blue: 1, alpha: 1) : .secondaryLabelColor
        enabled.setAccessibilityValue(on ? 1 : 0)
    }

    func applySkin(_ theme: ThemeManifest?) -> PanelArtwork? {
        guard let content, let layout, graphicsID != theme?.id else { return nil }
        let previous = artwork
        graphics?.removeFromSuperview()
        modernView?.removeFromSuperview()
        graphics = theme?.classicBitmaps.flatMap(ClassicEqualizerView.init(bitmaps:))
        modernView = theme?.modernEqualizer.flatMap { ModernSkinView(skin: $0, accessibilityID: "eq.modern") }
        graphicsID = theme?.id
        layout.isHidden = graphics != nil || modernView != nil
        if let graphics {
            content.addSubview(graphics)
            graphics.onToggle = { [weak self] in self?.toggleFromSkin() }
            graphics.onGain = { [weak self] index, gain in self?.changeGain(index, gain) }
            graphics.onPresets = { [weak self] in self?.showClassicPresets(at: $0) }
        }
        if let modernView {
            content.addSubview(modernView)
            modernView.onGain = { [weak self] index, gain in self?.changeGain(index, gain) }
            modernView.onAction = { [weak self] action, anchor in self?.performModern(action, from: anchor) }
        }
        refresh()
        return artwork == previous ? nil : artwork
    }

    private var artwork: PanelArtwork {
        if let modernView { return .modern(modernView.frame.size) }
        return graphics == nil ? .native : .classic
    }

    private func performModern(_ action: ModernSkin.Action, from anchor: NSView) {
        switch action {
        case .eqToggle: toggleFromSkin()
        case .eqPresets: showClassicPresets(at: anchor)
        case .close: window?.performClose(nil)
        case .minimize: window?.performMiniaturize(nil)
        default: onModernTransport?(action)
        }
    }

    @objc private func toggleFromSkin() {
        enabled.state = backend.isEQEnabled ? .off : .on
        toggleEQ()
    }

    private func changeGain(_ index: Int, _ gain: Float) {
        guard sliders[index].isEnabled else { return }
        sliders[index].floatValue = gain
        changeSlider(sliders[index])
    }

    private func presetMenu(includeToggle: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if includeToggle {
            let item = NSMenuItem(title: equalizerToggleTitle(isEnabled: backend.isEQEnabled),
                                  action: #selector(toggleFromSkin), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            menu.addItem(.separator())
        }
        for (index, item) in presetPicker.itemArray.enumerated() where index > 0 {
            let choice = NSMenuItem(title: item.title, action: #selector(selectClassicPreset(_:)), keyEquivalent: "")
            choice.target = self
            choice.tag = index
            choice.state = presetPicker.indexOfSelectedItem == index ? .on : .off
            menu.addItem(choice)
        }
        menu.addItem(.separator())
        for control in [save, remove] {
            let choice = NSMenuItem(title: control.title, action: control.isEnabled ? control.action : nil, keyEquivalent: "")
            choice.target = self
            choice.isEnabled = control.isEnabled
            menu.addItem(choice)
        }
        return menu
    }

    private func showClassicPresets(at button: NSView) {
        presetMenu().popUp(positioning: nil, at: .zero, in: button)
    }

    @objc private func selectClassicPreset(_ sender: NSMenuItem) {
        presetPicker.selectItem(at: sender.tag)
        selectPreset()
    }

    func refresh() {
        let usesProcessing = !backend.bypassesLocalProcessing
        enabled.isEnabled = usesProcessing
        enabled.state = backend.isEQEnabled && usesProcessing ? .on : .off
        updateEnableButtonAppearance()
        let settings = backend.eqSettings
        let gains = [backend.inputGain] + settings.gains
        let available = [true] + backend.availableEQBands
        for index in sliders.indices {
            sliders[index].floatValue = gains[index]
            sliders[index].isEnabled = usesProcessing && backend.isEQEnabled && available[index]
            sliders[index].toolTip = available[index] ? nil : localized("eq.bandUnavailable")
            readouts[index].stringValue = available[index] ? String(format: "%+.1f", gains[index]) : "—"
        }
        graphics?.refresh(settings, inputGain: backend.inputGain, enabled: usesProcessing && backend.isEQEnabled, available: backend.availableEQBands)
        save.isEnabled = presets != nil
        remove.isEnabled = presetPicker.indexOfSelectedItem >= firstUserPresetIndex
        if let modernView {
            modernView.refreshEqualizer(gains: gains, enabled: usesProcessing && backend.isEQEnabled, available: available)
            modernView.menu = presetMenu(includeToggle: true)
        }
    }

    func refreshMeter() {
        guard window?.isVisible == true else { return }
        let level = backend.takePeak()
        peak.doubleValue = Double(min(level, 1))
        if level >= 1 { clipUntil = clock.now.advanced(by: .seconds(1)) }
        if presets != nil {
            clip.stringValue = clipUntil.map { $0 > clock.now } == true ? localized("eq.clip") : ""
        }
    }

    @objc private func toggleEQ() {
        backend.setEqualizer(backend.manualEQSettings, enabled: enabled.state == .on)
        refresh()
    }

    @objc private func changeSlider(_ sender: GlassSlider) {
        guard backend.isEQEnabled, sender.isEnabled else { return }
        sender.showRippleDuringDrag()
        if sender === sliders.first {
            backend.setInputGain(sender.floatValue)
            refresh()
            return
        }
        guard let settings = EqualizerSettings(preamp: backend.eqSettings.preamp,
                                                gains: sliders.dropFirst().map(\.floatValue)) else { return }
        backend.automaticGenreEQ = false
        backend.setEqualizer(settings, enabled: backend.isEQEnabled)
        presetPicker.selectItem(at: 0)
        refresh()
    }

    private func populatePresets() {
        presetPicker.removeAllItems()
        presetPicker.addItems(withTitles: [localized("eq.edited"), localized("eq.autoGenre"), localized("eq.flat")])
        for preset in GenreEQPreset.allCases {
            presetPicker.menu?.addItem(NSMenuItem(title: localized("eq.genre." + preset.rawValue),
                                                   action: nil, keyEquivalent: ""))
        }
        for preset in presets?.items ?? [] {
            presetPicker.menu?.addItem(NSMenuItem(title: preset.name, action: nil, keyEquivalent: ""))
        }
        selectMatchingPreset()
    }

    func outputProfileDidChange() {
        selectMatchingPreset()
        refresh()
    }

    private func selectMatchingPreset() {
        let settings = backend.eqSettings
        let saved = presets?.items.firstIndex { $0.settings == settings }
        let builtIn = GenreEQPreset.allCases.firstIndex { $0.settings == settings }
        if let genre = backend.genrePreset {
            let name = localized("eq.genre." + genre.rawValue)
            presetPicker.item(at: 1)?.title = String(format: localized("eq.autoSelected"), name)
        } else {
            presetPicker.item(at: 1)?.title = localized("eq.autoNoMatch")
        }
        if backend.automaticGenreEQ {
            presetPicker.selectItem(at: 1)
        } else {
            presetPicker.selectItem(at: saved.map { $0 + firstUserPresetIndex } ??
                                    builtIn.map { $0 + 3 } ?? (settings == .flat ? 2 : 0))
        }
    }

    @objc private func selectPreset() {
        let index = presetPicker.indexOfSelectedItem
        let settings: EqualizerSettings
        if index == 1 {
            backend.automaticGenreEQ = true
            onAutomaticGenreEQChange?()
            selectMatchingPreset()
            refresh()
            return
        } else if index == 2 {
            settings = .flat
        } else if (3..<firstUserPresetIndex).contains(index) {
            settings = GenreEQPreset.allCases[index - 3].settings
        } else if let presets, presets.items.indices.contains(index - firstUserPresetIndex) {
            settings = presets.items[index - firstUserPresetIndex].settings
        } else {
            selectMatchingPreset()
            return
        }
        backend.automaticGenreEQ = false
        backend.setEqualizer(settings, enabled: backend.isEQEnabled)
        refresh()
    }

    @objc private func savePreset() {
        guard let window else { return }
        let alert = NSAlert()
        AppDialogCenter.decorate(alert, kind: .notice)
        alert.messageText = localized("eq.name")
        alert.addButton(withTitle: localized("eq.save"))
        alert.addButton(withTitle: localized("cancel"))
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 248, height: 24))
        input.setAccessibilityLabel(localized("eq.name"))
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            do {
                try self.presets?.save(self.backend.eqSettings, named: input.stringValue)
                self.populatePresets()
                self.presetPicker.selectItem(at: self.presetPicker.numberOfItems - 1)
                self.refresh()
            } catch EqualizerPresets.StoreError.invalidName {
                self.showError("eq.invalidName")
            } catch EqualizerPresets.StoreError.duplicateName {
                self.showError("eq.duplicateName")
            } catch {
                self.showError("eq.presetWriteError")
            }
        }
    }

    @objc private func deletePreset() {
        guard let window, let presets else { return }
        let index = presetPicker.indexOfSelectedItem - firstUserPresetIndex
        guard presets.items.indices.contains(index) else { return }
        let alert = NSAlert()
        AppDialogCenter.decorate(alert, kind: .notice)
        alert.messageText = String(format: localized("eq.confirmDelete"), presets.items[index].name)
        alert.addButton(withTitle: localized("cancel"))
        alert.addButton(withTitle: localized("eq.delete"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self else { return }
            do {
                try self.presets?.remove(at: index)
                self.populatePresets()
                self.refresh()
            } catch {
                self.showError("eq.presetWriteError")
            }
        }
    }

    private func showError(_ key: String) {
        AppDialogCenter.shared.show(key, kind: .error, in: window)
    }
}

@MainActor
private final class PresetIconButton: NSButton {
    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard !isBordered, imagePosition == .imageOnly, let configuration = symbolConfiguration,
              let glyph = image?.withSymbolConfiguration(configuration),
              let context = NSGraphicsContext.current?.cgContext else {
            super.draw(dirtyRect)
            return
        }

        let size = glyph.size
        let origin = NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        let backing = convertToBacking(origin)
        let aligned = convertFromBacking(NSPoint(x: backing.x.rounded(), y: backing.y.rounded()))
        let rect = NSRect(origin: aligned, size: size)
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: nil)
        context.setBlendMode(.sourceIn)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(rect)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}
