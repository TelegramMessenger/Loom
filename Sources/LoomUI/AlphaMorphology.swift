import Foundation
import LoomGeometry
import CoreImage
import LoomCore

struct LoomAlphaMorphology {
    let value: Value
    let tint: CGColor
    let limit: CGFloat
    let filters: [NSObject]

    init?(value: Value, tint: CGColor, limit: CGFloat) {
        guard case let .record(fields) = value else { return nil }
        self.value = value
        self.tint = tint
        self.limit = limit
        func number(_ key: String, default fallback: CGFloat, range: ClosedRange<CGFloat>) -> CGFloat {
            guard let v = fields[key]?.asDouble, v.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, CGFloat(v)))
        }
        let radius = number("radius", default: 0, range: -limit...limit)
        let blur = number("blur", default: 0, range: 0...limit)
        var chain: [NSObject] = []
        if radius != 0 {
            let name = radius < 0 ? "CIMorphologyMinimum" : "CIMorphologyMaximum"
            guard let f = CIFilter(name: name, parameters: [kCIInputRadiusKey: abs(radius)]) else { return nil }
            chain.append(f)
        }
        if blur > 0 {
            guard let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur]) else { return nil }
            chain.append(f)
        }
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        func matrix(gain: CGFloat, bias: CIVector) -> CIFilter? {
            CIFilter(name: "CIColorMatrix", parameters: [
                "inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: gain), "inputBiasVector": bias
            ])
        }
        if fields["threshold"]?.asDouble != nil {
            let cutoff = number("threshold", default: 0.5, range: 0...1)
            let width = number("softness", default: 1 / 255, range: (1 / 255)...1)
            guard let threshold = matrix(gain: 1 / width, bias: CIVector(x: 0, y: 0, z: 0, w: 0.5 - cutoff / width)),
                  let clamp = CIFilter(name: "CIColorClamp") else { return nil }
            chain += [threshold, clamp]
        }
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let components = tint.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count == 4 else { return nil }
        let invert = fields["invert"]?.isTruthy == true
        let bias = CIVector(x: components[0], y: components[1], z: components[2], w: invert ? components[3] : 0)
        guard let color = matrix(gain: invert ? -components[3] : components[3], bias: bias) else { return nil }
        chain.append(color)
        filters = chain
    }
}

extension Renderer {
    func applyMorphology(_ layer: LoomLayer, _ style: ElementStyle) {
        let value = style.alphaMorphology
        let tint = theme.color(LoomSurfaceValues.field(value, "color").flatMap(ColorRef.init), default: "white")
        let limit = min(limits.blur, trust == .untrusted ? 8 : 64)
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
