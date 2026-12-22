import Foundation
import LoomCore
import LoomGeometry

struct VectorRasterKey: Hashable {
    let digest: UInt64
    let width: Int
    let height: Int
    let current: UInt32
    let tint: UInt32
}

public struct LoomIconBitmap {
    public let image: LoomPixelImage
    public let color: LoomColor?

    public var isMask: Bool { color != nil }
    public var bytes: Int { image.bytesPerRow * image.height }
}

enum LoomIconRasterBackend {
    static func solidFill(_ rgba: UInt32) -> LoomColor {
        LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 0xff) / 255)
    }
}

public final class LoomIconRaster {
    public struct Statistics: Equatable {
        public var hits: Int
        public var misses: Int
        public var bytes: Int
        public var count: Int
    }

    public static let shared = LoomIconRaster(byteLimit: 16 << 20, countLimit: 4096)

    private let lock = NSLock()
    private var entries: [VectorRasterKey: LoomPixelImage?] = [:]
    private var order: [VectorRasterKey] = []
    private var head = 0
    private var storedBytes = 0
    private let byteLimit: Int
    private let countLimit: Int
    private var hits = 0
    private var misses = 0
    private var recent: UInt64?

    public init(byteLimit: Int, countLimit: Int) {
        self.byteLimit = byteLimit
        self.countLimit = countLimit
    }

    public static func solidColor(_ content: VectorContent) -> UInt32? {
        var rgb: UInt32?
        for node in content.nodes where !node.group {
            for (paint, opacity, drawn) in [(node.fill, node.fillOpacity, true), (node.stroke, node.strokeOpacity, node.strokeWidth > 0)] where drawn && opacity > 0 {
                let value: UInt32
                switch paint {
                case .none: continue
                case .gradient: return nil
                case .current: value = 0
                case let .color(c):
                    if c & 0xff == 0 { continue }
                    value = c >> 8
                }
                if let rgb, rgb != value { return nil }
                rgb = value
            }
        }
        return (rgb ?? 0) << 8 | 0xff
    }

    public static func pixelSize(size: CGSize, scale: CGFloat) -> (width: Int, height: Int)? {
        guard size.width > 0, size.height > 0, scale > 0, scale <= 8 else { return nil }
        let width = size.width * scale, height = size.height * scale
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        return (Int(width.rounded(.up)), Int(height.rounded(.up)))
    }

    public func bitmap(_ vector: LoomVector, size: CGSize? = nil, scale: CGFloat) -> LoomIconBitmap? {
        let size = size ?? vector.size
        guard let pixels = LoomIconRaster.pixelSize(size: size, scale: scale) else { return nil }
        let solid = LoomIconRaster.solidColor(vector.content)
        let color = solid.map { LoomIconRasterBackend.solidFill($0) }
        let key = VectorRasterKey(digest: vector.digest, width: pixels.width, height: pixels.height, current: 0x0000_00ff, tint: solid == nil ? 1 : 0)
        lock.lock()
        defer { lock.unlock() }
        if let hit = cached(key) {
            hits += 1
            return hit.map { LoomIconBitmap(image: $0, color: color) }
        }
        misses += 1
        if recent == vector.digest {
            recent = nil
        } else {
            recent = vector.digest
        }
        let image = LoomIconRasterBackend.raster(vector, width: pixels.width, height: pixels.height, size: size, mask: solid != nil)
        store(key, image)
        return image.map { LoomIconBitmap(image: $0, color: color) }
    }

    public func image(_ vector: LoomVector, size: CGSize? = nil, scale: CGFloat, tint: LoomColor? = nil) -> LoomPixelImage? {
        bitmap(vector, size: size, scale: scale)?.colored(tint: tint)
    }

    public var statistics: Statistics {
        lock.lock()
        defer { lock.unlock() }
        return Statistics(hits: hits, misses: misses, bytes: storedBytes, count: entries.count)
    }

    public func removeAll() {
        lock.lock()
        entries.removeAll()
        order.removeAll()
        head = 0
        storedBytes = 0
        recent = nil
        lock.unlock()
    }

    private func cached(_ key: VectorRasterKey) -> LoomPixelImage?? {
        guard entries.index(forKey: key) != nil else { return nil }
        return .some(entries[key] ?? nil)
    }

    private func store(_ key: VectorRasterKey, _ image: LoomPixelImage?) {
        if let old = entries.updateValue(image, forKey: key) {
            storedBytes -= old.map { $0.bytesPerRow * $0.height } ?? 0
        } else {
            order.append(key)
        }
        storedBytes += image.map { $0.bytesPerRow * $0.height } ?? 0
        while (storedBytes > byteLimit || entries.count > countLimit) && head < order.count {
            let k = order[head]
            head += 1
            if let e = entries.removeValue(forKey: k) { storedBytes -= e.map { $0.bytesPerRow * $0.height } ?? 0 }
        }
        if head > 256 && head * 2 > order.count {
            order.removeFirst(head)
            head = 0
        }
    }
}

extension LoomIconBitmap {
    public func colored(tint: LoomColor? = nil) -> LoomPixelImage? {
        guard let fill = tint ?? color else { return image }
        return LoomIconRasterBackend.tint(self, fill: fill)
    }
}
