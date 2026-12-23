import { CGRect } from '../core/geometry.js';
import { LoomTransform3D } from './Transform3D.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export function install() {
    Object.assign(LoomTransform3D.prototype, {
        projectedBounds(rect, depth = 0) {
            const x0 = rect.origin.x, y0 = rect.origin.y;
            const x1 = x0 + rect.size.width, y1 = y0 + rect.size.height;
            if (!(Number.isFinite(x0) && Number.isFinite(y0) && Number.isFinite(x1) && Number.isFinite(y1) && Number.isFinite(depth))) return null;

            let minX = Infinity, minY = Infinity;
            let maxX = -Infinity, maxY = -Infinity;
            for (const [x, y] of [[x0, y0], [x1, y0], [x0, y1], [x1, y1]]) {
                const w = x * this.m14 + y * this.m24 + depth * this.m34 + this.m44;
                if (!(Number.isFinite(w) && w > 0)) return null;
                const px = (x * this.m11 + y * this.m21 + depth * this.m31 + this.m41) / w;
                const py = (x * this.m12 + y * this.m22 + depth * this.m32 + this.m42) / w;
                if (!(Number.isFinite(px) && Number.isFinite(py))) return null;
                minX = smin(minX, px); maxX = smax(maxX, px);
                minY = smin(minY, py); maxY = smax(maxY, py);
            }

            const width = maxX - minX, height = maxY - minY;
            if (!(Number.isFinite(width) && Number.isFinite(height))) return null;
            return new CGRect(minX, minY, width, height);
        },
    });
}
