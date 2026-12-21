import AppKit
import LoomCore

public struct LoomIconBitmap {
    public let image: CGImage
    public let color: CGColor?

    public var isMask: Bool { color != nil }
    public var bytes: Int { image.bytesPerRow * image.height }

    public func colored(tint: CGColor? = nil) -> CGImage? {
        guard let fill = tint ?? color else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return LoomBitmap.draw(width: image.width, height: image.height, space: LoomRasterSpace.sRGB) { ctx in
            paint(in: ctx, rect: rect, fill: fill)
        }
    }

    public func draw(in ctx: CGContext, rect: CGRect, tint: CGColor? = nil) {
        guard rect.width > 0, rect.height > 0 else { return }
        guard let fill = tint ?? color else {
            ctx.draw(image, in: rect)
            return
        }
        paint(in: ctx, rect: rect, fill: fill)
    }

    private func paint(in ctx: CGContext, rect: CGRect, fill: CGColor) {
        ctx.saveGState()
        if isMask {
            ctx.clip(to: rect, mask: image)
        } else {
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.draw(image, in: rect)
            ctx.setBlendMode(.sourceIn)
        }
        ctx.setFillColor(fill)
        ctx.fill(rect)
        if !isMask { ctx.endTransparencyLayer() }
        ctx.restoreGState()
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

    private static let black = CGColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: 1)

    private let lock = NSLock()
    private let cache: LoomImageCache<VectorRasterKey>
    private var hits = 0
    private var misses = 0
    private var recent: (digest: UInt64, prepared: VectorPrepared)?

    public init(byteLimit: Int, countLimit: Int) {
        self.cache = LoomImageCache(byteLimit: byteLimit, countLimit: countLimit)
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

    public func bitmap(_ vector: LoomVector, size: CGSize? = nil, scale: CGFloat) -> LoomIconBitmap? {
        let size = size ?? vector.size
        guard size.width > 0, size.height > 0, scale > 0, scale <= 8 else { return nil }
        let width = size.width * scale, height = size.height * scale
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        let pw = Int(width.rounded(.up)), ph = Int(height.rounded(.up))
        let solid = LoomIconRaster.solidColor(vector.content)
        let color = solid.map { LoomVectorRender.color($0) }
        let key = VectorRasterKey(digest: vector.digest, width: pw, height: ph, current: 0x0000_00ff, tint: solid == nil ? 1 : 0)
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache.get(key) {
            hits += 1
            return hit.map { LoomIconBitmap(image: $0, color: color) }
        }
        misses += 1
        let prepared: VectorPrepared
        if let recent, recent.digest == vector.digest {
            prepared = recent.prepared
            self.recent = nil
        } else {
            prepared = VectorPrepared(vector.content)
            recent = (vector.digest, prepared)
        }
        let image = solid == nil
            ? LoomVectorRender.render(vector, prepared, width: pw, height: ph, size: size, current: LoomIconRaster.black, tint: nil)
            : LoomIconRaster.mask(vector, prepared, width: pw, height: ph, size: size)
        cache.set(key, image)
        return image.map { LoomIconBitmap(image: $0, color: color) }
    }

    public func image(_ vector: LoomVector, size: CGSize? = nil, scale: CGFloat, tint: CGColor? = nil) -> CGImage? {
        bitmap(vector, size: size, scale: scale)?.colored(tint: tint)
    }

    static func mask(_ vector: LoomVector, _ prepared: VectorPrepared, width pw: Int, height ph: Int, size: CGSize) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        ctx.scaleBy(x: CGFloat(pw) / size.width, y: CGFloat(ph) / size.height)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        LoomVectorRender.draw(vector, prepared, in: ctx, rect: CGRect(origin: .zero, size: size), current: LoomIconRaster.black, tint: nil)
        return ctx.makeImage()
    }

    public var statistics: Statistics {
        lock.lock()
        defer { lock.unlock() }
        return Statistics(hits: hits, misses: misses, bytes: cache.bytes, count: cache.count)
    }

    public func removeAll() {
        lock.lock()
        cache.removeAll()
        recent = nil
        lock.unlock()
    }
}

public final class LoomIconDrawing {
    public let vector: LoomVector
    private let prepared: VectorPrepared
    private static let black = CGColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: 1)

    public init(_ vector: LoomVector) {
        self.vector = vector
        self.prepared = VectorPrepared(vector.content)
    }

    public func draw(in ctx: CGContext, rect: CGRect, flipped: Bool) {
        guard rect.width > 0, rect.height > 0 else { return }
        ctx.saveGState()
        if !flipped {
            ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
        }
        LoomVectorRender.draw(vector, prepared, in: ctx, rect: rect, current: LoomIconDrawing.black, tint: nil)
        ctx.restoreGState()
    }
}

public final class LoomIconImageRep: NSImageRep {
    public let drawing: LoomIconDrawing

    public init(_ drawing: LoomIconDrawing) {
        self.drawing = drawing
        super.init()
        size = drawing.vector.size
        hasAlpha = true
        isOpaque = false
        pixelsWide = NSImageRepMatchesDevice
        pixelsHigh = NSImageRepMatchesDevice
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public override func draw() -> Bool {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        drawing.draw(in: ctx, rect: CGRect(origin: .zero, size: size), flipped: false)
        return true
    }

    public override func copy(with zone: NSZone? = nil) -> Any {
        let copy = LoomIconImageRep(drawing)
        copy.size = size
        return copy
    }
}

final class LoomIconColoredMemo: @unchecked Sendable {
    private let lock = NSLock()
    private weak var image: CGImage?

    func image(_ bitmap: LoomIconBitmap) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        if let image { return image }
        let made = bitmap.colored()
        image = made
        return made
    }

    var isHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return image != nil
    }
}

public final class LoomIconMaskRep: NSImageRep {
    public let bitmap: LoomIconBitmap
    private let memo = LoomIconColoredMemo()

    public init(_ bitmap: LoomIconBitmap, size: NSSize) {
        self.bitmap = bitmap
        super.init()
        self.size = size
        hasAlpha = true
        isOpaque = false
        pixelsWide = bitmap.image.width
        pixelsHigh = bitmap.image.height
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public var colored: CGImage? { memo.image(bitmap) }

    public var holdsColored: Bool { memo.isHeld }

    func bitmapRep() -> NSImageRep {
        guard let image = colored else { return self }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = size
        return rep
    }

    public override func draw() -> Bool {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        bitmap.draw(in: ctx, rect: CGRect(origin: .zero, size: size))
        return true
    }

    public override func copy(with zone: NSZone? = nil) -> Any {
        LoomIconMaskRep(bitmap, size: size)
    }
}

final class LoomIconImageState: @unchecked Sendable {
    let lock = NSRecursiveLock()
    var vector: LoomVector?
    var scaling: LoomVectorTable.Scaling = .vector
    var raster: LoomIconRaster?
    var rastered: Set<Int> = []
    var masks: [LoomIconMaskRep] = []
}

public final class LoomIconImage: NSImage, @unchecked Sendable {
    private let state = LoomIconImageState()

    public var vector: LoomVector? { state.vector }
    public var scaling: LoomVectorTable.Scaling { state.scaling }

    public static func make(_ vector: LoomVector, scaling: LoomVectorTable.Scaling, raster: LoomIconRaster = .shared) -> LoomIconImage? {
        guard vector.size.width > 0, vector.size.height > 0 else { return nil }
        let image = LoomIconImage(size: vector.size)
        image.state.vector = vector
        image.state.scaling = scaling
        image.state.raster = raster
        if scaling == .vector { image.addRepresentation(LoomIconImageRep(LoomIconDrawing(vector))) }
        return image
    }

    public var rasteredScales: [Int] {
        state.lock.lock()
        defer { state.lock.unlock() }
        return state.rastered.sorted()
    }

    public func prepare(scale: Int) {
        state.lock.lock()
        defer { state.lock.unlock() }
        guard scale == 1 || scale == 2, let vector = state.vector, let raster = state.raster, !state.rastered.contains(scale), let bitmap = raster.bitmap(vector, size: vector.size, scale: CGFloat(scale)) else { return }
        if bitmap.isMask {
            let rep = LoomIconMaskRep(bitmap, size: vector.size)
            state.masks.append(rep)
            addRepresentation(rep)
        } else {
            let rep = NSBitmapImageRep(cgImage: bitmap.image)
            rep.size = vector.size
            addRepresentation(rep)
        }
        state.rastered.insert(scale)
    }

    public override func bestRepresentation(for rect: NSRect, context: NSGraphicsContext?, hints: [NSImageRep.HintKey: Any]?) -> NSImageRep? {
        state.lock.lock()
        defer { state.lock.unlock() }
        if let density = LoomIconImage.density(rect: rect, size: size, context: context, hints: hints) {
            prepare(scale: density > 1 ? 2 : 1)
        } else {
            prepare(scale: 1)
            prepare(scale: 2)
        }
        let best = super.bestRepresentation(for: rect, context: context, hints: hints)
        guard let best, best.pixelsWide > 0 else { return best }
        let mask = (best as? LoomIconMaskRep) ?? state.masks.first { $0.pixelsWide == best.pixelsWide && $0.pixelsHigh == best.pixelsHigh }
        return mask?.bitmapRep() ?? best
    }

    public override func copy(with zone: NSZone? = nil) -> Any {
        guard let vector = state.vector, let raster = state.raster, let copy = LoomIconImage.make(vector, scaling: state.scaling, raster: raster) else { return super.copy(with: zone) }
        copy.size = size
        for scale in rasteredScales { copy.prepare(scale: scale) }
        return copy
    }

    static func density(rect: NSRect, size: NSSize, context: NSGraphicsContext?, hints: [NSImageRep.HintKey: Any]?) -> CGFloat? {
        let device: CGFloat
        if let ctm = hints?[.ctm] as? AffineTransform {
            device = max(hypot(ctm.m11, ctm.m12), hypot(ctm.m21, ctm.m22))
        } else if let ctm = hints?[.ctm] as? NSAffineTransform {
            let t = ctm.transformStruct
            device = max(hypot(t.m11, t.m12), hypot(t.m21, t.m22))
        } else if let cg = context?.cgContext {
            let t = cg.userSpaceToDeviceSpaceTransform
            device = max(hypot(t.a, t.b), hypot(t.c, t.d))
        } else {
            return nil
        }
        let fit = size.width > 0 && size.height > 0 && rect.width > 0 && rect.height > 0 ? max(rect.width / size.width, rect.height / size.height) : 1
        return device * fit
    }
}

extension LoomIconRaster {
    public func nsImage(_ vector: LoomVector, scaling: LoomVectorTable.Scaling = .vector) -> NSImage? {
        LoomIconImage.make(vector, scaling: scaling, raster: self)
    }
}
