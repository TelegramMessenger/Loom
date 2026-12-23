import Foundation
import LoomCore
import LoomGeometry

public enum ChartLegendChipLayout {
    public static let shakeValues: [Double] = [0, -5, 5, -3.5, 3.5, -1.5, 0]
    public static let shakeDuration: Double = 0.28
    public static let shakeKey = "chartLegendShake"
    public static let fontSize: CGFloat = 14
    public static let glassBorderLightAlpha: CGFloat = 0.38
    public static let glassBorderDarkAlpha: CGFloat = 0.22
    public static let inactiveGlassBorderAlpha: CGFloat = 0.55

    public struct ChipStyle: Equatable {
        public let cornerRadius: CGFloat
        public let borderWidth: CGFloat
        public let showsSheen: Bool
        public let sheenFrame: LoomRect
        public let sheenCornerRadius: CGFloat

        public init(cornerRadius: CGFloat, borderWidth: CGFloat, showsSheen: Bool, sheenFrame: LoomRect, sheenCornerRadius: CGFloat) {
            self.cornerRadius = cornerRadius
            self.borderWidth = borderWidth
            self.showsSheen = showsSheen
            self.sheenFrame = sheenFrame
            self.sheenCornerRadius = sheenCornerRadius
        }
    }

    public static func shouldRender(seriesCount: Int, width: CGFloat) -> Bool {
        seriesCount > 1 && width > 1
    }

    public static func displayTitle(_ fittedTitle: String, active: Bool) -> String {
        active ? "✓ " + fittedTitle : fittedTitle
    }

    public static func glassActiveBorderAlpha(isDark: Bool) -> CGFloat {
        isDark ? glassBorderDarkAlpha : glassBorderLightAlpha
    }

    public static func chipStyle(width: CGFloat, height: CGFloat, isGlass: Bool, active: Bool) -> ChipStyle {
        let cornerRadius: CGFloat = isGlass ? height * 0.5 : 6
        let borderWidth: CGFloat = (isGlass || !active) ? 1 : 0
        let sheenFrame = LoomRect(x: 1, y: 1, width: max(0, width - 2), height: max(0, height - 2))
        return ChipStyle(
            cornerRadius: cornerRadius,
            borderWidth: borderWidth,
            showsSheen: active && isGlass,
            sheenFrame: sheenFrame,
            sheenCornerRadius: (height - 2) / 2
        )
    }

    public static func labelFrame(chipWidth: CGFloat, chipHeight: CGFloat, labelWidth: CGFloat, labelHeight: CGFloat) -> LoomRect {
        let lx = floor((chipWidth - labelWidth) * 0.5)
        let ly = floor((chipHeight - labelHeight) * 0.5)
        return LoomRect(x: lx, y: ly, width: labelWidth, height: labelHeight)
    }
}
