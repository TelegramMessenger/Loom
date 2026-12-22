import CLoomHost
import Foundation
import LoomCore

enum ShaderFill: String {
    case blob

    init?(_ shader: Value) {
        guard case let .record(fields) = shader, fields["fill"]?.isTruthy == true, fields["instances"] ?? .null == .null,
              let name = fields["value"]?.asString else { return nil }
        self.init(rawValue: name)
    }
}

struct ShaderArguments {
    private(set) var values = [SIMD4<Float>](repeating: .zero, count: 8)

    init(_ list: [Value], _ palette: Palette) {
        func number(_ value: Value) -> Float { value.clampedFloat(in: -1e6...1e6) ?? 0 }
        for (i, value) in list.prefix(values.count).enumerated() {
            switch value {
            case .int, .double, .bool: values[i].x = number(value)
            case let .list(items): for (j, item) in items.prefix(4).enumerated() { values[i][j] = number(item) }
            case .string:
                let ink = palette.ink(ColorRef(value), "clear")
                values[i] = SIMD4(Float(ink.r), Float(ink.g), Float(ink.b), Float(ink.a))
            default: break
            }
        }
    }

    func ink(_ index: Int) -> Ink? {
        let v = values[index]
        return v.w > 0 ? Ink(Double(v.x), Double(v.y), Double(v.z), Double(v.w)) : nil
    }
}

final class ShaderTime {
    private var last: Double?
    private(set) var seconds = 0.0

    static func of(_ e: Element) -> ShaderTime {
        if let known = e.renderObject as? ShaderTime { return known }
        let made = ShaderTime()
        e.renderObject = made
        return made
    }

    func pause() { last = nil }

    func advance(to now: Double) {
        seconds += max(0, now - (last ?? now))
        last = now
    }
}

struct ShaderBlob {
    let ink: Ink
    let layers: Int
    private let seed: Float
    private let knots: Int
    private let radius: Float
    private let wave: Float
    private let inset: Float
    private let alpha: Double

    init(_ arguments: ShaderArguments) {
        func positive(_ value: Float, _ fallback: Float) -> Float { value > 0 ? value : fallback }
        let shape = arguments.values[1], stack = arguments.values[2]
        ink = arguments.ink(0) ?? Ink(1, 1, 1)
        seed = shape.x
        knots = min(32, max(3, Int(positive(shape.y, 12))))
        radius = positive(shape.z, 0.45)
        wave = positive(shape.w, 0.05)
        layers = min(4, max(1, Int(positive(stack.x, 2))))
        inset = positive(stack.y, 0.1)
        alpha = Double(min(1, positive(stack.z, 0.35)))
    }

    private func random(_ salt: Float) -> Float {
        let x = sin(seed * 12.9898 + salt * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    private func reaches(_ layer: Int, _ time: Float) -> [Float] {
        let waves = (0..<3).map { i in
            let salt = Float(layer * 16 + i)
            return (height: (0.1 + 0.2 * random(salt)) * 0.3, pace: 2 / ((0.4 + 0.1 * random(salt + 8)) * 0.3))
        }
        return (0..<knots).map { knot in
            radius + wave * waves.reduce(0) { $0 + $1.height * sin($1.pace * Float(knot) + 0.3 * $1.pace * time) }
        }
    }

    func outline(_ layer: Int, in size: CGSize, at time: Float) -> [CGPoint] {
        let scale = 1 - Float(layer) * inset
        guard scale > 0 else { return [] }
        let reaches = reaches(layer, time)
        let steps = max(4, Int(min(512, 7 * max(size.width, size.height).squareRoot()) / CGFloat(knots)))
        return (0..<knots * steps).map { i in
            let knot = i / steps, t = Float(i % steps) / Float(steps)
            func reach(_ offset: Int) -> Float { reaches[(knot + offset + knots) % knots] }
            let (a, b, c, d) = (reach(-1), reach(0), reach(1), reach(2))
            let bend = 2 * a - 5 * b + 4 * c - d, twist = 3 * b - a - 3 * c + d
            let r = b + 0.5 * t * (c - a + t * (bend + t * twist))
            let angle = 2 * Double.pi * Double(i) / Double(knots * steps), length = Double(r * scale)
            return CGPoint(x: size.width * CGFloat(0.5 + length * cos(angle)), y: size.height * CGFloat(0.5 - length * sin(angle)))
        }
    }

    func opacity(_ layer: Int, _ opacity: Double) -> Double {
        func covered(_ layers: Int) -> Double { ink.a * opacity * (1 - pow(1 - alpha, Double(layers))) }
        let below = covered(layer)
        return below < 1 ? (covered(layer + 1) - below) / (1 - below) : 0
    }

    func paint(_ c: Canvas, _ bounds: CGRect, at time: Float) {
        c.clipping(bounds, Radii()) { c in
            for layer in 0..<layers {
                let points = outline(layer, in: bounds.size, at: time)
                guard let first = points.first else { return }
                loom_path_begin()
                c.move(Double(first.x), Double(first.y))
                for p in points.dropFirst() { c.line(Double(p.x), Double(p.y)) }
                loom_path_close()
                loom_path_fill(ink.opaque(opacity(layer, c.alpha)).packed, false)
            }
        }
    }
}

extension Painter {
    func shaderFill(_ e: Element, _ c: Canvas, _ bounds: CGRect) -> Bool {
        guard case let .record(fields) = e.style.shader else { return false }
        guard ShaderFill(e.style.shader) != nil else {
            Log.note("no drawing for shader \(fields["value"]?.text ?? "")")
            return false
        }
        let animated = fields["animated"]?.isTruthy == true, time = ShaderTime.of(e)
        if animated { time.advance(to: self.time) } else { time.pause() }
        let arguments = ShaderArguments(fields["args"]?.asList ?? [], palette)
        ShaderBlob(arguments).paint(c, bounds, at: Float(time.seconds.truncatingRemainder(dividingBy: 3600)))
        return animated
    }
}
