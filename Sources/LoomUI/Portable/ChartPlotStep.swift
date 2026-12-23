import Foundation
import LoomCore

enum ChartPlotStep {
    case keep
    case clear
    case pie
    case series(ChartPlotRequest)

    init(replacing key: inout ChartPlotKey?, data: ChartData, type: ChartType, options: ChartOptions, plotRect: CGRect, scale: CGFloat,
         viewport: ChartPlotViewport, motion: ChartMotion, hoveredIndex: Int?, themeIdentity: Int) {
        guard !data.isEmpty, plotRect.width > 1, plotRect.height > 1 else {
            key = nil
            self = .clear
            return
        }
        let next = ChartPlotKey(
            size: plotRect.size,
            scale: scale,
            type: type,
            dualAxis: options.dualAxis,
            style: options.style,
            range: viewport.range,
            left: viewport.left,
            right: viewport.right,
            weights: motion.weights,
            piePopStamp: ChartPlotKey.quantizedStamp(motion.piePop),
            hoveredIndex: hoveredIndex,
            themeIdentity: themeIdentity,
            dataCount: data.count,
            seriesCount: data.series.count
        )
        guard next != key else {
            self = .keep
            return
        }
        key = next
        if type == .pie {
            self = .pie
            return
        }
        let plan = ChartPlotPresentationPlan(
            data: data,
            type: type,
            size: plotRect.size,
            scale: scale,
            viewport: viewport,
            weights: motion.weights,
            hoveredIndex: hoveredIndex
        )
        self = .series(ChartPlotRequest(plan: plan, rect: plotRect, viewport: viewport))
    }
}
