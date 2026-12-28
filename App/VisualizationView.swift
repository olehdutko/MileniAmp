import AppKit
import AudioKit
import ThemeKit

final class VisualizationView: NSView {
    static let glassHeight: CGFloat = 70
    var mode = VisualizationMode.off {
        didSet {
            if oldValue != mode { clear() }
            isHidden = mode == .off
            setAccessibilityLabel(localized("visualizer." + mode.rawValue))
        }
    }

    var colors = ThemePalette.graphite.visualizer {
        didSet { needsDisplay = true }
    }

    var showsFrame = true
    private var values: [Float] = []

    override var intrinsicContentSize: NSSize { NSSize(width: 146, height: 35) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("player.visualizer")
    }

    required init?(coder: NSCoder) { nil }

    func display(_ frame: [Float]?) {
        if let frame {
            values = frame
        } else if values.contains(where: { abs($0) > 0.01 }) {
            values = values.map { $0 * 0.77 }
        } else if !values.isEmpty {
            values.removeAll(keepingCapacity: true)
        } else {
            return
        }
        needsDisplay = true
    }

    func clear() {
        values.removeAll(keepingCapacity: true)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = colors.first?.appKit ?? .systemTeal
        let bright = colors.last?.appKit ?? ink
        if showsFrame {
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            NSColor.black.withAlphaComponent(0.22).setFill()
            border.fill()
            ink.withAlphaComponent(0.22).setStroke()
            border.stroke()
        }
        let region = showsFrame ? bounds.insetBy(dx: 6, dy: 5) : bounds

        if mode == .spectrum, !values.isEmpty {
            let pitch = region.width / CGFloat(values.count)
            for (index, value) in values.enumerated() where value > 0 {
                let color = ink.blended(withFraction: CGFloat(value), of: bright) ?? ink
                color.setFill()
                NSBezierPath(rect: NSRect(x: region.minX + CGFloat(index) * pitch,
                                          y: region.minY, width: max(1, pitch - 1),
                                          height: region.height * CGFloat(value))).fill()
            }
        } else if mode == .waveform, values.count > 1 {
            let trace = NSBezierPath()
            trace.lineWidth = 1.25
            let pitch = region.width / CGFloat(values.count - 1)
            for (index, value) in values.enumerated() {
                let point = NSPoint(x: region.minX + CGFloat(index) * pitch,
                                    y: region.midY + CGFloat(value) * region.height / 2)
                if index == 0 { trace.move(to: point) } else { trace.line(to: point) }
            }
            ink.setStroke()
            trace.stroke()
        } else {
            let y = mode == .waveform ? region.midY : region.minY
            ink.withAlphaComponent(0.42).setStroke()
            NSBezierPath.strokeLine(from: NSPoint(x: region.minX, y: y), to: NSPoint(x: region.maxX, y: y))
        }
    }
}
