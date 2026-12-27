import CLoomBridge
import Foundation
import LoomBridge
import LoomGeometry

public struct ChartPlotInput {
    public let data: ChartData
    public let type: ChartType
    public let size: CGSize
    public let scale: CGFloat
    public let range: ClosedRange<Double>
    public let left: ClosedRange<Double>
    public let right: ClosedRange<Double>?
    public let weights: [Double]
    public var hoveredIndex: Int? = nil
    public var preview = false

    public init(data: ChartData, type: ChartType, size: CGSize, scale: CGFloat, range: ClosedRange<Double>,
                 left: ClosedRange<Double>, right: ClosedRange<Double>?, weights: [Double],
                 hoveredIndex: Int? = nil, preview: Bool = false) {
        self.data = data
        self.type = type
        self.size = size
        self.scale = scale
        self.range = range
        self.left = left
        self.right = right
        self.weights = weights
        self.hoveredIndex = hoveredIndex
        self.preview = preview
    }

    public func highlighting(_ index: Int?) -> Self {
        var copy = self
        copy.hoveredIndex = index
        return copy
    }
}

public struct ChartSeriesPath<Path> {
    public let seriesIndex: Int
    public let path: Path
    public var stroke = false
    public var underlay: Path? = nil
    public var highlight: Path? = nil
}

public protocol ChartPathBuilder {
    associatedtype Path
    static func polyline(_ points: [CGPoint], closed: Bool) -> Path
    static func outline(_ line: Path, step: Bool) -> Path
    static func underlay(_ line: Path, end: CGPoint, start: CGPoint) -> Path?
    static func rectangles(_ rects: [CGRect]) -> Path
    static func rectangle(_ rect: CGRect) -> Path
}

public final class ChartPlotLayout<Builder: ChartPathBuilder> {
    public typealias ChartPlotPath = ChartSeriesPath<Builder.Path>

    public init() {}

    private static var maximumOutlinedSamples: Int { 128 }

    private struct BarKey: Equatable {
        let data: ChartData
        let type: ChartType
        let size: CGSize
        let columns: Int
        let range: ClosedRange<Double>
        let left: ClosedRange<Double>
        let weights: [Double]
    }

    private struct BarPlot {
        let key: BarKey
        let paths: [ChartPlotPath]
        let slots: [ChartMath.BarSlot]
        let active: [Int]
    }

    private var sampleIndices: [Int] = []
    private var columnRuns: [Range<Int>] = []
    private var barPlot: BarPlot?
    private var stack: [LoomChartPoint] = []
    private lazy var kept = try? LoomBridgeObject(loom_charts_layout())

    public func makePaths(_ input: ChartPlotInput) -> [ChartPlotPath] {
        let size = input.size
        var paths: [ChartPlotPath] = []
        if !input.type.isBar {
            barPlot = nil
            paths.reserveCapacity(input.data.series.count)
        }
        let data = input.data
        let leading = data.leadingInterval(for: input.type)
        let xStart = data.plotXMin(for: input.type)
        let span = max(1e-9, data.xMax - xStart)
        let lo = xStart + input.range.lowerBound * span
        let hi = xStart + input.range.upperBound * span
        let xScale = size.width / max(1e-9, hi - lo)
        let window = ChartMath.visibleIndexWindow(x: data.x, range: input.range, leadingInterval: leading)
        let columns = max(1, Int(ceil(size.width * input.scale)))

        func map(_ range: ClosedRange<Double>) -> ChartPlotMap { ChartPlotMap(size: size, range: range, left: lo, xScale: xScale) }

        switch input.type {
        case .line, .area, .step:
            let step = input.type == .step
            let stroke = input.preview || window.count > min(columns, Self.maximumOutlinedSamples)
            if window.count > columns {
                ChartMath.pixelColumnRuns(x: data.x, window: window, lowerX: lo, upperX: hi, columns: columns, into: &columnRuns)
            }
            for (index, series) in data.series.enumerated() where input.weights[index] > 0.005 {
                let map = map(index == 1 ? input.right ?? input.left : input.left), interval = step ? data.stepInterval : nil
                let points: [CGPoint]
                if window.count <= columns, series.values.count >= window.upperBound {
                    points = map.points(window, x: data.x, y: series.values, stepInterval: interval)
                } else {
                    if !columnRuns.isEmpty, series.values.count >= window.upperBound {
                        ChartMath.pixelColumnSamples(y: series.values, runs: columnRuns, preserveColumnEndpoints: step, into: &sampleIndices)
                    } else {
                        ChartMath.pixelColumnSamples(x: data.x, y: series.values, window: window, lowerX: lo, upperX: hi, columns: columns,
                                                     preserveColumnEndpoints: step, into: &sampleIndices)
                    }
                    points = map.points(sampleIndices, x: data.x, y: series.values, stepInterval: interval)
                }
                guard let first = points.first, let last = points.last, points.count > 1 else { continue }
                let line = Builder.polyline(points, closed: false)
                let path = stroke ? line : Builder.outline(line, step: step)
                var underlay: Builder.Path?
                if input.type == .area && !input.preview {
                    underlay = Builder.underlay(line, end: CGPoint(x: last.x, y: size.height),
                                                start: CGPoint(x: first.x, y: size.height))
                }
                paths.append(ChartPlotPath(seriesIndex: index, path: path, stroke: stroke, underlay: underlay))
            }

        case .stackedArea, .percent:
            return makeStackPaths(input, columns: min(window.count, max(16, columns)))

        case .bars, .stackedBars:
            return makeBarPaths(input, window: window, columns: columns, map: map(input.left))

        case .pie:
            break
        }
        return paths
    }

    private func makeStackPaths(_ input: ChartPlotInput, columns: Int) -> [ChartPlotPath] {
        let length = input.data.series.count * (1 + 2 * columns), weights = input.weights
        if stack.count < length { stack = [LoomChartPoint](repeating: LoomChartPoint(), count: length) }
        let frame = LoomChartFrame(width: input.size.width, height: input.size.height, scale: input.scale, lower: input.range.lowerBound,
                                   upper: input.range.upperBound, bottom: input.left.lowerBound, top: input.left.upperBound)
        guard let kept, input.data.kept.fill(&stack, { loom_charts_stack(kept.id, $0, input.type == .percent, frame, weights, weights.count, &$1, length) }) else { return [] }
        var paths: [ChartPlotPath] = []
        var at = 0
        while at < length, stack[at].y > 0 {
            let first = at + 1, end = first + Int(stack[at].y)
            paths.append(ChartPlotPath(seriesIndex: Int(stack[at].x), path: Builder.polyline(Self.points(stack[first..<end]), closed: true)))
            at = end
        }
        return paths
    }

    @inline(never)
    private static func points(_ stack: ArraySlice<LoomChartPoint>) -> [CGPoint] {
        var points = [CGPoint](repeating: .zero, count: stack.count)
        var place = 0
        for point in stack {
            points[place] = CGPoint(x: point.x, y: point.y)
            place &+= 1
        }
        return points
    }

    private func makeBarPaths(_ input: ChartPlotInput, window: Range<Int>, columns: Int, map: ChartPlotMap) -> [ChartPlotPath] {
        let data = input.data
        let key = BarKey(data: data, type: input.type, size: input.size, columns: columns, range: input.range,
                         left: input.left, weights: input.weights)
        let plot: BarPlot
        if !input.preview, let barPlot, barPlot.key == key {
            plot = barPlot
        } else {
            plot = buildBarPlot(input, key: key, window: window, map: map)
            if !input.preview { barPlot = plot }
        }
        var paths = plot.paths
        guard let index = input.hoveredIndex, data.x.indices.contains(index),
              let slot = Self.barSlot(holding: data.x[index], at: index, in: plot.slots) else { return paths }
        for (path, rects) in map.barRects(input, slots: [slot], active: plot.active).enumerated() {
            if let rect = rects.first { paths[path].highlight = Builder.rectangle(rect) }
        }
        return paths
    }

    private func buildBarPlot(_ input: ChartPlotInput, key: BarKey, window: Range<Int>, map: ChartPlotMap) -> BarPlot {
        let data = input.data
        let slots = ChartMath.barSlots(x: data.x, series: data.series, weights: input.weights, window: window, maxBuckets: key.columns, stepInterval: data.stepInterval)
        let active = data.series.indices.filter { input.weights[$0] > 0.005 }
        let paths = zip(active, map.barRects(input, slots: slots, active: active)).map { ChartPlotPath(seriesIndex: $0, path: Builder.rectangles($1)) }
        return BarPlot(key: key, paths: paths, slots: !input.preview || input.hoveredIndex != nil ? slots : [], active: active)
    }

    private static func barSlot(holding x: Double, at index: Int, in slots: [ChartMath.BarSlot]) -> ChartMath.BarSlot? {
        let lower = slots.prefixEnd { $0.x < x }
        guard lower < slots.count else { return nil }
        let slot = slots[lower]
        return slot.index == index || x > slot.x - slot.width ? slot : nil
    }
}

struct ChartPlotMap {
    let height, bottom, yScale, left, xScale: Double

    init(size: CGSize, range: ClosedRange<Double>, left: Double, xScale: Double) {
        height = size.height
        bottom = range.lowerBound
        yScale = size.height / max(1e-9, range.upperBound - range.lowerBound)
        self.left = left
        self.xScale = xScale
    }

    @inline(__always)
    func x(_ x: Double) -> Double { (x - left) * xScale }

    @inline(__always)
    func y(_ y: Double) -> Double { height - (y - bottom) * yScale }

    @inline(never)
    func points(_ samples: some Collection<Int>, x xs: [Double], y ys: [Double], stepInterval: Double?) -> [CGPoint] {
        guard let first = samples.first else { return [] }
        var place = 0
        guard let stepInterval else {
            var points = [CGPoint](repeating: .zero, count: samples.count)
            for sample in samples {
                points[place] = CGPoint(x: x(xs[sample]), y: y(ys[sample]))
                place &+= 1
            }
            return points
        }
        var points = [CGPoint](repeating: .zero, count: samples.count * 2)
        var previous = x(xs[first] - stepInterval)
        for sample in samples {
            let x = x(xs[sample]), y = y(ys[sample])
            points[place] = CGPoint(x: previous, y: y)
            points[place &+ 1] = CGPoint(x: x, y: y)
            previous = x
            place &+= 2
        }
        return points
    }

    func barRects(_ input: ChartPlotInput, slots: [ChartMath.BarSlot], active: [Int]) -> [[CGRect]] {
        let stacked = input.type == .stackedBars, extra = input.preview ? 0.3 : 0.35, count = Double(active.count)
        let spans = slots.map { slot -> (left: Double, width: Double) in
            let left = x(slot.x - slot.width)
            return (left, max(1, x(slot.x) - left))
        }
        var tops = [(sum: Double, y: Double)](repeating: (0, y(0)), count: stacked ? slots.count : 0)
        return active.enumerated().map { order, index in
            let values = input.data.series[index].values, weight = input.weights[index]
            var rects: [CGRect] = []
            rects.reserveCapacity(slots.count)
            for i in 0..<slots.count {
                let value = max(0, values[slots[i].index]) * weight
                guard value > 0 else { continue }
                let (left, width) = spans[i]
                if stacked {
                    let (sum, bottom) = tops[i], top = y(sum + value)
                    tops[i] = (sum + value, top)
                    rects.append(CGRect(x: left, y: top, width: width + extra, height: max(0.5, bottom - top)))
                } else {
                    let gap: Double = width > 4 ? 1 : 0
                    let barWidth = max(1, (width - gap * (count + 1)) / max(1, count))
                    let top = y(value)
                    rects.append(CGRect(x: left + gap + Double(order) * (barWidth + gap), y: top, width: barWidth, height: max(0.5, height - top)))
                }
            }
            return rects
        }
    }
}
