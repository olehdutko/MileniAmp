import CoreGraphics
import Foundation

public struct WindowDocking {
    public enum Panel: String, CaseIterable, Hashable {
        case player, playlist, equalizer
    }

    public struct Snap {
        public let frame: CGRect
        public let target: Panel
    }

    public static let snapDistance: CGFloat = 8
    public static let detachDistance: CGFloat = 12
    private var parents: [Panel: Panel] = [:]

    public init() {}

    public func parent(of panel: Panel) -> Panel? { parents[panel] }

    public mutating func attach(_ panel: Panel, to target: Panel) {
        guard panel != .player, !branch(from: panel).contains(target) else { return }
        parents[panel] = target
    }

    public mutating func detach(_ panel: Panel) { parents[panel] = nil }

    public func branch(from panel: Panel) -> Set<Panel> {
        var members: Set<Panel> = [panel]
        for candidate in Panel.allCases {
            var cursor = parents[candidate]
            while let ancestor = cursor {
                if ancestor == panel {
                    members.insert(candidate)
                    break
                }
                cursor = parents[ancestor]
            }
        }
        return members
    }

    public func closestSnap(for panel: Panel, frame: CGRect, visible: [Panel: CGRect]) -> Snap? {
        guard panel != .player else { return nil }
        let excluded = branch(from: panel)
        var best: (distance: CGFloat, snap: Snap)?
        for target in Panel.allCases where !excluded.contains(target) {
            guard let neighbor = visible[target] else { continue }
            var offsets: [CGPoint] = []
            let verticalOverlap = min(frame.maxY, neighbor.maxY) - max(frame.minY, neighbor.minY)
            let horizontalOverlap = min(frame.maxX, neighbor.maxX) - max(frame.minX, neighbor.minX)
            if verticalOverlap >= 32 {
                offsets += [CGPoint(x: neighbor.minX - frame.maxX, y: 0),
                            CGPoint(x: neighbor.maxX - frame.minX, y: 0)]
            }
            if horizontalOverlap >= 32 {
                offsets += [CGPoint(x: 0, y: neighbor.minY - frame.maxY),
                            CGPoint(x: 0, y: neighbor.maxY - frame.minY)]
            }
            for offset in offsets {
                let distance = abs(offset.x) + abs(offset.y)
                guard distance <= Self.snapDistance, distance < (best?.distance ?? .infinity) else { continue }
                best = (distance, Snap(frame: frame.offsetBy(dx: offset.x, dy: offset.y), target: target))
            }
        }
        return best?.snap
    }

    public static func verticalStack(
        below player: CGRect, sizes: [CGSize], within visible: CGRect
    ) -> [CGRect]? {
        guard !sizes.isEmpty else { return [player] }
        let width = sizes.reduce(player.width) { max($0, $1.width) }
        let height = sizes.reduce(player.height) { $0 + $1.height }
        guard width <= visible.width, height <= visible.height else { return nil }

        let group = fit(CGRect(x: player.minX, y: player.maxY - height, width: width, height: height),
                        within: visible)
        var top = group.maxY
        return ([player.size] + sizes).map { size in
            top -= size.height
            return CGRect(origin: CGPoint(x: group.minX, y: top), size: size)
        }
    }

    public static func columns(
        below player: CGRect, lower: [CGSize], beside side: CGSize, within visible: CGRect
    ) -> [CGRect]? {
        let leftWidth = lower.reduce(player.width) { max($0, $1.width) }
        let leftHeight = lower.reduce(player.height) { $0 + $1.height }
        let width = leftWidth + side.width
        let height = max(leftHeight, side.height)
        guard width <= visible.width, height <= visible.height else { return nil }

        let group = fit(CGRect(x: player.minX, y: player.maxY - height, width: width, height: height),
                        within: visible)
        var top = group.maxY
        let left = ([player.size] + lower).map { size in
            top -= size.height
            return CGRect(origin: CGPoint(x: group.minX, y: top), size: size)
        }
        return left + [CGRect(x: group.minX + leftWidth, y: group.maxY - side.height,
                              width: side.width, height: side.height)]
    }

    public static func fit(_ frame: CGRect, within visible: CGRect) -> CGRect {
        let x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        // Keep the title bar reachable even when the window is taller than the display.
        let y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }
}
