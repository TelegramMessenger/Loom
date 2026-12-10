import Foundation
import LoomGeometry

public final class LoomDataProvider: Sendable {
    public let data: Data

    public init?(data: Data) {
        self.data = data
    }
}

public final class LoomCoreImage: Hashable {
    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int
    public let bitsPerPixel: Int
    public let bytesPerRow: Int
    public let colorSpace: LoomColorSpace?
    public let bitmapInfo: LoomBitmapInfo
    public let shouldInterpolate: Bool
    public let renderingIntent: LoomColorRenderingIntent
    public let dataProvider: LoomDataProvider?
    package let drawing: LoomDrawing?
    #if os(Windows)
    package static var encodePNG: ((LoomCoreImage) -> Data?)?
    #endif

    public var alphaInfo: LoomImageAlphaInfo {
        LoomImageAlphaInfo(rawValue: bitmapInfo.intersection(.alphaInfoMask).rawValue) ?? .none
    }

    public init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, space: LoomColorSpace, bitmapInfo: LoomBitmapInfo, provider: LoomDataProvider, decode: [CGFloat]?, shouldInterpolate: Bool, intent: LoomColorRenderingIntent) {
        guard decode == nil, width > 0, height > 0, [1, 2, 4, 5, 8, 16, 32].contains(bitsPerComponent) else { return nil }
        let alpha = LoomImageAlphaInfo(rawValue: bitmapInfo.intersection(.alphaInfoMask).rawValue) ?? .none
        let components = space.numberOfComponents + (alpha == .none ? 0 : 1)
        guard bitsPerPixel >= components * bitsPerComponent, bytesPerRow >= (width * bitsPerPixel + 7) / 8 else { return nil }
        self.width = width
        self.height = height
        self.bitsPerComponent = bitsPerComponent
        self.bitsPerPixel = bitsPerPixel
        self.bytesPerRow = bytesPerRow
        self.colorSpace = space
        self.bitmapInfo = bitmapInfo
        self.shouldInterpolate = shouldInterpolate
        self.renderingIntent = intent
        self.dataProvider = provider
        self.drawing = nil
    }

    package init(drawing: LoomDrawing) {
        width = drawing.width
        height = drawing.height
        bitsPerComponent = 8
        bitsPerPixel = 32
        bytesPerRow = drawing.width * 4
        colorSpace = LoomColorSpace(name: LoomColorSpace.sRGB)
        bitmapInfo = LoomBitmapInfo(rawValue: LoomImageAlphaInfo.premultipliedFirst.rawValue | LoomBitmapInfo.byteOrder32Little.rawValue)
        shouldInterpolate = true
        renderingIntent = .defaultIntent
        dataProvider = nil
        self.drawing = drawing
    }

    public static func == (lhs: LoomCoreImage, rhs: LoomCoreImage) -> Bool { lhs === rhs }

    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    package func premultipliedBGRA() -> [UInt8]? {
        guard bitsPerComponent == 8, let space = colorSpace, let data = dataProvider?.data else { return nil }
        let bytes = bitsPerPixel / 8
        guard bitsPerPixel % 8 == 0, data.count >= bytesPerRow * (height - 1) + width * bytes else { return nil }
        let alpha = alphaInfo
        let order = bitmapInfo.intersection(.byteOrderMask)
        let reversed: Bool
        switch (order, bytes) {
        case (.byteOrderDefault, _), (.byteOrder32Big, 4), (.byteOrder16Big, 2): reversed = false
        case (.byteOrder32Little, 4), (.byteOrder16Little, 2): reversed = true
        default: return nil
        }
        let colors = space.numberOfComponents
        let hasAlpha = alpha != .none
        if colors == 3, bytes == 4, reversed, alpha == .premultipliedFirst, bytesPerRow == width * 4 { return [UInt8](data.prefix(bytesPerRow * height)) }
        guard bytes == colors + (hasAlpha ? 1 : 0) else { return nil }
        let alphaFirst: Bool
        switch alpha {
        case .none, .premultipliedLast, .last, .noneSkipLast: alphaFirst = false
        case .premultipliedFirst, .first, .noneSkipFirst: alphaFirst = true
        case .alphaOnly: return nil
        }
        let premultiplied = alpha == .premultipliedFirst || alpha == .premultipliedLast
        let opaque = !hasAlpha || alpha == .noneSkipFirst || alpha == .noneSkipLast
        let first = hasAlpha && alphaFirst ? 1 : 0
        let alphaAt = alphaFirst ? 0 : bytes - 1
        let green = colors == 3 ? first + 1 : first
        let blue = colors == 3 ? first + 2 : first
        var out = [UInt8](repeating: 0, count: width * height * 4)
        let base = data.startIndex
        for y in 0 ..< height {
            for x in 0 ..< width {
                let at = base + y * bytesPerRow + x * bytes
                func byte(_ i: Int) -> Int { Int(data[at + (reversed ? bytes - 1 - i : i)]) }
                let a = opaque ? 255 : byte(alphaAt)
                var r = byte(first), g = byte(green), b = byte(blue)
                if !premultiplied && a < 255 {
                    r = (r * a + 127) / 255
                    g = (g * a + 127) / 255
                    b = (b * a + 127) / 255
                }
                let o = (y * width + x) * 4
                out[o] = UInt8(b)
                out[o + 1] = UInt8(g)
                out[o + 2] = UInt8(r)
                out[o + 3] = UInt8(a)
            }
        }
        return out
    }
}
