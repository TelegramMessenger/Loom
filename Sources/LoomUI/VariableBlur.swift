import AppKit
import LoomCore
import LoomGeometry

public final class LoomVariableBlur {
    typealias Fade = LoomVariableBlurMask.Fade

    struct MaskKey: Equatable {
        let height: CGFloat
        let edgeSize: CGFloat
        let fade: Fade
        let scale: CGFloat
    }

    static let layerName = "loom.variableBlur"
    static let maskSourceName = "mask_source"
    private static let gradient = LoomVariableBlurMask.makeGradient(colorSpace: CGColorSpaceCreateDeviceRGB()) {
        CGColor(gray: 0, alpha: $0)
    }

    public static let backdropClass: CALayer.Type? = NSClassFromString("CABackdropLayer") as? CALayer.Type

    public static func filter(_ name: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter"), let object = cls as AnyObject as? NSObjectProtocol else { return nil }
        for selector in [Selector(("filterWithType:")), NSSelectorFromString("filterWithName:")] where object.responds(to: selector) {
            if let result = object.perform(selector, with: name)?.takeUnretainedValue() as? NSObject {
                return result
            }
        }
        return nil
    }

    static func maskImage(height: CGFloat, edgeSize: CGFloat, fade: Fade, scale: CGFloat) -> CGImage? {
        let maskHeight = LoomVariableBlurMask.maskHeight(for: height)
        let pixelHeight = max(1, Int((maskHeight * scale).rounded(.up)))
        let pixelWidth = max(1, Int(scale.rounded(.up)))
        guard let ctx = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: LoomBitmap.rowBytes(pixelWidth), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: LoomBitmap.bgra) else { return nil }
        ctx.scaleBy(x: CGFloat(pixelWidth), y: CGFloat(pixelHeight) / maskHeight)
        ctx.translateBy(x: 0, y: maskHeight)
        ctx.scaleBy(x: 1, y: -1)
        let size = CGSize(width: 1, height: maskHeight)
        LoomVariableBlurMask.draw(in: ctx, size: size, height: height, edgeSize: edgeSize, fade: fade, gradient: gradient, solidColor: CGColor(gray: 0, alpha: 1))
        return ctx.makeImage()
    }

    let layer: CALayer
    let radius: CGFloat
    private let maskSource: CALayer?
    private var maskKey: MaskKey?
    private var mask: CGImage?

    init?(radius: CGFloat) {
        guard let cls = LoomVariableBlur.backdropClass else { return nil }
        layer = cls.init()
        layer.name = LoomVariableBlur.layerName
        layer.anchorPoint = .zero
        layer.delegate = LoomActionlessDelegate.shared
        self.radius = radius
        if #available(macOS 26.0, *) {
            let source = CALayer()
            source.name = LoomVariableBlur.maskSourceName
            source.anchorPoint = .zero
            source.delegate = LoomActionlessDelegate.shared
            layer.addSublayer(source)
            maskSource = source
        } else {
            maskSource = nil
        }
        applyFilter()
    }

    private func applyFilter() {
        guard let blur = LoomVariableBlur.filter("variableBlur") else { return }
        blur.setValue(radius, forKey: "inputRadius")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        if maskSource != nil {
            blur.setValue(LoomVariableBlur.maskSourceName, forKey: "inputSourceSublayerName")
        } else {
            guard let mask else { return }
            blur.setValue(mask, forKey: "inputMaskImage")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.filters = [blur]
        CATransaction.commit()
    }

    func update(size: CGSize, edgeSize: CGFloat, fade: Fade, scale: CGFloat, curve: LoomCurve?) {
        let backdropScale = min(1, LoomVariableBlurMask.captureDensity / max(1, scale))
        if (layer.value(forKey: "scale") as? CGFloat) != backdropScale {
            layer.setValue(backdropScale, forKey: "scale")
        }
        let key = MaskKey(height: size.height, edgeSize: min(size.height, max(1, edgeSize)), fade: fade, scale: scale)
        if key != maskKey {
            maskKey = key
            mask = LoomVariableBlur.maskImage(height: key.height, edgeSize: key.edgeSize, fade: fade, scale: scale)
            if let maskSource {
                maskSource.contents = mask
            } else {
                applyFilter()
            }
        }
        let rect = CGRect(origin: .zero, size: size)
        for l in [layer, maskSource].compactMap({ $0 }) where l.bounds != rect {
            if let curve, l.bounds.size != .zero {
                l.add(curve.animation(keyPath: "bounds", from: NSValue(rect: (l.presentation() ?? l).bounds)), forKey: "bounds")
            }
            l.bounds = rect
        }
        if layer.position != .zero { layer.position = .zero }
        if let maskSource, maskSource.position != .zero { maskSource.position = .zero }
    }
}

extension Renderer {
    func applyVariableBlur(_ l: LoomLayer, _ e: Element) {
        let v = e.style.backdrop
        guard LoomSurfaceValues.field(v, "material")?.text == "variableBlur" else {
            if let current = l.surface?.variableBlur {
                current.layer.removeFromSuperlayer()
                l.surface?.variableBlur = nil
            }
            return
        }
        let existing = l.sublayers?.first { $0.name == LoomVariableBlur.layerName }
        let radius = max(0, min(limits.blur, LoomSurfaceValues.number(v, "blur", "radius", default: 1)))
        let blur: LoomVariableBlur
        if let current = l.surface?.variableBlur, current.radius == radius, current.layer === existing {
            blur = current
        } else {
            existing?.removeFromSuperlayer()
            guard let created = LoomVariableBlur(radius: radius) else { return }
            blur = created
            l.surfaceIfNeeded().variableBlur = created
            l.insertSublayer(created.layer, at: 0)
        }
        let fade: LoomVariableBlur.Fade = LoomSurfaceValues.field(v, "fade")?.text == "top" ? .top : .bottom
        let edgeSize = LoomSurfaceValues.number(v, "edgeSize", default: l.bounds.height)
        blur.update(size: l.bounds.size, edgeSize: edgeSize, fade: fade, scale: scale, curve: l.animating ? l.curve : nil)
    }
}

struct LoomAlphaMorphology {
    let value: Value
    let tint: CGColor
    let limit: CGFloat
    let filters: [NSObject]

    init?(value: Value, tint: CGColor, limit: CGFloat) {
        guard let plan = AlphaMorphologyPlan(value: value, limit: limit) else { return nil }
        self.value = value
        self.tint = tint
        self.limit = limit
        var chain: [NSObject] = []
        if plan.radius != 0 {
            let name = plan.radius < 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum"
            guard let f = CIFilter(name: name, parameters: [kCIInputRadiusKey: abs(plan.radius)]) else { return nil }
            chain.append(f)
        }
        if plan.blur > 0 {
            guard let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: plan.blur]) else { return nil }
            chain.append(f)
        }
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        func matrix(gain: CGFloat, bias: CIVector) -> CIFilter? {
            CIFilter(name: "CIColorMatrix", parameters: [
                "inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: gain), "inputBiasVector": bias
            ])
        }
        if let ramp = plan.threshold {
            guard let threshold = matrix(gain: ramp.gain, bias: CIVector(x: 0, y: 0, z: 0, w: ramp.bias)),
                  let clamp = CIFilter(name: "CIColorClamp") else { return nil }
            chain += [threshold, clamp]
        }
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let components = tint.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count == 4 else { return nil }
        let tintMatrix = plan.tintMatrix(alpha: components[3])
        let bias = CIVector(x: components[0], y: components[1], z: components[2], w: tintMatrix.bias)
        guard let color = matrix(gain: tintMatrix.gain, bias: bias) else { return nil }
        chain.append(color)
        filters = chain
    }
}

extension Renderer {
    func applyMorphology(_ layer: LoomLayer, _ style: ElementStyle) {
        let value = style.alphaMorphology
        let tint = theme.color(LoomSurfaceValues.field(value, "color").flatMap(ColorRef.init), default: "white")
        let limit = AlphaMorphologyPlan.limit(blur: limits.blur, trust: trust)
        let previous = layer.surface?.morphology
        if let previous, previous.value == value, previous.tint == tint, previous.limit == limit { return }
        let next = LoomAlphaMorphology(value: value, tint: tint, limit: limit)
        if next == nil && previous == nil {
            if layer.shouldRasterize { layer.shouldRasterize = false }
            return
        }
        let blur = layer.hasFilters ? layer.filters?.last : nil
        let surface = layer.surfaceIfNeeded()
        surface.morphology = next
        var filters: [Any] = next?.filters ?? []
        if let blur { filters.append(blur) }
        layer.filters = filters.isEmpty ? nil : filters
        let rasterizes = next != nil
        if layer.shouldRasterize != rasterizes { layer.shouldRasterize = rasterizes }
        if rasterizes, layer.rasterizationScale != layer.contentsScale { layer.rasterizationScale = layer.contentsScale }
        if surface.isEmpty { layer.surface = nil }
    }
}
