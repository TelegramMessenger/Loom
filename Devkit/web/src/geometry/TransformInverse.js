import { LoomTransform3D } from './Transform3D.js';

const determinantCancellationTolerance = 1e-12;
const largestConditionNumber = 1e12;
const leastNormalMagnitude = 2.2250738585072014e-308;

function smax(x, y) { return y >= x ? y : x; }

export function install() {
    Object.assign(LoomTransform3D.prototype, {
        checkedInverse() {
            const { m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44 } = this;
            const s0 = m11 * m22 - m21 * m12, s1 = m11 * m23 - m21 * m13, s2 = m11 * m24 - m21 * m14;
            const s3 = m12 * m23 - m22 * m13, s4 = m12 * m24 - m22 * m14, s5 = m13 * m24 - m23 * m14;
            const c0 = m31 * m42 - m41 * m32, c1 = m31 * m43 - m41 * m33, c2 = m31 * m44 - m41 * m34;
            const c3 = m32 * m43 - m42 * m33, c4 = m32 * m44 - m42 * m34, c5 = m33 * m44 - m43 * m34;
            const determinant = s0 * c5 - s1 * c4 + s2 * c3 + s3 * c2 - s4 * c1 + s5 * c0;
            const smallestReliableDeterminant = smax(determinantCancellationTolerance * this.determinantTermMagnitude, leastNormalMagnitude);
            if (!(Math.abs(determinant) > smallestReliableDeterminant)) return null;

            const inverse = new LoomTransform3D(
                (m22 * c5 - m23 * c4 + m24 * c3) / determinant, (m13 * c4 - m12 * c5 - m14 * c3) / determinant,
                (m42 * s5 - m43 * s4 + m44 * s3) / determinant, (m33 * s4 - m32 * s5 - m34 * s3) / determinant,
                (m23 * c2 - m21 * c5 - m24 * c1) / determinant, (m11 * c5 - m13 * c2 + m14 * c1) / determinant,
                (m43 * s2 - m41 * s5 - m44 * s1) / determinant, (m31 * s5 - m33 * s2 + m34 * s1) / determinant,
                (m21 * c4 - m22 * c2 + m24 * c0) / determinant, (m12 * c2 - m11 * c4 - m14 * c0) / determinant,
                (m41 * s4 - m42 * s2 + m44 * s0) / determinant, (m32 * s2 - m31 * s4 - m34 * s0) / determinant,
                (m22 * c1 - m21 * c3 - m23 * c0) / determinant, (m11 * c3 - m12 * c1 + m13 * c0) / determinant,
                (m42 * s1 - m41 * s3 - m43 * s0) / determinant, (m31 * s3 - m32 * s1 + m33 * s0) / determinant,
            );
            const offsetUnit = smax(smax(smax(Math.abs(m41), Math.abs(m42)), Math.abs(m43)), 1);
            const conditionNumber = this.entrySum(offsetUnit) * inverse.entrySum(offsetUnit);
            return conditionNumber < largestConditionNumber ? inverse : null;
        },

    });
    Object.defineProperty(LoomTransform3D.prototype, 'determinantTermMagnitude', { configurable: true, get() {
            const a = Math.abs;
            const a11 = a(this.m11), a12 = a(this.m12), a13 = a(this.m13), a14 = a(this.m14), a21 = a(this.m21), a22 = a(this.m22), a23 = a(this.m23), a24 = a(this.m24);
            const a31 = a(this.m31), a32 = a(this.m32), a33 = a(this.m33), a34 = a(this.m34), a41 = a(this.m41), a42 = a(this.m42), a43 = a(this.m43), a44 = a(this.m44);
            const s0 = a11 * a22 + a21 * a12, s1 = a11 * a23 + a21 * a13, s2 = a11 * a24 + a21 * a14;
            const s3 = a12 * a23 + a22 * a13, s4 = a12 * a24 + a22 * a14, s5 = a13 * a24 + a23 * a14;
            const c0 = a31 * a42 + a41 * a32, c1 = a31 * a43 + a41 * a33, c2 = a31 * a44 + a41 * a34;
            const c3 = a32 * a43 + a42 * a33, c4 = a32 * a44 + a42 * a34, c5 = a33 * a44 + a43 * a34;
            return s0 * c5 + s1 * c4 + s2 * c3 + s3 * c2 + s4 * c1 + s5 * c0;
    } });
    Object.assign(LoomTransform3D.prototype, {

        entrySum(offsetUnit) {
            const a = Math.abs;
            const firstRow = a(this.m11) + a(this.m12) + a(this.m13);
            const firstTwoRows = firstRow + a(this.m21) + a(this.m22) + a(this.m23);
            const axes = firstTwoRows + a(this.m31) + a(this.m32) + a(this.m33);
            const offset = (a(this.m41) + a(this.m42) + a(this.m43)) / offsetUnit;
            const perspective = (a(this.m14) + a(this.m24) + a(this.m34)) * offsetUnit;
            return axes + offset + perspective + a(this.m44);
        },
    });
}
