import Foundation
import LoomCore
import LoomGeometry

public enum ChartLegendChipLayout {
    public static let shakeValues: [Double] = [0, -5, 5, -3.5, 3.5, -1.5, 0]
    public static let shakeDuration: Double = 0.28
    public static let shakeKey = "chartLegendShake"
    public static let fontSize: CGFloat = 14

    public static func labelFrame(chipWidth: CGFloat, chipHeight: CGFloat, labelWidth: CGFloat, labelHeight: CGFloat) -> LoomRect {
        let lx = floor((chipWidth - labelWidth) * 0.5)
        let ly = floor((chipHeight - labelHeight) * 0.5)
        return LoomRect(x: lx, y: ly, width: labelWidth, height: labelHeight)
    }
}
