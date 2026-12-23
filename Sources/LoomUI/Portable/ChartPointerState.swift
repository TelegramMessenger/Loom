import Foundation
import LoomCore

struct ChartPointerState {
    enum HoverUpdate: Equatable {
        case unchanged
        case cleared
        case cartesian(redrawsBars: Bool)
        case pie(ChartMotion.PieHover)
    }

    private(set) var index: Int?
    private(set) var pieSlice: Int?

    @discardableResult
    mutating func clear() -> Bool {
        let hadHover = index != nil || pieSlice != nil
        index = nil
        pieSlice = nil
        return hadHover
    }

    mutating func move(at point: CGPoint?, plotRect: CGRect, type: ChartType, data: ChartData, options: ChartOptions,
                       pieSlices: [ChartPieSlice], presentedRange: ClosedRange<Double>?,
                       effectiveRange: @autoclosure () -> ClosedRange<Double>) -> HoverUpdate {
        guard let point, ChartHoverState.canHover(options: options, data: data) else {
            return clear() ? .cleared : .unchanged
        }
        if type == .pie {
            guard let hover = ChartPieHoverPolicy.change(at: point, plotRect: plotRect, slices: pieSlices, current: pieSlice) else {
                return .unchanged
            }
            pieSlice = hover.slice
            index = nil
            return .pie(hover)
        }
        guard let hit = ChartHoverState.cartesian(at: point, plotRect: plotRect, type: type) else {
            return clear() ? .cleared : .unchanged
        }
        let displayed = hit.redrawsBars ? nil : presentedRange
        let next = hit.index(data: data, range: displayed ?? effectiveRange(),
                             stepMidpointOffset: hit.redrawsBars || type == .step && options.dualAxis,
                             leadingInterval: type.usesTrailingBuckets ? data.stepInterval : 0)
        guard next != index else { return .unchanged }
        index = next
        pieSlice = nil
        return .cartesian(redrawsBars: hit.redrawsBars)
    }

    static func click(at point: CGPoint, zoomOutButton: CGRect, options: ChartOptions, showsPie: Bool,
                      tooltipFrame: @autoclosure () -> CGRect?, data: ChartData, type: ChartType,
                      hoverIndex: (_ refreshHover: Bool) -> Int?) -> ChartClick {
        guard ChartHoverState.canHover(options: options, data: data) else { return .none }
        let buttonAction = ChartClick.onZoomOutButton(at: point, button: zoomOutButton, options: options, showsPie: showsPie)
        guard buttonAction == .none else { return buttonAction }
        let overTooltip = tooltipFrame()?.contains(point) ?? false
        return ChartClick.onPlot(index: hoverIndex(!overTooltip), data: data, type: type, options: options)
    }
}
