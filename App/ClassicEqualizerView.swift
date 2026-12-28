import AppKit
import AudioKit

@MainActor
final class ClassicEqualizerView: NSView {
    private let sprites: ClassicSprites
    private let enable = NSButton()
    private var controls: [SpriteSlider] = []

    var onGain: ((Int, Float) -> Void)?
    var onToggle: (() -> Void)?
    var onPresets: ((NSView) -> Void)?
    override var isFlipped: Bool { true }

    init?(bitmaps: [String: Data]) {
        sprites = ClassicSprites(bitmaps.filter { $0.key == "EQMAIN.BMP" })
        guard sprites.crop("EQMAIN", NSRect(x: 0, y: 0, width: 275, height: 315)) != nil else { return nil }
        super.init(frame: NSRect(origin: .zero, size: ClassicPlayerView.logicalSize))
        setAccessibilityIdentifier("eq.classic")
        configure(enable, label: "eq.enabled", frame: NSRect(x: 14, y: 18, width: 26, height: 12),
                  action: #selector(toggle))
        let presets = NSButton()
        configure(presets, label: "eq.preset", frame: NSRect(x: 217, y: 18, width: 44, height: 12),
                  action: #selector(showPresets(_:)))
        images(presets, source: NSRect(x: 224, y: 164, width: 44, height: 12), pressed: NSPoint(x: 224, y: 176))
        let close = NSButton()
        configure(close, label: "classic.close", frame: NSRect(x: 264, y: 3, width: 9, height: 9),
                  action: #selector(closeWindow))
        images(close, source: NSRect(x: 0, y: 116, width: 9, height: 9), pressed: NSPoint(x: 0, y: 125))
        for (index, x) in ([21] + (0..<10).map { 78 + $0 * 18 }).enumerated() {
            let slider = SpriteSlider(frame: NSRect(x: x, y: 38, width: 14, height: 63))
            slider.minValue = -12
            slider.maxValue = 12
            slider.isContinuous = true
            let label = index == 0 ? localized("eq.preamp") : String(
                format: localized("eq.band"), Int(EqualizerSettings.frequencies[index - 1])
            )
            slider.setAccessibilityLabel(label)
            slider.setAccessibilityIdentifier("classic.eq.\(index)")
            slider.onChange = { [weak self] gain in self?.onGain?(index, Float(gain)) }
            controls.append(slider)
            addSubview(slider)
        }
    }

    required init?(coder: NSCoder) { nil }

    func refresh(_ settings: EqualizerSettings, inputGain: Float, enabled: Bool, available: [Bool]) {
        let gains = [inputGain] + settings.gains
        for (index, control) in controls.enumerated() {
            if !control.tracking { control.floatValue = gains[index] }
            control.isEnabled = enabled && (index == 0 || available[index - 1])
        }
        let x = enabled ? 69 : 10
        let title = equalizerToggleTitle(isEnabled: enabled)
        enable.toolTip = title
        enable.setAccessibilityLabel(title)
        enable.setAccessibilityValue(enabled ? 1 : 0)
        images(enable, source: NSRect(x: x, y: 119, width: 26, height: 12), pressed: NSPoint(x: x + 118, y: 119))
        needsDisplay = true
    }

    private func configure(_ button: NSButton, label: String, frame: NSRect, action: Selector) {
        button.frame = frame
        button.target = self
        button.action = action
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.isBordered = false
        button.setAccessibilityLabel(localized(label))
        addSubview(button)
    }

    private func images(_ button: NSButton, source: NSRect, pressed: NSPoint) {
        button.image = sprites.crop("EQMAIN", source).map { NSImage(cgImage: $0, size: source.size) }
        button.alternateImage = sprites.crop("EQMAIN", NSRect(origin: pressed, size: source.size))
            .map { NSImage(cgImage: $0, size: source.size) }
    }

    @objc private func toggle() { onToggle?() }
    @objc private func showPresets(_ sender: NSButton) { onPresets?(sender) }
    @objc private func closeWindow() { window?.performClose(nil) }

    override func mouseDown(with event: NSEvent) {
        if convert(event.locationInWindow, from: nil).y < 14 {
            window?.performDrag(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        sprites.draw("EQMAIN", NSRect(x: 0, y: 0, width: 275, height: 116), at: .zero, in: context)
        sprites.draw("EQMAIN", NSRect(x: 0, y: window?.isKeyWindow == true ? 134 : 149, width: 275, height: 14),
                     at: .zero, in: context)
        sprites.draw("EQMAIN", NSRect(x: 36, y: 119, width: 32, height: 12), at: NSPoint(x: 40, y: 18), in: context)
        sprites.draw("EQMAIN", NSRect(x: 0, y: 294, width: 113, height: 19), at: NSPoint(x: 86, y: 17), in: context)
        let preampY = (26 - controls[0].doubleValue * 0.75).rounded()
        sprites.draw("EQMAIN", NSRect(x: 0, y: 314, width: 113, height: 1), at: NSPoint(x: 86, y: preampY), in: context)
        for slider in controls {
            let ratio = (12 - slider.doubleValue) / 24
            let index = Int((ratio * 27).rounded())
            let source = NSRect(x: 13 + (index % 14) * 15, y: 164 + (index / 14) * 65, width: 14, height: 63)
            sprites.draw("EQMAIN", source, at: slider.frame.origin, in: context)
            let y = slider.frame.minY + CGFloat((ratio * 52).rounded())
            sprites.draw("EQMAIN", NSRect(x: 0, y: slider.tracking ? 176 : 164, width: 11, height: 11),
                         at: NSPoint(x: slider.frame.minX + 2, y: y), in: context)
        }
    }
}
