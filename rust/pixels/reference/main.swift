import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI

struct Dice {
    var state: UInt64

    mutating func bits() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state &* 0x2545_F491_4F6C_DD1D
    }

    mutating func next(_ count: Int) -> Int { Int(bits() >> 33) % count }
    mutating func chance(_ percent: Int) -> Bool { next(100) < percent }
    mutating func part() -> Double { Double(bits() >> 11) / Double(1 << 53) }
    mutating func real(_ low: Double, _ high: Double) -> Double { low + (high - low) * part() }
    mutating func pick<T>(_ items: [T]) -> T { items[next(items.count)] }

    mutating func length(_ low: Double, _ high: Double) -> Double {
        let value = real(low, high)
        switch next(5) {
        case 0, 1: return value.rounded()
        case 2: return (value * 2).rounded() / 2
        case 3: return (value * 8).rounded() / 8
        default: return value
        }
    }
}

struct Output {
    var data = Data()

    mutating func add(_ numbers: [Int]) {
        for number in numbers { withUnsafeBytes(of: Int64(number).littleEndian) { data.append(contentsOf: $0) } }
    }

    mutating func add(_ bytes: [UInt8]) {
        add([bytes.count])
        data.append(contentsOf: bytes)
    }

    mutating func add(_ numbers: [Double]) {
        add([numbers.count])
        for number in numbers { withUnsafeBytes(of: number.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
    }

    mutating func add(_ numbers: [Float]) {
        add([numbers.count])
        for number in numbers { withUnsafeBytes(of: number.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
    }
}

struct Cases {
    var dice: Dice
    var output = Output()
    let odd: [Double] = [.nan, .infinity, -.infinity, 1e300, -1e300, 1e-300, 1e10, -1e10, 1e9, 5e-324, -0.0, 0]

    mutating func bytes(_ count: Int) -> [UInt8] {
        let kind = dice.next(6)
        return (0 ..< count).map { _ in
            switch kind {
            case 0: return 0
            case 1: return 255
            case 2: return UInt8(dice.next(3) * 127)
            default: return UInt8(truncatingIfNeeded: dice.bits() >> 24)
            }
        }
    }

    mutating func noise(_ width: Int, _ height: Int) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: width * height * 4)
        for at in stride(from: 0, to: result.count, by: 4) {
            let bits = dice.bits(), alpha = bits & 3 == 0 ? UInt8(truncatingIfNeeded: bits >> 8) : 255
            for channel in 0 ..< 3 { result[at + channel] = min(alpha, UInt8(truncatingIfNeeded: bits >> UInt64(16 + channel * 8))) }
            result[at + 3] = alpha
        }
        return result
    }

    mutating func add(box source: [UInt8], _ result: [UInt8], _ numbers: [Int]) {
        output.add([1] + numbers)
        output.add(source)
        output.add(result)
    }

    mutating func add(gauss source: LoomSoftwarePasses.Bitmap, _ result: LoomSoftwarePasses.Bitmap, radius: (Float, Float), within: SIMD4<Float>?, extends: Bool, light: Bool, size: CGSize, scale: Double) {
        output.add([2, source.width, source.height, extends ? 1 : 0, light ? 1 : 0, within == nil ? 0 : 1])
        output.add([radius.0, radius.1, within?.x ?? 0, within?.y ?? 0, within?.z ?? 0, within?.w ?? 0])
        output.add([Double(size.width), Double(size.height), scale])
        output.add(source.pixels)
        output.add(result.pixels)
        output.add(LoomSoftwarePasses.rgbaBytes(result))
    }

    mutating func add(_ drawing: LoomPictureDrawing, _ picture: LoomSoftwarePicture) {
        var program = PixelProgram()
        let blank = LoomSoftwarePicture(LoomPictureDrawing(size: drawing.size, scale: drawing.scale, isOpaque: drawing.isOpaque), grid: { _ in nil })!
        program.add(drawing, width: blank.width, height: blank.height)
        write(program, picture, isOpaque: drawing.isOpaque, clip: nil, before: blank.pixels)
    }

    mutating func add(joined program: PixelProgram, _ values: [Float], _ width: Int, _ height: Int, evenOdd: Bool) {
        output.add([4, width, height, evenOdd ? 1 : 0])
        output.add(program.numbers)
        output.add(values)
    }

    mutating func levels(_ width: Int, _ height: Int, _ row: Int) -> [UInt8] {
        let kind = dice.next(5)
        var result = [UInt8](repeating: 0, count: height * row)
        for y in 0 ..< height {
            for x in 0 ..< row / 4 {
                let alpha = kind == 0 ? 255 : kind == 1 ? (x + y) % 3 * 127 : dice.next(256), at = y * row + x * 4
                for channel in 0 ..< 3 { result[at + channel] = UInt8(kind == 2 ? dice.next(256) : dice.next(alpha + 1)) }
                result[at + 3] = UInt8(alpha)
            }
        }
        return result
    }

    mutating func box() {
        let width = dice.pick([0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 33, 64, 65, 130]), height = dice.pick([0, 1, 2, 3, 4, 5, 6, 9, 17, 40, 67])
        let row = max(0, width * 4 + dice.pick([0, 0, 1, 4, 12, -1])), kernel = dice.pick([0, 1, 2, 3, 4, 5, 9, 19, 64, 129, 511, 8190, 8191, 8192, 8193, 65535, 1 << 31, Int(UInt32.max)])
        let passes = dice.pick([0, 1, 2, 3, 3, 3]), source = bytes(max(0, height * row + dice.pick([0, 0, 7, -1])))
        var pixels = source
        LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: row, kernel: kernel, passes: passes)
        add(box: source, pixels, [width, height, row, kernel, passes])
    }

    mutating func gauss() {
        let width = dice.pick([1, 2, 3, 5, 8, 9, 31, 32, 33, 70]), height = dice.pick([1, 2, 3, 4, 5, 9, 20, 41])
        let radii: [Double] = [0, 0.001, 0.01, 0.02, 0.4, 1, 3, 7.5, 16, 40, 5000, -2] + odd
        let kind = dice.next(4), source: [Float]
        if kind == 0 {
            source = LoomSoftwarePasses.bitmap(bytes: levels(width, height, width * 4), width: width, height: height, stride: width * 4)!.pixels
        } else {
            let odd: [Float] = [.nan, .infinity, -.infinity, -1, 3, 1e30, 1e-40, -0.0]
            source = (0 ..< width * height * 4).map { _ in kind == 1 && dice.chance(2) ? dice.pick(odd) : Float(dice.part()) }
        }
        let edges: [Double] = [-1, 0, 0.1, 0.25, 0.5, 0.9, 1, 2] + odd
        let within = dice.chance(40) ? SIMD4<Float>(Float(dice.pick(edges)), Float(dice.pick(edges)), Float(dice.pick(edges)), Float(dice.pick(edges))) : nil
        let radius = Float(dice.pick(radii)), radiusY = dice.chance(60) ? radius : Float(dice.pick(radii))
        let extends = dice.chance(50), light = dice.chance(40), scale = dice.pick([1, 1, 2, 1.5, 0.3] + (dice.chance(5) ? odd : [1]))
        let size = dice.chance(5) ? CGSize(width: CGFloat(dice.pick(odd)), height: CGFloat(dice.pick(odd))) : CGSize(width: CGFloat(width), height: CGFloat(height))
        var bitmap = LoomSoftwarePasses.Bitmap(width: width, height: height, pixels: source)
        LoomSoftwarePasses.blur(&bitmap, radius: radius, radiusY: radiusY, within: within, extendsEdges: extends, linearLight: light, size: size, scale: CGFloat(scale))
        add(gauss: .init(width: width, height: height, pixels: source), bitmap, radius: (radius, radiusY), within: within, extends: extends, light: light, size: size, scale: scale)
    }

    func holds(_ rect: CGRect) -> Bool { [rect.minX, rect.minY, rect.width, rect.height].allSatisfy { abs($0) < 1e12 } }

    mutating func rect(_ side: Double) -> CGRect {
        switch dice.next(12) {
        case 0: return CGRect(x: 0, y: 0, width: side, height: side)
        case 1: return CGRect(x: dice.length(-5, side), y: dice.length(-5, side), width: 0, height: dice.length(0, side))
        case 2: return CGRect(x: dice.length(0, side), y: dice.length(0, side), width: dice.length(-side, 0), height: dice.length(-side, side))
        case 3: return CGRect(x: dice.length(-2, side), y: dice.length(-2, side), width: dice.real(0, 1.5), height: dice.real(0, 1.5))
        case 4: return dice.chance(25) ? CGRect(x: dice.pick(odd), y: 1, width: dice.pick(odd), height: 3) : CGRect(x: 1e8, y: -1e8, width: 20, height: 1e8)
        default: return CGRect(x: dice.length(-side / 4, side), y: dice.length(-side / 4, side), width: dice.length(0, side * 1.5), height: dice.length(0, side * 1.5))
        }
    }

    mutating func transform(_ side: Double) -> CGAffineTransform {
        switch dice.next(12) {
        case 0 ... 3: return .identity
        case 4: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: CGFloat(side), ty: 0)
        case 5: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(side))
        case 6: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(side), ty: 0)
        case 7: return CGAffineTransform(a: CGFloat(dice.length(0.1, 3)), b: 0, c: 0, d: CGFloat(dice.length(0.1, 3)), tx: CGFloat(dice.length(-9, 9)), ty: CGFloat(dice.length(-9, 9)))
        case 8: return CGAffineTransform(translationX: CGFloat(dice.length(-side, side)), y: CGFloat(dice.length(-side, side)))
        case 9: return dice.chance(40) ? CGAffineTransform(a: 1, b: 2, c: 2, d: 4, tx: 0, ty: 0) : CGAffineTransform(a: CGFloat(dice.pick([1e-7, 1e6, 1e-300] + odd)), b: 0, c: 0, d: 1, tx: 0, ty: 0)
        default:
            return CGAffineTransform(a: CGFloat(dice.real(-2, 2)), b: CGFloat(dice.real(-2, 2)), c: CGFloat(dice.real(-2, 2)), d: CGFloat(dice.real(-2, 2)), tx: CGFloat(dice.real(-side / 2, side)), ty: CGFloat(dice.real(-side / 2, side)))
        }
    }

    mutating func color() -> LoomColor? {
        if dice.chance(5) { return nil }
        func part() -> CGFloat { CGFloat(dice.chance(40) ? Double(dice.next(2)) : dice.part()) }
        return LoomColor(red: part(), green: part(), blue: part(), alpha: dice.chance(50) ? 1 : part())
    }

    mutating func image() -> LoomPixelImage {
        let width = dice.pick([1, 2, 3, 7, 16, 31, 40, 64]), height = dice.pick([1, 2, 5, 9, 16, 33, 64]), row = (width + dice.pick([0, 0, 1, 5])) * 4
        return LoomPixelGrid(width: width, height: height, bytesPerRow: row, pixels: levels(width, height, row)).image!
    }

    mutating func path() -> String {
        if dice.chance(30) {
            return dice.pick(["M0 0H24V24L14 8C12 4 10 6 9 9L0 24ZM3 3V8H6V3ZM11 16V22H14V16Z", "M5 0C9 4 10 5 10 7 10 9 8 10 5 10Q0 10 0 7C0 5 1 4 5 0", "M0 0H10V10H0ZM3 3V7H7V3Z", "M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20z", "M1 1", "", "M0 0L5 5", "M0 0L1e9 1e9L-1e9 3Z", "x"])
        }
        var result = "M\(dice.length(-4, 28)) \(dice.length(-4, 28))"
        for _ in 0 ... dice.next(9) {
            func point() -> String { "\(dice.length(-4, 28)) \(dice.length(-4, 28))" }
            switch dice.next(7) {
            case 0: result += "Z"
            case 1: result += "ZM" + point()
            case 2: result += "C" + point() + " " + point() + " " + point()
            case 3: result += "Q" + point() + " " + point()
            case 4: result += "A\(dice.length(1, 9)) \(dice.length(1, 9)) \(dice.next(90)) \(dice.next(2)) \(dice.next(2)) " + point()
            default: result += "L" + point()
            }
        }
        return dice.chance(70) ? result + "Z" : result
    }

    mutating func content(_ side: Double) -> LoomPictureDrawing.Content {
        let quality = dice.pick([LoomPictureDrawing.Quality.automatic, .none, .low, .medium, .high])
        switch dice.next(9) {
        case 0: return .clear(rect(side))
        case 1, 2: return .fill(color(), rect(side))
        case 3: return .ellipse(color(), rect(side))
        case 4: return .ellipseStroke(color(), rect(side), width: CGFloat(dice.pick([-1, 0, 0.3, 1, 2, 7, 60])))
        case 5, 6: return .image(image(), rect(side), quality)
        case 7:
            let image = image(), at = CGPoint(x: dice.length(-4, side), y: dice.length(-4, side))
            return .image(image, CGRect(origin: at, size: image.pixelSize), quality)
        default:
            let count = dice.next(5), colors = (0 ..< count).map { _ in color() ?? .black }
            let places = dice.chance(50) ? (0 ..< count).map { _ in CGFloat(dice.length(-0.2, 1.2)) } : nil
            func point() -> CGPoint { CGPoint(x: dice.length(-4, side), y: dice.length(-4, side)) }
            return .gradient(colors, locations: places, from: point(), to: dice.chance(30) ? CGPoint(x: 0, y: dice.length(1, side)) : point())
        }
    }

    mutating func opacity() -> CGFloat { CGFloat(dice.chance(60) ? 1 : dice.chance(80) ? dice.part() : dice.pick([0, -1, 2, .nan, .infinity])) }

    mutating func drawing() -> LoomPictureDrawing {
        let width = dice.pick([1, 2, 5, 16, 33, 48]), height = dice.pick([1, 3, 8, 17, 40]), side = Double(max(width, height))
        var drawing = LoomPictureDrawing(size: CGSize(width: CGFloat(width), height: CGFloat(height)), scale: dice.pick([1, 1, 2, 1.5, 3]), isOpaque: dice.chance(25))
        for _ in 0 ... dice.next(4) {
            drawing.transform = transform(side)
            if dice.chance(25) {
                let rect = rect(side)
                switch dice.next(3) {
                case 0: drawing.clip(to: rect, mask: image(), quality: dice.pick([.automatic, .none, .medium]))
                case 1: drawing.clip(to: rect, cornerRadius: CGFloat(dice.pick([0, 1, 3.3, 8, 100, -4, .nan])))
                default: drawing.clip(to: holds(rect) ? rect : CGRect(x: 1, y: 1, width: side, height: side), path: path(), box: CGSize(width: 24, height: dice.chance(95) ? 24 : 0))
                }
            }
            if dice.chance(25) { drawing.transform = transform(side) }
            let blend = dice.pick([LoomPictureDrawing.Blend.normal, .normal, .normal, .copy, .copy, .softLight, .sourceIn, .destinationIn, .destinationOut, .difference])
            switch content(side) {
            case let .clear(rect): drawing.clear(rect)
            case let .fill(color, rect): drawing.fill(rect, color, blend: blend)
            case let .ellipse(color, rect): drawing.fillEllipse(rect, color, blend: blend)
            case let .ellipseStroke(color, rect, width): drawing.strokeEllipse(rect, color, width: width, blend: blend)
            case let .image(image, rect, quality): drawing.draw(image, in: rect, quality: quality, blend: blend, opacity: opacity())
            case let .gradient(colors, locations, from, to): drawing.fillGradient(colors, locations: locations, from: from, to: to)
            case .line: break
            }
        }
        return drawing
    }

    mutating func write(_ program: PixelProgram, _ picture: LoomSoftwarePicture, isOpaque: Bool, clip: LoomSoftwarePicture.Clip?, before: [UInt8]) {
        output.add([3, picture.width, picture.height, picture.bytesPerRow, isOpaque ? 1 : 0, clip == nil ? 0 : 1])
        output.add([clip?.columns.lowerBound ?? 0, clip?.columns.upperBound ?? 0, clip?.rows.lowerBound ?? 0, clip?.rows.upperBound ?? 0, clip?.isCrisp == true ? 1 : 0, clip?.mask == nil ? 0 : 1])
        output.add(program.numbers)
        output.add([program.images.count])
        for image in program.images {
            output.add([image.width, image.height, image.bytesPerRow])
            output.add(image.pixels)
        }
        output.add(clip?.mask ?? [])
        output.add(before)
        output.add(picture.pixels)
    }

    mutating func picture() {
        let drawing = drawing()
        add(drawing, LoomSoftwarePicture(drawing, grid: { LoomPixelGrid($0) })!)
    }

    mutating func painted() {
        var picture = LoomSoftwarePicture(drawing(), grid: { LoomPixelGrid($0) })!
        let isOpaque = stride(from: 3, to: picture.pixels.count, by: 4).allSatisfy { picture.pixels[$0] == 255 }
        guard !isOpaque else { return painted() }
        let before = picture.pixels, side = Double(max(picture.width, picture.height)), content = content(side), blend = dice.pick([LoomPictureDrawing.Blend.normal, .copy, .softLight, .sourceIn, .destinationIn, .destinationOut, .difference])
        let place = transform(side), (width, height) = (picture.width, picture.height)
        let left = dice.next(width + 1) / 2, top = dice.next(height + 1) / 2, columns = left ..< width - dice.next(width - left + 1) / 2, rows = top ..< height - dice.next(height - top + 1) / 2
        let mask = dice.chance(50) ? (0 ..< width * height).map { _ in Float(dice.next(9)) / 8 } : nil
        let clip = LoomSoftwarePicture.Clip(columns: columns, rows: rows, mask: mask, isCrisp: dice.chance(30))
        var program = PixelProgram()
        program.add(.init(content: content, blend: blend, opacity: 1, transform: place, masks: []), transform: place, base: .identity, width: width, height: height)
        picture.paint(content, blend: blend, transform: place, clip: clip) { LoomPixelGrid($0) }
        write(program, picture, isOpaque: false, clip: clip, before: before)
    }

    mutating func joined() {
        let width = dice.pick([1, 4, 17, 40]), height = dice.pick([1, 5, 16, 33]), side = Double(max(width, height)), evenOdd = dice.chance(50)
        var program = PixelProgram(), shapes: [LoomShapeCoverage] = []
        for _ in 0 ... dice.next(5) {
            let given = rect(side), rect = holds(given) ? given : CGRect(x: 1, y: 1, width: side, height: side), place = transform(side)
            program.add(place)
            let shape: LoomShapeCoverage.Shape
            switch dice.next(4) {
            case 0:
                shape = .rect(rect)
                program.add(0, rect, place)
            case 1:
                shape = .ellipse(rect)
                program.add(1, rect, place)
            case 2:
                let radius = CGFloat(dice.pick([0, 2, 5.5, 90]))
                shape = .roundedRect(rect, radius)
                program.add(2, rect, place, radius: radius)
            default:
                let data = path(), box = CGSize(width: 24, height: 24), rule = dice.chance(50), points = PathPoints(data, box: box, in: rect)
                program.add(points, evenOdd: rule)
                guard let area = LoomPathArea(data, box: box, in: rect) else { continue }
                area.evenOdd = rule
                shape = .path(area)
            }
            if let shape = LoomShapeCoverage(shape, transform: place) { shapes.append(shape) }
        }
        add(joined: program, LoomShapeCoverage.joined(shapes, evenOdd: evenOdd, width: width, height: height), width, height, evenOdd: evenOdd)
    }
}

let arguments = CommandLine.arguments
var cases = Cases(dice: Dice(state: 1))
if arguments[1] == "names" {
    print(Heavy.names.joined(separator: " "))
} else if arguments[1] == "heavy" {
    var heavy = Heavy(name: arguments[3], runs: Int(arguments[4])!, cases: cases)
    try heavy.run().write(to: URL(fileURLWithPath: arguments[2]))
} else {
    let count = Int(arguments[2])!, seed = UInt64(arguments[3])!
    for index in 0 ..< count {
        cases.dice = Dice(state: (seed &+ UInt64(index)) &* 0x9E37_79B9_7F4A_7C15 | 1)
        for _ in 0 ..< 8 { _ = cases.dice.bits() }
        if arguments.count > 4 { FileHandle.standardError.write(Data("\(index)\n".utf8)) }
        switch index % 10 {
        case 0: cases.box()
        case 1: cases.gauss()
        case 2: cases.joined()
        case 3: cases.painted()
        case 4, 5: cases.picture()
        case 6, 7: cases.layers()
        case 8: cases.drawnLayer()
        default: cases.ink()
        }
    }
    try cases.output.data.write(to: URL(fileURLWithPath: arguments[1]))
}
