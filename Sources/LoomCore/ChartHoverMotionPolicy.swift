import Foundation

package enum ChartPieHoverPolicy {
    package static func shouldTick(animated: Bool, reduceMotion: @autoclosure () -> Bool) -> Bool {
        animated && !reduceMotion()
    }
}

package enum ChartHoverClearPolicy {
    package static func redrawPlot(_ type: ChartType) -> Bool {
        type == .bars || type == .stackedBars || type == .pie
    }
}

package enum ChartMotionTickPolicy {
    case settle, startTicking, snap

    package static func sync(animate: Bool, hasRenderedOnce: Bool, isMoving: @autoclosure () -> Bool) -> Self {
        if !animate || !hasRenderedOnce { return .settle }
        return isMoving() ? .startTicking : .snap
    }

    package static func step(_ motion: inout ChartMotion, elapsed: Double, toward targetRange: ClosedRange<Double>,
                     pie: ChartMotion.PieHover?) -> Bool {
        motion.advance(by: elapsed, toward: targetRange, pie: pie)
        return !motion.isMoving(toward: targetRange, pie: pie)
    }
}
