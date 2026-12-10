import Foundation

package struct LoomLayerTiming: Equatable {
    package var beginTime: Double = 0
    package var duration: Double = .infinity
    package var speed: Float = 1
    package var timeOffset: Double = 0
    package var repeatCount: Float = 0
    package var repeatDuration: Double = 0
    package var autoreverses = false
    package var fillMode = LoomMediaTimingFillMode.removed

    package init() {}

    package var isBounded: Bool { duration > 0 && duration.isFinite }

    package var fillsBackwards: Bool { fillMode == .backwards || fillMode == .both }

    private var fillsForwards: Bool { fillMode == .forwards || fillMode == .both }

    package var activeDuration: Double {
        let simple = autoreverses ? 2 * duration : duration
        if repeatCount > 0 {
            let repeated = simple * Double(repeatCount)
            return repeatDuration > 0 ? min(repeated, repeatDuration) : repeated
        }
        return repeatDuration > 0 ? repeatDuration : simple
    }

    package var passesThrough: Bool { beginTime == 0 && speed == 1 && timeOffset == 0 && fillMode == .removed && !isBounded }

    package func local(_ parent: Double) -> Double? {
        if passesThrough { return parent }
        guard parent >= beginTime else { return fillsBackwards ? cycled(0) : nil }
        let rate = Double(speed)
        let scaled = (parent - beginTime) * rate
        guard isBounded else { return scaled + timeOffset }
        let active = activeDuration
        let progress = abs(scaled)
        if progress < active { return cycled(scaled) }
        guard progress == active || fillsForwards else { return nil }
        let end = active - 1e-6 * abs(rate)
        return cycled(scaled < 0 ? -end : end)
    }

    package func parent(_ local: Double) -> Double {
        guard speed != 0 else { return 0 }
        return (local - timeOffset) / Double(speed) + beginTime
    }

    private func cycled(_ active: Double) -> Double {
        let shifted = active + timeOffset
        guard isBounded else { return shifted }
        let cycle = autoreverses ? 2 * duration : duration
        var t = shifted.truncatingRemainder(dividingBy: cycle)
        if t < 0 { t += cycle }
        if autoreverses, t > duration { t = cycle - t }
        return t
    }
}
