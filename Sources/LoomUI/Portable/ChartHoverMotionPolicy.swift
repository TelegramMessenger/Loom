import Foundation
import LoomCore

enum ChartPieHoverPolicy {
    static func change(at point: CGPoint, plotRect: CGRect, slices: [ChartPieSlice], current: Int?) -> ChartMotion.PieHover? {
        let center = CGPoint(x: plotRect.width * 0.5, y: plotRect.height * 0.5)
        let radius = min(plotRect.width, plotRect.height) / 2
        let local = CGPoint(x: point.x - plotRect.minX, y: point.y - plotRect.minY)
        let slice = ChartMath.hitTestPie(point: local, center: center, radius: radius, slices: slices)
        return slice == current ? nil : ChartMotion.PieHover(sliceCount: slices.count, slice: slice)
    }

    static func shouldTick(animated: Bool, reduceMotion: @autoclosure () -> Bool) -> Bool {
        animated && !reduceMotion()
    }
}

enum ChartHoverClearPolicy {
    static func redrawPlot(_ type: ChartType) -> Bool {
        type == .bars || type == .stackedBars || type == .pie
    }
}

enum ChartMotionTickPolicy {
    case settle, startTicking, snap

    static func sync(animate: Bool, hasRenderedOnce: Bool, isMoving: @autoclosure () -> Bool) -> Self {
        if !animate || !hasRenderedOnce { return .settle }
        return isMoving() ? .startTicking : .snap
    }

    static func step(_ motion: inout ChartMotion, elapsed: Double, toward targetRange: ClosedRange<Double>,
                     pie: ChartMotion.PieHover?) -> Bool {
        motion.advance(by: elapsed, toward: targetRange, pie: pie)
        return !motion.isMoving(toward: targetRange, pie: pie)
    }
}
