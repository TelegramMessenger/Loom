import { CGRect, CGAffineTransform } from './geometry.js';
import { idiv } from './swift.js';
import { VectorContent } from './Vector.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export function install() {
    Object.assign(VectorContent.prototype, {
        fit(size) {
            const v = this.viewBox;
            const box = new CGRect(v[0], v[1], v[2], v[3]);
            let sx = size.width / box.width, sy = size.height / box.height;
            let tx = 0, ty = 0;
            if (this.align !== 0) {
                const k = this.slice ? smax(sx, sy) : smin(sx, sy);
                sx = k;
                sy = k;
                tx = (size.width - box.width * k) * ((this.align - 1) % 3) / 2;
                ty = (size.height - box.height * k) * idiv(this.align - 1, 3) / 2;
            }
            return new CGAffineTransform(sx, 0, 0, sy, tx - box.minX * sx, ty - box.minY * sy);
        },
    });
}
