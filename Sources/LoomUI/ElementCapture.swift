import AppKit
import IOSurface
import LoomCore
import Metal
import QuartzCore

final class LoomLayerCopy {
    private enum Kind {
        case plain, shape, gradient
    }

    private static let plainKeys = [
        "bounds", "position", "anchorPoint", "zPosition", "transform", "sublayerTransform", "contentsGravity", "contentsRect", "contentsCenter", "contentsScale",
        "magnificationFilter", "minificationFilter", "backgroundColor", "borderColor", "borderWidth", "cornerRadius", "maskedCorners", "masksToBounds",
        "opacity", "hidden", "doubleSided", "geometryFlipped", "shadowColor", "shadowOpacity", "shadowOffset", "shadowRadius", "shadowPath", "allowsGroupOpacity",
        "shouldRasterize", "rasterizationScale"
    ]
    private static let shapeKeys = ["path", "fillColor", "fillRule", "strokeColor", "lineWidth", "lineCap", "lineJoin", "miterLimit", "strokeStart", "strokeEnd", "lineDashPattern", "lineDashPhase"]
    private static let gradientKeys = ["colors", "locations", "startPoint", "endPoint", "type"]

    private let kind: Kind
    private var values: [(String, Any)] = []
    private var contents: Any?
    private var filters: [Any]?
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    private var blend: Any?
    #endif
    private var mask: LoomLayerCopy?
    private var sublayers: [LoomLayerCopy] = []

    static func filtersAlpha(_ layer: CALayer) -> Bool {
        if (layer as? LoomLayer)?.surface?.morphology != nil { return true }
        return (layer.sublayers ?? []).contains { filtersAlpha($0) }
    }

    init?(_ layer: CALayer, presentation: Bool) {
        if layer is CAReplicatorLayer || layer is CAEmitterLayer || layer is CAMetalLayer || layer is CATransformLayer { return nil }
        let shown = presentation ? layer.presentation() ?? layer : layer
        var keys = LoomLayerCopy.plainKeys
        if #available(macOS 10.15, *) { keys.append("cornerCurve") }
        switch layer {
        case is CAShapeLayer:
            kind = .shape
            keys += LoomLayerCopy.shapeKeys
        case is CAGradientLayer:
            kind = .gradient
            keys += LoomLayerCopy.gradientKeys
        default: kind = .plain
        }
        for key in keys { if let value = shown.value(forKey: key) { values.append((key, value)) } }
        if let held = shown.contents {
            let type = CFGetTypeID(held as AnyObject)
            if type == CGImage.typeID || type == IOSurfaceGetTypeID() {
                contents = held
            } else if let image = LoomLayerCopy.drawn(layer) {
                contents = image
            }
        }
        filters = layer.filters.map { $0.map { ($0 as? NSObject)?.copy() ?? $0 } }
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if LoomHeadless.enabled { blend = layer.compositingFilter }
        #endif
        mask = layer.mask.flatMap { LoomLayerCopy($0, presentation: presentation) }
        sublayers = (layer.sublayers ?? []).compactMap { $0.isHidden ? nil : LoomLayerCopy($0, presentation: presentation) }
    }

    private static func drawn(_ layer: CALayer) -> CGImage? {
        let scale = layer.contentsScale, size = layer.bounds.size
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard LoomShaderTextureSpec.valid(width, height), let ctx = LoomShaderState.context(width, height) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        layer.draw(in: ctx)
        return ctx.makeImage()
    }

    func make() -> CALayer {
        let layer: CALayer
        switch kind {
        case .plain: layer = LoomShaderSource()
        case .shape: layer = LoomCapturedShape()
        case .gradient: layer = LoomCapturedGradient()
        }
        for (key, value) in values { layer.setValue(value, forKey: key) }
        layer.contents = contents
        layer.filters = filters
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if let blend { layer.compositingFilter = blend }
        #endif
        layer.mask = mask?.make()
        for child in sublayers { layer.addSublayer(child.make()) }
        return layer
    }
}

private final class LoomCapturedShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class LoomCapturedGradient: CAGradientLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

enum LoomElementCapture {
    static let idle = 2.0
    private static var kept: (renderer: CARenderer, device: MTLDevice)?
    private static var release: DispatchWorkItem?
    private(set) static var renderersMade = 0

    private static func renderer(_ texture: MTLTexture, device: MTLDevice, queue: MTLCommandQueue) -> CARenderer {
        guard #available(macOS 10.14, *) else { return CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB]) }
        if let kept, kept.device === device {
            kept.renderer.setDestination(texture)
            return kept.renderer
        }
        let made = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB, kCARendererMetalCommandQueue: queue])
        renderersMade += 1
        kept = (made, device)
        return made
    }

    static func releaseRenderer(on worker: DispatchQueue, after delay: Double = idle) {
        release?.cancel()
        let item = DispatchWorkItem {
            kept = nil
            release = nil
        }
        release = item
        worker.asyncAfter(deadline: .now() + delay, execute: item)
    }

    static func clearedTexture(width: Int, height: Int, mipmapped: Bool, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: mipmapped)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        guard let texture = device.makeTexture(descriptor: d), let clear = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = clear.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.endEncoding()
        clear.commit()
        return texture
    }

    static func texture(_ copy: LoomLayerCopy, width: Int, height: Int, scale: CGFloat, mipmapped: Bool, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        guard let texture = clearedTexture(width: width, height: height, mipmapped: mipmapped, device: device, queue: queue) else { return nil }
        let renderer = renderer(texture, device: device, queue: queue)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let canvas = LoomShaderSource()
        canvas.anchorPoint = .zero
        canvas.frame = CGRect(x: 0, y: 0, width: width, height: height)
        canvas.sublayerTransform = CATransform3DScale(CATransform3DMakeTranslation(0, CGFloat(height), 0), scale, -scale, 1)
        let root = copy.make()
        root.anchorPoint = .zero
        root.position = .zero
        root.transform = CATransform3DIdentity
        root.opacity = 1
        root.isHidden = false
        let holder = LoomShaderSource()
        holder.anchorPoint = .zero
        holder.frame = CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        holder.isGeometryFlipped = true
        holder.addSublayer(root)
        canvas.addSublayer(holder)
        renderer.layer = canvas
        renderer.bounds = canvas.bounds
        CATransaction.commit()
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        renderer.layer = nil
        CATransaction.flush()
        if mipmapped, texture.mipmapLevelCount > 1 {
            guard let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return nil }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        return texture
    }
}
