import Foundation

extension LoomTransform3D {
    private static let determinantCancellationTolerance: CGFloat = 1e-12
    private static let largestConditionNumber: CGFloat = 1e12

    public func checkedInverse() -> LoomTransform3D? {
        let s0 = m11 * m22 - m21 * m12, s1 = m11 * m23 - m21 * m13, s2 = m11 * m24 - m21 * m14
        let s3 = m12 * m23 - m22 * m13, s4 = m12 * m24 - m22 * m14, s5 = m13 * m24 - m23 * m14
        let c0 = m31 * m42 - m41 * m32, c1 = m31 * m43 - m41 * m33, c2 = m31 * m44 - m41 * m34
        let c3 = m32 * m43 - m42 * m33, c4 = m32 * m44 - m42 * m34, c5 = m33 * m44 - m43 * m34
        let determinant = s0 * c5 - s1 * c4 + s2 * c3 + s3 * c2 - s4 * c1 + s5 * c0
        let smallestReliableDeterminant = max(Self.determinantCancellationTolerance * determinantTermMagnitude, .leastNormalMagnitude)
        guard abs(determinant) > smallestReliableDeterminant else { return nil }

        let inverse = LoomTransform3D(
            m11: (m22 * c5 - m23 * c4 + m24 * c3) / determinant, m12: (m13 * c4 - m12 * c5 - m14 * c3) / determinant,
            m13: (m42 * s5 - m43 * s4 + m44 * s3) / determinant, m14: (m33 * s4 - m32 * s5 - m34 * s3) / determinant,
            m21: (m23 * c2 - m21 * c5 - m24 * c1) / determinant, m22: (m11 * c5 - m13 * c2 + m14 * c1) / determinant,
            m23: (m43 * s2 - m41 * s5 - m44 * s1) / determinant, m24: (m31 * s5 - m33 * s2 + m34 * s1) / determinant,
            m31: (m21 * c4 - m22 * c2 + m24 * c0) / determinant, m32: (m12 * c2 - m11 * c4 - m14 * c0) / determinant,
            m33: (m41 * s4 - m42 * s2 + m44 * s0) / determinant, m34: (m32 * s2 - m31 * s4 - m34 * s0) / determinant,
            m41: (m22 * c1 - m21 * c3 - m23 * c0) / determinant, m42: (m11 * c3 - m12 * c1 + m13 * c0) / determinant,
            m43: (m42 * s1 - m41 * s3 - m43 * s0) / determinant, m44: (m31 * s3 - m32 * s1 + m33 * s0) / determinant
        )
        let offsetUnit = max(abs(m41), abs(m42), abs(m43), 1)
        let conditionNumber = entrySum(offsetUnit: offsetUnit) * inverse.entrySum(offsetUnit: offsetUnit)
        return conditionNumber < Self.largestConditionNumber ? inverse : nil
    }

    private var determinantTermMagnitude: CGFloat {
        let a11 = abs(m11), a12 = abs(m12), a13 = abs(m13), a14 = abs(m14), a21 = abs(m21), a22 = abs(m22), a23 = abs(m23), a24 = abs(m24)
        let a31 = abs(m31), a32 = abs(m32), a33 = abs(m33), a34 = abs(m34), a41 = abs(m41), a42 = abs(m42), a43 = abs(m43), a44 = abs(m44)
        let s0 = a11 * a22 + a21 * a12, s1 = a11 * a23 + a21 * a13, s2 = a11 * a24 + a21 * a14
        let s3 = a12 * a23 + a22 * a13, s4 = a12 * a24 + a22 * a14, s5 = a13 * a24 + a23 * a14
        let c0 = a31 * a42 + a41 * a32, c1 = a31 * a43 + a41 * a33, c2 = a31 * a44 + a41 * a34
        let c3 = a32 * a43 + a42 * a33, c4 = a32 * a44 + a42 * a34, c5 = a33 * a44 + a43 * a34
        return s0 * c5 + s1 * c4 + s2 * c3 + s3 * c2 + s4 * c1 + s5 * c0
    }

    private func entrySum(offsetUnit: CGFloat) -> CGFloat {
        let firstRow: CGFloat = abs(m11) + abs(m12) + abs(m13)
        let firstTwoRows = firstRow + abs(m21) + abs(m22) + abs(m23)
        let axes = firstTwoRows + abs(m31) + abs(m32) + abs(m33)
        let offset = (abs(m41) + abs(m42) + abs(m43)) / offsetUnit
        let perspective = (abs(m14) + abs(m24) + abs(m34)) * offsetUnit
        return axes + offset + perspective + abs(m44)
    }
}
