import { Element } from './Runtime.js';
import { LayoutEngine } from './Layout.js';

function smax(x, y) { return y >= x ? y : x; }

export function install() {
    Object.defineProperties(Element.prototype, {
        pageWidth: { configurable: true, get() { return smax(0, this.frame.width - this.storedStyle.padding.horizontal); } },
        pagerRest: { configurable: true, get() { return LayoutEngine.pagerRest(this, this.selectedPage, this.pageWidth); } },
    });
    Object.assign(Element.prototype, {
        pagerOffset$showing(x) { return this.rightToLeft ? x - this.pagerRest : this.pagerRest - x; },
    });
}
