import Foundation

enum Plain: ChartPathBuilder {
    enum Path {
        case line([CGPoint], closed: Bool)
        case outline([CGPoint], step: Bool)
        case rects([CGRect])
    }

    static func polyline(_ points: [CGPoint], closed: Bool) -> Path { .line(points, closed: closed) }
    static func outline(_ line: Path, step: Bool) -> Path {
        guard case let .line(points, _) = line else { return line }
        return .outline(points, step: step)
    }
    static func underlay(_ line: Path, end: CGPoint, start: CGPoint) -> Path? { .line([end, start], closed: true) }
    static func rectangles(_ rects: [CGRect]) -> Path { .rects(rects) }
    static func rectangle(_ rect: CGRect) -> Path { .rects([rect]) }
}

struct Noise {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / 9007199254740992
    }
}

func benchArrays(points: Int, series: Int) -> (x: [Double], values: [[Double]]) {
    var noise = Noise(state: 7)
    let x = (0..<points).map { 1_700_000_000 + Double($0) * 60 }
    let values = (0..<series).map { index -> [Double] in
        var value = 500.0 * Double(index + 1)
        return (0..<points).map { _ in
            value += (noise.next() - 0.5) * 20
            return value
        }
    }
    return (x, values)
}

func bench(_ arguments: [String]) {
    let kind = arguments[0], points = Int(arguments[1])!, count = Int(arguments[2])!, frames = Int(arguments[3])!
    let arrays = benchArrays(points: points, series: count)
    func make() -> ChartData {
        ChartData(x: arrays.x, series: arrays.values.enumerated().map { ChartSeries(id: "\($0)", name: "\($0)", color: nil, darkColor: nil, values: $1) })
    }
    let data = make()
    let layout = ChartPlotLayout<Plain>(), weights = [Double](repeating: 1, count: count), visible = [Bool](repeating: true, count: count)
    var times: [Double] = [], sum = 0.0
    for frame in 0..<frames {
        let lower = Double(frame) / Double(frames) * 0.5
        let began = DispatchTime.now().uptimeNanoseconds
        switch kind {
        case "none":
            break
        case "data":
            sum += make().series.reduce(0) { $0 + ($1.minMax(in: (points - 1) / 64 * 64..<points)?.max ?? 0) }
        case "pie":
            sum += ChartMath.pieSlices(data: data, visible: visible, range: lower...(lower + 0.5)).reduce(0) { $0 + $1.sum }
        case "tooltip":
            let tip = ChartTooltip(data: data, type: .percent, options: ChartOptions(), visible: visible, zoomed: false, index: points * frame / frames)
            sum += Double(tip!.rows.reduce(0) { $0 + $1.value.utf8.count })
        default:
            let type = ChartType(rawValue: kind)!
            let range = lower...(lower + 0.5)
            let window = ChartMath.verticalScaleWindow(x: data.x, range: range, leadingInterval: data.leadingInterval(for: type))
            let limits = ChartMath.visibleYRange(data: data, type: type, visible: visible, weights: weights, window: window, dualAxis: false)
            let scale = ChartMath.verticalScale(range: limits.left, plotHeight: 400, percent: type == .percent)
            let paths = layout.makePaths(ChartPlotInput(data: data, type: type, size: CGSize(width: 1200, height: 400), scale: 2, range: range,
                                                        left: scale.range, right: nil, weights: weights))
            for path in paths {
                switch path.path {
                case let .line(points, _), let .outline(points, _): sum += points[points.count / 2].y
                case let .rects(rects): sum += rects.isEmpty ? 0 : rects[rects.count / 2].minY
                }
            }
        }
        times.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
    }
    times.sort()
    print(String(format: "%@ points %d series %d frames %d typical %.4f ms worst %.4f ms check %016llx", kind as NSString, points, count, frames,
                 times[times.count / 2], times.last!, sum.bitPattern))
}
