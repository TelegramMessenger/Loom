import Foundation
import LoomCore

private typealias StrokePoint = SIMD2<Double>

private struct StrokeEdge {
    let start, end: StrokePoint
    var controls: (StrokePoint, StrokePoint)?

    func split(_ t: Double) -> (StrokeEdge, StrokeEdge) {
        func mix(_ a: StrokePoint, _ b: StrokePoint) -> StrokePoint { a + (b - a) * t }
        guard let (a, b) = controls else {
            let p = mix(start, end)
            return (StrokeEdge(start: start, end: p), StrokeEdge(start: p, end: end))
        }
        let l = mix(start, a), m = mix(a, b), r = mix(b, end)
        let u = mix(l, m), v = mix(m, r)
        let p = mix(u, v)
        return (StrokeEdge(start: start, end: p, controls: (l, u)), StrokeEdge(start: p, end: end, controls: (v, r)))
    }

    func length(_ depth: Int = 0) -> Double {
        func distance(_ a: StrokePoint, _ b: StrokePoint) -> Double { hypot(a.x - b.x, a.y - b.y) }
        let chord = distance(start, end)
        guard let (a, b) = controls else { return chord }
        let polygon = distance(start, a) + distance(a, b) + distance(b, end)
        if depth == 10 || polygon - chord <= polygon * 0.0001 { return (polygon + chord) / 2 }
        let (left, right) = split(0.5)
        return left.length(depth + 1) + right.length(depth + 1)
    }

    func parameter(_ distance: Double, length: Double) -> Double {
        if distance <= 0 { return 0 }
        if distance >= length { return 1 }
        guard controls != nil else { return distance / length }
        var curve = self, remaining = distance, t = 0.0, step = 1.0
        for _ in 0..<18 {
            step /= 2
            let (left, right) = curve.split(0.5)
            let first = left.length()
            if remaining < first {
                curve = left
            } else {
                remaining -= first
                curve = right
                t += step
            }
        }
        return t + step / 2
    }
}

extension VectorContent {
    func steps(_ node: VectorNode, stroke: Value, _ visit: (VectorVerb, VectorStepPoints) -> Void) {
        if stroke.isNull { return steps(node, visit) }
        let start, end: Double
        if case let .record(fields) = stroke {
            start = max(0, min(1, fields["start"]?.asDouble ?? 0))
            end = max(0, min(1, fields["end"]?.asDouble ?? fields["value"]?.asDouble ?? 1))
        } else {
            start = 0
            end = max(0, min(1, stroke.asDouble ?? 1))
        }
        guard start < end else { return }
        if start == 0 && end == 1 { return steps(node, visit) }

        var edges: [(edge: StrokeEdge, length: Double, move: Bool, close: Bool)] = []
        edges.reserveCapacity(Int(node.verbCount))
        var last = StrokePoint.zero, first = last, move = true, total = 0.0
        steps(node) { verb, points in
            func point(_ i: Int) -> StrokePoint { StrokePoint(points[i].x, points[i].y) }
            let edge: StrokeEdge
            switch verb {
            case .move:
                first = point(0)
                last = first
                move = true
                return
            case .line:
                edge = StrokeEdge(start: last, end: point(0))
            case .quad:
                let a = last + (point(0) - last) * (2.0 / 3.0)
                let b = point(1) + (point(0) - point(1)) * (2.0 / 3.0)
                edge = StrokeEdge(start: last, end: point(1), controls: (a, b))
            case .cubic:
                edge = StrokeEdge(start: last, end: point(2), controls: (point(0), point(1)))
            case .close:
                edge = StrokeEdge(start: last, end: first)
            }
            last = edge.end
            let length = edge.length()
            guard length > 0 || (verb == .close && !move) else { return }
            total += length
            edges.append((edge, length, move, verb == .close))
            move = verb == .close
        }

        var scalars: [Float] = []
        scalars.reserveCapacity(6)
        func append(_ point: StrokePoint) {
            scalars.append(Float(point.x))
            scalars.append(Float(point.y))
        }
        func emit(_ verb: VectorVerb) {
            visit(verb, VectorStepPoints(scalars: scalars[...]))
            scalars.removeAll(keepingCapacity: true)
        }

        var lower = total * start, upper = total * end
        var offset = 0.0, contourStart = 0.0
        for (edge, length, moved, close) in edges {
            if moved { contourStart = offset }
            let next = offset + length
            if abs(lower - next) <= 4 * next.ulp { lower = next }
            if abs(upper - next) <= 4 * next.ulp { upper = next }
            if close && contourStart >= lower && next <= upper {
                emit(.close)
            } else if next > lower && offset < upper && length > 0 {
                let t0 = lower > offset ? edge.parameter(lower - offset, length: length) : 0
                let t1 = upper < next ? edge.parameter(upper - offset, length: length) : 1
                var part = t1 < 1 ? edge.split(t1).0 : edge
                if t0 > 0 { part = part.split(t0 / t1).1 }
                if moved || offset <= lower {
                    append(part.start)
                    emit(.move)
                }
                if let (a, b) = part.controls {
                    append(a)
                    append(b)
                }
                append(part.end)
                emit(part.controls == nil ? .line : .cubic)
            }
            offset = next
            if offset > upper { break }
        }
    }
}
