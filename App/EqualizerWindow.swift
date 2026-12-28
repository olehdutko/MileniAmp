import AppKit
import AudioKit
import ThemeKit

@MainActor
final class EqualizerWindow: NSWindowController {
    private let backend: LocalAudioBackend
    private let enabled = NSButton()
    private let presetPicker = NSPopUpButton()
    private let save = NSButton()
    private let remove = NSButton()
    private let rangeLabel = NSTextField(labelWithString: "−12…+12 dB")
    private let peak = NSLevelIndicator()
    private let clip = NSTextField(labelWithString: "")
    private let clock = ContinuousClock()
    private var clipUntil: ContinuousClock.Instant?
    private weak var bandsView: NSStackView?
    private weak var toolbarView: GlassNativeRow?
    private var glassControlPlate: NSView?
    private var toolbarWidth: NSLayoutConstraint?
    private var glassTitleClearance: NSLayoutConstraint?
    private var glassAppearance = false
    private var sliders: [NSSlider] = []
    private var readouts: [NSTextField] = []
    private var presets: EqualizerPresets?
    private weak var content: NSView?
    private weak var layout: NSStackView?
    private var graphics: ClassicEqualizerView?
    private var graphicsID: UUID?
    private(set) var modernView: ModernSkinView?
    var onModernTransport: ((ModernSkin.Action) -> Void)?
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
            clip.stringValue = localized("eq.presetReadError")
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
        bands.distribution = .fillEqually
        bands.spacing = 3
        bandsView = bands

        peak.levelIndicatorStyle = .continuousCapacity
        peak.minValue = 0
        peak.maxValue = 1
        peak.warningValue = 0.8
        peak.criticalValue = 1
        peak.setAccessibilityLabel(localized("eq.peak"))
        peak.setAccessibilityIdentifier("eq.peak")
        peak.widthAnchor.constraint(equalToConstant: 110).isActive = true
        clip.textColor = .systemOrange
        clip.setAccessibilityIdentifier("eq.clip")
        let footer = NSStackView(views: [rangeLabel, NSView(), clip, NSTextField(labelWithString: localized("eq.peak")), peak])
        footer.alignment = .centerY
        footer.spacing = 8

        let layout = NSStackView(views: [toolbarRow, bands, footer])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 18
        layout.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(layout)
        self.layout = layout
        glassTitleClearance = layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 33)
        let centered = layout.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        centered.priority = .defaultHigh
        let toolbarWidth = toolbarRow.widthAnchor.constraint(equalTo: layout.widthAnchor)
        self.toolbarWidth = toolbarWidth
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            centered,
            toolbarWidth,
            bands.widthAnchor.constraint(equalTo: layout.widthAnchor),
            footer.widthAnchor.constraint(equalTo: layout.widthAnchor)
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
        let slider = NSSlider(frame: NSRect(x: 0, y: 0, width: 26, height: 126))
        slider.minValue = Double(EqualizerSettings.gainRange.lowerBound)
        slider.maxValue = Double(EqualizerSettings.gainRange.upperBound)
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changeGains)
        slider.setAccessibilityLabel(accessibility ?? label)
        slider.setAccessibilityIdentifier(id)
        slider.widthAnchor.constraint(equalToConstant: 26).isActive = true
        slider.heightAnchor.constraint(equalToConstant: 126).isActive = true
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
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        return stack
    }

    func setGlassAppearance(_ glass: Bool) {
        let accent = NSColor(srgbRed: 0.47, green: 0.80, blue: 1, alpha: 1)
        for slider in sliders { slider.trackFillColor = glass ? accent : nil }
        for readout in readouts { readout.textColor = glass ? accent : .labelColor }
        if #available(macOS 26, *), glass, glassControlPlate == nil, let toolbarView, let layout {
            glassControlPlate = GlassControlPlate(behind: toolbarView, in: layout)
        }
        glassControlPlate?.isHidden = !glass
        layout?.spacing = glass ? 15 : 18
        toolbarWidth?.constant = glass ? -52 : 0
        glassTitleClearance?.isActive = glass
        if let toolbarView, let window = window as? RetroAmpPanelWindow {
            window.placeNativeGlassRow(toolbarView, enabled: glass)
        }
        if glassAppearance != glass {
            if !glass { setToolbarFonts(scale: nil) }
            glassAppearance = glass
            enabled.setButtonType(glass ? .pushOnPushOff : .switch)
            enabled.isBordered = !glass
            enabled.imagePosition = .imageLeading
            enabled.setAccessibilityRole(.checkBox)
            enabled.state = backend.isEQEnabled ? .on : .off
        }
        updateEnableButtonAppearance()
        for (button, symbol) in [(save, "square.and.arrow.down"), (remove, "trash")] {
            button.bezelStyle = glass ? .rounded : .automatic
            button.image = glass ? NSImage(systemSymbolName: symbol, accessibilityDescription: nil) : nil
            button.imagePosition = glass ? .imageOnly : .noImage
            button.toolTip = glass ? button.title : nil
        }
        bandsView?.wantsLayer = true
        bandsView?.layer?.backgroundColor = glass ? NSColor(srgbRed: 0.025, green: 0.08, blue: 0.15, alpha: 0.7).cgColor : nil
        bandsView?.layer?.cornerRadius = glass ? 13 : 0
    }

    private func setToolbarFonts(scale: CGFloat?) {
        let size = scale.map { max(10, 13 * $0) } ?? NSFont.systemFontSize
        let compact = size < 12
        for control in [enabled, presetPicker, save, remove] as [NSButton] {
            control.controlSize = compact ? .mini : .regular
            control.font = .systemFont(ofSize: size, weight: scale == nil ? .regular : .medium)
        }
        presetPicker.setContentCompressionResistancePriority(compact ? .defaultLow : .defaultHigh, for: .horizontal)
        toolbarView?.controls.spacing = scale.map { max(4, 8 * $0) } ?? 8
    }

    private func updateEnableButtonAppearance() {
        guard glassAppearance else {
            enabled.image = nil
            enabled.contentTintColor = nil
            enabled.setAccessibilityValue(nil)
            return
        }
        let on = enabled.state == .on
        let symbol = NSImage(systemSymbolName: on ? "power.circle.fill" : "power.circle", accessibilityDescription: nil)
        enabled.image = symbol?.withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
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
        sliders[index].floatValue = gain
        changeGains()
    }

    private func presetMenu(includeToggle: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if includeToggle {
            let item = NSMenuItem(title: localized("eq.enabled"), action: #selector(toggleFromSkin), keyEquivalent: "")
            item.target = self
            item.state = backend.isEQEnabled ? .on : .off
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
        enabled.state = backend.isEQEnabled ? .on : .off
        updateEnableButtonAppearance()
        let settings = backend.eqSettings
        let gains = [settings.preamp] + settings.gains
        let available = [true] + backend.availableEQBands
        for index in sliders.indices {
            sliders[index].floatValue = gains[index]
            sliders[index].isEnabled = available[index]
            sliders[index].toolTip = available[index] ? nil : localized("eq.bandUnavailable")
            readouts[index].stringValue = available[index] ? String(format: "%+.1f", gains[index]) : "—"
        }
        graphics?.refresh(settings, enabled: backend.isEQEnabled, available: backend.availableEQBands)
        save.isEnabled = presets != nil
        remove.isEnabled = presetPicker.indexOfSelectedItem >= 2
        if let modernView {
            modernView.refreshEqualizer(gains: gains, enabled: backend.isEQEnabled, available: available)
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
        backend.setEqualizer(backend.eqSettings, enabled: enabled.state == .on)
        refresh()
    }

    @objc private func changeGains() {
        guard let settings = EqualizerSettings(preamp: sliders[0].floatValue,
                                                gains: sliders.dropFirst().map(\.floatValue)) else { return }
        backend.setEqualizer(settings, enabled: backend.isEQEnabled)
        presetPicker.selectItem(at: 0)
        refresh()
    }

    private func populatePresets() {
        presetPicker.removeAllItems()
        presetPicker.addItems(withTitles: [localized("eq.edited"), localized("eq.flat")])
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
        presetPicker.selectItem(at: saved.map { $0 + 2 } ?? (settings == .flat ? 1 : 0))
    }

    @objc private func selectPreset() {
        let index = presetPicker.indexOfSelectedItem
        if index == 1 {
            backend.setEqualizer(.flat, enabled: backend.isEQEnabled)
        } else if let presets, presets.items.indices.contains(index - 2) {
            backend.setEqualizer(presets.items[index - 2].settings, enabled: backend.isEQEnabled)
        }
        refresh()
    }

    @objc private func savePreset() {
        guard let window else { return }
        let alert = NSAlert()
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
        let index = presetPicker.indexOfSelectedItem - 2
        guard presets.items.indices.contains(index) else { return }
        let alert = NSAlert()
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
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = localized(key)
        alert.addButton(withTitle: localized("ok"))
        alert.beginSheetModal(for: window)
    }
}
