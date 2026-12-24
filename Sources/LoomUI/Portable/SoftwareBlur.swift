import Foundation

enum LoomSoftwarePasses {
    static let maxPixels = 4096 * 4096
    static let maxSigma: Float = 16

    struct Bitmap {
        var width: Int
        var height: Int
        var pixels: [Float]
    }

    static func bitmap(bytes: [UInt8], width: Int, height: Int, stride: Int) -> Bitmap? {
        guard width > 0, height > 0, width <= maxPixels / height else { return nil }
        let rowBytes = width * 4
        guard stride >= rowBytes, bytes.count >= rowBytes, height - 1 <= (bytes.count - rowBytes) / stride else { return nil }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = y * stride
            let out = y * rowBytes
            for i in 0..<rowBytes { pixels[out + i] = Float(bytes[row + i]) / 255 }
        }
        return Bitmap(width: width, height: height, pixels: pixels)
    }

    static func rgbaBytes(_ bitmap: Bitmap) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: bitmap.pixels.count)
        for i in bytes.indices { bytes[i] = UInt8(max(0, min(255, (bitmap.pixels[i] * 255).rounded()))) }
        return bytes
    }

    static func downscaleFactor(largestRadius: Float, width: Int, height: Int, scale: CGFloat) -> Int {
        var factor = 1
        while largestRadius * Float(scale) / Float(factor) > maxSigma, width / (factor * 2) >= 2, height / (factor * 2) >= 2 { factor *= 2 }
        return factor
    }

    static func blur(_ bitmap: inout Bitmap, radius: Float, radiusY: Float, within: SIMD4<Float>?, extendsEdges: Bool,
                     linearLight: Bool, size: CGSize, scale: CGFloat) {
        let sigmaX = radius * Float(scale) * Float(bitmap.width) / Float(max(1, (size.width * scale).rounded(.up)))
        let sigmaY = radiusY * Float(scale) * Float(bitmap.height) / Float(max(1, (size.height * scale).rounded(.up)))
        guard max(sigmaX, sigmaY) > 0.01 || within != nil else { return }
        if linearLight { toLinear(&bitmap) }
        if let within { extend(&bitmap, within: within) }
        convolve(&bitmap, horizontal: true, kernel: kernel(sigma: sigmaX), extendsEdges: extendsEdges)
        convolve(&bitmap, horizontal: false, kernel: kernel(sigma: sigmaY), extendsEdges: extendsEdges)
        if linearLight { toGamma(&bitmap) }
    }

    static func kernel(sigma: Float) -> [Float] {
        guard sigma.isFinite, sigma > 0.01 else { return [1] }
        let reach = Int(min(4096, max(1, (sigma * 3).rounded(.up))))
        var weights = [Float](repeating: 0, count: reach * 2 + 1)
        var total: Float = 0
        for k in -reach...reach {
            let w = Float(exp(-Double(k * k) / Double(2 * sigma * sigma)))
            weights[k + reach] = w
            total += w
        }
        return weights.map { $0 / total }
    }

    static func extend(_ bitmap: inout Bitmap, within: SIMD4<Float>) {
        let w = bitmap.width, h = bitmap.height
        guard w > 0, h > 0 else { return }
        func clampEdge(_ value: Float, limit: Int, fallback: Int) -> Int {
            guard value.isFinite else { return value > 0 ? limit : (value < 0 ? 0 : fallback) }
            return Int(max(0, min(Float(limit), value)))
        }
        let minX = clampEdge((within.x * Float(w)).rounded(), limit: w - 1, fallback: 0)
        let minY = clampEdge((within.y * Float(h)).rounded(), limit: h - 1, fallback: 0)
        let maxX = max(minX, clampEdge((within.z * Float(w) - 0.5).rounded(.down), limit: w - 1, fallback: w - 1))
        let maxY = max(minY, clampEdge((within.w * Float(h) - 0.5).rounded(.down), limit: h - 1, fallback: h - 1))
        let source = bitmap.pixels
        var out = [Float](repeating: 0, count: source.count)
        for y in 0..<h {
            let sy = max(minY, min(maxY, y))
            for x in 0..<w {
                let sx = max(minX, min(maxX, x))
                let from = (sy * w + sx) * 4, to = (y * w + x) * 4
                out[to] = source[from]
                out[to + 1] = source[from + 1]
                out[to + 2] = source[from + 2]
                out[to + 3] = source[from + 3]
            }
        }
        bitmap.pixels = out
    }

    static func convolve(_ bitmap: inout Bitmap, horizontal: Bool, kernel: [Float], extendsEdges: Bool) {
        guard kernel.count > 1 else { return }
        let width = bitmap.width, height = bitmap.height
        guard width > 0, height > 0 else { return }
        let source = colors(bitmap.pixels, count: width * height)
        let lines = horizontal ? height : width, across = horizontal ? width : 1
        for line in stride(from: 0, to: lines, by: 4) {
            let starts = SIMD4(line, min(line + 1, lines - 1), min(line + 2, lines - 1), min(line + 3, lines - 1)) &* across
            convolve(source, starts, step: horizontal ? 1 : width, count: horizontal ? width : height, kernel, extendsEdges, into: &bitmap.pixels)
        }
    }

    private static func colors(_ pixels: [Float], count: Int) -> [SIMD4<Float>] {
        precondition(count <= pixels.count / 4)
        var colors = [SIMD4<Float>](repeating: .zero, count: count)
        for index in 0..<count {
            let place = index &* 4
            colors[index] = SIMD4(pixels[place], pixels[place &+ 1], pixels[place &+ 2], pixels[place &+ 3])
        }
        return colors
    }

    @inline(__always)
    private static func convolve(_ source: [SIMD4<Float>], _ starts: SIMD4<Int>, step: Int, count: Int, _ kernel: [Float], _ extendsEdges: Bool,
                                 into out: inout [Float]) {
        let (first, second, third, fourth) = (starts.x, starts.y, starts.z, starts.w)
        let reach = kernel.count / 2
        for index in 0..<count {
            var a = SIMD4<Float>.zero, b = a, c = a, d = a
            @inline(__always) func add(_ range: Range<Int>, from place: Int, by step: Int) {
                var offset = place * step
                for tap in range {
                    let weight = kernel[tap]
                    a += source[first &+ offset] * weight
                    b += source[second &+ offset] * weight
                    c += source[third &+ offset] * weight
                    d += source[fourth &+ offset] * weight
                    offset &+= step
                }
            }
            let low = min(kernel.count, max(0, reach - index)), high = max(low, min(kernel.count, count - index + reach))
            if extendsEdges { add(0..<low, from: 0, by: 0) }
            add(low..<high, from: index + low - reach, by: step)
            if extendsEdges { for tap in high..<kernel.count { add(tap..<(tap + 1), from: count - 1, by: step) } }
            put(d, fourth + index * step, &out)
            put(c, third + index * step, &out)
            put(b, second + index * step, &out)
            put(a, first + index * step, &out)
        }
    }

    @inline(__always)
    private static func put(_ color: SIMD4<Float>, _ index: Int, _ out: inout [Float]) {
        let place = index * 4
        out[place] = color.x
        out[place + 1] = color.y
        out[place + 2] = color.z
        out[place + 3] = color.w
    }

    static func toLinear(_ bitmap: inout Bitmap) {
        let steps = linearSteps
        var i = 0
        while i < bitmap.pixels.count {
            let a = bitmap.pixels[i + 3]
            if a > 0 {
                for c in 0..<3 {
                    let value = min(1, bitmap.pixels[i + c] / a), step = Int((max(0, value) * 255).rounded())
                    bitmap.pixels[i + c] = (Float(step) / 255 == value ? steps[step] : linear(value)) * a
                }
            }
            i += 4
        }
    }

    static func toGamma(_ bitmap: inout Bitmap) {
        var i = 0
        while i < bitmap.pixels.count {
            let a = bitmap.pixels[i + 3]
            if a > 0 {
                for c in 0..<3 { bitmap.pixels[i + c] = gamma(max(0, min(1, bitmap.pixels[i + c] / a))) * a }
            }
            i += 4
        }
    }

    private static let linearSteps = (0...255).map { linear(Float($0) / 255) }

    static func linear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : Float(pow(Double((c + 0.055) / 1.055), 2.4))
    }

    static func gamma(_ c: Float) -> Float {
        c <= 0.0031308 ? c * 12.92 : Float(1.055 * pow(Double(c), 1 / 2.4) - 0.055)
    }
}
