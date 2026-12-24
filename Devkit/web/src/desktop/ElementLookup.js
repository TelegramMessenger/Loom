import { CGRect } from '../core/geometry.js';
import { Screen } from './Screen.js';

export function install() {
    Object.assign(Screen.prototype, {
        absoluteFrame(element) {
            return this.window(element).bounds(new CGRect(0, 0, element.frame.size.width, element.frame.size.height)).offsetBy(-element.style.offsetX, -element.style.offsetY);
        },

        element(id) {
            let found = null;
            this.runtime.root.forEachDescendant(e => { if (found === null && e.style.id === id) found = e; });
            return found;
        },
    });
}
