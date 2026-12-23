import Foundation
import LoomGeometry
import CoreText
import LoomCore

public struct LoomGlyphMask: Equatable {
    public let text: String
    public let scale: CGFloat
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]
    public let rect: CGRect

    struct Key: Hashable {
        let text: String
        let font: LoomFont
        let scale: CGFloat
    }

    private static let lock = NSLock()
    private static var cache: [Key: LoomGlyphMask] = [:]
    private static let cacheLimit = 64

    public static func make(_ text: String, font: Value, scale: CGFloat) -> LoomGlyphMask? {
        make(text, font: LoomTextMeasure.font(font), scale: scale)
    }

    public static func make(_ text: String, font: LoomFont, scale: CGFloat) -> LoomGlyphMask? {
        guard !text.isEmpty, scale > 0, scale.isFinite else { return nil }
        let key = Key(text: text, font: font, scale: scale)
        lock.lock()
        let cached = cache[key]
        lock.unlock()
        if let cached { return cached }
        guard let made = render(text, font: font, scale: scale) else { return nil }
        lock.lock()
        if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = made
        lock.unlock()
        return made
    }

    public static func outline(_ text: String, font: LoomFont, scale: CGFloat) -> (path: CGPath, rect: CGRect)? {
        LoomTextMeasure.outline(text, font: font, scale: scale)
    }

    static func render(_ text: String, font: LoomFont, scale: CGFloat) -> LoomGlyphMask? {
        guard let (path, rect) = outline(text, font: font, scale: scale) else { return nil }
        let width = max(1, Int((rect.width * scale).rounded()))
        let height = max(1, Int((rect.height * scale).rounded()))
        guard width <= 4096, height <= 4096,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray: 1, alpha: 1)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        context.addPath(path)
        context.fillPath()
        guard let image = context.makeImage(), image.bytesPerRow == width, let data = image.dataProvider?.data as Data? else { return nil }
        let bytes = [UInt8](data)
        guard bytes.count >= width * height else { return nil }
        return LoomGlyphMask(text: text, scale: scale, width: width, height: height, bytes: Array(bytes.prefix(width * height)), rect: rect)
    }
}
