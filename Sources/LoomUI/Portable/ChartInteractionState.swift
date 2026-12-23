import Foundation
import LoomCore

struct ChartInteractionState {
    private(set) var data = ChartData.empty
    private(set) var chartType = ChartType.line
    private(set) var options = ChartOptions()
    private(set) var visibleMask: [Bool] = []
    private(set) var pieZoom: ChartPieZoom?
    private(set) var pointer = ChartPointerState()
    private(set) var pieSlices: [ChartPieSlice] = []
    var motion = ChartMotion()
    private(set) var scaleHeight: CGFloat = 0
    private var hasRendered = false
    private var scales: ChartScales?
    private var leftTicks: [ChartYTick] = []
    private var rightTicks: [ChartYTick] = []
    private var selection = ChartRangeSelection()
    private var configuredRange = Value.null
    private var pickedSeries: [String]?

    var isZoomed: Bool { LoomChartLayerPlan.isEffectivelyZoomed(optionsZoomed: options.zoomed, hasPieZoom: pieZoom != nil) }
    var type: ChartType {
        LoomChartLayerPlan.effectiveType(hasPieZoom: pieZoom != nil, isGlassFill: options.style == .glassFill, chartType: chartType)
    }
    var range: ClosedRange<Double> { motion.range ?? targetRange }
    var viewport: ChartPlotViewport {
        ChartPlotViewport(range: range, left: motion.left, right: motion.right, leftTicks: leftTicks, rightTicks: rightTicks)
    }
    var targetRange: ClosedRange<Double> { pieZoom?.range ?? selection.range }
    var pieHover: ChartMotion.PieHover? {
        type == .pie ? ChartMotion.PieHover(sliceCount: pieSlices.count, slice: pointer.pieSlice) : nil
    }

    func animates(reduceMotion: @autoclosure () -> Bool) -> Bool {
        ChartInteractiveModel.animates(options, rendered: hasRendered, reduceMotion: reduceMotion())
    }

    mutating func prepare(data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                          reduceMotion: @autoclosure () -> Bool) -> ChartInteractiveModel {
        let change = ChartInteractiveModel(data: data, type: chartType, options: options, nextData: nextData, nextType: nextType,
                                           nextOptions: nextOptions, rendered: hasRendered, reduceMotion: reduceMotion(), overrideIDs: &pickedSeries)
        if change.changedData { pieZoom = nil }
        return change
    }

    mutating func configure(_ change: ChartInteractiveModel, data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                            range value: Value, visible: Value) {
        let previous = range
        configuredRange = value
        selection.configure(ChartRange.parse(value, minRange: nextOptions.minRange), zoomed: nextOptions.zoomed, changedData: change.changedData)
        data = nextData
        chartType = nextType
        options = nextOptions
        visibleMask = ChartInteractiveModel.visibility(visible, overrideIDs: pickedSeries, series: nextData.series)
        change.configureMotion(&motion, previous: previous, target: targetRange, pie: pieZoom != nil)
    }

    mutating func updateRange(_ value: Value, reduceMotion: @autoclosure () -> Bool) -> Bool? {
        let previous = range
        guard ChartInteractiveModel.updateRange(value, configured: &configuredRange, previous: previous, selection: &selection,
                                                options: options, pie: pieZoom != nil) else { return nil }
        let animate = animates(reduceMotion: reduceMotion())
        if animate { motion.startRange(from: previous) }
        return animate
    }

    mutating func select(_ range: ClosedRange<Double>, dragging: Bool, reduceMotion: @autoclosure () -> Bool) -> ChartInteractiveModel.RangeChange? {
        ChartInteractiveModel.applyInteractiveRange(range, target: targetRange, motion: &motion, pieZoom: &pieZoom, selection: &selection,
                                                    dragging: dragging, type: type, rendered: hasRendered, options: options, reduceMotion: reduceMotion())
    }

    mutating func pick(_ series: [String]) {
        visibleMask = ChartInteractiveModel.applyInteractiveVisible(series, overrideIDs: &pickedSeries, series: data.series)
    }

    mutating func openPie(_ zoom: ChartPieZoom) {
        motion.clearRange()
        pieZoom = zoom
        pointer.clear()
    }

    mutating func closePie() { pieZoom = nil }

    mutating func hover(at point: CGPoint?, plotRect: CGRect, presentedRange: ClosedRange<Double>?) -> ChartPointerState.HoverUpdate {
        let shown = range
        return pointer.move(at: point, plotRect: plotRect, type: type, data: data, options: options, pieSlices: pieSlices,
                            presentedRange: presentedRange, effectiveRange: shown)
    }

    mutating func clearHover() -> Bool { pointer.clear() }

    mutating func popSlice(_ hover: ChartMotion.PieHover, reduceMotion: @autoclosure () -> Bool) -> Bool {
        if ChartPieHoverPolicy.shouldTick(animated: options.animated, reduceMotion: reduceMotion()) { return true }
        motion.snapPie(to: hover)
        return false
    }

    mutating func aim(plotHeight: CGFloat, animate: Bool, syncWeights: Bool = true) -> Bool {
        if syncWeights { motion.aimWeights(visible: visibleMask) }
        scaleHeight = plotHeight
        let next = ChartScales(data: data, type: type, options: options, visible: visibleMask, weights: motion.targetWeights,
                               range: targetRange, plotHeight: plotHeight)
        if next != scales {
            scales = next
            leftTicks = next.leftTicks
            rightTicks = next.rightTicks
        }
        motion.aimScales(left: next.left.range, right: next.right?.range)
        switch ChartMotionTickPolicy.sync(animate: animate, hasRenderedOnce: hasRendered, isMoving: motion.isMoving(toward: targetRange, pie: pieHover)) {
        case .settle: motion.settle()
        case .startTicking: return true
        case .snap: motion.settle(pie: pieHover)
        }
        return false
    }

    mutating func cutPie() -> [ChartPieSlice] {
        pieSlices = ChartPiePlot.slices(data: data, zoom: pieZoom, visible: visibleMask, weights: motion.weights, range: range)
        motion.fitPie(to: ChartMotion.PieHover(sliceCount: pieSlices.count, slice: pointer.pieSlice))
        return pieSlices
    }

    mutating func dropPie() { pieSlices = [] }

    mutating func markRendered() { hasRendered = true }
}
