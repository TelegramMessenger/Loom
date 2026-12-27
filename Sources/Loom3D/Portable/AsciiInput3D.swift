import CLoomBridge
import Foundation
import LoomSIMD

struct AsciiInput3D {
    var width: Int
    var height: Int
    var cols: Int
    var rows: Int
    var pixels: [UInt8]
    var depth: [Float]
    var info: [SIMD4<UInt8>]
    var config: Ascii3DConfig
    var cellWidth: Int = 6
    var cellHeight: Int = 10
    var time: Float = 0
    var background: UInt32 = 0
    var fogColor: UInt32 = 0
    var sets: [F4] = [F4(1, 0, 0, 1)]
    var tints: [F4] = [.zero]
    var fineLevel: Int = 1
    var fineRects: [F4] = []

    var valid: Bool {
        (1...16384).contains(width) && (1...16384).contains(height) &&
            cols > 0 && rows > 0 && cols <= width && rows <= height && cellWidth > 0 && cellHeight > 0 &&
            info.count == width * height && pixels.count == info.count * 4 &&
            (!(config.edges || config.outline > 0) || depth.count == info.count)
    }

    func sample(_ uv: SIMD2<Float>) -> F3 {
        var rgb = [Float](repeating: 0, count: 3)
        guard loom_ascii_3d_sample(pixels, pixels.count, width, height, uv.x, uv.y, &rgb, 3) == LOOM_BRIDGE_DONE else { return .zero }
        return F3(rgb[0], rgb[1], rgb[2])
    }
}

typealias AsciiCell3D = SIMD8<UInt8>

extension SIMD8 where Scalar == UInt8 {
    init(ink: F3, paper: F3, glyph: Int, mode: Float) {
        self.init(AsciiColor.byte(ink.x), AsciiColor.byte(ink.y), AsciiColor.byte(ink.z), UInt8(clamping: glyph),
                  AsciiColor.byte(paper.x), AsciiColor.byte(paper.y), AsciiColor.byte(paper.z), mode > 0.75 ? 2 : mode > 0.25 ? 1 : 0)
    }

    var ink: F3 { F3(Float(self[0]), Float(self[1]), Float(self[2])) / 255 }
    var paper: F3 { F3(Float(self[4]), Float(self[5]), Float(self[6])) / 255 }
    var glyph: Int { Int(self[3]) }
    var mode: Float { Float(self[7]) * 0.5 }
}
