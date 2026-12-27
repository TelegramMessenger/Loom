import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI

struct Heavy {
    static let names = [
        "box-small-10", "box-window-20", "box-large-20", "gauss-small-4", "gauss-window-8", "gauss-large-16", "light-window-8",
        "photo-down", "photo-up", "photo-turned", "photo-same", "window", "icon", "avatar", "shapes", "ink-same", "ink-scaled", "ink-turned", "layers",
    ]

    static let sign = "M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zM11 6h2v7h-2zM11 15h2v2h-2z"

    let name: String
    let runs: Int?
    var cases: Cases

    private func measure(_ body: () -> Void) {
        guard let runs else { exit(0) }
        body()
        var times: [Double] = []
        for _ in 0 ..< runs {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
        }
        times.sort()
        if !times.isEmpty { print("swift", times[0], times[times.count / 2], times[times.count - 1]) }
    }

    mutating func run() {
        let parts = name.split(separator: "-").map(String.init)
        switch parts[0] {
        case "box", "gauss", "light": blur(parts[0], parts[1], Double(parts[2])!)
        case "shapes": shapes()
        case "ink": ink(parts[1])
        case "layers": layers()
        default: picture()
        }
    }

    private mutating func blur(_ kind: String, _ size: String, _ radius: Double) {
        let (width, height) = ["small": (64, 64), "window": (1280, 800)][size] ?? (3840, 2160)
        let source = cases.noise(width, height)
        if kind == "box" {
            let kernel = LoomImageBlur.kernelSize(radius: radius)!
            func blurred() -> [UInt8] {
                var pixels = source
                LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: width * 4, kernel: kernel)
                return pixels
            }
            measure { _ = blurred() }
            cases.add(box: source, blurred(), [width, height, width * 4, kernel, 3])
            return
        }
        let bitmap = LoomSoftwarePasses.bitmap(bytes: source, width: width, height: height, stride: width * 4)!, size = CGSize(width: Double(width), height: Double(height))
        func blurred() -> LoomSoftwarePasses.Bitmap {
            var result = bitmap
            LoomSoftwarePasses.blur(&result, radius: Float(radius), radiusY: Float(radius), within: nil, extendsEdges: true, linearLight: kind == "light", size: size, scale: 1)
            return result
        }
        measure { _ = blurred() }
        cases.add(gauss: bitmap, blurred(), radius: (Float(radius), Float(radius)), within: nil, extends: true, light: kind == "light", size: size, scale: 1)
    }

    private mutating func photo(_ width: Int, _ height: Int) -> LoomPixelImage {
        LoomPixelGrid(width: width, height: height, bytesPerRow: width * 4, pixels: cases.noise(width, height)).image!
    }

    private mutating func drawing() -> LoomPictureDrawing {
        func size(_ width: Double, _ height: Double) -> CGSize { CGSize(width: width, height: height) }
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect { CGRect(x: x, y: y, width: width, height: height) }
        switch name {
        case "photo-down":
            var drawing = LoomPictureDrawing(size: size(1280, 960), scale: 1, isOpaque: true)
            drawing.draw(photo(4032, 3024), in: rect(0, 0, 1280, 960), quality: .high)
            return drawing
        case "photo-up":
            var drawing = LoomPictureDrawing(size: size(1200, 800), scale: 2, isOpaque: true)
            drawing.draw(photo(600, 400), in: rect(0, 0, 1200, 800), quality: .high)
            return drawing
        case "photo-turned":
            var drawing = LoomPictureDrawing(size: size(1280, 800), scale: 1, isOpaque: false)
            drawing.transform = CGAffineTransform(a: 0.98, b: 0.17, c: -0.17, d: 0.98, tx: 90, ty: -60)
            drawing.draw(photo(2000, 1250), in: rect(0, 0, 1280, 800), quality: .high)
            return drawing
        case "photo-same":
            var drawing = LoomPictureDrawing(size: size(2560, 1600), scale: 1, isOpaque: false)
            drawing.draw(photo(2560, 1600), in: rect(0, 0, 2560, 1600), quality: .high)
            return drawing
        case "icon":
            var drawing = LoomPictureDrawing(size: size(24, 24), scale: 2, isOpaque: false)
            drawing.clip(to: rect(0, 0, 24, 24), path: Self.sign, box: size(24, 24))
            drawing.fill(rect(0, 0, 24, 24), LoomColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
            return drawing
        case "avatar":
            var drawing = LoomPictureDrawing(size: size(40, 40), scale: 2, isOpaque: false)
            drawing.clip(to: rect(0, 0, 40, 40), cornerRadius: 20)
            drawing.draw(photo(160, 160), in: rect(0, 0, 40, 40), quality: .high)
            return drawing
        default:
            var drawing = LoomPictureDrawing(size: size(1280, 800), scale: 2, isOpaque: true)
            drawing.fill(rect(0, 0, 1280, 800), LoomColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))
            drawing.fillGradient([LoomColor(red: 0.6, green: 0.8, blue: 0.7, alpha: 1), LoomColor(red: 0.8, green: 0.7, blue: 0.9, alpha: 1), LoomColor(red: 0.9, green: 0.9, blue: 0.6, alpha: 1)], locations: nil, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 1280, y: 800))
            let avatar = photo(160, 160)
            for row in 0 ..< 14 {
                let top = Double(row) * 56 + 8
                drawing.isolated { chat in
                    chat.clip(to: rect(12, top, 48, 48), cornerRadius: 24)
                    chat.draw(avatar, in: rect(12, top, 48, 48), quality: .high)
                }
                for line in 0 ..< 3 { drawing.fill(rect(72, top + Double(line) * 16 + 2, 180 - Double(line) * 30, 10), LoomColor(red: 0.3, green: 0.3, blue: 0.35, alpha: 0.6)) }
                drawing.fillEllipse(rect(270, top + 14, 20, 20), LoomColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
                drawing.isolated { bubble in
                    bubble.clip(to: rect(340 + Double(row % 2) * 420, top, 480, 48), cornerRadius: 16)
                    bubble.fill(rect(340, top, 900, 48), LoomColor(red: 1, green: 1, blue: 1, alpha: 0.9))
                }
                drawing.isolated { icon in
                    icon.clip(to: rect(1244, top + 12, 24, 24), path: Self.sign, box: size(24, 24))
                    icon.fill(rect(1244, top + 12, 24, 24), LoomColor(red: 0.5, green: 0.5, blue: 0.6, alpha: 1))
                }
            }
            return drawing
        }
    }

    private mutating func picture() {
        let drawing = drawing()
        var grids: [ObjectIdentifier: LoomPixelGrid] = [:]
        for step in drawing.steps { if case let .image(image, _, _) = step.content { grids[ObjectIdentifier(image)] = LoomPixelGrid(image) } }
        func painted() -> LoomSoftwarePicture { LoomSoftwarePicture(drawing, grid: { grids[ObjectIdentifier($0)] })! }
        measure { _ = painted() }
        cases.answers.add(name, painted().pixels)
    }

    private mutating func ink(_ kind: String) {
        let whole = CGRect(x: 0, y: 0, width: 2560, height: 1600), picture = kind == "same" ? photo(2560, 1600) : photo(1200, 750)
        let transform = kind == "turned" ? LoomTransform(a: 0.98, b: 0.17, c: -0.17, d: 0.98, tx: 90, ty: -60) : .identity
        func drawn() -> LoomContextInkRaster {
            let raster = LoomContextInkRaster(canvas: LoomLayerCanvas(covering: whole)!, region: whole, scale: 1, texts: LoomContextTexts())
            raster.concatenate(transform)
            raster.draw(picture, in: whole)
            return raster
        }
        measure { _ = drawn() }
        var log = LayerLog()
        log.add(edges: whole)
        log.add(picture, in: whole, transform)
        cases.write(6, [0, 0, 2560, 1600], log, cases.bytes(drawn().canvas))
    }

    private mutating func layers() {
        let whole = CGRect(x: 0, y: 0, width: 2560, height: 1600), scale = LoomTransform(scaleX: 2, y: 2)
        let avatar = photo(160, 160), text = photo(600, 40)
        let white = LoomColor(red: 1, green: 1, blue: 1, alpha: 0.9), blue = LoomColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        var log = LayerLog(), stack: [LoomLayerCanvas] = []
        func fill(_ rect: CGRect, _ radius: CGFloat, _ color: LoomColor) {
            log.add(6, 0)
            log.add(color)
            log.add(stack[stack.count - 1].covered(LoomLayerRaster.box(rect, scale)))
            log.add(scale.inverted())
            log.add(round: rect, radius, .all, scale)
            let round = LoomLayerRaster.Round(rect, radius: radius, scale)
            stack[stack.count - 1].fill(LoomLayerRaster.premultiplied(color), over: LoomLayerRaster.coverage(rect, scale, on: stack[stack.count - 1], [round]) { round.coverage($0) })
        }
        func draw(_ picture: LoomPixelImage, _ rect: CGRect, _ radius: CGFloat, tint: LoomColor? = nil) {
            log.add(7, 0, tint == nil ? 0 : 1, 1)
            log.add(tint)
            log.add(edges: rect)
            log.add(stack[stack.count - 1].covered(LoomLayerRaster.box(rect, scale)))
            log.add(scale.inverted())
            log.add(round: rect, 0, .all, scale)
            log.add(round: rect, radius, .all, scale)
            log.add(picture)
            LoomLayerRaster.draw(picture, in: rect, into: &stack[stack.count - 1], scale, nearest: false, tint: tint, clip: LoomLayerRaster.Round(rect, radius: radius, scale))
        }
        func drawn() -> [LoomLayerCanvas] {
            (log, stack) = (LayerLog(), [LoomLayerCanvas(covering: whole)!])
            fill(CGRect(x: 0, y: 0, width: 1280, height: 800), 0, LoomColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1))
            log.add(1)
            stack.append(stack[0].empty())
            for row in 0 ..< 14 {
                let top = CGFloat(row) * 56 + 8
                draw(avatar, CGRect(x: 12, y: top, width: 48, height: 48), 24)
                draw(text, CGRect(x: 72, y: top + 4, width: 300, height: 20), 0)
                draw(text, CGRect(x: 72, y: top + 26, width: 300, height: 20), 0, tint: blue)
                fill(CGRect(x: 270, y: top + 14, width: 20, height: 20), 10, blue)
                fill(CGRect(x: 400, y: top, width: 800, height: 48), 16, white)
            }
            let group = stack.removeLast()
            log.add(2, 0.9)
            stack[0].composite(group, opacity: 0.9)
            return stack
        }
        measure { _ = drawn() }
        let canvas = drawn()[0]
        cases.write(5, [0, 0, 2560, 1600], log, cases.bytes(canvas))
    }

    private mutating func shapes() {
        let (width, height) = (1200, 800)
        var shapes: [LoomShapeCoverage] = []
        for index in 0 ..< 40 {
            let rect = CGRect(x: Double(index % 8) * 140 + 3.3, y: Double(index / 8) * 150 + 5.7, width: 190, height: 160)
            shapes.append(LoomShapeCoverage(index % 2 == 1 ? .roundedRect(rect, 30) : .ellipse(rect), transform: .identity)!)
        }
        func joined() -> [Float] { LoomShapeCoverage.joined(shapes, evenOdd: true, width: width, height: height) }
        measure { _ = joined() }
        cases.answers.add(name, joined())
    }
}
