import Foundation
@testable import Loom3D
import LoomSIMD
import XCTest

final class AsciiFastPathTests: XCTestCase {
    private func referencePicture(_ image: AsciiImage3D, _ width: Int, _ height: Int) -> [UInt8] {
        let frame = image.frame, cw = frame.cellWidth, ch = frame.cellHeight
        func mix(_ a: F3, _ b: F3, _ share: Float) -> F3 { a * (1 - share) + b * share }
        return (0..<height).flatMap { y in
            (0..<width).flatMap { x -> [UInt8] in
                let col = x / cw, row = y / ch, index = row * frame.cols + col, cell = image.coarse[index]
                let u = Float(x) + 0.5, v = Float(y) + 0.5
                let px = max(0, u / Float(cw) - 0.5), py = max(0, v / Float(ch) - 0.5), left = Int(px), top = Int(py)
                func paper(_ x: Int, _ y: Int) -> F3 { image.coarse[min(y, frame.rows - 1) * frame.cols + min(x, frame.cols - 1)].paper }
                let upper = mix(paper(left, top), paper(left + 1, top), px - Float(left))
                let lower = mix(paper(left, top + 1), paper(left + 1, top + 1), px - Float(left))
                let base = frame.config.crisp ? cell.paper : mix(upper, lower, py - Float(top))
                var color = mix(base, cell.ink, image.atlas.coverage(cell.glyph, x - col * cw, y - row * ch))
                if frame.config.vignette > 0 {
                    let place = frame.config.crisp ? SIMD2(Float(col * cw) + Float(cw) * 0.5, Float(row * ch) + Float(ch) * 0.5) : SIMD2(u, v)
                    let q = place / SIMD2(Float(width), Float(height)) * 2 - 1
                    color *= 1 - frame.config.vignette * 0.225 * (q.x * q.x + q.y * q.y)
                }
                func byte(_ value: Float) -> UInt8 { UInt8(value > 0 ? (min(value, 1) * 255).rounded(.toNearestOrEven) : 0) }
                return [byte(color.x), byte(color.y), byte(color.z), 255]
            }
        }
    }

    func testDisplayByteMatchesPowForThresholdsAndSamples() {
        func reference(_ value: Float) -> UInt8 {
            AsciiColor.byte(value > 0 ? pow(value, 1 / 2.2) : 0)
        }
        for edge in [-1, -Float.ulpOfOne, -0.0, 0.0, Float.leastNonzeroMagnitude, Float.ulpOfOne, 1 - Float.ulpOfOne, 1.0, 1.5, Float.infinity] as [Float] {
            XCTAssertEqual(AsciiColor.displayByte(edge), reference(edge), "edge \(edge)")
        }
        XCTAssertEqual(AsciiColor.displayByte(.nan), 0)
        for bucket in 0...4096 {
            let v = Float(bucket) / 4096
            for sample in [v.nextDown, v, v.nextUp] {
                XCTAssertEqual(AsciiColor.displayByte(sample), reference(sample), "bucket \(bucket)")
            }
        }
        for i in 0...10000 {
            let t = Float(i) / 10000
            let linear = t * t * t
            XCTAssertEqual(AsciiColor.displayByte(t), reference(t))
            XCTAssertEqual(AsciiColor.displayByte(linear), reference(linear))
        }
    }

    func testEdgesFollowFormulaForAlignedWidthsAndReuseScratch() {
        var random = AsciiRandom(state: 7)
        var scratch = AsciiEdges3D.Scratch()
        var result: [UInt8] = [9, 9, 9]
        for (width, height) in [(4, 1), (8, 2), (12, 4), (24, 10), (16, 7), (48, 12), (4, 5)] {
            let input = asciiFrame(&random, cols: 1, rows: 1, width: width, height: height)
            let expected = asciiEdges(input)
            AsciiEdges3D.run(input, scratch: &scratch, into: &result)
            XCTAssertEqual(result, expected, "\(width) x \(height)")
        }
        XCTAssertGreaterThan(scratch.bytes, 0)
        scratch.clear()
        XCTAssertEqual(scratch.bytes, 0)
    }

    func testPictureMatchesFormulaForAlignedCellsAndStrongVignette() {
        var random = AsciiRandom(state: 11)
        for (cw, cols) in [(4, 4), (8, 4), (12, 4), (4, 23), (8, 13), (6, 11)] {
            for crisp in [false, true] {
                for vignette in [Float(0), Float(0.5), Float(2.5)] {
                    let rows = 3, ch = 8
                    var input = asciiFrame(&random, cols: cols, rows: rows, width: cols * 6, height: rows * 8)
                    input.cellWidth = cw
                    input.cellHeight = ch
                    input.config.crisp = crisp
                    input.config.vignette = vignette
                    let atlas = AsciiMasks3D(slot: SIMD2(cw, ch), config: input.config) { text, w, h, _ in
                        (0..<w * h).map { i in
                            let k = (i + Int(text.unicodeScalars.first?.value ?? 0)) % 7
                            return k == 0 ? 0 : k == 1 ? 255 : UInt8(k * 37)
                        }
                    }
                    let coarse = (0..<(cols * rows)).map { _ in
                        AsciiCell3D(ink: F3(random.unit(), random.unit(), random.unit()),
                                    paper: F3(random.unit(), random.unit(), random.unit()),
                                    glyph: random.below(atlas.glyphs.all.count), mode: 0)
                    }
                    let image = AsciiImage3D(frame: input, atlas: atlas, coarse: coarse, fine: nil, detail: [])
                    var pixels: [UInt8] = []
                    let width = cols * cw, height = rows * ch
                    image.compose(width: width, height: height, pixels: &pixels)
                    XCTAssertEqual(pixels, referencePicture(image, width, height), "cw=\(cw) crisp=\(crisp) vig=\(vignette)")
                }
            }
        }
    }

    func testCellsFastPathMatchesGeneralPathAcrossStyles() {
        var random = AsciiRandom(state: 19)
        let cols = 6, rows = 4
        var input = asciiFrame(&random, cols: cols, rows: rows, width: cols * 6, height: rows * 8)
        input.sets = [AsciiNodeSets.defaults]
        input.tints = [.zero]
        for i in input.info.indices { input.info[i].z = 0 }
        input.config.edges = true
        input.config.outline = 0.6
        input.config.hueShift = 0.35
        input.config.fog = SIMD2(4, 30)
        input.config.aerial = 0.4
        input.config.stars = 0.3
        input.config.animate = true
        input.time = 2.25
        let glyphs = AsciiGlyphSet(config: input.config) { _ in true }
        var fastCells = AsciiCells3D()
        let fast = fastCells.analyze(input, glyphs: glyphs)

        var generalInput = input
        generalInput.sets = [F4(1, 0, 0, 1), F4(0.99, 0, 0, 1)]
        var generalCells = AsciiCells3D()
        let general = generalCells.analyze(generalInput, glyphs: glyphs)

        XCTAssertEqual(fast.count, general.count)
        for i in fast.indices {
            XCTAssertEqual(fast[i].glyph, general[i].glyph, "glyph \(i)")
            XCTAssertEqual(fast[i].ink, general[i].ink, "ink \(i)")
            XCTAssertEqual(fast[i].paper, general[i].paper, "paper \(i)")
            XCTAssertEqual(fast[i].mode, general[i].mode, "mode \(i)")
        }
    }

    func testCellsAtTheFarthestDepthKeepTheirStyle() throws {
        func cell(_ style: AsciiNodeStyle, _ change: (inout AsciiInput3D) -> Void = { _ in }) throws -> AsciiCell3D {
            var input = AsciiInput3D(width: 6, height: 8, cols: 1, rows: 1, pixels: Array(repeating: [128, 128, 128, 255], count: 48).flatMap { $0 },
                                     depth: Array(repeating: 1, count: 48), info: Array(repeating: SIMD4(255, style.rawValue, 0, 128), count: 48), config: Ascii3DConfig())
            input.config.stars = 0
            change(&input)
            var cells = AsciiCells3D()
            return try XCTUnwrap(cells.analyze(input, glyphs: AsciiGlyphSet(config: input.config) { _ in true }).first)
        }
        let plain = try cell(.standard)
        XCTAssertEqual(try cell(.grass).ink, plain.ink)
        XCTAssertLessThan(try cell(.grass) { $0.config.groundDim = 1 }.ink.y, plain.ink.y)
        XCTAssertEqual(try cell(.hero) { $0.config.focus = 1 }.ink, plain.ink)
        func divided(_ style: AsciiNodeStyle) throws -> Float {
            try cell(style) {
                $0.fineLevel = 2
                $0.fineRects = [F4(0, 0, 1, 1)]
            }.mode
        }
        XCTAssertEqual(try divided(.standardDetail), 0.5)
        XCTAssertEqual(try divided(.standard), 0)
    }
}
