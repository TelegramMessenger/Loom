import Foundation
import LoomCore
import LoomGeometry

struct LoomLinearOptions: Equatable {
    enum Align { case bottom, center, top }

    var align: Align = .bottom
    var round = false
    var radius: CGFloat?
    var minimum = false
    var fetching: CGFloat = 0
    var fetchingColor: Value = .null
    var ranges: [Range<CGFloat>] = []
    var preview: CGFloat?
    var previewColor: Value = .null
    var scrubber = ""
    var live = true
    var scrubUsesControlWidth = false

    struct Playback: Equatable {
        var duration: Double
        var begin: Double?
        var offset: Double
        var speed: Float
        var seek: Int?
    }

    init(_ v: Value) {
        guard case let .record(r) = v else { return }
        for (k, value) in r {
            switch k {
            case "align":
                switch value.text {
                case "center": align = .center
                case "top": align = .top
                default: align = .bottom
                }
            case "round": round = value.isTruthy
            case "radius": radius = value.asDouble.map { CGFloat($0) }
            case "minimum": minimum = value.isTruthy
            case "fetching": fetching = value.asDouble.map { CGFloat($0) } ?? 0
            case "fetchingColor": fetchingColor = value
            case "preview": preview = value.asDouble.map { CGFloat($0) }
            case "previewColor": previewColor = value
            case "scrubber": scrubber = value.text
            case "live": live = value.isTruthy
            case "scrubUsesControlWidth": scrubUsesControlWidth = value.isTruthy
            case "ranges":
                ranges = (value.asList ?? []).compactMap { item in
                    guard let pair = item.asList, pair.count == 2, let a = pair[0].asDouble, let b = pair[1].asDouble, a <= b else { return nil }
                    return CGFloat(a)..<CGFloat(b)
                }
            default: break
            }
        }
    }

    private static let durationField = LoomFieldSite.make("duration")
    private static let beginField = LoomFieldSite.make("begin")
    private static let offsetField = LoomFieldSite.make("offset")
    private static let speedField = LoomFieldSite.make("speed")
    private static let seekField = LoomFieldSite.make("seek")

    static func playback(_ v: Value) -> Playback? {
        guard case let .record(p) = v, let duration = durationField.read(p).asDouble else { return nil }
        return Playback(duration: duration, begin: beginField.read(p).asDouble, offset: offsetField.read(p).asDouble ?? 0, speed: Float(speedField.read(p).asDouble ?? 1), seek: seekField.read(p).asDouble.flatMap { Int(exactly: $0.rounded(.towardZero)) })
    }
}

enum LoomLinearLayout {
    static func floor(_ v: CGFloat, _ scale: CGFloat) -> CGFloat {
        let s = max(1, scale)
        return (v * s).rounded(.down) / s
    }

    static func containerFrame(bounds: CGRect, insets: Insets, height: CGFloat, align: LoomLinearOptions.Align, scale: CGFloat) -> CGRect {
        let w = bounds.width - insets.leading - insets.trailing
        switch align {
        case .bottom: return CGRect(x: insets.leading, y: bounds.height - height, width: w, height: height)
        case .top: return CGRect(x: insets.leading, y: 0, width: w, height: height)
        case .center: return CGRect(x: insets.leading, y: floor((bounds.height - height) / 2, scale), width: w, height: height)
        }
    }

    static func fraction(atX x: CGFloat, bounds: CGRect, insets: Insets, height: CGFloat, align: LoomLinearOptions.Align, scale: CGFloat) -> CGFloat {
        let c = containerFrame(bounds: bounds, insets: insets, height: height, align: align, scale: scale)
        guard c.width > 0 else { return 0 }
        return min(max(max(x - c.minX, 0) / c.width, 0), 1)
    }

    static func scrubFraction(atX x: CGFloat, bounds: CGRect, insets: Insets, height: CGFloat, options: LoomLinearOptions, scale: CGFloat) -> Double {
        guard options.scrubUsesControlWidth else { return Double(Float(fraction(atX: x, bounds: bounds, insets: insets, height: height, align: options.align, scale: scale))) }
        guard bounds.width > 0 else { return 0 }
        return Double(min(max((x - bounds.minX) / bounds.width, 0), 1))
    }

    static func progressWidth(containerWidth: CGFloat, value: CGFloat, height: CGFloat, minimum: Bool, scale: CGFloat) -> CGFloat {
        floor(max(containerWidth * value, minimum ? height : 0), scale)
    }

    static func fetchWidth(containerWidth: CGFloat, fetching: CGFloat, scale: CGFloat) -> CGFloat {
        floor(containerWidth * fetching, scale)
    }

    static func previewWidth(containerWidth: CGFloat, preview: CGFloat, scale: CGFloat) -> CGFloat {
        let p = min(max(preview.isNaN ? 0 : preview, 0), 1)
        return floor(containerWidth * p, scale)
    }

    static func previewHidden(preview: CGFloat, value: CGFloat) -> Bool {
        let p = min(max(preview.isNaN ? 0 : preview, 0), 1)
        return p <= min(max(value.isNaN ? 0 : value, 0), 1)
    }

    static func visibleRanges(_ ranges: [Range<CGFloat>], value: CGFloat) -> [Range<CGFloat>] {
        var visibleCount = 0
        for r in ranges where r.contains(value) { visibleCount += 1 }
        return visibleCount == ranges.count ? ranges : ranges.filter { $0.contains(value) }
    }

    static func rangeFrame(_ range: Range<CGFloat>, container: CGRect, height: CGFloat, scale: CGFloat) -> CGRect {
        CGRect(x: range.lowerBound * container.width, y: floor((container.height - height) / 2, scale), width: (range.upperBound - range.lowerBound) * container.width, height: height)
    }

    static func scrubberFrame(container: CGRect, bounds: CGRect, progressWidth: CGFloat, scrubberSize: CGSize, scale: CGFloat) -> CGRect {
        let scrubberX = max(0, min(container.minX + progressWidth - scrubberSize.width / 2, container.maxX - scrubberSize.width))
        let scrubberY = floor((bounds.height - scrubberSize.height) / 2, scale)
        return CGRect(origin: CGPoint(x: scrubberX, y: scrubberY), size: scrubberSize)
    }

    static func keepsPlaybackLayout(options: LoomLinearOptions, from a: CGFloat, to b: CGFloat) -> Bool {
        for r in options.ranges where r.contains(a) != r.contains(b) { return false }
        if let preview = options.preview {
            if previewHidden(preview: preview, value: a) != previewHidden(preview: preview, value: b) { return false }
        }
        return true
    }

    struct Applied: Equatable {
        let seek: Int?
        let duration: Double
        let begin: Double
        let offset: Double
        let speed: Float
        let width: CGFloat
        let scrubber: CGRect

        func drift(from b: Applied) -> Double { (offset - b.offset) + (b.begin - begin) * Double(speed) }
        var end: Double { begin + (duration - offset) / Double(speed) }
    }

    static func playbackRun(_ p: LoomLinearOptions.Playback, appliedSource: LoomLinearOptions.Playback?, applied: Applied?, now: Double) -> LoomLinearOptions.Playback {
        var run = p
        if p.begin == nil, appliedSource == p, let a = applied {
            run.begin = a.begin
            run.offset = a.offset
        }
        _ = now
        return run
    }

    static func shouldRestart(applied: Applied?, attached: Bool, next: Applied) -> Bool {
        if let a = applied, attached, a.seek == next.seek, a.speed == next.speed, a.duration == next.duration, a.width == next.width, a.scrubber == next.scrubber {
            if abs(a.drift(from: next)) < 0.2 { return false }
        }
        return true
    }

    static func finished(_ next: Applied, now: Double) -> Bool {
        next.speed > 0 && now >= next.end
    }
}
