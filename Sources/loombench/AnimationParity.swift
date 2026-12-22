import Foundation

private struct ParityError: LocalizedError, CustomStringConvertible {
    let description: String
    var errorDescription: String? { description }
    init(_ description: String) { self.description = description }
}

private struct Coverage {
    var count = 0
    var left = Int.max
    var right = Int.min
    var minAlpha = 255
    var maxAlpha = 0

    mutating func record(x: Int, alpha: Int) {
        guard alpha != 0 else { return }
        count += 1
        left = min(left, x)
        right = max(right, x)
        minAlpha = min(minAlpha, alpha)
        maxAlpha = max(maxAlpha, alpha)
    }

    func check(_ name: String, frame: Int, layers: Int, x: Int, alpha: Int) throws {
        let expectedCount = layers * 12 * 12
        let lastX = x + (min(layers, 8) - 1) * 40 + 11
        guard count == expectedCount else {
            throw ParityError("\(name) frame \(frame): \(count) visible pixels, expected \(expectedCount)")
        }
        guard left == x, right == lastX else {
            throw ParityError("\(name) frame \(frame): x \(left)...\(right), expected \(x)...\(lastX)")
        }
        guard minAlpha >= alpha - 1, maxAlpha <= alpha + 1 else {
            throw ParityError("\(name) frame \(frame): alpha \(minAlpha)...\(maxAlpha), expected \(alpha) ± 1")
        }
    }
}

struct ParityCheck {
    var maxDelta = 0
    var differingPixels = 0

    mutating func compare(_ apple: [UInt8], _ loom: [UInt8], frame: Int, fps: Int, layers: Int) throws {
        let width = 512
        let byteCount = width * 512 * 4
        guard apple.count == byteCount, loom.count == byteCount else {
            throw ParityError("Frame \(frame): expected two 512 × 512 BGRA buffers")
        }
        guard fps == 60 || fps == 120, (0...fps).contains(frame), layers == 1 || layers == 64 else {
            throw ParityError("Invalid parity case: frame \(frame), \(fps) fps, \(layers) layers")
        }

        var appleCoverage = Coverage()
        var loomCoverage = Coverage()
        for offset in stride(from: 0, to: byteCount, by: 4) {
            let a = Int(apple[offset + 3])
            let b = Int(loom[offset + 3])
            let blue = abs(Int(apple[offset]) - Int(loom[offset]))
            let green = abs(Int(apple[offset + 1]) - Int(loom[offset + 1]))
            let red = abs(Int(apple[offset + 2]) - Int(loom[offset + 2]))
            let delta = max(max(blue, green), max(red, abs(a - b)))
            let x = offset / 4 % width
            if delta != 0 {
                maxDelta = max(maxDelta, delta)
                differingPixels += 1
                guard delta <= 1 else {
                    throw ParityError("Frame \(frame): channel delta \(delta) at (\(x), \(offset / 4 / width)) exceeds 1")
                }
            }
            appleCoverage.record(x: x, alpha: a)
            loomCoverage.record(x: x, alpha: b)
        }

        let x = 8 + 120 * frame / fps
        let alpha = Int((255 * (0.25 + 0.75 * Double(frame) / Double(fps))).rounded())
        try appleCoverage.check("Apple", frame: frame, layers: layers, x: x, alpha: alpha)
        try loomCoverage.check("Loom", frame: frame, layers: layers, x: x, alpha: alpha)
    }
}
