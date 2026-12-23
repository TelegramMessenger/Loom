import LoomGeometry

public enum LoomKeyframeMaskGeometry {
    public static let vertices = 12

    public static func rects(_ frames: [[CGFloat]]) -> [LoomRect] {
        frames.map { values in
            guard values.count == 4 else { return .zero }
            let x = values[0], y = values[1], width = values[2], height = values[3]
            return LoomRect(x: min(x, x + width), y: min(y, y + height), width: abs(width), height: abs(height))
        }
    }

    public static func padded(_ points: [LoomPoint]) -> [LoomPoint] {
        var padded = points.isEmpty ? [.zero] : points
        while padded.count < vertices { padded.append(padded[padded.count - 1]) }
        return Array(padded.prefix(vertices))
    }

    public static func clip(_ polygon: [LoomPoint], to rect: LoomRect) -> [LoomPoint] {
        var out = polygon
        let edges: [(LoomPoint) -> CGFloat] = [
            { $0.x - rect.minX }, { rect.maxX - $0.x }, { $0.y - rect.minY }, { rect.maxY - $0.y },
        ]
        for inside in edges {
            guard !out.isEmpty else { break }
            let input = out
            out = []
            for (index, current) in input.enumerated() {
                let previous = input[(index + input.count - 1) % input.count]
                let dc = inside(current), dp = inside(previous)
                if dc >= 0 {
                    if dp < 0 { out.append(cross(previous, current, dp, dc)) }
                    out.append(current)
                } else if dp >= 0 {
                    out.append(cross(previous, current, dp, dc))
                }
            }
        }
        return out
    }

    private static func cross(_ a: LoomPoint, _ b: LoomPoint, _ da: CGFloat, _ db: CGFloat) -> LoomPoint {
        let f = da / (da - db)
        return LoomPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }
}
