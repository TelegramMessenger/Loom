import { LoomTransform3D } from './Transform3D.js';
import { LoomTransform } from './LoomGeometry.js';

export function install() {
    Object.assign(LoomTransform3D.prototype, {
        flattened(point) {
            const { m11, m12, m14, m21, m22, m24, m41, m42, m44 } = this;
            const w = m14 * point.x + m24 * point.y + m44;
            if (!((m14 !== 0 || m24 !== 0 || m44 !== 1) && w > 1e-9)) {
                return new LoomTransform(m11, m12, m21, m22, m41, m42);
            }
            const x = (m11 * point.x + m21 * point.y + m41) / w;
            const y = (m12 * point.x + m22 * point.y + m42) / w;
            const a = (m11 - x * m14) / w, b = (m12 - y * m14) / w;
            const c = (m21 - x * m24) / w, d = (m22 - y * m24) / w;
            return new LoomTransform(a, b, c, d, x - a * point.x - c * point.y, y - b * point.x - d * point.y);
        },
    });
    Object.defineProperty(LoomTransform3D.prototype, 'facesAway', {
        configurable: true,
        get() {
            const { m11, m12, m13, m21, m22, m23, m31, m32, m33 } = this;
            const normal = m11 * m22 - m12 * m21;
            const determinant = m11 * (m22 * m33 - m23 * m32) - m12 * (m21 * m33 - m23 * m31) + m13 * (m21 * m32 - m22 * m31);
            return normal * (determinant < 0 ? -1 : 1) < 0;
        },
    });
}
