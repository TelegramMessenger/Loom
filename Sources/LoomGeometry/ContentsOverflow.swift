import Foundation

public enum LoomContentsGravity: UInt8, Equatable, Sendable {
    case resize, aspect, fill, center, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
}

public struct LoomContentsStamp: Equatable, Sendable {
    public var bounds: CGRect
    public var contents: UInt64
    public var drawing: UInt64
    public var gravity: UInt8
    public var scale: CGFloat
    public var contentsRect: CGRect
    public var drawingSize: CGSize
    public var masksToBounds: Bool
    public var cornerRadius: CGFloat
    public var transform: [CGFloat]
    public var sublayers: Int

    public init(bounds: CGRect, contents: UInt64, drawing: UInt64, gravity: UInt8, scale: CGFloat, contentsRect: CGRect,
                drawingSize: CGSize, masksToBounds: Bool, cornerRadius: CGFloat, transform: [CGFloat], sublayers: Int) {
        self.bounds = bounds
        self.contents = contents
        self.drawing = drawing
        self.gravity = gravity
        self.scale = scale
        self.contentsRect = contentsRect
        self.drawingSize = drawingSize
        self.masksToBounds = masksToBounds
        self.cornerRadius = cornerRadius
        self.transform = transform
        self.sublayers = sublayers
    }
}

public struct LoomContentsSpill: Equatable, Sendable {
    public var stamp: LoomContentsStamp
    public var area: CGRect?
    public var contentSize: CGSize
    public var fills: Bool
    public var clips: Bool

    public init(stamp: LoomContentsStamp, area: CGRect?, contentSize: CGSize, fills: Bool, clips: Bool) {
        self.stamp = stamp
        self.area = area
        self.contentSize = contentSize
        self.fills = fills
        self.clips = clips
    }
}

public enum LoomContentsOverflow {
    public static func placed(_ size: CGSize, gravity: LoomContentsGravity, in bounds: CGRect) -> CGRect {
        var size = size
        if gravity == .aspect || gravity == .fill {
            let x = bounds.width / size.width, y = bounds.height / size.height
            let ratio = gravity == .aspect ? min(x, y) : max(x, y)
            size = CGSize(width: size.width * ratio, height: size.height * ratio)
        }
        var origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        switch gravity {
        case .left, .topLeft, .bottomLeft: origin.x = bounds.minX
        case .right, .topRight, .bottomRight: origin.x = bounds.maxX - size.width
        default: break
        }
        switch gravity {
        case .top, .topLeft, .topRight: origin.y = bounds.maxY - size.height
        case .bottom, .bottomLeft, .bottomRight: origin.y = bounds.minY
        default: break
        }
        return CGRect(origin: origin, size: size)
    }

    public static func naturalSize(pixelWidth: CGFloat, pixelHeight: CGFloat, contentsRect: CGRect, scale: CGFloat) -> CGSize {
        let density = max(0.01, scale)
        return CGSize(width: pixelWidth * contentsRect.width / density, height: pixelHeight * contentsRect.height / density)
    }

    public static func area(drawingSize: CGSize?, drawingGravity: LoomContentsGravity?, fills: Bool, pixelWidth: CGFloat,
                            pixelHeight: CGFloat, contentsRect: CGRect, scale: CGFloat, gravity: LoomContentsGravity, bounds: CGRect) -> CGRect? {
        if let drawingSize, let drawingGravity { return placed(drawingSize, gravity: drawingGravity, in: bounds) }
        guard !fills else { return nil }
        let natural = naturalSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, contentsRect: contentsRect, scale: scale)
        guard natural.width > 0, natural.height > 0 else { return nil }
        return placed(natural, gravity: gravity, in: bounds)
    }

    public static func clips(masksToBounds: Bool, cornerRadius: CGFloat, bounds: CGRect, clip: CGRect) -> Bool {
        let covers = clip.minX >= bounds.minX && clip.minY >= bounds.minY && clip.maxX <= bounds.maxX && clip.maxY <= bounds.maxY
        return masksToBounds && (cornerRadius > 0 || !covers)
    }
}

public final class LoomContentsSpillCache {
    private var entries: [UInt64: LoomContentsSpill] = [:]
    public private(set) var hits = 0
    public private(set) var misses = 0

    public init() {}

    public func spill(for id: UInt64, stamp: LoomContentsStamp, measure: () -> (area: CGRect?, contentSize: CGSize, fills: Bool)) -> LoomContentsSpill {
        if let known = entries[id], known.stamp == stamp {
            hits += 1
            return known
        }
        misses += 1
        let measured = measure()
        let spill = LoomContentsSpill(stamp: stamp, area: measured.area, contentSize: measured.contentSize, fills: measured.fills,
                                      clips: stamp.masksToBounds && stamp.cornerRadius > 0)
        entries[id] = spill
        return spill
    }

    public func invalidate(_ id: UInt64) {
        entries[id] = nil
    }

    public func invalidateAll() {
        entries.removeAll(keepingCapacity: true)
    }
}
