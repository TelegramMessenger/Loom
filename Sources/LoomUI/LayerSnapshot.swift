import Foundation
import QuartzCore

public enum LoomLayerSnapshot {
    public static func image(of layer: CALayer, native: (scale: CGFloat, space: CGColorSpace)? = nil) -> CGImage? {
        let size = layer.bounds.size
        let scale = native?.scale ?? max(1, layer.contentsScale)
        guard let context = bitmap(size, scale: scale, nativeSpace: native?.space) else { return nil }
        if native != nil {
            layer.render(in: context)
            return context.makeImage()
        }
        if layer.isGeometryFlipped || layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw(layer, in: context, scale: scale)
        CATransaction.commit()
        return context.makeImage()
    }

    public static func frame(of layer: CALayer, relativeTo root: CALayer) -> CGRect {
        if let displayed = layer.presentation(), let displayedRoot = root.presentation() {
            return displayed.convert(displayed.bounds, to: displayedRoot)
        }
        return layer.convert(layer.bounds, to: root)
    }

    public static func opacity(of layer: CALayer, relativeTo root: CALayer) -> CGFloat {
        var result: CGFloat = 1
        var ancestor: CALayer? = layer
        while let current = ancestor, current !== root {
            if current.isHidden { return 0 }
            result *= CGFloat(current.presentation()?.opacity ?? current.opacity)
            ancestor = current.superlayer
        }
        return result
    }

    public static func image(of layers: [CALayer], in rect: CGRect, relativeTo root: CALayer, scale: CGFloat) -> CGImage? {
        guard let context = bitmap(rect.size, scale: scale) else { return nil }
        var hasContent = false
        for layer in orderedSiblingLayers(layers) {
            let frame = frame(of: layer, relativeTo: root)
            let opacity = opacity(of: layer, relativeTo: root)
            guard opacity > 0, frame.intersects(rect), let image = image(of: layer) else { continue }
            let drawRect = CGRect(x: frame.minX - rect.minX, y: rect.maxY - frame.maxY, width: frame.width, height: frame.height)
            context.setAlpha(opacity)
            context.draw(image, in: drawRect)
            hasContent = true
        }
        return hasContent ? context.makeImage() : nil
    }

    public static func containsMask(_ layer: CALayer) -> Bool {
        if layer.mask != nil { return true }
        return layer.sublayers?.contains(where: containsMask) ?? false
    }

    private static func bitmap(_ size: CGSize, scale: CGFloat, nativeSpace: CGColorSpace? = nil) -> CGContext? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let rounding: FloatingPointRoundingRule = nativeSpace == nil ? .up : .down
        let width = Int((size.width * scale).rounded(rounding))
        let height = Int((size.height * scale).rounded(rounding))
        let bgra = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: nativeSpace == nil ? 0 : (width * 4 + 63) & ~63,
                                space: nativeSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: nativeSpace == nil ? CGImageAlphaInfo.premultipliedLast.rawValue : bgra)
        context?.scaleBy(x: scale, y: scale)
        return context
    }

    private static func draw(_ layer: CALayer, in context: CGContext, scale: CGFloat, documentOrigin: CGPoint? = nil) {
        let document = documentOrigin != nil
        guard document || containsMask(layer) else {
            renderAlone(layer, in: context)
            return
        }
        if let text = layer as? TextLayer, text.showingOneImage({ draw(text, in: context, scale: scale, documentOrigin: documentOrigin) }) { return }
        context.saveGState()
        if layer.masksToBounds {
            if layer.cornerRadius > 0 {
                context.addPath(CGPath(roundedRect: layer.bounds, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil))
                context.clip()
            } else {
                context.clip(to: layer.bounds)
            }
        }
        if let mask = layer.mask, let image = maskImage(mask, owner: layer, scale: scale) {
            context.clip(to: layer.bounds, mask: image)
        }
        if let documentOrigin, let text = layer as? TextLayer, let box = text.box, let layout = text.snapshotParagraph {
            let origin = TextLayer.origin(box, bounds: text.bounds, inset: text.inset, align: text.align)
            context.translateBy(x: -documentOrigin.x, y: -documentOrigin.y)
            layout.draw(in: context, at: CGPoint(x: origin.x + documentOrigin.x, y: origin.y + documentOrigin.y))
            context.restoreGState()
            return
        }
        let shown = (layer.sublayers ?? []).filter { !$0.isHidden }
        shown.forEach { $0.isHidden = true }
        context.saveGState()
        if document && layer.contents != nil && !layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: 2 * layer.bounds.midY)
            context.scaleBy(x: 1, y: -1)
        }
        renderAlone(layer, in: context)
        context.restoreGState()
        shown.forEach { $0.isHidden = false }
        flipSublayers(of: layer, in: context)
        for sublayer in ordered(shown) {
            place(sublayer, in: context, scale: scale, documentOrigin: documentOrigin)
        }
        context.restoreGState()
    }

    private static func renderAlone(_ layer: CALayer, in context: CGContext) {
        let opacity = layer.opacity
        if opacity != 1 { layer.opacity = 1 }
        LoomView.renderLayerWithoutMask(layer, in: context)
        if opacity != 1 { layer.opacity = opacity }
    }

    private static func flipSublayers(of layer: CALayer, in context: CGContext) {
        guard layer.isGeometryFlipped else { return }
        context.translateBy(x: 0, y: layer.bounds.minY + layer.bounds.maxY)
        context.scaleBy(x: 1, y: -1)
    }

    private static func orderedSiblingLayers(_ layers: [CALayer]) -> [CALayer] {
        let included = Set(layers.map(ObjectIdentifier.init))
        var visited = Set<ObjectIdentifier>()
        var result: [CALayer] = []
        for layer in layers {
            guard let parent = layer.superlayer, visited.insert(ObjectIdentifier(parent)).inserted else { continue }
            let siblings = (parent.sublayers ?? []).filter { included.contains(ObjectIdentifier($0)) }
            result.append(contentsOf: ordered(siblings))
        }
        return result
    }

    private static func ordered(_ layers: [CALayer]) -> [CALayer] {
        guard layers.contains(where: { $0.zPosition != 0 }) else { return layers }
        return layers.sorted { $0.zPosition < $1.zPosition }
    }

    private static func place(_ layer: CALayer, in context: CGContext, scale: CGFloat, documentOrigin: CGPoint? = nil) {
        let document = documentOrigin != nil
        guard !layer.isHidden, layer.opacity > 0 else { return }
        context.saveGState()
        context.translateBy(x: layer.position.x, y: layer.position.y)
        if CATransform3DIsAffine(layer.transform) {
            context.concatenate(CATransform3DGetAffineTransform(layer.transform))
        }
        context.translateBy(x: -layer.bounds.width * layer.anchorPoint.x - layer.bounds.minX, y: -layer.bounds.height * layer.anchorPoint.y - layer.bounds.minY)
        let cutout = document && (layer as? LoomLayer)?.surface?.blend == "sourceOut"
        if cutout {
            context.clip(to: layer.bounds)
            context.setBlendMode(.sourceOut)
        }
        let shadow = document && layer.shadowPath == nil && layer.shadowOpacity > 0
        if shadow, let color = layer.shadowColor {
            let offset = CGSize(width: layer.shadowOffset.width * scale, height: -layer.shadowOffset.height * scale)
            context.setShadow(offset: offset, blur: 2 * layer.shadowRadius * scale, color: color.copy(alpha: color.alpha * CGFloat(layer.shadowOpacity)))
        }
        let grouped = layer.opacity < 1 || cutout || (shadow && (layer as? TextLayer)?.snapshotParagraph == nil)
        if grouped {
            context.setAlpha(CGFloat(layer.opacity))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        draw(layer, in: context, scale: scale, documentOrigin: documentOrigin)
        if grouped {
            context.endTransparencyLayer()
        }
        context.restoreGState()
    }

    private static func maskImage(_ mask: CALayer, owner: CALayer, scale: CGFloat) -> CGImage? {
        let bounds = owner.bounds
        guard let context = bitmap(bounds.size, scale: scale) else { return nil }
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        flipSublayers(of: owner, in: context)
        place(mask, in: context, scale: scale)
        return alphaImage(context)
    }

    private static func alphaImage(_ context: CGContext) -> CGImage? {
        let width = context.width, height = context.height, stride = context.bytesPerRow
        guard height > 0, stride >= width * 4, let data = context.makeImage()?.dataProvider?.data as Data?, data.count >= stride * height else { return nil }
        let source = [UInt8](data)
        var alpha = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            let row = y * stride
            for x in 0 ..< width {
                alpha[y * width + x] = source[row + x * 4 + 3]
            }
        }
        guard let provider = CGDataProvider(data: Data(alpha) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

public extension LoomLayerSnapshot {
    static func image(of host: LoomLayerHost, space: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        if host.hasPendingUpdate { host.updateNow() }
        let size = host.size
        let scale = host.scale
        guard size.width * scale <= 8192, size.height * scale <= 8192,
              let context = bitmap(size, scale: scale, nativeSpace: space) else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        render(host, in: context)
        return context.makeImage()
    }

    static func render(_ host: LoomLayerHost, in context: CGContext, at origin: CGPoint = .zero) {
        if host.hasPendingUpdate { host.updateNow() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        draw(host.layer, in: context, scale: host.scale, documentOrigin: origin)
        context.restoreGState()
        CATransaction.commit()
    }
}

private extension TextLayer {
    var snapshotParagraph: LoomTextKitParagraph? {
        guard let box, let paragraph = box.nativeParagraph, box.hostContentFilter == nil, box.hostDecoration == nil,
              box.spoilers.isEmpty, box.emojis.isEmpty, selection == nil else { return nil }
        return paragraph
    }
}
