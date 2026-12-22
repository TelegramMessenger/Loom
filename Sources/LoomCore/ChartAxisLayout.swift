import Foundation
import LoomGeometry

public enum ChartAxisLayout {
    public struct GridFrames: Equatable {
        public let lines: [CGRect]
        public let baseline: CGRect

        public init(lines: [CGRect], baseline: CGRect) {
            self.lines = lines
            self.baseline = baseline
        }
    }

    public static func usesBarGrid(type: ChartType, dualAxis: Bool) -> Bool {
        type == .bars || type == .stackedBars || type == .percent || (type == .step && !dualAxis)
    }

    public static func activeGridTicks(
        leftTicks: [ChartYTick],
        leftRange: ClosedRange<Double>,
        rightTicks: [ChartYTick],
        rightRange: ClosedRange<Double>?,
        dualAxis: Bool,
        leftVisible: Bool
    ) -> (ticks: [ChartYTick], range: ClosedRange<Double>) {
        if dualAxis && !leftVisible {
            return (rightTicks, rightRange ?? leftRange)
        }
        return (leftTicks, leftRange)
    }

    public static func gridFrames(
        ticks: [ChartYTick],
        range: ClosedRange<Double>,
        plotRect: CGRect,
        scale: CGFloat
    ) -> GridFrames {
        let pixel = 1 / scale
        let span = max(1e-9, range.upperBound - range.lowerBound)
        var lines: [CGRect] = []
        lines.reserveCapacity(ticks.count)
        for tick in ticks {
            let y = ceil((plotRect.maxY - CGFloat((tick.value - range.lowerBound) / span) * plotRect.height) * scale) / scale
            guard y < plotRect.maxY - 2, y >= plotRect.minY - pixel else { continue }
            lines.append(CGRect(x: plotRect.minX, y: y - pixel / 2, width: plotRect.width, height: pixel))
        }
        let baseline = CGRect(x: plotRect.minX, y: plotRect.maxY - pixel / 2, width: plotRect.width, height: pixel)
        return GridFrames(lines: lines, baseline: baseline)
    }

    public static func yTickLabelFrame(
        value: Double,
        range: ClosedRange<Double>,
        plotRect: CGRect,
        labelSize: CGSize,
        rightAligned: Bool
    ) -> CGRect? {
        let span = max(1e-9, range.upperBound - range.lowerBound)
        let y = plotRect.maxY - CGFloat((value - range.lowerBound) / span) * plotRect.height
        guard y >= plotRect.minY, y <= plotRect.maxY else { return nil }
        let x = rightAligned ? plotRect.maxX - labelSize.width : plotRect.minX
        return CGRect(x: x, y: y - 19, width: labelSize.width, height: labelSize.height)
    }

    public static func xTickLabelFrame(
        value: Double,
        plotXMin: Double,
        xMax: Double,
        visibleRange: ClosedRange<Double>,
        plotRect: CGRect,
        labelSize: CGSize
    ) -> CGRect {
        let span = max(1e-9, xMax - plotXMin)
        let visLo = plotXMin + visibleRange.lowerBound * span
        let visHi = plotXMin + visibleRange.upperBound * span
        let visSpan = max(1e-9, visHi - visLo)
        let cx = plotRect.minX + CGFloat((value - visLo) / visSpan) * plotRect.width
        return CGRect(x: cx - labelSize.width + 1, y: plotRect.maxY + 6, width: labelSize.width, height: labelSize.height)
    }
}
