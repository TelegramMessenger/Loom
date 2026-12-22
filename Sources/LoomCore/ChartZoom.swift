import Foundation

extension ChartData {
    public enum ZoomAction: Equatable {
        case none
        case zoom(x: Double, index: Int)
        case pie(data: ChartData, range: ClosedRange<Double>)
    }

    public func zoomAction(at index: Int?, type: ChartType, options: ChartOptions) -> ZoomAction {
        guard type != .pie, !isEmpty, let index, x.indices.contains(index) else { return .none }
        if type == .percent, options.zoomToPie {
            let window = ChartMath.pieZoomWindow(around: index, count: count)
            guard series.allSatisfy({ $0.values.count >= window.upperBound }) else { return .none }
            let detail = ChartData(x: Array(x[window]), series: series.map {
                ChartSeries(id: $0.id, name: $0.name, color: $0.color, darkColor: $0.darkColor, values: Array($0.values[window]))
            })
            let range = ChartMath.pagedRange(index: index - window.lowerBound, count: detail.count)
            return .pie(data: detail, range: range)
        }
        guard options.zoomable, !options.zoomed else { return .none }
        return .zoom(x: x[index], index: index)
    }
}
