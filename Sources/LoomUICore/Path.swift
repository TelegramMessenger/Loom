import Foundation
import LoomGeometry

public enum LoomPathElementType: Int32, Sendable {
    case moveToPoint, addLineToPoint, addQuadCurveToPoint, addCurveToPoint, closeSubpath

    var pointCount: Int {
        switch self {
        case .moveToPoint, .addLineToPoint: return 1
        case .addQuadCurveToPoint: return 2
        case .addCurveToPoint: return 3
        case .closeSubpath: return 0
        }
    }
}

public struct LoomPathElement: Equatable, Sendable {
    public let type: LoomPathElementType
    public let points: [CGPoint]
}

public class LoomPath: Hashable {
    fileprivate var types: [LoomPathElementType] = []
    fileprivate var points: [CGPoint] = []
    fileprivate var current: CGPoint?
    fileprivate var subpathStart: CGPoint?

    fileprivate init() {}

    fileprivate init(copying path: LoomPath) {
        types = path.types
        points = path.points
        current = path.current
        subpathStart = path.subpathStart
    }

    public convenience init(rect: CGRect, transform: CGAffineTransform?) {
        let path = LoomMutablePath()
        path.addRect(rect, transform: transform ?? .identity)
        self.init(copying: path)
    }

    public convenience init(ellipseIn rect: CGRect, transform: CGAffineTransform?) {
        let path = LoomMutablePath()
        path.addEllipse(in: rect, transform: transform ?? .identity)
        self.init(copying: path)
    }

    public convenience init(roundedRect rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: CGAffineTransform?) {
        let path = LoomMutablePath()
        path.addRoundedRect(in: rect, cornerWidth: cornerWidth, cornerHeight: cornerHeight, transform: transform ?? .identity)
        self.init(copying: path)
    }

    public var isEmpty: Bool { types.isEmpty }

    public var currentPoint: CGPoint { current ?? .zero }

    public var elements: [LoomPathElement] {
        var result: [LoomPathElement] = []
        result.reserveCapacity(types.count)
        forEachElement { result.append($0) }
        return result
    }

    public func forEachElement(_ body: (LoomPathElement) -> Void) {
        var index = 0
        for type in types {
            let count = type.pointCount
            body(LoomPathElement(type: type, points: Array(points[index ..< index + count])))
            index += count
        }
    }

    public var boundingBox: CGRect {
        guard var minX = points.first?.x, var minY = points.first?.y else { return .null }
        var maxX = minX, maxY = minY
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public var boundingBoxOfPath: CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        func include(_ p: CGPoint) {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        var index = 0
        var last = first
        for type in types {
            switch type {
            case .moveToPoint, .addLineToPoint:
                last = points[index]
                include(last)
            case .addQuadCurveToPoint:
                let c = points[index], end = points[index + 1]
                let from = last
                Self.quadExtrema(from.x, c.x, end.x) { include(Self.quadPoint(from, c, end, $0)) }
                Self.quadExtrema(from.y, c.y, end.y) { include(Self.quadPoint(from, c, end, $0)) }
                include(end)
                last = end
            case .addCurveToPoint:
                let c1 = points[index], c2 = points[index + 1], end = points[index + 2]
                let from = last
                Self.cubicExtrema(from.x, c1.x, c2.x, end.x) { include(Self.cubicPoint(from, c1, c2, end, $0)) }
                Self.cubicExtrema(from.y, c1.y, c2.y, end.y) { include(Self.cubicPoint(from, c1, c2, end, $0)) }
                include(end)
                last = end
            case .closeSubpath:
                break
            }
            index += type.pointCount
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public func contains(_ point: CGPoint, using rule: LoomPathFillRule = .winding, transform: CGAffineTransform = .identity) -> Bool {
        var winding = 0
        var crossings = 0
        var onEdge = false
        var start: CGPoint?
        var last = CGPoint.zero
        func edge(_ a: CGPoint, _ b: CGPoint) {
            let cross = (b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)
            let scale = max(abs(b.x - a.x), abs(b.y - a.y), 1)
            if abs(cross) <= 1e-9 * scale * scale,
               point.x >= min(a.x, b.x) - 1e-9, point.x <= max(a.x, b.x) + 1e-9,
               point.y >= min(a.y, b.y) - 1e-9, point.y <= max(a.y, b.y) + 1e-9 {
                onEdge = true
            }
            if a.y <= point.y {
                if b.y > point.y, cross > 0 {
                    winding += 1
                    crossings += 1
                }
            } else if b.y <= point.y, cross < 0 {
                winding -= 1
                crossings += 1
            }
        }
        func closeOpen() {
            if let s = start { edge(last, s) }
        }
        var index = 0
        for type in types {
            switch type {
            case .moveToPoint:
                closeOpen()
                last = points[index].applying(transform)
                start = last
            case .addLineToPoint:
                let next = points[index].applying(transform)
                edge(last, next)
                last = next
            case .addQuadCurveToPoint:
                let c = points[index].applying(transform), end = points[index + 1].applying(transform)
                var previous = last
                for step in 1 ... Self.flatteningSteps {
                    let next = Self.quadPoint(last, c, end, CGFloat(step) / CGFloat(Self.flatteningSteps))
                    edge(previous, next)
                    previous = next
                }
                last = end
            case .addCurveToPoint:
                let c1 = points[index].applying(transform), c2 = points[index + 1].applying(transform), end = points[index + 2].applying(transform)
                var previous = last
                for step in 1 ... Self.flatteningSteps {
                    let next = Self.cubicPoint(last, c1, c2, end, CGFloat(step) / CGFloat(Self.flatteningSteps))
                    edge(previous, next)
                    previous = next
                }
                last = end
            case .closeSubpath:
                closeOpen()
                if let s = start { last = s }
            }
            index += type.pointCount
        }
        closeOpen()
        if onEdge { return true }
        return rule == .winding ? winding != 0 : crossings % 2 == 1
    }

    public func copy() -> LoomPath? {
        LoomPath(copying: self)
    }

    public func copy(using transform: inout CGAffineTransform) -> LoomPath? {
        let path = LoomPath(copying: self)
        let t = transform
        path.points = points.map { $0.applying(t) }
        path.current = current?.applying(t)
        path.subpathStart = subpathStart?.applying(t)
        return path
    }

    public func mutableCopy() -> LoomMutablePath? {
        LoomMutablePath(copying: self)
    }

    public static func == (lhs: LoomPath, rhs: LoomPath) -> Bool {
        lhs === rhs || (lhs.types == rhs.types && lhs.points == rhs.points)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(types)
        for p in points {
            hasher.combine(p.x)
            hasher.combine(p.y)
        }
    }

    private static let flatteningSteps = 32

    private static func quadPoint(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
    }

    private static func cubicPoint(_ a: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
        return CGPoint(x: w0 * a.x + w1 * c1.x + w2 * c2.x + w3 * b.x, y: w0 * a.y + w1 * c1.y + w2 * c2.y + w3 * b.y)
    }

    private static func quadExtrema(_ a: CGFloat, _ c: CGFloat, _ b: CGFloat, _ body: (CGFloat) -> Void) {
        let d = a - 2 * c + b
        guard d != 0 else { return }
        let t = (a - c) / d
        if t > 0 && t < 1 { body(t) }
    }

    private static func cubicExtrema(_ p0: CGFloat, _ p1: CGFloat, _ p2: CGFloat, _ p3: CGFloat, _ body: (CGFloat) -> Void) {
        let a: CGFloat = -p0 + 3 * p1 - 3 * p2 + p3
        let b: CGFloat = 2 * (p0 - 2 * p1 + p2)
        let c: CGFloat = p1 - p0
        func root(_ t: CGFloat) {
            if t > 0 && t < 1 { body(t) }
        }
        if abs(a) < 1e-12 {
            if b != 0 { root(-c / b) }
        } else {
            let discriminant = b * b - 4 * a * c
            if discriminant >= 0 {
                let s = discriminant.squareRoot()
                root((-b + s) / (2 * a))
                root((-b - s) / (2 * a))
            }
        }
    }
}

public final class LoomMutablePath: LoomPath {
    public override init() {
        super.init()
    }

    fileprivate override init(copying path: LoomPath) {
        super.init(copying: path)
    }

    public func move(to point: CGPoint, transform: CGAffineTransform = .identity) {
        let p = point.applying(transform)
        if types.last == .moveToPoint {
            points[points.count - 1] = p
        } else {
            types.append(.moveToPoint)
            points.append(p)
        }
        current = p
        subpathStart = p
    }

    public func addLine(to point: CGPoint, transform: CGAffineTransform = .identity) {
        guard current != nil else { return }
        let p = point.applying(transform)
        types.append(.addLineToPoint)
        points.append(p)
        current = p
    }

    public func addQuadCurve(to end: CGPoint, control: CGPoint, transform: CGAffineTransform = .identity) {
        guard current != nil else { return }
        let p = end.applying(transform)
        types.append(.addQuadCurveToPoint)
        points.append(control.applying(transform))
        points.append(p)
        current = p
    }

    public func addCurve(to end: CGPoint, control1: CGPoint, control2: CGPoint, transform: CGAffineTransform = .identity) {
        guard current != nil else { return }
        let p = end.applying(transform)
        types.append(.addCurveToPoint)
        points.append(control1.applying(transform))
        points.append(control2.applying(transform))
        points.append(p)
        current = p
    }

    public func closeSubpath() {
        guard current != nil, types.last != .closeSubpath else { return }
        types.append(.closeSubpath)
        current = subpathStart
    }

    public func addRect(_ rect: CGRect, transform: CGAffineTransform = .identity) {
        let r = rect.standardized
        move(to: CGPoint(x: r.minX, y: r.minY), transform: transform)
        addLine(to: CGPoint(x: r.maxX, y: r.minY), transform: transform)
        addLine(to: CGPoint(x: r.maxX, y: r.maxY), transform: transform)
        addLine(to: CGPoint(x: r.minX, y: r.maxY), transform: transform)
        closeSubpath()
    }

    public func addRects(_ rects: [CGRect], transform: CGAffineTransform = .identity) {
        for rect in rects {
            addRect(rect, transform: transform)
        }
    }

    public func addLines(between points: [CGPoint], transform: CGAffineTransform = .identity) {
        guard let first = points.first else { return }
        move(to: first, transform: transform)
        for p in points.dropFirst() {
            addLine(to: p, transform: transform)
        }
    }

    public func addEllipse(in rect: CGRect, transform: CGAffineTransform = .identity) {
        let r = rect.standardized
        let rx = r.width / 2, ry = r.height / 2
        let kx = rx * Self.kappa, ky = ry * Self.kappa
        let cx = r.midX, cy = r.midY
        move(to: CGPoint(x: r.maxX, y: cy), transform: transform)
        addCurve(to: CGPoint(x: cx, y: r.maxY), control1: CGPoint(x: r.maxX, y: cy + ky), control2: CGPoint(x: cx + kx, y: r.maxY), transform: transform)
        addCurve(to: CGPoint(x: r.minX, y: cy), control1: CGPoint(x: cx - kx, y: r.maxY), control2: CGPoint(x: r.minX, y: cy + ky), transform: transform)
        addCurve(to: CGPoint(x: cx, y: r.minY), control1: CGPoint(x: r.minX, y: cy - ky), control2: CGPoint(x: cx - kx, y: r.minY), transform: transform)
        addCurve(to: CGPoint(x: r.maxX, y: cy), control1: CGPoint(x: cx + kx, y: r.minY), control2: CGPoint(x: r.maxX, y: cy - ky), transform: transform)
        closeSubpath()
    }

    public func addRoundedRect(in rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: CGAffineTransform = .identity) {
        let r = rect.standardized
        guard cornerWidth > 0, cornerHeight > 0 else { return addRect(r, transform: transform) }
        let w = min(cornerWidth, r.width / 2), h = min(cornerHeight, r.height / 2)
        let kw = w * Self.kappa, kh = h * Self.kappa
        move(to: CGPoint(x: r.maxX, y: r.midY), transform: transform)
        addLine(to: CGPoint(x: r.maxX, y: r.maxY - h), transform: transform)
        addCurve(to: CGPoint(x: r.maxX - w, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.maxY - h + kh), control2: CGPoint(x: r.maxX - w + kw, y: r.maxY), transform: transform)
        addLine(to: CGPoint(x: r.minX + w, y: r.maxY), transform: transform)
        addCurve(to: CGPoint(x: r.minX, y: r.maxY - h), control1: CGPoint(x: r.minX + w - kw, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY - h + kh), transform: transform)
        addLine(to: CGPoint(x: r.minX, y: r.minY + h), transform: transform)
        addCurve(to: CGPoint(x: r.minX + w, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + h - kh), control2: CGPoint(x: r.minX + w - kw, y: r.minY), transform: transform)
        addLine(to: CGPoint(x: r.maxX - w, y: r.minY), transform: transform)
        addCurve(to: CGPoint(x: r.maxX, y: r.minY + h), control1: CGPoint(x: r.maxX - w + kw, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + h - kh), transform: transform)
        closeSubpath()
    }

    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool, transform: CGAffineTransform = .identity) {
        var end = endAngle
        if clockwise {
            while end > startAngle { end -= 2 * .pi }
        } else {
            while end < startAngle { end += 2 * .pi }
        }
        let start = Self.onCircle(center, radius, startAngle)
        if current != nil {
            addLine(to: start, transform: transform)
        } else {
            move(to: start, transform: transform)
        }
        appendArc(center: center, radius: radius, from: startAngle, sweep: end - startAngle, transform: transform)
    }

    public func addArc(tangent1End p1: CGPoint, tangent2End p2: CGPoint, radius: CGFloat, transform: CGAffineTransform = .identity) {
        guard let here = current else { return }
        let p0 = here.applying(transform.inverted())
        let u1 = Self.unit(CGPoint(x: p0.x - p1.x, y: p0.y - p1.y)), u2 = Self.unit(CGPoint(x: p2.x - p1.x, y: p2.y - p1.y))
        let cross = u1.x * u2.y - u1.y * u2.x
        guard radius >= 0, abs(cross) > 1e-12 else { return addLine(to: p1, transform: transform) }
        let angle = acos(max(-1, min(1, u1.x * u2.x + u1.y * u2.y)))
        let reach = 1 / tan(angle / 2), distance = 1 / sin(angle / 2)
        let bisector = Self.unit(CGPoint(x: u1.x + u2.x, y: u1.y + u2.y))
        let d1 = CGPoint(x: u1.x * reach - bisector.x * distance, y: u1.y * reach - bisector.y * distance)
        let d2 = CGPoint(x: u2.x * reach - bisector.x * distance, y: u2.y * reach - bisector.y * distance)
        let center = CGPoint(x: p1.x + bisector.x * distance * radius, y: p1.y + bisector.y * distance * radius)
        addLine(to: CGPoint(x: p1.x + u1.x * reach * radius, y: p1.y + u1.y * reach * radius), transform: transform)
        let a1 = atan2(d1.y, d1.x)
        var sweep = atan2(d2.y, d2.x) - a1
        if cross < 0 {
            while sweep < 0 { sweep += 2 * .pi }
        } else {
            while sweep > 0 { sweep -= 2 * .pi }
        }
        appendArc(center: center, radius: radius, from: a1, sweep: sweep, transform: transform)
    }

    public func addPath(_ path: LoomPath, transform: CGAffineTransform = .identity) {
        guard !path.types.isEmpty else { return }
        types.append(contentsOf: path.types)
        points.append(contentsOf: path.points.map { $0.applying(transform) })
        current = path.current?.applying(transform)
        subpathStart = path.subpathStart?.applying(transform)
    }

    private func appendArc(center: CGPoint, radius: CGFloat, from start: CGFloat, sweep: CGFloat, transform: CGAffineTransform) {
        let quarter = CGFloat.pi / 2
        var angle = start
        var remaining = sweep
        while abs(remaining) > 1e-12 {
            let step = abs(remaining) > quarter + 1e-12 ? (remaining > 0 ? quarter : -quarter) : remaining
            let next = angle + step
            let k = 4 / 3 * tan(step / 4) * radius
            let a = Self.onCircle(center, radius, angle), b = Self.onCircle(center, radius, next)
            addCurve(to: b,
                     control1: CGPoint(x: a.x - k * sin(angle), y: a.y + k * cos(angle)),
                     control2: CGPoint(x: b.x + k * sin(next), y: b.y - k * cos(next)),
                     transform: transform)
            angle = next
            remaining -= step
        }
    }

    private static let kappa: CGFloat = 0.5522847498307936

    private static func onCircle(_ center: CGPoint, _ radius: CGFloat, _ angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private static func unit(_ v: CGPoint) -> CGPoint {
        let length = (v.x * v.x + v.y * v.y).squareRoot()
        return length > 0 ? CGPoint(x: v.x / length, y: v.y / length) : .zero
    }
}
