import { CGSize, CGRect } from '../core/geometry.js';
import { rounded } from '../core/swift.js';

export function install() {
    Object.assign(CGSize.prototype, {
        centered(bounds) {
            return new CGRect(rounded((bounds.width - this.width) / 2), rounded((bounds.height - this.height) / 2), this.width, this.height);
        },
    });
}
