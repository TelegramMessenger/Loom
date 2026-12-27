import Foundation

public struct ChartPreviewState {
    public private(set) var data: ChartData = .empty
    public private(set) var chartType: ChartType = .line
    public private(set) var options = ChartOptions()
    public var range: ClosedRange<Double> { pieZoom?.range ?? selection.range }
    public private(set) var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    private var configuredVisible: Value = .null
    private var pieZoom: ChartPieZoom?
    public var pieData: ChartData? { pieZoom?.data }
    private var drag: ChartPreviewInteraction.Drag?
    public var isPieZoomed: Bool { pieZoom != nil }
    public var isPaged: Bool { isPieZoomed || options.paged }

    public init() {}

    public func matches(data: ChartData, type: ChartType, options: ChartOptions, range: Value, visible: Value) -> Bool {
        data == self.data && type == chartType && options == self.options && range == configuredRange && visible == configuredVisible
    }

    public mutating func configure(data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                            range value: Value, visible: Value) -> Bool {
        let changedData = nextData != data || nextType != chartType
        if changedData {
            pieZoom = nil
            drag = nil
            ChartInteractiveModel.resetPick(&interactiveVisibleOverride, from: data.series, to: nextData.series)
        }
        self.data = nextData
        self.chartType = nextType
        self.options = nextOptions
        configuredRange = value
        configuredVisible = visible
        selection.configure(ChartRange.parse(configuredRange, minRange: options.minRange), zoomed: options.zoomed, changedData: changedData)
        visibleMask = ChartInteractiveModel.visibility(visible, overrideIDs: interactiveVisibleOverride, series: nextData.series)
        return changedData
    }

    public mutating func updateRange(_ value: Value) -> Bool {
        ChartInteractiveModel.updateRange(value, configured: &configuredRange, previous: range, selection: &selection,
                                          options: options, pie: isPieZoomed)
    }

    public mutating func applyInteractiveVisible(_ ids: [String]) {
        visibleMask = ChartInteractiveModel.applyInteractiveVisible(ids, overrideIDs: &interactiveVisibleOverride, series: data.series)
    }

    public mutating func showPie(_ zoom: ChartPieZoom?) {
        pieZoom = zoom
    }

    public mutating func setInteractiveRange(_ range: ClosedRange<Double>) {
        if isPieZoomed { pieZoom?.range = range } else { selection.select(range) }
    }

    public mutating func selectAdjacentPage(_ offset: Int) -> ClosedRange<Double>? {
        guard let pieData, let next = ChartPreviewInteraction.adjacentPage(of: range, offset: offset, count: pieData.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    public mutating func take(_ step: ChartAccessibility.Step) -> ClosedRange<Double>? {
        switch step {
        case let .page(offset):
            return selectAdjacentPage(offset)
        case let .period(period):
            let next = period.range(from: range, minRange: options.minRange)
            setInteractiveRange(next)
            return next
        case .series:
            return nil
        }
    }

    public mutating func beginDrag(at x: CGFloat, in area: CGRect, clicks: Int) -> ClosedRange<Double>? {
        guard let start = ChartPreviewInteraction.begin(at: x, in: area, range: range, clicks: clicks, paged: isPaged, pageCount: pieData?.count) else { return nil }
        drag = start.drag
        if let next = start.range { setInteractiveRange(next) }
        return start.range
    }

    public mutating func continueDrag(to x: CGFloat, in area: CGRect) -> ClosedRange<Double>? {
        guard let drag, let next = ChartPreviewInteraction.continueDrag(drag, to: x, in: area, range: range, minRange: options.minRange, pageCount: pieData?.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    public mutating func endDrag() { drag = nil }

    public func plotStep<Space: Equatable>(replacing key: inout ChartPreviewPlotKey<Space>?, size: CGSize, scale: CGFloat, space: Space,
                                          themeIdentity: Int) -> ChartPreviewPlotStep {
        ChartPreviewPlotStep(replacing: &key, data: pieData ?? data, type: chartType, options: options, visibleMask: visibleMask,
                             isPieZoomed: isPieZoomed, size: size, scale: scale, space: space, themeIdentity: themeIdentity)
    }

    public func cursor(at point: CGPoint, in area: CGRect) -> String? {
        guard area.contains(point) else { return nil }
        return ChartPreviewInteraction.hit(at: point.x, in: area, range: range, paged: isPaged).cursor
    }
}
