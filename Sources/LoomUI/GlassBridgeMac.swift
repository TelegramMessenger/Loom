import AppKit
import LoomGeometry

extension CATransform3D {
    var loom: LoomTransform3D {
        LoomTransform3D(m11: m11, m12: m12, m13: m13, m14: m14, m21: m21, m22: m22, m23: m23, m24: m24, m31: m31, m32: m32, m33: m33, m34: m34, m41: m41, m42: m42, m43: m43, m44: m44)
    }
}

extension LoomTransform3D {
    var quartz: CATransform3D {
        CATransform3D(m11: m11, m12: m12, m13: m13, m14: m14, m21: m21, m22: m22, m23: m23, m24: m24, m31: m31, m32: m32, m33: m33, m34: m34, m41: m41, m42: m42, m43: m43, m44: m44)
    }
}

extension LoomGlassTimingCurve {
    var media: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: x1, y1, x2, y2)
    }

    init(_ function: CAMediaTimingFunction) {
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &a)
        function.getControlPoint(at: 2, values: &b)
        self.init(x1: a[0], y1: a[1], x2: b[0], y2: b[1])
    }
}
