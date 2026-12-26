import Foundation
@testable import Loom3D
import LoomSIMD
import XCTest

final class AsciiReferenceTests: XCTestCase {
    func testEdgesFollowTheirFormulaForEveryWidth() {
        var random = AsciiRandom(state: 1), found = Set<UInt8>()
        for width in 1...21 {
            for height in [1, 2, 3, 4, 7, 12] {
                let input = asciiFrame(&random, cols: 1, rows: 1, width: width, height: height), expected = asciiEdges(input)
                var search = AsciiEdges3D(input), result = [UInt8](repeating: 9, count: width % 2 == 0 ? width * height : 0)
                search.find(into: &result)
                XCTAssertEqual(result, expected, "\(width) x \(height)")
                found.formUnion(result)
            }
        }
        XCTAssertEqual(found, Set(0...8))
    }

    static func picture(_ image: AsciiImage3D, _ width: Int, _ height: Int) -> [UInt8] {
        let frame = image.frame, cw = frame.cellWidth, ch = frame.cellHeight, block = frame.fineLevel * frame.fineLevel
        func quantize(_ color: F3) -> F3 {
            guard frame.config.levels >= 2 else { return color }
            let steps = Float(frame.config.levels - 1)
            return F3((color.x * steps).rounded(), (color.y * steps).rounded(), (color.z * steps).rounded()) / steps
        }
        func mix(_ a: F3, _ b: F3, _ share: Float) -> F3 { a * (1 - share) + b * share }
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let col = x / cw, row = y / ch, index = row * frame.cols + col, cell = image.coarse[index]
            let u = Float(x) + 0.5, v = Float(y) + 0.5
            var color: F3
            if cell.mode == 1 {
                let uv = SIMD2(u, v) / SIMD2(Float(frame.cols * cw), Float(frame.rows * ch))
                let p = min(frame.height - 1, Int(uv.y * Float(frame.height))) * frame.width + min(frame.width - 1, Int(uv.x * Float(frame.width)))
                color = frame.sample(uv) * frame.sets[Int(frame.info[p].z)].x
            } else if cell.mode == 0.5, let fine = image.fine {
                let level = frame.fineLevel, w = max(1, cw / level), h = max(1, ch / level)
                let sx = min(x / w, (col + 1) * level - 1), sy = min(y / h, (row + 1) * level - 1)
                let start = image.coarse[..<index].count { $0.mode == 0.5 } * block
                let part = image.detail[start + (sy - row * level) * level + sx - col * level]
                color = mix(quantize(part.paper), quantize(part.ink), fine.coverage(part.glyph, min(x - sx * w, w - 1), min(y - sy * h, h - 1)))
            } else {
                let px = max(0, u / Float(cw) - 0.5), py = max(0, v / Float(ch) - 0.5), left = Int(px), top = Int(py)
                func paper(_ x: Int, _ y: Int) -> F3 { image.coarse[min(y, frame.rows - 1) * frame.cols + min(x, frame.cols - 1)].paper }
                let upper = mix(paper(left, top), paper(left + 1, top), px - Float(left)), lower = mix(paper(left, top + 1), paper(left + 1, top + 1), px - Float(left))
                let base = frame.config.crisp ? cell.paper : mix(upper, lower, py - Float(top))
                color = mix(quantize(base), quantize(cell.ink), image.atlas.coverage(cell.glyph, x - col * cw, y - row * ch))
            }
            if frame.config.vignette > 0 {
                let place = frame.config.crisp ? SIMD2(Float(col * cw) + Float(cw) * 0.5, Float(row * ch) + Float(ch) * 0.5) : SIMD2(u, v)
                let q = place / SIMD2(Float(width), Float(height)) * 2 - 1
                color *= 1 - frame.config.vignette * 0.225 * (q.x * q.x + q.y * q.y)
            }
            func byte(_ value: Float) -> UInt8 { UInt8(value > 0 ? (min(value, 1) * 255).rounded(.toNearestOrEven) : 0) }
            return [byte(color.x), byte(color.y), byte(color.z), 255]
        }
        return (0..<width * height).flatMap { pixel($0 % width, $0 / width) }
    }

    func testThePictureFollowsItsFormulaForEveryLook() {
        var random = AsciiRandom(state: 2), modes = Set<Float>()
        for look in 0..<96 {
            let isTiny = look >= 48, cols = 1 + random.below(5), rows = isTiny ? 1 : 1 + random.below(4)
            let cell = isTiny ? SIMD2(4 * (1 + random.below(4)), 16) : SIMD2(4 + random.below(9), 6 + random.below(9))
            var input = asciiFrame(&random, cols: cols, rows: rows, width: cols * 6, height: rows * 8)
            (input.cellWidth, input.cellHeight, input.fineLevel) = (cell.x, cell.y, 1 + look % 4)
            input.config.crisp = look % 2 == 0
            input.config.levels = look % 3 == 0 ? 2 + random.below(6) : 0
            input.config.vignette = look % 5 < 2 ? random.unit() : 0
            func masks(_ slot: SIMD2<Int>) -> AsciiMasks3D {
                AsciiMasks3D(slot: slot, config: input.config) { text, w, h, _ in
                    (0..<w * h).map { i in [0, 255, UInt8(truncatingIfNeeded: i * 31 + Int(text.unicodeScalars.first?.value ?? 0) * 7)][(i + text.unicodeScalars.count) % 3] }
                }
            }
            func cells(_ count: Int, _ modes: [Float]) -> [AsciiCell3D] {
                (0..<count).map { _ in
                    AsciiCell3D(ink: F3(random.unit(), random.unit(), random.unit()), paper: F3(random.unit(), random.unit(), random.unit()),
                                glyph: random.below(40), mode: modes[random.below(modes.count)])
                }
            }
            let isDivided = input.fineLevel > 1, coarse = cells(cols * rows, isDivided ? [0, 0, 0.5, 1] : [0, 0, 1])
            let fine = isDivided ? masks(SIMD2(max(2, cell.x / input.fineLevel), max(2, cell.y / input.fineLevel))) : nil
            let detail = cells(coarse.count { $0.mode == 0.5 } * input.fineLevel * input.fineLevel, [0])
            let image = AsciiImage3D(frame: input, atlas: masks(cell), coarse: coarse, fine: fine, detail: detail)
            let width = max(1, cols * cell.x - random.below(cell.x)), height = isTiny ? 1 + random.below(5) : max(1, rows * cell.y - random.below(cell.y))
            var pixels: [UInt8] = []
            image.compose(width: width, height: height, pixels: &pixels)
            XCTAssertEqual(pixels, Self.picture(image, width, height), "look \(look)")
            modes.formUnion(coarse.map(\.mode))
        }
        XCTAssertEqual(modes, [0, 0.5, 1])
    }
}
