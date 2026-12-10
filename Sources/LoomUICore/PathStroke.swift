import Foundation
import LoomGeometry

extension LoomPath {
    struct Line {
        var points: [CGPoint]
        var closed: Bool
    }

    func flattened() -> [Line] {
        var lines: [Line] = []
        var current: [CGPoint] = []
        func finish(closed: Bool) {
            if current.count > 1 || (closed && current.count == 1) { lines.append(Line(points: current, closed: closed)) }
            current = []
        }
        func add(_ p: CGPoint) {
            if current.last != p { current.append(p) }
        }
        func steps(_ points: [CGPoint]) -> Int {
            var length: CGFloat = 0
            for (a, b) in zip(points, points.dropFirst()) { length += hypot(b.x - a.x, b.y - a.y) }
            return min(64, max(8, Int(min(length, 4096).squareRoot() * 2)))
        }
        var start = CGPoint.zero
        forEachElement { element in
            let p = element.points
            if element.type != .moveToPoint, element.type != .closeSubpath, current.isEmpty { current = [start] }
            switch element.type {
            case .moveToPoint:
                finish(closed: false)
                start = p[0]
                current = [start]
            case .addLineToPoint:
                add(p[0])
            case .addQuadCurveToPoint:
                let from = current[current.count - 1]
                let count = steps([from, p[0], p[1]])
                for i in 1...count {
                    let t = CGFloat(i) / CGFloat(count), u = 1 - t
                    let a = u * u, b = 2 * u * t, c = t * t
                    add(CGPoint(x: a * from.x + b * p[0].x + c * p[1].x, y: a * from.y + b * p[0].y + c * p[1].y))
                }
            case .addCurveToPoint:
                let from = current[current.count - 1]
                let count = steps([from, p[0], p[1], p[2]])
                for i in 1...count {
                    let t = CGFloat(i) / CGFloat(count), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    let x = a * from.x + b * p[0].x + c * p[1].x + d * p[2].x
                    let y = a * from.y + b * p[0].y + c * p[1].y + d * p[2].y
                    add(CGPoint(x: x, y: y))
                }
            case .closeSubpath:
                if current.count > 1, current.last == current.first { current.removeLast() }
                finish(closed: true)
            }
        }
        finish(closed: false)
        return lines
    }

    func trimmed(from start: CGFloat, to end: CGFloat) -> LoomPath {
        let lines = flattened().map { $0.closed ? $0.points + [$0.points[0]] : $0.points }
        var total: CGFloat = 0
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) { total += hypot(b.x - a.x, b.y - a.y) }
        }
        let low = total * min(max(start, 0), 1), high = total * min(max(end, 0), 1)
        let trimmed = LoomMutablePath()
        var at: CGFloat = 0
        for line in lines {
            var open = false
            for (a, b) in zip(line, line.dropFirst()) {
                let length = hypot(b.x - a.x, b.y - a.y)
                let from = max(low, at), to = min(high, at + length)
                if length > 0, to > from {
                    func point(_ d: CGFloat) -> CGPoint {
                        let t = (d - at) / length
                        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                    }
                    if !open { trimmed.move(to: point(from)) }
                    trimmed.addLine(to: point(to))
                    open = true
                } else {
                    open = false
                }
                at += length
            }
        }
        return trimmed
    }

    public func copy(strokingWithWidth width: CGFloat, lineCap: LoomLineCap, lineJoin: LoomLineJoin, miterLimit: CGFloat, transform: CGAffineTransform = .identity) -> LoomPath {
        let outline = LoomMutablePath()
        let reach = width / 2
        guard reach > 0 else { return outline }
        func polygon(_ points: [CGPoint]) {
            var area: CGFloat = 0
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                area += a.x * b.y - b.x * a.y
            }
            outline.addLines(between: area < 0 ? points.reversed() : points, transform: transform)
            outline.closeSubpath()
        }
        func round(_ c: CGPoint) {
            polygon((0..<24).map { i in
                let angle = CGFloat(i) * .pi / 12
                return CGPoint(x: c.x + cos(angle) * reach, y: c.y + sin(angle) * reach)
            })
        }
        func join(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
            if lineJoin == .round { return round(b) }
            let first = hypot(b.x - a.x, b.y - a.y), second = hypot(c.x - b.x, c.y - b.y)
            guard first > 0, second > 0 else { return }
            let u = CGPoint(x: (b.x - a.x) / first, y: (b.y - a.y) / first), v = CGPoint(x: (c.x - b.x) / second, y: (c.y - b.y) / second)
            let turn = u.x * v.y - u.y * v.x
            guard turn != 0 else { return }
            let side: CGFloat = turn > 0 ? -reach : reach
            let p = CGPoint(x: b.x - u.y * side, y: b.y + u.x * side)
            let q = CGPoint(x: b.x - v.y * side, y: b.y + v.x * side)
            let half = ((1 + u.x * v.x + u.y * v.y) / 2).squareRoot()
            if lineJoin == .miter, half > 0, 1 / half <= miterLimit {
                let scale = 1 / (half * half)
                let x = b.x + ((p.x + q.x) / 2 - b.x) * scale, y = b.y + ((p.y + q.y) / 2 - b.y) * scale
                polygon([b, p, CGPoint(x: x, y: y), q])
            } else {
                polygon([b, p, q])
            }
        }
        for line in flattened() {
            let points = line.points
            guard points.count > 1 else {
                if lineCap == .round, let dot = points.first { round(dot) }
                continue
            }
            let segments = line.closed ? points.count : points.count - 1
            for i in 0..<segments {
                var a = points[i], b = points[(i + 1) % points.count]
                let length = hypot(b.x - a.x, b.y - a.y)
                guard length > 0 else { continue }
                let u = CGPoint(x: (b.x - a.x) / length * reach, y: (b.y - a.y) / length * reach)
                if !line.closed, lineCap == .round {
                    if i == 0 { round(a) }
                    if i == segments - 1 { round(b) }
                } else if !line.closed, lineCap == .square {
                    if i == 0 { a = CGPoint(x: a.x - u.x, y: a.y - u.y) }
                    if i == segments - 1 { b = CGPoint(x: b.x + u.x, y: b.y + u.y) }
                }
                let left = CGPoint(x: -u.y, y: u.x)
                polygon([CGPoint(x: a.x + left.x, y: a.y + left.y), CGPoint(x: b.x + left.x, y: b.y + left.y),
                         CGPoint(x: b.x - left.x, y: b.y - left.y), CGPoint(x: a.x - left.x, y: a.y - left.y)])
                if line.closed || i + 2 < points.count { join(points[i], points[(i + 1) % points.count], points[(i + 2) % points.count]) }
            }
        }
        return outline
    }
}
