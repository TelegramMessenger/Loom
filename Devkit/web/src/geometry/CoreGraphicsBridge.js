import { CGSize, CGAffineTransform } from '../core/geometry.js';
import { LoomSize } from './LoomGeometry.js';

export { CGAffineTransform };

export function install() {
    if (!Object.prototype.hasOwnProperty.call(CGSize.prototype, 'applying')) {
        Object.assign(CGSize.prototype, {
            applying(t) {
                const size = new LoomSize(this.width, this.height).applying(t);
                return new CGSize(size.width, size.height);
            },
        });
    }
}
