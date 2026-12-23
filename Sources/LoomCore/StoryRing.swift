import Foundation
import LoomCoreAnimation

public struct LoomStoryRingColors<Color> {
    public let basic, close, live, seenLight: [Color]

    public init(rgb: (UInt32) -> Color) {
        basic = [rgb(0x34C76F), rgb(0x3DA1FD)]
        close = [rgb(0x7CD636), rgb(0x26B470)]
        live = [rgb(0xFF3777), rgb(0xFF2D55)]
        seenLight = [rgb(0xD8D8E1), rgb(0xD8D8E1)]
    }
}

public struct LoomStoryRing<Color: Hashable>: Hashable {
    public var count = 0
    public var unseen = 0
    public var active = false
    public var close = false
    public var live = false
    public var rounded = false
    public var colors, closeColors, liveColors, seen: [Color]
    public var lineWidth: CGFloat = 2
    public var seenWidth: CGFloat = 1
    public var spacing: CGFloat = 1
    public var loading = false
    public var loadingColors: [Color]?
    public var upload: Float?

    public init(_ value: Value, defaults: LoomStoryRingColors<Color>, seen: [Color]?, resolve: (ColorRef) -> Color?) {
        func palette(_ input: Value?) -> [Color]? {
            guard let input else { return nil }
            if let list = input.asList {
                let out = list.compactMap { ColorRef($0).flatMap(resolve) }
                return out.isEmpty ? nil : out
            }
            return ColorRef(input).flatMap(resolve).map { [$0, $0] }
        }

        colors = defaults.basic
        closeColors = defaults.close
        liveColors = defaults.live
        self.seen = seen ?? defaults.seenLight
        guard case let .record(r) = value else { return }
        if let x = r["count"]?.asDouble, x.isFinite { count = Int(max(0, min(x, 1_000_000))) }
        if let x = r["unseen"]?.asDouble, x.isFinite { unseen = Int(max(0, min(x, Double(count)))) }
        active = r["active"].map { $0.isTruthy } ?? (unseen > 0)
        close = r["close"]?.isTruthy ?? false
        live = r["live"]?.isTruthy ?? false
        rounded = r["rounded"]?.isTruthy ?? false
        if let c = palette(r["colors"]) { colors = c }
        if let c = palette(r["closeColors"]) { closeColors = c }
        if let c = palette(r["liveColors"]) { liveColors = c }
        if let c = palette(r["seen"]) { self.seen = c }
        if let x = r["lineWidth"]?.asDouble, x.isFinite { lineWidth = max(0, CGFloat(x)) }
        if let x = r["seenWidth"]?.asDouble, x.isFinite { seenWidth = max(0, CGFloat(x)) }
        if let x = r["spacing"]?.asDouble, x.isFinite { spacing = max(0, min(1, CGFloat(x))) }
        loading = r["loading"]?.isTruthy ?? false
        loadingColors = palette(r["loadingColors"])
        if let x = r["upload"]?.asDouble, x.isFinite { upload = Float(x) }
    }

    public var activeColors: [Color] { live ? liveColors : close ? closeColors : colors }
    public var ringWidth: CGFloat { active ? lineWidth : seenWidth }
    public var segmented: Bool { !live && count > 1 && 3 * spacing >= 2 && count < 50 && !rounded }
    public var showsProgress: Bool { loading || upload != nil }
    public var progressWidth: CGFloat { upload != nil || active ? lineWidth : seenWidth }
    public var progressValue: Float? { upload.map { max(0.028, min(1, $0)) } }

    public func progressColors(_ defaults: LoomStoryRingColors<Color>) -> [Color] {
        if upload != nil { return colors }
        if let loadingColors { return loadingColors }
        if active { return close ? defaults.close : defaults.basic }
        return seen
    }

    public var drawing: Self {
        var d = self
        d.loading = false
        d.loadingColors = nil
        d.upload = nil
        return d
    }

    public func corner(width: CGFloat, height: CGFloat) -> CGFloat {
        max(0, min(floor(width * 0.33), min(width - ringWidth, height - ringWidth) / 2))
    }

    public struct Arcs {
        public let seen, unseen: Range<Int>
        public let radius, gap, angle: CGFloat
        public func start(_ index: Int) -> CGFloat {
            CGFloat(index) * (gap + angle) - CGFloat.pi * 0.5 + gap * 0.5
        }
    }

    public func arcs(diameter: CGFloat) -> Arcs? {
        guard segmented else { return nil }
        let radius = (diameter - ringWidth) * 0.5
        guard radius > 0 else { return nil }
        let gap = 3 * spacing
        let segmentLength = (CGFloat.pi * 2 * radius - gap * CGFloat(count)) / CGFloat(count)
        guard segmentLength >= 1 else { return nil }
        let split = count - min(count, max(0, unseen))
        return Arcs(seen: 0..<split, unseen: split..<count, radius: radius, gap: gap / radius, angle: segmentLength / radius)
    }

    public func progressArcs(elapsed: Double, _ visit: (Double, Double) -> Void) {
        guard showsProgress else { return }
        let loading = upload == nil
        let rotation = loading ? LoomStoryRingMotion.sweep : LoomStoryRingMotion.spin
        guard let angle = rotation.sample(elapsed: elapsed) else { return }
        LoomStoryRingMotion.arcs(angle: angle, end: progressValue.map(Double.init) ?? LoomStoryRingMotion.dashLength,
                                 copies: loading ? LoomStoryRingMotion.copies : nil, trim: loading ? LoomStoryRingMotion.trim : nil,
                                 elapsed: elapsed, visit)
    }
}

package enum LoomStoryRingMotion {
    package static let dashLength = 0.0333
    package static let copies = LoomReplication(count: 30, rotation: -.pi / 2, step: 2 * .pi * dashLength, delay: 0.025)
    package static let spin = LoomScalarTrack(.rotation, .tween(0, 2 * .pi), duration: 2, repeats: true)
    package static let sweep = LoomScalarTrack(.rotation, .tween(-.pi / 2, 1.5 * .pi), duration: 4, repeats: true)
    package static let trim = LoomScalarTrack(.strokeStart, .keyframes([
        .init(0, 0), .init(0.45, dashLength), .init(0.55, dashLength), .init(1, 0)
    ]), duration: 2.5, repeats: true)

    package static func arcs(angle: Double, end: Double, copies: LoomReplication?, trim: LoomScalarTrack?, elapsed: Double, _ visit: (Double, Double) -> Void) {
        for i in 0..<(copies?.count ?? 1) {
            let time = elapsed - Double(i) * (copies?.delay ?? 0)
            let start = trim?.sample(elapsed: time) ?? 0
            let turn = angle + Double(i) * (copies?.step ?? 0)
            visit(turn + start * 2 * .pi, max(0, end - start) * 2 * .pi)
        }
    }
}
