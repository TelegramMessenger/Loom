#if DEBUG
import AppKit
import ImageIO

enum LoomRustCompare {
    static let folder = ProcessInfo.processInfo.environment["TG_RUST_UI_COMPARE"]
    private static var kept: [String: Int] = [:]

    private struct Picture {
        let context: CGContext
        let width: Int
        let height: Int

        init?(_ layer: CALayer, scale: CGFloat) {
            width = Int((layer.bounds.width * scale).rounded())
            height = Int((layer.bounds.height * scale).rounded())
            guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            self.context = context
            let opacity = layer.opacity
            layer.opacity = 1
            layer.render(in: context)
            layer.opacity = opacity
        }

        var bytes: Data? { context.makeImage()?.dataProvider?.data as Data? }

        func write(_ path: String) {
            guard let image = context.makeImage(), let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(file, image, nil)
            CGImageDestinationFinalize(file)
        }
    }

    static func difference(_ swift: CALayer, _ rust: CALayer, scale: CGFloat, page: String) -> String? {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let folder, let first = Picture(swift, scale: scale), let second = Picture(rust, scale: scale) else { return nil }
        guard first.width == second.width, first.height == second.height else { return "sizes \(first.width)x\(first.height) and \(second.width)x\(second.height)" }
        guard let left = first.bytes, let right = second.bytes, left.count == right.count else { return nil }
        if left == right { return "" }
        var count = 0, largest = 0, minX = first.width, minY = first.height, maxX = 0, maxY = 0
        let old = [UInt8](left), new = [UInt8](right)
        for pixel in 0 ..< first.width * first.height {
            let at = pixel * 4
            let distance = (0 ..< 4).reduce(0) { max($0, abs(Int(old[at + $1]) - Int(new[at + $1]))) }
            guard distance > 0 else { continue }
            count += 1
            largest = max(largest, distance)
            let x = pixel % first.width, y = pixel / first.width
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
        guard count > 0 else { return "" }
        let number = kept[page, default: 0]
        kept[page] = number + 1
        let name = String(page.map { $0.isLetter || $0.isNumber || $0 == "." ? $0 : "-" }.prefix(80)) + ".\(number % 3)"
        first.write(folder + "/" + name + ".swift.png")
        second.write(folder + "/" + name + ".rust.png")
        return "\(count) of \(first.width * first.height) pixels, up to \(largest), box \(minX) \(minY) \(maxX - minX + 1) \(maxY - minY + 1), picture \(name)"
    }
}
#endif
