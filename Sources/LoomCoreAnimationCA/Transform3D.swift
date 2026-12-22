import LoomGeometry
import QuartzCore

public extension LoomTransform3D {
    init(_ value: CATransform3D) {
        self.init(m11: value.m11, m12: value.m12, m13: value.m13, m14: value.m14, m21: value.m21, m22: value.m22, m23: value.m23, m24: value.m24, m31: value.m31, m32: value.m32, m33: value.m33, m34: value.m34, m41: value.m41, m42: value.m42, m43: value.m43, m44: value.m44)
    }
}

public extension CATransform3D {
    init(_ value: LoomTransform3D) {
        self.init(m11: value.m11, m12: value.m12, m13: value.m13, m14: value.m14, m21: value.m21, m22: value.m22, m23: value.m23, m24: value.m24, m31: value.m31, m32: value.m32, m33: value.m33, m34: value.m34, m41: value.m41, m42: value.m42, m43: value.m43, m44: value.m44)
    }
}
