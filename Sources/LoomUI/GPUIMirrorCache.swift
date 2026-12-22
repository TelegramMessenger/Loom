#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit
import IOSurface

struct GPUIMirrorSpaceKey: Equatable {
    var local: CGAffineTransform
    var surface: CGAffineTransform
    var clip: CGRect
    var flipped: Bool
    var projection: [CGFloat]
    var projectionBase: CGAffineTransform?

    init(_ space: GPUIMirrorSpace) {
        local = space.local
        surface = space.surface
        clip = space.clip
        flipped = space.flipped
        projection = space.projection.map { GPUIMirrorSpaceKey.components($0.matrix) } ?? []
        projectionBase = space.projection?.base
    }

    static func components(_ matrix: CATransform3D) -> [CGFloat] {
        [matrix.m11, matrix.m12, matrix.m13, matrix.m14, matrix.m21, matrix.m22, matrix.m23, matrix.m24,
         matrix.m31, matrix.m32, matrix.m33, matrix.m34, matrix.m41, matrix.m42, matrix.m43, matrix.m44]
    }

    func translated(dx: CGFloat, dy: CGFloat) -> GPUIMirrorSpaceKey {
        var next = self
        next.local.tx += dx
        next.local.ty += dy
        next.clip = clip.offsetBy(dx: dx, dy: dy)
        if var base = projectionBase {
            base.tx += dx
            base.ty += dy
            next.projectionBase = base
        }
        return next
    }
}

struct GPUIMirrorStamp: Equatable {
    var hidden = false
    var opacity: Float = 1
    var bounds = CGRect.zero
    var position = CGPoint.zero
    var anchor = CGPoint.zero
    var anchorZ: CGFloat = 0
    var zPosition: CGFloat = 0
    var transform: [CGFloat] = GPUIMirrorSpaceKey.components(CATransform3DIdentity)
    var sublayerTransform: [CGFloat] = GPUIMirrorSpaceKey.components(CATransform3DIdentity)
    var flipped = false
    var doubleSided = true
    var background: UInt32 = 0
    var cornerRadius: CGFloat = 0
    var maskedCorners: UInt32 = 0
    var borderWidth: CGFloat = 0
    var border: UInt32 = 0
    var masksToBounds = false
    var contents: ObjectIdentifier?
    var contentsSeed: UInt64 = 0
    var contentsRect = CGRect.zero
    var contentsCenter = CGRect.zero
    var contentsGravity = ""
    var contentsScale: CGFloat = 1
    var shadowOpacity: Float = 0
    var shadowRadius: CGFloat = 0
    var shadowOffset = CGSize.zero
    var shadow: UInt32 = 0
    var shadowPath: ObjectIdentifier?
    var mask: ObjectIdentifier?
    var compositing = ""
    var backgroundFilters = 0
    var filters = 0
    var animations = ""
    var kind: UInt8 = 0
    var path: ObjectIdentifier?
    var fill: UInt32 = 0
    var stroke: UInt32 = 0
    var fillRule = ""
    var lineWidth: CGFloat = 0
    var lineCap = ""
    var lineJoin = ""
    var miterLimit: CGFloat = 0
    var dashPhase: CGFloat = 0
    var dashes: [CGFloat] = []
    var strokeStart: CGFloat = 0
    var strokeEnd: CGFloat = 1
    var gradientColors: [UInt32] = []
    var gradientLocations: [CGFloat] = []
    var gradientStart = CGPoint.zero
    var gradientEnd = CGPoint.zero
    var gradientType = ""
    var instanceCount = 0
    var instanceTransform: [CGFloat] = GPUIMirrorSpaceKey.components(CATransform3DIdentity)
    var instanceDelay: Double = 0
    var instanceColor: UInt32 = 0
    var instanceRed: Float = 0
    var instanceGreen: Float = 0
    var instanceBlue: Float = 0
    var instanceAlpha: Float = 0
    var children: [ObjectIdentifier] = []
    var childZ: [CGFloat] = []
}

final class GPUIMirrorCacheEntry {
    var stamp = GPUIMirrorStamp()
    var signature: UInt64 = 0
    var space = GPUIMirrorSpaceKey(GPUIMirrorSpace(clip: .zero))
    var opacity: Float = 1
    var delay: Double = 0
    var scale: CGFloat = 1
    var time: Double = 0
    var animated = false
    var skipped = false
    var items: [GPUIItem] = []
    var natives: [CGRect] = []
    var handles: [UInt64] = []
    var visited = 0
    var drawn = 0
    var skippedCount = 0
    var unsupported = 0
    var animates = false
}

extension GPUIItem {
    func translated(dx: CGFloat, dy: CGFloat) -> GPUIItem {
        switch self {
        case var .quad(quad):
            quad.rect = quad.rect.offsetBy(dx: dx, dy: dy)
            return .quad(quad)
        case var .gradient(gradient):
            gradient.rect = gradient.rect.offsetBy(dx: dx, dy: dy)
            return .gradient(gradient)
        case var .image(image):
            image.rect = image.rect.offsetBy(dx: dx, dy: dy)
            return .image(image)
        case .path(let path):
            return .path(path)
        case let .pushClip(rect, radii):
            return .pushClip(rect.offsetBy(dx: dx, dy: dy), radii)
        case .popClip:
            return .popClip
        case .pushOpacity(let opacity):
            return .pushOpacity(opacity)
        case .popOpacity:
            return .popOpacity
        case var .pushTransform(transform):
            transform.tx += dx
            transform.ty += dy
            return .pushTransform(transform)
        case .popTransform:
            return .popTransform
        case .beginMask:
            return .beginMask
        case .maskContent:
            return .maskContent
        case .endMask:
            return .endMask
        }
    }

    var handles: [UInt64] {
        switch self {
        case .image(let image): return [image.resource.handle]
        case .path(let path): return [path.resource.handle]
        default: return []
        }
    }
}

extension GPUIMirror {
    func capture(_ layer: CALayer, shown: CALayer, kind: GPUIMirrorKind) -> GPUIMirrorStamp {
        var stamp = GPUIMirrorStamp()
        stamp.hidden = layer.isHidden
        stamp.opacity = shown.opacity
        stamp.bounds = shown.bounds
        stamp.position = shown.position
        stamp.anchor = shown.anchorPoint
        stamp.anchorZ = shown.anchorPointZ
        stamp.zPosition = layer.zPosition
        stamp.transform = GPUIMirrorSpaceKey.components(shown.transform)
        stamp.sublayerTransform = GPUIMirrorSpaceKey.components(shown.sublayerTransform)
        stamp.flipped = shown.isGeometryFlipped
        stamp.doubleSided = shown.isDoubleSided
        stamp.background = color(shown.backgroundColor)
        stamp.cornerRadius = shown.cornerRadius
        stamp.maskedCorners = shown.maskedCorners.rawValue
        stamp.borderWidth = shown.borderWidth
        stamp.border = color(shown.borderColor)
        stamp.masksToBounds = shown.masksToBounds
        if let contents = shown.contents {
            stamp.contents = ObjectIdentifier(contents as AnyObject)
            if let surface = contents as? IOSurface { stamp.contentsSeed = UInt64(surface.seed) }
        }
        stamp.contentsRect = shown.contentsRect
        stamp.contentsCenter = shown.contentsCenter
        stamp.contentsGravity = shown.contentsGravity.rawValue
        stamp.contentsScale = shown.contentsScale
        stamp.shadowOpacity = shown.shadowOpacity
        stamp.shadowRadius = shown.shadowRadius
        stamp.shadowOffset = shown.shadowOffset
        stamp.shadow = color(shown.shadowColor)
        if let path = shown.shadowPath { stamp.shadowPath = ObjectIdentifier(path) }
        if let mask = layer.mask { stamp.mask = ObjectIdentifier(mask) }
        if let filter = layer.compositingFilter {
            stamp.compositing = (filter as? String) ?? (filter as? CIFilter)?.name ?? "filter"
        }
        stamp.backgroundFilters = layer.backgroundFilters?.count ?? 0
        stamp.filters = layer.filters?.count ?? 0
        if let keys = layer.animationKeys(), !keys.isEmpty { stamp.animations = keys.sorted().joined(separator: ",") }
        stamp.kind = kind.rawValue
        if let shape = shown as? CAShapeLayer {
            if let path = shape.path { stamp.path = ObjectIdentifier(path) }
            stamp.fill = color(shape.fillColor)
            stamp.stroke = color(shape.strokeColor)
            stamp.fillRule = shape.fillRule.rawValue
            stamp.lineWidth = shape.lineWidth
            stamp.lineCap = shape.lineCap.rawValue
            stamp.lineJoin = shape.lineJoin.rawValue
            stamp.miterLimit = shape.miterLimit
            stamp.dashPhase = shape.lineDashPhase
            stamp.dashes = shape.lineDashPattern?.map { CGFloat(truncating: $0) } ?? []
            stamp.strokeStart = shape.strokeStart
            stamp.strokeEnd = shape.strokeEnd
        }
        if let gradient = shown as? CAGradientLayer {
            stamp.gradientColors = (gradient.colors as? [CGColor] ?? []).map { color($0) }
            stamp.gradientLocations = (gradient.locations ?? []).map { CGFloat(truncating: $0) }
            stamp.gradientStart = gradient.startPoint
            stamp.gradientEnd = gradient.endPoint
            stamp.gradientType = gradient.type.rawValue
        }
        if let group = shown as? CAReplicatorLayer {
            stamp.instanceCount = group.instanceCount
            stamp.instanceTransform = GPUIMirrorSpaceKey.components(group.instanceTransform)
            stamp.instanceDelay = group.instanceDelay
            stamp.instanceColor = color(group.instanceColor)
            stamp.instanceRed = group.instanceRedOffset
            stamp.instanceGreen = group.instanceGreenOffset
            stamp.instanceBlue = group.instanceBlueOffset
            stamp.instanceAlpha = group.instanceAlphaOffset
        }
        let sublayers = layer.sublayers ?? []
        stamp.children = sublayers.map(ObjectIdentifier.init)
        stamp.childZ = sublayers.map(\.zPosition)
        return stamp
    }

    func signature(of layer: CALayer) -> (hash: UInt64, animated: Bool) {
        let shown = displayed(layer)
        let kind = kind(of: layer)
        let stamp = capture(layer, shown: shown, kind: kind)
        var hash: UInt64 = 1_469_598_103_934_665_603
        hash = mix(hash, stamp)
        var animated = !stamp.animations.isEmpty
        if let mask = layer.mask {
            let nested = signature(of: mask)
            hash = hash &* 1_099_511_628_211 ^ nested.hash
            animated = animated || nested.animated
        }
        for child in layer.sublayers ?? [] {
            let nested = signature(of: child)
            hash = hash &* 1_099_511_628_211 ^ nested.hash
            animated = animated || nested.animated
        }
        return (hash, animated)
    }

    private func mix(_ start: UInt64, _ stamp: GPUIMirrorStamp) -> UInt64 {
        var hash = start
        func word(_ value: UInt64) { hash = hash &* 1_099_511_628_211 ^ value }
        func scalar(_ value: CGFloat) { word(UInt64(value.bitPattern)) }
        func flag(_ value: Bool) { word(value ? 1 : 0) }
        flag(stamp.hidden)
        word(UInt64(stamp.opacity.bitPattern))
        scalar(stamp.bounds.origin.x); scalar(stamp.bounds.origin.y); scalar(stamp.bounds.size.width); scalar(stamp.bounds.size.height)
        scalar(stamp.position.x); scalar(stamp.position.y)
        scalar(stamp.anchor.x); scalar(stamp.anchor.y); scalar(stamp.anchorZ); scalar(stamp.zPosition)
        for component in stamp.transform { scalar(component) }
        for component in stamp.sublayerTransform { scalar(component) }
        flag(stamp.flipped); flag(stamp.doubleSided); flag(stamp.masksToBounds)
        word(UInt64(stamp.background)); scalar(stamp.cornerRadius); word(UInt64(stamp.maskedCorners))
        scalar(stamp.borderWidth); word(UInt64(stamp.border))
        word(UInt64(stamp.contents.map { UInt(bitPattern: $0) } ?? 0)); word(stamp.contentsSeed)
        scalar(stamp.contentsRect.origin.x); scalar(stamp.contentsRect.origin.y)
        scalar(stamp.contentsRect.size.width); scalar(stamp.contentsRect.size.height)
        scalar(stamp.contentsCenter.origin.x); scalar(stamp.contentsCenter.origin.y)
        scalar(stamp.contentsCenter.size.width); scalar(stamp.contentsCenter.size.height)
        for byte in stamp.contentsGravity.utf8 { word(UInt64(byte)) }
        scalar(stamp.contentsScale); word(UInt64(stamp.shadowOpacity.bitPattern)); scalar(stamp.shadowRadius)
        scalar(stamp.shadowOffset.width); scalar(stamp.shadowOffset.height); word(UInt64(stamp.shadow))
        word(UInt64(stamp.shadowPath.map { UInt(bitPattern: $0) } ?? 0))
        word(UInt64(stamp.mask.map { UInt(bitPattern: $0) } ?? 0))
        for byte in stamp.compositing.utf8 { word(UInt64(byte)) }
        word(UInt64(stamp.backgroundFilters)); word(UInt64(stamp.filters))
        for byte in stamp.animations.utf8 { word(UInt64(byte)) }
        word(UInt64(stamp.kind)); word(UInt64(stamp.path.map { UInt(bitPattern: $0) } ?? 0))
        word(UInt64(stamp.fill)); word(UInt64(stamp.stroke))
        for byte in stamp.fillRule.utf8 { word(UInt64(byte)) }
        scalar(stamp.lineWidth)
        for byte in stamp.lineCap.utf8 { word(UInt64(byte)) }
        for byte in stamp.lineJoin.utf8 { word(UInt64(byte)) }
        scalar(stamp.miterLimit); scalar(stamp.dashPhase); scalar(stamp.strokeStart); scalar(stamp.strokeEnd)
        for dash in stamp.dashes { scalar(dash) }
        for child in stamp.children { word(UInt64(UInt(bitPattern: child))) }
        for z in stamp.childZ { scalar(z) }
        for color in stamp.gradientColors { word(UInt64(color)) }
        for location in stamp.gradientLocations { scalar(location) }
        scalar(stamp.gradientStart.x); scalar(stamp.gradientStart.y)
        scalar(stamp.gradientEnd.x); scalar(stamp.gradientEnd.y)
        for byte in stamp.gradientType.utf8 { word(UInt64(byte)) }
        word(UInt64(stamp.instanceCount))
        for component in stamp.instanceTransform { scalar(component) }
        word(stamp.instanceDelay.bitPattern)
        word(UInt64(stamp.instanceColor))
        word(UInt64(stamp.instanceRed.bitPattern)); word(UInt64(stamp.instanceGreen.bitPattern))
        word(UInt64(stamp.instanceBlue.bitPattern)); word(UInt64(stamp.instanceAlpha.bitPattern))
        return hash
    }

    func translation(from old: GPUIMirrorSpaceKey, to new: GPUIMirrorSpaceKey) -> CGPoint? {
        guard old.flipped == new.flipped, old.surface == new.surface,
              old.local.a == new.local.a, old.local.b == new.local.b, old.local.c == new.local.c, old.local.d == new.local.d,
              old.projection.isEmpty, new.projection.isEmpty else { return nil }
        let dx = new.local.tx - old.local.tx, dy = new.local.ty - old.local.ty
        guard dx != 0 || dy != 0 else { return nil }
        if old.clip == new.clip { return CGPoint(x: dx, y: dy) }
        if old.clip.offsetBy(dx: dx, dy: dy) == new.clip { return CGPoint(x: dx, y: dy) }
        return nil
    }

    func fullyInside(_ rect: CGRect, clip: CGRect, shadow: CGFloat) -> Bool {
        let reach = shadow > 0 ? rect.insetBy(dx: -3 * shadow, dy: -3 * shadow) : rect
        return clip.contains(reach)
    }
}
#endif
