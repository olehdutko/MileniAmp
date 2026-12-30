import CoreGraphics
import Foundation

public struct WindowDocking {
    public enum Panel: String, CaseIterable, Hashable, Codable, Sendable {
        case player, playlist, equalizer
    }

    public enum Side: String, Codable, Equatable, Sendable {
        case below, above, left, right

        public func place(_ size: CGSize, beside target: CGRect) -> CGRect {
            let gap = WindowDocking.gap
            let origin: CGPoint = switch self {
            case .below: CGPoint(x: target.minX, y: target.minY - size.height - gap)
            case .above: CGPoint(x: target.minX, y: target.maxY + gap)
            case .left: CGPoint(x: target.minX - size.width - gap, y: target.maxY - size.height)
            case .right: CGPoint(x: target.maxX + gap, y: target.maxY - size.height)
            }
            return CGRect(origin: origin, size: size)
        }
    }

    public struct Attachment: Codable, Equatable, Sendable {
        public let target: Panel
        public let side: Side

        public init(target: Panel, side: Side) {
            self.target = target
            self.side = side
        }
    }

    public struct Snap {
        public let frame: CGRect
        public let attachment: Attachment
        public var target: Panel { attachment.target }
    }

    public static let gap: CGFloat = 4
    public static let snapDistance: CGFloat = 8
    public static let detachDistance: CGFloat = 12
    private var attachments: [Panel: Attachment] = [:]

    public init() {}

    public func attachment(of panel: Panel) -> Attachment? { attachments[panel] }

    public func parent(of panel: Panel) -> Panel? { attachments[panel]?.target }

    public func root(of panel: Panel) -> Panel {
        var root = panel
        while let parent = parent(of: root) { root = parent }
        return root
    }

    public mutating func attach(_ panel: Panel, to target: Panel, side: Side = .below) {
        guard panel != .player, !branch(from: panel).contains(target) else { return }
        attachments[panel] = Attachment(target: target, side: side)
    }

    public mutating func detach(_ panel: Panel) { attachments[panel] = nil }

    public func branch(from panel: Panel) -> Set<Panel> {
        var members: Set<Panel> = [panel]
        for candidate in Panel.allCases {
            var cursor = parent(of: candidate)
            while let ancestor = cursor {
                if ancestor == panel {
                    members.insert(candidate)
                    break
                }
                cursor = parent(of: ancestor)
            }
        }
        return members
    }

    public func frames(from root: Panel, sizes: [Panel: CGSize], topLeft: CGPoint) -> [Panel: CGRect] {
        guard let size = sizes[root] else { return [:] }
        var result: [Panel: CGRect] = [
            root: CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        ]
        var pending = [root]
        while let parent = pending.popLast(), let frame = result[parent] {
            for (child, link) in attachments where link.target == parent {
                guard let size = sizes[child] else { continue }
                result[child] = link.side.place(size, beside: frame)
                pending.append(child)
            }
        }
        return result
    }

    public func movedFrames(from originals: [Panel: CGRect], by offset: CGPoint) -> [Panel: CGRect] {
        let sizes = originals.mapValues(\.size)
        var result: [Panel: CGRect] = [:]
        for (root, original) in originals where parent(of: root) == nil {
            let anchor = CGPoint(x: original.minX + offset.x, y: original.maxY + offset.y)
            result.merge(frames(from: root, sizes: sizes, topLeft: anchor)) { current, _ in current }
        }
        return result
    }

    public func closestSnap(for panel: Panel, frame: CGRect, visible: [Panel: CGRect], alignEdges: Bool = false,
                            accepts: (Attachment) -> Bool = { _ in true }) -> Snap? {
        guard panel != .player else { return nil }
        let excluded = branch(from: panel)
        var best: (distance: CGFloat, alignment: CGFloat, snap: Snap)?
        for target in Panel.allCases where !excluded.contains(target) {
            guard let neighbor = visible[target] else { continue }
            let verticalOverlap = min(frame.maxY, neighbor.maxY) - max(frame.minY, neighbor.minY)
            let horizontalOverlap = min(frame.maxX, neighbor.maxX) - max(frame.minX, neighbor.minX)
            var candidates: [(Side, CGPoint)] = []
            if verticalOverlap >= min(32, min(frame.height, neighbor.height)) {
                candidates += [(.left, CGPoint(x: neighbor.minX - Self.gap - frame.maxX, y: 0)),
                               (.right, CGPoint(x: neighbor.maxX + Self.gap - frame.minX, y: 0))]
            }
            if horizontalOverlap >= min(32, min(frame.width, neighbor.width)) {
                candidates += [(.below, CGPoint(x: 0, y: neighbor.minY - Self.gap - frame.maxY)),
                               (.above, CGPoint(x: 0, y: neighbor.maxY + Self.gap - frame.minY))]
            }
            for (side, offset) in candidates {
                let distance = abs(offset.x) + abs(offset.y)
                let link = Attachment(target: target, side: side)
                guard distance <= Self.snapDistance, accepts(link) else { continue }
                let aligned = side.place(frame.size, beside: neighbor)
                let alignment = side == .above || side == .below
                    ? abs(aligned.minX - frame.minX) : abs(aligned.maxY - frame.maxY)
                if let best, distance > best.distance || (distance == best.distance && alignment >= best.alignment) { continue }
                let snapped = alignEdges ? aligned : frame.offsetBy(dx: offset.x, dy: offset.y)
                best = (distance, alignment, Snap(frame: snapped, attachment: link))
            }
        }
        return best?.snap
    }

    public static func verticalStack(
        below player: CGRect, sizes: [CGSize], within visible: CGRect
    ) -> [CGRect]? {
        guard !sizes.isEmpty else { return [player] }
        let width = sizes.reduce(player.width) { max($0, $1.width) }
        let height = sizes.reduce(player.height) { $0 + $1.height + Self.gap }
        guard width <= visible.width, height <= visible.height else { return nil }

        let group = fit(CGRect(x: player.minX, y: player.maxY - height, width: width, height: height),
                        within: visible)
        var top = group.maxY
        return ([player.size] + sizes).enumerated().map { index, size in
            if index > 0 { top -= Self.gap }
            top -= size.height
            return CGRect(origin: CGPoint(x: group.minX, y: top), size: size)
        }
    }

    public static func columns(
        below player: CGRect, lower: [CGSize], beside side: CGSize, within visible: CGRect
    ) -> [CGRect]? {
        let leftWidth = lower.reduce(player.width) { max($0, $1.width) }
        let leftHeight = lower.reduce(player.height) { $0 + $1.height + Self.gap }
        let width = leftWidth + Self.gap + side.width
        let height = max(leftHeight, side.height)
        guard width <= visible.width, height <= visible.height else { return nil }

        let group = fit(CGRect(x: player.minX, y: player.maxY - height, width: width, height: height),
                        within: visible)
        var top = group.maxY
        let left = ([player.size] + lower).enumerated().map { index, size in
            if index > 0 { top -= Self.gap }
            top -= size.height
            return CGRect(origin: CGPoint(x: group.minX, y: top), size: size)
        }
        return left + [CGRect(x: group.minX + leftWidth + Self.gap, y: group.maxY - side.height,
                              width: side.width, height: side.height)]
    }

    public static func fit(_ frame: CGRect, within visible: CGRect) -> CGRect {
        let x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        // Keep the title bar reachable even when the window is taller than the display.
        let y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }
}
