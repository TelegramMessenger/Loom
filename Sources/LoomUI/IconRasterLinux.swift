#if !canImport(AppKit)
import Foundation
import LoomCore
import LoomGeometry

extension LoomIconRasterBackend {
    static func raster(_ vector: LoomVector, width pw: Int, height ph: Int, size: CGSize, mask: Bool) -> LoomPixelImage? {
        if mask {
            var pixels = [UInt8](repeating: 0, count: pw * ph)
            paint(vector.content, intoMask: &pixels, width: pw, height: ph, size: size)
            return LoomPixelImage(maskWidth: pw, height: ph, bytesPerRow: pw, pixels: pixels)
        }
        let row = pw * 4
        var pixels = [UInt8](repeating: 0, count: row * ph)
        paint(vector.content, intoRGBA: &pixels, width: pw, height: ph, row: row, size: size)
        return LoomPixelImage(width: pw, height: ph, bytesPerRow: row, pixels: pixels)
    }

    static func tint(_ bitmap: LoomIconBitmap, fill: LoomColor) -> LoomPixelImage? {
        let width = bitmap.image.width, height = bitmap.image.height
        let row = width * 4
        var pixels = [UInt8](repeating: 0, count: row * height)
        let fr = UInt8(max(0, min(255, (fill.red * 255).rounded())))
        let fg = UInt8(max(0, min(255, (fill.green * 255).rounded())))
        let fb = UInt8(max(0, min(255, (fill.blue * 255).rounded())))
        let fa = fill.alpha
        for y in 0 ..< height {
            for x in 0 ..< width {
                let alpha: UInt8
                if bitmap.image.bitsPerPixel == 8 {
                    alpha = bitmap.image.pixels[y * bitmap.image.bytesPerRow + x]
                } else {
                    alpha = bitmap.image.pixels[y * bitmap.image.bytesPerRow + x * 4 + 3]
                }
                let a = UInt8(max(0, min(255, (CGFloat(alpha) * fa).rounded())))
                let i = y * row + x * 4
                pixels[i] = UInt8((Int(fb) * Int(a) + 127) / 255)
                pixels[i + 1] = UInt8((Int(fg) * Int(a) + 127) / 255)
                pixels[i + 2] = UInt8((Int(fr) * Int(a) + 127) / 255)
                pixels[i + 3] = a
            }
        }
        return LoomPixelImage(width: width, height: height, bytesPerRow: row, pixels: pixels)
    }

    private static func paint(_ content: VectorContent, intoMask pixels: inout [UInt8], width: Int, height: Int, size: CGSize) {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        paint(content, intoRGBA: &rgba, width: width, height: height, row: width * 4, size: size)
        for y in 0 ..< height {
            for x in 0 ..< width {
                pixels[y * width + x] = rgba[(y * width + x) * 4 + 3]
            }
        }
    }

    private static func paint(_ content: VectorContent, intoRGBA pixels: inout [UInt8], width: Int, height: Int, row: Int, size: CGSize) {
        let sx = size.width > 0 ? CGFloat(width) / size.width : 1
        let sy = size.height > 0 ? CGFloat(height) / size.height : 1
        for node in content.nodes where !node.group {
            var points: [(CGFloat, CGFloat)] = []
            var k = Int(node.pointStart)
            for i in Int(node.verbStart)..<Int(node.verbStart + node.verbCount) {
                let verb = VectorVerb(rawValue: content.verbs[i]) ?? .close
                switch verb {
                case .move, .line:
                    points.append((CGFloat(content.points[k]) * sx, CGFloat(content.points[k + 1]) * sy))
                    k += 2
                case .quad:
                    k += 4
                case .cubic:
                    k += 6
                case .close:
                    break
                }
            }
            guard points.count >= 3 else { continue }
            let color = fillColor(node)
            fill(points, evenOdd: node.evenOdd, color: color, opacity: node.fillOpacity * node.opacity, into: &pixels, width: width, height: height, row: row)
            if node.strokeWidth > 0, node.strokeOpacity > 0 {
                stroke(points, width: CGFloat(node.strokeWidth) * (sx + sy) / 2, color: strokeColor(node), opacity: node.strokeOpacity * node.opacity, into: &pixels, width: width, height: height, row: row)
            }
        }
    }

    private static func fillColor(_ node: VectorNode) -> (UInt8, UInt8, UInt8, UInt8) {
        switch node.fill {
        case .none: return (0, 0, 0, 0)
        case .current: return (0, 0, 0, 255)
        case .gradient: return (0, 0, 0, 255)
        case let .color(c): return (UInt8(c >> 24), UInt8((c >> 16) & 0xff), UInt8((c >> 8) & 0xff), UInt8(c & 0xff))
        }
    }

    private static func strokeColor(_ node: VectorNode) -> (UInt8, UInt8, UInt8, UInt8) {
        switch node.stroke {
        case .none: return (0, 0, 0, 0)
        case .current: return (0, 0, 0, 255)
        case .gradient: return (0, 0, 0, 255)
        case let .color(c): return (UInt8(c >> 24), UInt8((c >> 16) & 0xff), UInt8((c >> 8) & 0xff), UInt8(c & 0xff))
        }
    }

    private static func fill(_ points: [(CGFloat, CGFloat)], evenOdd: Bool, color: (UInt8, UInt8, UInt8, UInt8), opacity: Float, into pixels: inout [UInt8], width: Int, height: Int, row: Int) {
        guard color.3 > 0, opacity > 0 else { return }
        for y in 0 ..< height {
            let py = CGFloat(y) + 0.5
            var hits: [CGFloat] = []
            for i in 0 ..< points.count {
                let a = points[i], b = points[(i + 1) % points.count]
                if (a.1 <= py && b.1 > py) || (b.1 <= py && a.1 > py) {
                    let t = (py - a.1) / (b.1 - a.1)
                    hits.append(a.0 + t * (b.0 - a.0))
                }
            }
            hits.sort()
            if evenOdd {
                var i = 0
                while i + 1 < hits.count {
                    cover(from: hits[i], to: hits[i + 1], y: y, color: color, opacity: opacity, into: &pixels, width: width, row: row)
                    i += 2
                }
            } else if hits.count >= 2 {
                cover(from: hits[0], to: hits[hits.count - 1], y: y, color: color, opacity: opacity, into: &pixels, width: width, row: row)
            }
        }
    }

    private static func stroke(_ points: [(CGFloat, CGFloat)], width strokeWidth: CGFloat, color: (UInt8, UInt8, UInt8, UInt8), opacity: Float, into pixels: inout [UInt8], width: Int, height: Int, row: Int) {
        guard color.3 > 0, opacity > 0, strokeWidth > 0 else { return }
        let radius = strokeWidth / 2
        for y in 0 ..< height {
            for x in 0 ..< width {
                let px = CGFloat(x) + 0.5, py = CGFloat(y) + 0.5
                var best = CGFloat.greatestFiniteMagnitude
                for i in 0 ..< points.count {
                    best = min(best, distance(px, py, points[i], points[(i + 1) % points.count]))
                }
                if best <= radius {
                    blend(x: x, y: y, color: color, opacity: opacity, into: &pixels, row: row)
                }
            }
        }
    }

    private static func distance(_ px: CGFloat, _ py: CGFloat, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) -> CGFloat {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let length = dx * dx + dy * dy
        if length == 0 { return hypot(px - a.0, py - a.1) }
        let t = max(0, min(1, ((px - a.0) * dx + (py - a.1) * dy) / length))
        return hypot(px - (a.0 + t * dx), py - (a.1 + t * dy))
    }

    private static func cover(from x0: CGFloat, to x1: CGFloat, y: Int, color: (UInt8, UInt8, UInt8, UInt8), opacity: Float, into pixels: inout [UInt8], width: Int, row: Int) {
        let start = max(0, Int(min(x0, x1).rounded(.down)))
        let end = min(width, Int(max(x0, x1).rounded(.up)))
        guard start < end else { return }
        for x in start ..< end {
            blend(x: x, y: y, color: color, opacity: opacity, into: &pixels, row: row)
        }
    }

    private static func blend(x: Int, y: Int, color: (UInt8, UInt8, UInt8, UInt8), opacity: Float, into pixels: inout [UInt8], row: Int) {
        let i = y * row + x * 4
        let a = UInt8(max(0, min(255, (Float(color.3) * opacity).rounded())))
        pixels[i] = color.2
        pixels[i + 1] = color.1
        pixels[i + 2] = color.0
        pixels[i + 3] = a
    }
}
#endif
