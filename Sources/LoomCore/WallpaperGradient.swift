import Foundation

public enum LoomWallpaperGradient {
    static let basePositions: [CGPoint] = [
        CGPoint(x: 0.80, y: 0.10),
        CGPoint(x: 0.60, y: 0.20),
        CGPoint(x: 0.35, y: 0.25),
        CGPoint(x: 0.25, y: 0.60),
        CGPoint(x: 0.20, y: 0.90),
        CGPoint(x: 0.40, y: 0.80),
        CGPoint(x: 0.65, y: 0.75),
        CGPoint(x: 0.75, y: 0.40),
    ]

    public static func positions(_ phase: Int) -> [CGPoint] {
        let p = ((phase % 8) + 8) % 8
        return (0 ..< 4).map { basePositions[(2 * $0 + p) % 8] }
    }

    public static func imageSize(_ size: CGSize) -> CGSize {
        var s = size
        if s.width > 16 { s = CGSize(width: 16, height: ceil(s.height * 16 / max(s.width, 1))) }
        if s.height > 16 { s = CGSize(width: ceil(s.width * 16 / max(s.height, 1)), height: 16) }
        return CGSize(width: floor(s.width), height: floor(s.height))
    }

    public static func pixels(width: Int, height: Int, rowBytes: Int, colors: [[Float]], positions: [CGPoint], flipVertical: Bool = false) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let count = min(colors.count, positions.count)
        var points: [Point] = []
        points.reserveCapacity(count)
        for i in 0..<count {
            let color = colors[i]
            points.append(Point(x: Float(positions[i].x), y: Float(1 - positions[i].y),
                                red: color.count > 0 ? color[0] : 0,
                                green: color.count > 1 ? color[1] : 0,
                                blue: color.count > 2 ? color[2] : 0))
        }
        fill(&bytes, rowBytes: rowBytes, width: width, height: height, points: points, flipVertical: flipVertical)
        return bytes
    }

    private struct Point {
        let x, y, red, green, blue: Float
    }

    private static func fill(_ bytes: inout [UInt8], rowBytes: Int, width: Int, height: Int, points: [Point], flipVertical: Bool) {
        let four = points.count == 4
        var xs = SIMD4<Float>(), ys = SIMD4<Float>()
        var reds = SIMD4<Float>(), greens = SIMD4<Float>(), blues = SIMD4<Float>()
        if four {
            for i in 0..<4 {
                let c = points[i]
                xs[i] = c.x
                ys[i] = c.y
                reds[i] = c.red
                greens[i] = c.green
                blues[i] = c.blue
            }
        }
        @inline(__always) func sum(_ v: SIMD4<Float>) -> Float { v.x + v.y + v.z + v.w }
        var y = 0
        while y < height {
            let directPixelY = Float(y) / Float(height)
            let centerDistanceY = directPixelY - 0.5
            let centerDistanceY2 = centerDistanceY * centerDistanceY
            let line = rowBytes * (flipVertical ? height - 1 - y : y)
            var x = 0
            while x < width {
                let directPixelX = Float(x) / Float(width)
                let centerDistanceX = directPixelX - 0.5
                let centerDistance = sqrt(centerDistanceX * centerDistanceX + centerDistanceY2)
                let swirlFactor = 0.35 * centerDistance
                let theta = swirlFactor * swirlFactor * 0.8 * 8.0
                let sinTheta = sin(theta), cosTheta = cos(theta)
                let pixelX = max(0.0, min(1.0, 0.5 + centerDistanceX * cosTheta - centerDistanceY * sinTheta))
                let pixelY = max(0.0, min(1.0, 0.5 + centerDistanceX * sinTheta + centerDistanceY * cosTheta))
                var distanceSum: Float = 0, r: Float = 0, g: Float = 0, b: Float = 0
                if four {
                    let dx = pixelX - xs, dy = pixelY - ys
                    let falloff = 0.92 - (dx * dx + dy * dy).squareRoot()
                    let d = falloff.replacing(with: SIMD4<Float>.zero, where: falloff .< 0)
                    let weights = d * d * d
                    distanceSum = sum(weights)
                    r = sum(weights * reds)
                    g = sum(weights * greens)
                    b = sum(weights * blues)
                } else {
                    for c in points {
                        let dx = pixelX - c.x, dy = pixelY - c.y
                        var distance = max(0.0, 0.92 - sqrt(dx * dx + dy * dy))
                        distance = distance * distance * distance
                        distanceSum += distance
                        r += distance * c.red
                        g += distance * c.green
                        b += distance * c.blue
                    }
                }
                let p = line + x * 4
                if distanceSum == 0 { distanceSum = 1 }
                bytes[p] = UInt8(min(b / distanceSum * 255.0, 255))
                bytes[p + 1] = UInt8(min(g / distanceSum * 255.0, 255))
                bytes[p + 2] = UInt8(min(r / distanceSum * 255.0, 255))
                bytes[p + 3] = 0xff
                x += 1
            }
            y += 1
        }
    }

    static func curve(_ x: CGFloat) -> CGFloat {
        let x1: CGFloat = 0.23, y1: CGFloat = 1.0, x2: CGFloat = 0.32, y2: CGFloat = 1.0
        func a(_ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 1.0 - 3.0 * a2 + 3.0 * a1 }
        func b(_ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 3.0 * a2 - 6.0 * a1 }
        func c(_ a1: CGFloat) -> CGFloat { 3.0 * a1 }
        func bezier(_ t: CGFloat, _ a1: CGFloat, _ a2: CGFloat) -> CGFloat { ((a(a1, a2) * t + b(a1, a2)) * t + c(a1)) * t }
        func slope(_ t: CGFloat, _ a1: CGFloat, _ a2: CGFloat) -> CGFloat { 3.0 * a(a1, a2) * t * t + 2.0 * b(a1, a2) * t + c(a1) }
        var t = x
        for _ in 0 ..< 4 {
            let s = slope(t, x1, x2)
            if s == 0 { break }
            t -= (bezier(t, x1, x2) - x) / s
        }
        let value = bezier(t, y1, y2)
        return value >= 0.997 ? 1.0 : value
    }

    public static func morphSteps(duration: Double) -> [CGFloat] {
        guard duration.isFinite, duration > 0 else { return [] }
        let maxFrame = Int(min(duration * 30, 3600))
        guard maxFrame > 1 else { return [] }
        return (0 ..< maxFrame).map { frameIndex in
            let t = curve(CGFloat(frameIndex) / CGFloat(maxFrame - 1))
            let globalStep = Int(t * CGFloat(maxFrame))
            return min(1, CGFloat(globalStep) / CGFloat(maxFrame - 1))
        }
    }

    public static let maxDuration = 60.0

    public static func canAnimate(duration: Double, reducesMotion: Bool = false) -> Bool {
        !reducesMotion && duration.isFinite && duration > 0.001
    }

    public static func paddedPixels(width: Int, height: Int, colors: [[Float]], positions: [CGPoint]) -> [UInt8] {
        let inner = pixels(width: width, height: height, rowBytes: width * 4, colors: colors, positions: positions)
        var bgra: [UInt8] = []
        bgra.reserveCapacity((width + 2) * (height + 2) * 4)
        for y in -1...height {
            let row = min(height - 1, max(0, y)) * width * 4
            bgra += inner[row..<row + 4]
            bgra += inner[row..<row + width * 4]
            bgra += inner[row + (width - 1) * 4..<row + width * 4]
        }
        return bgra
    }

    public static func morphedPositions(from start: [CGPoint], to end: [CGPoint], step: CGFloat) -> [CGPoint] {
        (0 ..< start.count).map { i in
            CGPoint(x: start[i].x * (1 - step) + end[i].x * step, y: start[i].y * (1 - step) + end[i].y * step)
        }
    }
}

public enum LoomWallpaperLayout {
    public static func points(size: CGSize, rotation: CGFloat) -> (CGPoint, CGPoint) {
        guard rotation.isFinite else { return (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)) }
        let angle = rotation * .pi / 180
        let aspect: CGFloat = size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 ? size.width / size.height : 1
        let x = aspect * sin(angle)
        let y = cos(angle)
        let length = x * x + y * y
        guard length.isFinite, length > 0 else { return (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)) }
        let dx = x / length / 2, dy = y / length / 2
        return (CGPoint(x: 0.5 - dx, y: 0.5 + dy), CGPoint(x: 0.5 + dx, y: 0.5 - dy))
    }

    public static func canvas(_ value: Value?, screen: CGSize) -> CGSize? {
        switch value {
        case let .string(name)? where name == "screen":
            return screen
        case let .list(sides)? where sides.count == 2:
            let width = sides[0].asDouble ?? 0, height = sides[1].asDouble ?? 0
            guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
            return CGSize(width: min(width, 16384), height: min(height, 16384))
        default:
            return nil
        }
    }

    public static func tileRects(bounds: CGSize, image: CGSize, tiled: Bool) -> [CGRect] {
        let frame = CGSize(width: bounds.width, height: max(500, bounds.height))
        guard image.width > 0, image.height > 0, frame.width > 0 else { return [] }
        func fitted() -> CGSize {
            let s = min(frame.width / max(1, image.width), frame.height / max(1, image.height))
            return CGSize(width: floor(image.width * s), height: floor(image.height * s))
        }
        func filled() -> CGRect {
            let s = max(frame.width / max(1, image.width), frame.height / max(1, image.height))
            let size = CGSize(width: ceil(image.width * s), height: ceil(image.height * s))
            return CGRect(x: round((frame.width - size.width) / 2), y: round((frame.height - size.height) / 2), width: size.width, height: size.height)
        }
        let tile = fitted()
        guard tiled, tile.width > 0, tile.width < frame.width else { return [filled()] }
        var rects: [CGRect] = []
        var x: CGFloat = 0
        while x < frame.width, rects.count < 256 {
            rects.append(CGRect(x: x, y: (frame.height - tile.height) / 2, width: tile.width, height: tile.height))
            x += tile.width
        }
        return rects
    }

    public static func tileFrames(in frame: CGRect, image: CGSize, tiled: Bool, fromBottom: Bool) -> [CGRect] {
        tileRects(bounds: frame.size, image: image, tiled: tiled).map { tile in
            let y = fromBottom ? frame.height - tile.maxY : tile.minY
            return CGRect(x: frame.minX + tile.minX, y: frame.minY + y, width: tile.width, height: tile.height)
        }
    }
}

public final class LoomWallpaperMotion {
    public struct PictureKey: Hashable {
        public let width: Int
        public let height: Int
        public let colors: [[UInt32]]
        public let positions: [UInt64]

        public init(_ size: CGSize, _ colors: [[Float]], _ positions: [CGPoint]) {
            (width, height, self.colors) = (Int(size.width), Int(size.height), colors.map { $0.map(\.bitPattern) })
            self.positions = positions.flatMap { [Double($0.x).bitPattern, Double($0.y).bitPattern] }
        }
    }

    public struct Picture {
        public let bgra: [UInt8]
        public let width: Int
        public let height: Int

        public func frame(over area: CGRect) -> CGRect {
            area.insetBy(dx: -area.width / CGFloat(width - 2), dy: -area.height / CGFloat(height - 2))
        }
    }

    public var turn = 0
    private var colors: [[Float]] = [], size = CGSize.zero, phase = 0, from: [CGPoint] = [], steps: [CGFloat] = []
    private var started = 0.0, duration = 0.0
    private var shown: (step: CGFloat, picture: Picture)?

    public init() {}

    public func picture(colors: [[Float]], phase: Int, duration: Double, in frame: CGSize, at time: Double, reducesMotion: Bool = false) -> (picture: Picture, moving: Bool)? {
        var empty: [PictureKey: Picture] = [:]
        return picture(colors: colors, phase: phase, duration: duration, in: frame, at: time, reducesMotion: reducesMotion, cache: &empty, cachesStill: false)
    }

    public func picture(colors: [[Float]], phase: Int, duration: Double, in frame: CGSize, at time: Double, reducesMotion: Bool = false, cache: inout [PictureKey: Picture], cachesStill: Bool = true) -> (picture: Picture, moving: Bool)? {
        let size = LoomWallpaperGradient.imageSize(frame)
        guard size.width > 0, size.height > 0 else { return nil }
        if reducesMotion { steps = [] }
        var progress = step(at: time)
        if colors != self.colors || size != self.size && steps.isEmpty {
            (self.colors, self.phase, steps, shown) = (colors, phase, [], nil)
            progress = 1
        } else if phase != self.phase {
            from = positions(at: progress)
            self.duration = min(duration, LoomWallpaperGradient.maxDuration)
            steps = LoomWallpaperGradient.canAnimate(duration: duration, reducesMotion: reducesMotion) ? LoomWallpaperGradient.morphSteps(duration: self.duration) : []
            (self.phase, started, shown) = (phase, time, nil)
            progress = steps.first ?? 1
        }
        if size != self.size { (self.size, shown) = (size, nil) }
        if let shown, shown.step == progress { return (shown.picture, !steps.isEmpty) }
        let points = positions(at: progress), picture: Picture
        if cachesStill, steps.isEmpty {
            let key = PictureKey(size, colors, points)
            if let cached = cache[key] {
                picture = cached
            } else {
                let made = Self.picture(size, colors, points)
                if cache.count >= 4 { cache.removeAll(keepingCapacity: true) }
                cache[key] = made
                picture = made
            }
        } else {
            picture = Self.picture(size, colors, points)
        }
        shown = (progress, picture)
        return (picture, !steps.isEmpty)
    }

    private func positions(at step: CGFloat) -> [CGPoint] {
        let end = LoomWallpaperGradient.positions(phase)
        return steps.isEmpty ? end : LoomWallpaperGradient.morphedPositions(from: from, to: end, step: step)
    }

    private func step(at time: Double) -> CGFloat {
        guard !steps.isEmpty else { return 1 }
        let place = max(0, time - started) / duration
        if place >= 1 { steps = []; return 1 }
        let index = place * Double(steps.count - 1), low = Int(index), part = CGFloat(index - Double(low))
        return steps[low] + (steps[min(low + 1, steps.count - 1)] - steps[low]) * part
    }

    public static func picture(_ size: CGSize, _ colors: [[Float]], _ positions: [CGPoint]) -> Picture {
        let w = Int(size.width), h = Int(size.height)
        return Picture(bgra: LoomWallpaperGradient.paddedPixels(width: w, height: h, colors: colors, positions: positions), width: w + 2, height: h + 2)
    }
}
