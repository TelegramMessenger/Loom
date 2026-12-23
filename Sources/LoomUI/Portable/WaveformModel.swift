import Foundation
import LoomCore

struct WaveformMetrics: Equatable {
    var bar: CGFloat = 2
    var gap: CGFloat = 1
    var minHeight: CGFloat = 2
    var maxHeight: CGFloat = 11
    var radius: CGFloat = 1
    var alignsToBottom = false

    init() {}

    init(_ v: Value) {
        guard case let .record(r) = v else { return }
        if let x = r["width"]?.asDouble { bar = max(0.5, CGFloat(x)) }
        if let x = r["gap"]?.asDouble { gap = max(0, CGFloat(x)) }
        if let x = r["min"]?.asDouble { minHeight = max(0, CGFloat(x)) }
        if let x = r["max"]?.asDouble { maxHeight = max(0, CGFloat(x)) }
        if let x = r["radius"]?.asDouble { radius = max(0, CGFloat(x)) }
        alignsToBottom = r["alignment"]?.asString == "bottom"
    }
}

enum WaveformProgress {
    static func trim(min lower: Double, max upper: Double) -> Range<CGFloat> {
        let from = CGFloat(lower)
        if upper > lower { return from ..< CGFloat(upper) }
        return lower == 0 && upper == 0 ? 0 ..< .greatestFiniteMagnitude : from ..< from
    }

    static func playedWidth(progress: CGFloat, trim: Range<CGFloat>) -> CGFloat {
        max(0, min(progress, trim.upperBound) - trim.lowerBound)
    }
}

struct WaveformBar: Equatable {
    let rect: CGRect
    let radius: CGFloat
    let inside: Bool
}

enum WaveformBars {
    static func layout(peaks: [CGFloat], metrics m: WaveformMetrics, height: CGFloat, width: CGFloat, trim: Range<CGFloat>) -> [WaveformBar] {
        let step = m.bar + m.gap
        guard step > 0, width > 0 else { return [] }
        let count = min(peaks.count, Int(floor((width + m.gap) / step)))
        return (0 ..< max(0, count)).map { i in
            let x = CGFloat(i) * step
            let h = min(m.maxHeight, max(m.minHeight, peaks[i] * m.maxHeight))
            let radius = min(m.radius, m.bar / 2, h / 2)
            let y = m.alignsToBottom ? height - h : (height - h) / 2
            let rect = CGRect(x: x, y: y, width: m.bar, height: h)
            return WaveformBar(rect: rect, radius: radius, inside: trim.contains(x + m.bar / 2))
        }
    }
}
