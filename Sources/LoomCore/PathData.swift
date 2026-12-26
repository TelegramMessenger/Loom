import Foundation
import LoomGeometry

public protocol LoomPathSink: AnyObject {
    func pathMove(_ point: CGPoint)
    func pathLine(_ point: CGPoint)
    func pathCurve(_ point: CGPoint, control1: CGPoint, control2: CGPoint)
    func pathQuad(_ point: CGPoint, control: CGPoint)
    func pathClose()
}

public enum LoomPathData {
    public enum ArcSegment {
        case line(Double, Double)
        case cubic(Double, Double, Double, Double, Double, Double, continues: Bool)
    }

    public static func parse(_ data: String, into path: LoomPathSink) -> Bool {
        guard data.utf8.count <= 64 << 10 else { return false }
        let bytes = Array(data.utf8)
        var sink = RuntimePathSink(path: path)
        var parser = SVGPathParser<RuntimePathSink>(bytes, range: bytes.indices)
        return parser.parse(from: (0, 0), maxPoints: .max, into: &sink)
    }

    public static func emitArc(from start: (x: Double, y: Double), radii: (x: Double, y: Double), rotation: Double, large: Bool, sweep: Bool, to end: (x: Double, y: Double), emit: (ArcSegment) -> Void) {
        guard start.x != end.x || start.y != end.y else { return }
        var rx = abs(radii.x), ry = abs(radii.y)
        guard rx > 0, ry > 0 else {
            emit(.line(end.x, end.y))
            return
        }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (start.x - end.x) / 2, dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            let k = lambda.squareRoot()
            rx *= k
            ry *= k
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coefficient = denominator > 0 ? max(0, numerator / denominator).squareRoot() : 0
        if large == sweep { coefficient = -coefficient }
        let cx1 = coefficient * rx * y1 / ry
        let cy1 = -coefficient * ry * x1 / rx
        let cx = cosPhi * cx1 - sinPhi * cy1 + (start.x + end.x) / 2
        let cy = sinPhi * cx1 + cosPhi * cy1 + (start.y + end.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - cx1) / rx, uy = (y1 - cy1) / ry
        let vx = (-x1 - cx1) / rx, vy = (-y1 - cy1) / ry
        let theta = angle(1, 0, ux, uy)
        var delta = angle(ux, uy, vx, vy)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        guard delta.isFinite else {
            emit(.line(end.x, end.y))
            return
        }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(segments)
        let t = 4.0 / 3 * tan(step / 4)
        func map(_ px: Double, _ py: Double) -> (Double, Double) {
            (cx + rx * cosPhi * px - ry * sinPhi * py, cy + rx * sinPhi * px + ry * cosPhi * py)
        }
        var a = theta
        var (ca, sa) = (cos(a), sin(a))
        for index in 0..<segments {
            let b = a + step
            let (cb, sb) = (cos(b), sin(b))
            let c1 = map(ca - t * sa, sa + t * ca)
            let c2 = map(cb + t * sb, sb - t * cb)
            let continues = index + 1 < segments
            let target = continues ? map(cb, sb) : end
            emit(.cubic(c1.0, c1.1, c2.0, c2.1, target.0, target.1, continues: continues))
            a = b
            (ca, sa) = (cb, sb)
        }
    }
}

@usableFromInline
package protocol SVGPathSink {
    static var isRuntimePath: Bool { get }
    var coordinateCount: Int { get }
    mutating func move(_ x: Double, _ y: Double)
    mutating func line(_ x: Double, _ y: Double)
    mutating func cubic(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ x: Double, _ y: Double)
    mutating func quad(_ a: Double, _ b: Double, _ x: Double, _ y: Double)
    mutating func continueArc()
    mutating func close()
}

private struct RuntimePathSink: SVGPathSink {
    static let isRuntimePath = true
    let path: LoomPathSink
    var coordinateCount: Int { 0 }

    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    func move(_ x: Double, _ y: Double) {
        path.pathMove(point(x, y))
    }

    func line(_ x: Double, _ y: Double) {
        path.pathLine(point(x, y))
    }

    func cubic(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ x: Double, _ y: Double) {
        path.pathCurve(point(x, y), control1: point(a, b), control2: point(c, d))
    }

    func quad(_ a: Double, _ b: Double, _ x: Double, _ y: Double) {
        path.pathQuad(point(x, y), control: point(a, b))
    }

    func continueArc() {}

    func close() {
        path.pathClose()
    }
}

@usableFromInline
package struct SVGPathParser<Sink: SVGPathSink> {
    @usableFromInline
    package typealias Point = (x: Double, y: Double)

    @usableFromInline
    package let bytes: [UInt8]
    @usableFromInline
    package var index: Int
    @usableFromInline
    package let end: Int

    @inlinable
    package init(_ bytes: [UInt8], range: Range<Int>) {
        self.bytes = bytes
        index = range.lowerBound
        end = range.upperBound
    }

    @inline(__always)
    @inlinable
    package static func skipSeparators(_ bytes: [UInt8], _ index: inout Int, _ end: Int) {
        while index < end {
            let c = bytes[index]
            guard c <= 0x2c, c == 0x20 || c == 0x2c || c == 0x09 || c == 0x0a || c == 0x0d || (Sink.isRuntimePath && c == 0x0c) else { return }
            index &+= 1
        }
    }

    @inline(never)
    @inlinable
    package mutating func number() -> Double? {
        let bytes = bytes, end = Sink.isRuntimePath ? bytes.count : min(end, bytes.count)
        var next = index
        guard let value = LoomNumberText.read(bytes, at: &next, end: end), !Sink.isRuntimePath || abs(value) <= 1e9 else { return nil }
        Self.skipSeparators(bytes, &next, end)
        index = next
        return value
    }

    @inline(__always)
    @inlinable
    package mutating func flag() -> Bool? {
        guard index < end, bytes[index] == 0x30 || bytes[index] == 0x31 else { return nil }
        let value = bytes[index] == 0x31
        index &+= 1
        Self.skipSeparators(bytes, &index, end)
        return value
    }

    @inlinable
    package mutating func parse(from origin: Point, maxPoints: Int, into sink: inout Sink) -> Bool {
        let runtime = Sink.isRuntimePath
        let initialCount = sink.coordinateCount
        var command: UInt8 = 0
        var point = origin
        var start: Point?
        var cubicControl: Point?
        var quadControl: Point?
        var closed = false
        Self.skipSeparators(bytes, &index, end)
        while true {
            if index == end { return !runtime || start != nil }
            guard runtime || sink.coordinateCount - initialCount < maxPoints else { return false }
            let ch = bytes[index]
            switch ch | 0x20 {
            case UInt8(ascii: "m"), UInt8(ascii: "l"), UInt8(ascii: "h"), UInt8(ascii: "v"), UInt8(ascii: "c"), UInt8(ascii: "s"),
                 UInt8(ascii: "q"), UInt8(ascii: "t"), UInt8(ascii: "a"), UInt8(ascii: "z"):
                command = ch
                index &+= 1
                Self.skipSeparators(bytes, &index, end)
            default:
                guard command != 0, (command | 0x20) != UInt8(ascii: "z") else { return false }
            }
            let relative = command >= UInt8(ascii: "a")
            let kind = command & ~0x20
            @inline(__always)
            func pair() -> Point? {
                guard let x = number(), let y = number() else { return nil }
                return relative ? (point.x + x, point.y + y) : runtime ? (x, y) : (0 + x, 0 + y)
            }
            func reflected(_ control: Point?) -> Point {
                guard let control else { return point }
                return (2 * point.x - control.x, 2 * point.y - control.y)
            }

            if kind == UInt8(ascii: "M") {
                guard let p = pair() else { return false }
                sink.move(p.x, p.y)
                point = p
                start = p
                closed = false
                cubicControl = nil
                quadControl = nil
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
                continue
            }
            guard let start else {
                if !runtime && kind == UInt8(ascii: "Z") { continue }
                return false
            }
            if closed && kind != UInt8(ascii: "Z") {
                sink.move(point.x, point.y)
                closed = false
            }
            var nextCubic: Point?
            var nextQuad: Point?
            switch kind {
            case UInt8(ascii: "L"):
                guard let p = pair() else { return false }
                sink.line(p.x, p.y)
                point = p
            case UInt8(ascii: "H"):
                guard let x = number() else { return false }
                point.x = relative ? point.x + x : runtime ? x : 0 + x
                sink.line(point.x, point.y)
            case UInt8(ascii: "V"):
                guard let y = number() else { return false }
                point.y = relative ? point.y + y : runtime ? y : 0 + y
                sink.line(point.x, point.y)
            case UInt8(ascii: "C"), UInt8(ascii: "S"):
                guard let c1 = kind == UInt8(ascii: "C") ? pair() : reflected(cubicControl),
                      let c2 = pair(), let p = pair() else { return false }
                sink.cubic(c1.x, c1.y, c2.x, c2.y, p.x, p.y)
                point = p
                nextCubic = c2
            case UInt8(ascii: "Q"), UInt8(ascii: "T"):
                guard let c = kind == UInt8(ascii: "Q") ? pair() : reflected(quadControl),
                      let p = pair() else { return false }
                sink.quad(c.x, c.y, p.x, p.y)
                point = p
                nextQuad = c
            case UInt8(ascii: "A"):
                guard let rx = number(), let ry = number(), let rotation = number(),
                      let large = flag(), let sweep = flag(), let p = pair() else { return false }
                LoomPathData.emitArc(from: point, radii: (rx, ry), rotation: rotation, large: large, sweep: sweep, to: p) { segment in
                    switch segment {
                    case let .line(x, y): sink.line(x, y)
                    case let .cubic(a, b, c, d, x, y, continues):
                        sink.cubic(a, b, c, d, x, y)
                        if continues { sink.continueArc() }
                    }
                }
                if runtime || point != p { point = p }
            case UInt8(ascii: "Z"):
                sink.close()
                point = start
                closed = runtime
            default:
                return false
            }
            cubicControl = nextCubic
            quadControl = nextQuad
        }
    }
}

@usableFromInline
package enum LoomNumberText {
    @inline(__always)
    @inlinable
    package static func read(_ bytes: [UInt8], at index: inout Int) -> Double? {
        read(bytes, at: &index, end: bytes.count)
    }

    @inline(__always)
    @inlinable
    package static func read(_ bytes: [UInt8], at index: inout Int, end limit: Int) -> Double? {
        let begin = index
        var k = index
        var neg = false
        if k < limit {
            let c = bytes[k]
            if c == 0x2d {
                neg = true
                k &+= 1
            } else if c == 0x2b {
                k &+= 1
            }
        }
        var digits = 0
        var significand: UInt64 = 0
        var scale: UInt64 = 1
        while k < limit {
            let d = bytes[k] &- 0x30
            if d > 9 { break }
            significand = significand &* 10 &+ UInt64(d)
            k &+= 1
            digits &+= 1
        }
        if k < limit, bytes[k] == 0x2e {
            k &+= 1
            while k < limit {
                let d = bytes[k] &- 0x30
                if d > 9 { break }
                significand = significand &* 10 &+ UInt64(d)
                scale = scale &* 10
                k &+= 1
                digits &+= 1
            }
        }
        guard digits > 0 else { return nil }
        let end = k
        if k < limit, (bytes[k] | 0x20) == 0x65 {
            var exponent = k &+ 1
            if exponent < limit, bytes[exponent] == 0x2d || bytes[exponent] == 0x2b { exponent &+= 1 }
            if exponent < limit, (bytes[exponent] &- 0x30) <= 9 {
                k = exponent &+ 1
                while k < limit, (bytes[k] &- 0x30) <= 9 { k &+= 1 }
            }
        }
        index = k
        if k == end, digits <= 19, significand <= 1 << 53 {
            let value = scale == 1 ? Double(significand) : Double(significand) / Double(scale)
            return neg ? -value : value
        }
        return readSlow(bytes, begin: begin, end: k)
    }

    @inline(never)
    @usableFromInline
    package static func readSlow(_ bytes: [UInt8], begin: Int, end: Int) -> Double? {
        guard let value = Double(String(decoding: bytes[begin..<end], as: UTF8.self)), value.isFinite else { return nil }
        return value
    }
}

public enum LoomPathPlacement {
    public static func fit(_ box: CGRect, in size: CGSize) -> CGAffineTransform {
        guard box.width > 0 || box.height > 0, size.width > 0, size.height > 0 else { return .identity }
        let k = min(box.width > 0 ? size.width / box.width : .infinity, box.height > 0 ? size.height / box.height : .infinity)
        return CGAffineTransform(translationX: (size.width - box.width * k) / 2, y: (size.height - box.height * k) / 2)
            .scaledBy(x: k, y: k)
            .translatedBy(x: -box.minX, y: -box.minY)
    }

    public static func transform(boundingBox: CGRect, in size: CGSize, contentMode: String) -> CGAffineTransform {
        contentMode == "original" ? .identity : fit(boundingBox, in: size)
    }
}
