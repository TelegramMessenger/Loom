import Foundation
import LoomGeometry

public enum LoomCheckboxMotionPlan {
    public static let fadeDuration: TimeInterval = 0.2
    public static let scaleDuration: TimeInterval = 0.3
    public static let mass: CGFloat = 5
    public static let stiffness: CGFloat = 900
    public static let damping: CGFloat = 88
    public static let hiddenScale: CGFloat = 0.2
    public static let maxCachedPivots = 16
    public static let fadeCurve = LoomCurve(kind: .timing("easeOut"), duration: fadeDuration, delay: 0)

    public static func hiddenTransform(pivot: CGPoint) -> LoomTransform3D {
        .scale(hiddenScale, about: pivot)
    }

    public static func pivot(imageSize: CGSize, scale: CGFloat) -> CGPoint {
        guard scale.isFinite, scale > 0, imageSize.width.isFinite, imageSize.height.isFinite else { return .zero }
        let halfW = imageSize.width / 2
        let halfH = imageSize.height / 2
        return CGPoint(
            x: (halfW * scale).rounded(.down) / scale - halfW,
            y: (halfH * scale).rounded(.down) / scale - halfH
        )
    }

    public static func springSpeed(settlingDuration: TimeInterval) -> Float {
        guard settlingDuration.isFinite, settlingDuration > 0, scaleDuration > 0 else { return 1 }
        return Float(settlingDuration / scaleDuration)
    }

    public static func shouldResetCache(currentCount: Int) -> Bool {
        currentCount >= maxCachedPivots
    }

    public static func isMoving(isOn: Bool, elapsed: Double) -> Bool {
        elapsed < (isOn ? scaleDuration : fadeDuration)
    }

    public static func pose(
        from: (opacity: Double, scale: Double),
        isOn: Bool,
        elapsed: Double,
        spring: LoomSpringCurve
    ) -> (opacity: Double, scale: Double) {
        let clamped = max(0, elapsed)
        let targetOpacity = isOn ? 1.0 : 0.0
        let targetScale = isOn ? 1.0 : Double(hiddenScale)
        let left = clamped < scaleDuration ? spring.remaining(at: clamped) : 0
        return (
            from.opacity + (targetOpacity - from.opacity) * fadeCurve.progress(at: clamped),
            targetScale + (from.scale - targetScale) * left
        )
    }
}
