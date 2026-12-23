import CoreGraphics
import Foundation
import ImageIO

struct Picture {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init?(_ path: String) {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let drawn = context.makeImage(), let data = drawn.dataProvider?.data else { return nil }
        (width, height, bytes) = (image.width, image.height, [UInt8](data as Data))
    }
}

let tile = 64, loose = 40, strict = 8

func report(_ pair: [String]) -> [String: Any] {
    guard pair.count >= 3, let a = Picture(pair[1]), let b = Picture(pair[2]) else { return ["name": pair.first ?? "", "error": "unreadable"] }
    guard a.width == b.width, a.height == b.height else { return ["name": pair[0], "error": "size \(a.width)x\(a.height) against \(b.width)x\(b.height)"] }
    let columns = (a.width + tile - 1) / tile
    var tiles = [Int](repeating: 0, count: columns * ((a.height + tile - 1) / tile))
    var far = 0, near = 0, total = 0
    var marked = pair.count > 3 ? a.bytes : []
    for y in 0..<a.height {
        for x in 0..<a.width {
            let at = (y * a.width + x) * 4
            let delta = max(abs(Int(a.bytes[at]) - Int(b.bytes[at])), abs(Int(a.bytes[at + 1]) - Int(b.bytes[at + 1])), abs(Int(a.bytes[at + 2]) - Int(b.bytes[at + 2])))
            total += delta
            if delta > strict { near += 1 }
            if delta > loose {
                far += 1
                tiles[y / tile * columns + x / tile] += 1
            }
            if !marked.isEmpty {
                for i in 0..<3 { marked[at + i] = UInt8(255 - (255 - Int(marked[at + i])) / 4) }
                if delta > strict { (marked[at], marked[at + 1], marked[at + 2]) = delta > loose ? (230, 0, 0) : (250, 180, 60) }
            }
        }
    }
    if pair.count > 3 { sheet(a, b, marked, to: pair[3]) }
    let worst = tiles.indices.max { tiles[$0] < tiles[$1] } ?? 0, count = Double(a.width * a.height)
    return ["name": pair[0], "far": Double(far) / count, "near": Double(near) / count, "mean": Double(total) / count,
            "tiles": tiles.filter { $0 > tile * tile / 10 }.count, "worst": [worst % columns * tile, worst / columns * tile]]
}

func sheet(_ a: Picture, _ b: Picture, _ marked: [UInt8], to path: String) {
    let row = a.width * 4
    var bytes: [UInt8] = []
    bytes.reserveCapacity(row * 3 * a.height)
    for y in 0..<a.height {
        for part in [a.bytes, b.bytes, marked] { bytes += part[(y * row)..<((y + 1) * row)] }
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
          let image = CGImage(width: a.width * 3, height: a.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row * 3, space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let output = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(output, image, nil)
    CGImageDestinationFinalize(output)
}

let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
let results = input.split(separator: "\n").map { report($0.split(separator: "\t").map(String.init)) }
FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: results))
