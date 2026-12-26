import Foundation

public enum LoomWindowScalePlan {
    public static let defaultPercent = 100

    public static func clampedMinimum(minimum: CGSize, frame: CGSize, maximum: CGSize, available: CGSize) -> CGSize {
        func limit(_ value: CGFloat, _ extent: CGFloat, _ maxLimit: CGFloat, _ visible: CGFloat) -> CGFloat {
            min(value, extent, maxLimit, visible > 0 ? visible : value)
        }
        return CGSize(
            width: limit(minimum.width, frame.width, maximum.width, available.width),
            height: limit(minimum.height, frame.height, maximum.height, available.height)
        )
    }
}
