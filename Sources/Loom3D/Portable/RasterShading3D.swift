import Foundation
import LoomSIMD

struct RasterSurface3D {
    static let unlit: UInt8 = 0
    static let glyphs: UInt8 = 3
    static let faintestHighlight: Float = -20

    let roughnessByte: UInt8, metalnessByte: UInt8
    var kind: UInt8
    var asciiStyle: UInt8 = 0
    var asciiSet: UInt8 = 0
    var metalness: Float = 0
    var gloss: Float = 0
    var shininess: Float = 0
    var highlightEdge: Float = 0
    var texture = -1
    var normalMap = -1
    var normalScale: Float = 1
    var finishMap = -1
    var glyph = -1
    var motion: Float = 0
    var cutout = false
    var culls = true
    var flipsBack = false
    var casts = true
    var receives = true
    var shader = -1
    static let shadedAtVertices = -2
    enum Side { case both, front, back }
    var side = Side.both
    var finish = -1

    init(material: UInt8, roughness: UInt8, metalness: UInt8, ascii: Bool = false) {
        kind = material == SceneMaterialShader.kind && !ascii ? 1 : material & 3
        (roughnessByte, metalnessByte) = (roughness, metalness)
        let rough = Float(roughness) / 255
        self.metalness = Float(metalness) / 255
        gloss = 1 - rough
        shininess = exp2(10 * gloss + 1)
        highlightEdge = exp2(Self.faintestHighlight / shininess)
    }
}

enum RasterMath3D {
    @inline(__always)
    static func dot(_ a: F4, _ b: F4) -> Float {
        let parts = a * b
        return parts.x + parts.y + parts.z
    }

    @inline(__always)
    static func unit(_ v: F4) -> F4 {
        let squared = dot(v, v)
        return squared > 0 ? v / squared.squareRoot() : v
    }

    @inline(__always)
    static func share(_ v: F4) -> F4 {
        let low = F4.zero.replacing(with: v, where: v .>= 0)
        return F4(repeating: 1).replacing(with: low, where: low .< 1)
    }
}
