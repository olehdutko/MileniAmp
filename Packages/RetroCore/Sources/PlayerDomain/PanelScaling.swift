import CoreGraphics

public enum PanelScaling {
    public static let minimum: CGFloat = 0.75
    public static let glassDefault: CGFloat = 0.7
    public static let glassMinimum = minimum * glassDefault

    public static func isValid(_ scale: CGFloat, minimum: CGFloat = Self.minimum) -> Bool {
        scale.isFinite && scale >= minimum
    }

    public static func dragged(from scale: CGFloat, logicalSize: CGSize, by delta: CGPoint,
                               minimum: CGFloat = Self.minimum) -> CGFloat {
        guard logicalSize.width > 0, logicalSize.height > 0 else { return scale }
        let width = logicalSize.width
        let height = logicalSize.height
        let change = (delta.x * width - delta.y * height) / (width * width + height * height)
        return max(minimum, scale + change)
    }

    public static func fitted(_ scale: CGFloat, logicalSize: CGSize, within available: CGSize) -> CGFloat {
        guard logicalSize.width > 0, logicalSize.height > 0, available.width > 0, available.height > 0 else {
            return scale
        }
        return min(scale, available.width / logicalSize.width, available.height / logicalSize.height)
    }
}
