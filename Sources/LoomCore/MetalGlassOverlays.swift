import Foundation

public extension MetalGlassForegroundPacker {
    static func pack(_ f: MetalGlassForeground, scale: Double, width: Int, height: Int, aspect: Double?) -> [Float] {
        var v = pack(f, scale: scale, width: width, height: height)
        if let aspect, aspect > 0 {
            v[0] = Float(scale / (aspect * Double(height)))
            v[3] = Float(scale * aspect / Double(width))
        }
        return v
    }

    static func pack(_ f: MetalGlassForeground, scale: Double, width: Int, height: Int, content rect: CGRect) -> [Float] {
        var v = pack(f, scale: scale, width: width, height: height)
        v[18] = Float(rect.minX)
        v[19] = Float(rect.minY)
        v[20] = Float(rect.width)
        v[21] = Float(rect.height)
        return v
    }
}

public extension MetalGlassScene {
    func rimValues(opacity: Double = 1) -> [Float]? {
        guard renderOptions.drawRim, var rim, rim.opacity > 0 else { return nil }
        rim.opacity *= opacity
        return MetalGlassRimPacker.pack(rim, gamma: renderOptions.targetGamma)
    }
}
