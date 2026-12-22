import Foundation
import LoomCore

struct ChartShape {
    let series: Int
    var points: [CGPoint] = []
    var bars: [(index: Int, rect: CGRect)] = []
}

struct ChartPlane {
    let data: ChartData
    let type: ChartType
    let size: CGSize
    let range: ClosedRange<Double>
    let left: ClosedRange<Double>
    let right: ClosedRange<Double>?
    let mask: [Bool]
    let isPreview: Bool
    let low: Double
    let high: Double

    init(_ data: ChartData, _ type: ChartType, size: CGSize, range: ClosedRange<Double>, left: ClosedRange<Double>, right: ClosedRange<Double>?, mask: [Bool], isPreview: Bool = false) {
        (self.data, self.type, self.size, self.range, self.left, self.right, self.mask, self.isPreview) = (data, type, size, range, left, right, mask, isPreview)
        let start = data.xMin - Self.leading(data, type), span = max(1e-9, data.xMax - start)
        low = start + range.lowerBound * span
        high = start + range.upperBound * span
    }

    static func leading(_ data: ChartData, _ type: ChartType) -> Double { type.usesTrailingBuckets ? data.stepInterval : 0 }

    func x(_ value: Double) -> CGFloat { CGFloat((value - low) / max(1e-9, high - low)) * size.width }

    func y(_ value: Double, _ range: ClosedRange<Double>) -> CGFloat {
        size.height - CGFloat((value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound)) * size.height
    }

    func axis(_ series: Int) -> ClosedRange<Double> { series == 1 ? right ?? left : left }

    func shapes() -> [ChartShape] {
        let window = ChartMath.visibleIndexWindow(x: data.x, range: range, leadingInterval: Self.leading(data, type))
        let columns = max(1, Int((size.width * 2).rounded(.up)))
        let shown = data.series.indices.filter { mask[$0] }
        switch type {
        case .line, .area, .step: return shown.compactMap { line($0, window, columns) }
        case .stackedArea, .percent: return bands(shown, window, columns)
        case .bars, .stackedBars: return bars(shown, window, columns)
        case .pie: return []
        }
    }

    private func line(_ index: Int, _ window: Range<Int>, _ columns: Int) -> ChartShape? {
        let values = data.series[index].values, axis = axis(index)
        var samples: [Int] = []
        ChartMath.pixelColumnSamples(x: data.x, y: values, window: window, lowerX: low, upperX: high, columns: columns, into: &samples)
        var shape = ChartShape(series: index)
        var previous = samples.first.map { data.x[$0] - data.stepInterval } ?? 0
        for sample in samples {
            let y = y(values[sample], axis)
            if type == .step { shape.points.append(CGPoint(x: x(previous), y: y)) }
            previous = data.x[sample]
            shape.points.append(CGPoint(x: x(previous), y: y))
        }
        return shape.points.count > 1 ? shape : nil
    }

    private func bands(_ shown: [Int], _ window: Range<Int>, _ columns: Int) -> [ChartShape] {
        let (xs, bands) = ChartMath.decimateStacked(x: data.x, series: data.series, weights: weights, window: window, maxBuckets: columns, normalized: type == .percent)
        guard xs.count > 1 else { return [] }
        func edge(_ index: Int) -> [CGPoint] { xs.indices.map { CGPoint(x: x(xs[$0]), y: y(index < 0 ? 0 : bands[index][$0], left)) } }
        return shown.map { ChartShape(series: $0, points: edge($0) + edge($0 - 1).reversed()) }
    }

    private func bars(_ shown: [Int], _ window: Range<Int>, _ columns: Int) -> [ChartShape] {
        var shapes = shown.map { ChartShape(series: $0) }
        let stacked = type == .stackedBars || isPreview
        for bucket in ChartMath.decimateBars(x: data.x, series: data.series, weights: weights, window: window, maxBuckets: columns, stepInterval: data.stepInterval) {
            let start = x(bucket.x - bucket.width), width = max(1, x(bucket.x) - start)
            let gap: CGFloat = width > 4 ? 1 : 0
            let bar = max(1, (width - gap * CGFloat(shown.count + 1)) / CGFloat(max(1, shown.count)))
            var sum = 0.0
            for (slot, index) in shown.enumerated() where bucket.values[index] > 0 {
                let bottom = stacked ? y(sum, left) : size.height
                sum = stacked ? sum + bucket.values[index] : bucket.values[index]
                let top = y(sum, left)
                shapes[slot].bars.append((bucket.index, CGRect(x: stacked ? start : start + gap + CGFloat(slot) * (bar + gap), y: top,
                                                               width: stacked ? width + 0.35 : bar, height: max(0.5, bottom - top))))
            }
        }
        return shapes
    }

    private var weights: [Double] { mask.map { $0 ? 1 : 0 } }
}

struct ChartPlot {
    struct Key: Equatable {
        let size: CGSize
        let range: ClosedRange<Double>
        let mask: [Bool]
        let options: ChartOptions
    }

    let area: CGRect
    let plane: ChartPlane
    let shapes: [ChartShape]
    var slices: [ChartPieSlice] = []
    var leftTicks: [ChartYTick] = []
    var rightTicks: [ChartYTick] = []
    var xTicks: [ChartXTick] = []
    let title: String

    init(_ state: ChartState, _ size: CGSize) {
        let options = state.options, data = state.data, type = state.shownType, range = state.range, mask = state.mask
        let top: CGFloat = options.header ? 40 : 12
        area = CGRect(x: 16, y: top, width: max(1, size.width - 32), height: max(1, size.height - top - 35))
        guard type != .pie else {
            let selected = state.zoom.map { ChartMath.pagedIndex(center: (range.lowerBound + range.upperBound) / 2, count: $0.count) }
            slices = ChartMath.pieSlices(data: state.zoom ?? data, visible: mask, range: range, selectedIndex: selected)
            plane = ChartPlane(data, type, size: area.size, range: range, left: 0...1, right: nil, mask: mask)
            shapes = []
            title = options.title.isEmpty ? selected.flatMap { index in state.zoom.map { ChartMath.formatDayTitle($0.x[index]) } } ?? Self.title(state) : options.title
            return
        }
        let window = ChartMath.verticalScaleWindow(x: data.x, range: range, leadingInterval: ChartPlane.leading(data, type))
        let limits = ChartMath.visibleYRange(data: data, type: type, visible: mask, window: window, dualAxis: options.dualAxis)
        var left = ChartMath.verticalScale(range: limits.left, plotHeight: area.height, percent: type == .percent), right: ChartVerticalScale?
        if let limit = limits.right {
            let both = ChartMath.alignedVerticalScales(left: left, right: ChartMath.verticalScale(range: limit, plotHeight: area.height),
                                                       leftVisible: mask.first ?? true, rightVisible: mask.dropFirst().first ?? true)
            left = both.left
            right = both.right
        }
        leftTicks = ChartMath.verticalTicks(scale: left, displayedRange: left.range, currency: options.currency)
        if !options.currency.isEmpty, options.rate > 0 {
            rightTicks = ChartMath.verticalTicks(scale: left, displayedRange: left.range, currency: options.currency, rate: options.rate)
        } else if let right {
            rightTicks = ChartMath.verticalTicks(scale: right, displayedRange: right.range)
        }
        xTicks = ChartMath.horizontalTicks(x: data.x, plotWidth: area.width, sideInset: area.minX, xFormat: options.xFormat, stepInterval: data.stepInterval, range: range, type: type)
        plane = ChartPlane(data, type, size: area.size, range: range, left: left.range, right: right?.range, mask: mask)
        shapes = data.isEmpty ? [] : plane.shapes()
        title = options.title.isEmpty ? Self.title(state) : options.title
    }

    private static func title(_ state: ChartState) -> String {
        ChartMath.formatRangeTitle(x: state.data.x, range: state.range, xFormat: state.options.xFormat, stepInterval: state.data.stepInterval, type: state.shownType, dualAxis: state.options.dualAxis)
    }

    func target(at p: CGPoint) -> Int? {
        let data = plane.data
        if plane.type == .pie {
            let center = CGPoint(x: area.width / 2, y: area.height / 2)
            return ChartMath.hitTestPie(point: CGPoint(x: p.x - area.minX, y: p.y - area.minY), center: center, radius: min(area.width, area.height) / 2, slices: slices)
        }
        guard !data.isEmpty, area.insetBy(dx: -8, dy: 0).contains(p) else { return nil }
        return ChartMath.hitTestCartesian(x: data.x, range: plane.range, normalizedX: Double((p.x - area.minX) / area.width), stepInterval: data.stepInterval,
                                          stepMidpointOffset: plane.type == .step && plane.right != nil, leadingInterval: ChartPlane.leading(data, plane.type))?.index
    }
}

final class ChartState {
    enum Drag {
        case lower(offset: Double)
        case upper(offset: Double)
        case pan(from: ClosedRange<Double>, anchor: Double)
    }

    private(set) var data = ChartData.empty
    private(set) var type = ChartType.line
    private(set) var options = ChartOptions()
    private(set) var range = 0.0...1.0
    private(set) var mask: [Bool] = []
    private(set) var zoom: ChartData?
    var zoomOut = CGRect.zero
    private let cache: ChartDataCache
    private var givenRange = Value.null
    private var givenSeries = Value.null
    private var pickedRange: ClosedRange<Double>?
    private var pickedSeries: [String]?
    private var overview: ClosedRange<Double>?
    private var zoomRange = 0.0...1.0
    private var drag: Drag?
    private var drawn: (key: ChartPlot.Key, plot: ChartPlot)?
    private var small: (plane: ChartPlane, shapes: [ChartShape])?

    init(_ e: Element) {
        cache = ChartDataCache(includeValues: e.kind != .chartLegend)
    }

    static func of(_ e: Element) -> ChartState {
        let state = e.renderObject as? ChartState ?? ChartState(e)
        e.renderObject = state
        state.sync(e)
        return state
    }

    static func neighbour(_ e: Element, _ kind: NodeKind) -> Element? {
        var parent = e.parent
        while let p = parent, p.kind.isTransparent { parent = p.parent }
        func find(_ e: Element) -> Element? { e.kind == kind ? e : e.kind.isTransparent ? e.children.lazy.compactMap(find).first : nil }
        return parent?.children.lazy.compactMap(find).first
    }

    var shownType: ChartType { zoom != nil ? .pie : options.style == .glassFill && type == .line ? .area : type }
    var isZoomed: Bool { options.zoomed || zoom != nil }

    func sync(_ e: Element) {
        let s = e.style
        let data = cache.resolve(x: e.kind == .chartLegend ? .null : s.axisX, series: s.series), type = ChartType.parse(s.chartType), options = ChartOptions.parse(s.chartOptions)
        let changed = data != self.data || type != self.type
        if changed {
            if data.series.map(\.id) != self.data.series.map(\.id) { pickedSeries = nil }
            zoom = nil
            drag = nil
            drawn = nil
            small = nil
        }
        if options.dualAxis != self.options.dualAxis { small = nil }
        if options.zoomed != self.options.zoomed {
            (pickedRange, overview) = options.zoomed ? (nil, pickedRange) : (overview, nil)
        } else if changed || s.chartRange != givenRange {
            pickedRange = nil
        }
        if s.chartVisible != givenSeries { pickedSeries = nil }
        (self.data, self.type, self.options, givenRange, givenSeries) = (data, type, options, s.chartRange, s.chartVisible)
        update()
    }

    private func update() {
        range = zoom != nil ? zoomRange : pickedRange ?? ChartRange.parse(givenRange, minRange: options.minRange)
        mask = ChartVisibility.parse(pickedSeries.map { .list($0.map { .string($0) }) } ?? givenSeries, series: data.series)
    }

    func select(_ range: ClosedRange<Double>) {
        if zoom != nil { zoomRange = range } else { pickedRange = range }
        update()
    }

    func select(_ series: [String]) {
        pickedSeries = series
        update()
    }

    func zoom(_ data: ChartData?, _ range: ClosedRange<Double> = 0...1) {
        zoom = data
        zoomRange = range
        drawn = nil
        small = nil
        update()
    }

    func plot(_ size: CGSize) -> ChartPlot {
        let key = ChartPlot.Key(size: size, range: range, mask: mask, options: options)
        if let drawn, drawn.key == key { return drawn.plot }
        let plot = ChartPlot(self, size)
        drawn = (key, plot)
        return plot
    }

    func previewPlane(_ data: ChartData, _ type: ChartType, _ size: CGSize) -> (plane: ChartPlane, shapes: [ChartShape]) {
        if let small, small.plane.size == size, small.plane.mask == mask { return small }
        let limits = ChartMath.visibleYRange(data: data, type: type, visible: mask, window: 0..<data.count, dualAxis: options.dualAxis)
        let plane = ChartPlane(data, type, size: size, range: 0...1, left: limits.left, right: limits.right, mask: mask, isPreview: true)
        let made = (plane, plane.shapes())
        small = made
        return made
    }

    func toggled(_ index: Int, alone: Bool) -> [String]? {
        guard mask.indices.contains(index) else { return nil }
        let only = mask[index] && mask.filter { $0 }.count == 1
        if only, !alone { return nil }
        let next = mask.indices.map { alone ? only || $0 == index : mask[$0] != ($0 == index) }
        return ChartVisibility.visibleIds(series: data.series, mask: next)
    }

    static func preview(_ size: CGSize) -> CGRect { CGRect(x: 16, y: 1, width: max(1, size.width - 32), height: max(1, size.height - 2)) }

    private func edges(_ area: CGRect) -> (low: CGFloat, high: CGFloat) {
        (area.minX + CGFloat(range.lowerBound) * area.width, area.minX + CGFloat(range.upperBound) * area.width)
    }

    private func grip(_ x: CGFloat, _ area: CGRect) -> (lower: Bool, upper: Bool) {
        guard zoom == nil, !options.paged else { return (false, false) }
        let edges = edges(area)
        return (abs(edges.low - x - 12.5) < 25, abs(edges.high - x + 12.5) < 25)
    }

    func cursor(at p: CGPoint, in size: CGSize) -> String {
        let area = Self.preview(size)
        guard area.contains(p) else { return "" }
        let grip = grip(p.x, area)
        return grip.lower || grip.upper ? "resizeHorizontal" : "pointer"
    }

    func press(at p: CGPoint, in size: CGSize, clicks: Int) -> ClosedRange<Double>? {
        let area = Self.preview(size), at = Double((p.x - area.minX) / area.width)
        drag = nil
        if clicks > 1, zoom == nil, !options.paged { return 0...1 }
        let grip = grip(p.x, area), edges = edges(area)
        if grip.upper {
            drag = .upper(offset: at - range.upperBound)
        } else if grip.lower {
            drag = .lower(offset: at - range.lowerBound)
        } else if p.x >= edges.low, p.x <= edges.high {
            drag = .pan(from: range, anchor: at)
        } else {
            let next = moved(range, to: at - (range.upperBound - range.lowerBound) / 2)
            drag = .pan(from: next, anchor: at)
            return next
        }
        return nil
    }

    func drag(to p: CGPoint, in size: CGSize) -> ClosedRange<Double>? {
        guard let drag else { return nil }
        let area = Self.preview(size), at = Double((p.x - area.minX) / area.width), least = max(0.01, options.minRange)
        let next: ClosedRange<Double>
        switch drag {
        case let .lower(offset): next = max(0, min(range.upperBound - least, at - offset))...range.upperBound
        case let .upper(offset): next = range.lowerBound...min(1, max(range.lowerBound + least, at - offset))
        case let .pan(from, anchor): next = moved(from, to: from.lowerBound + at - anchor)
        }
        return abs(next.lowerBound - range.lowerBound) > 1e-5 || abs(next.upperBound - range.upperBound) > 1e-5 ? next : nil
    }

    private func moved(_ range: ClosedRange<Double>, to start: Double) -> ClosedRange<Double> {
        let span = range.upperBound - range.lowerBound, low = max(0, min(1 - span, start))
        guard let zoom else { return low...(low + span) }
        return ChartMath.pagedRange(index: ChartMath.pagedIndex(center: low + span / 2, count: zoom.count), count: zoom.count)
    }
}

extension Typesetter {
    static let chip = Face(family: Palette.system, size: 14, weight: Palette.weight("medium"))

    func chips(_ titles: [String], width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        ChartLegendLayout.frames(width: width, titles: titles) { line($0, Self.chip, Ink(0, 0, 0)).size.width }
    }

    func measureChart(_ e: Element, width: CGFloat) -> CGSize? {
        if e.kind == .chartLegend { return CGSize(width: width, height: chips(ChartLegendLayout.titles(from: e.style.series), width: width).height) }
        guard e.style.chartOptions != .null else { return nil }
        let options = ChartOptions.parse(e.style.chartOptions)
        guard options.error.isEmpty, options.loading else { return nil }
        return CGSize(width: width, height: ChartLegendLayout.skeletonHeight(width: width, seriesCount: options.skeletonSeries) { line($0, Self.chip, Ink(0, 0, 0)).size.width })
    }
}
