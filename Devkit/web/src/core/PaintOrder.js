import { Element } from './Runtime.js';
import { sortBy } from './swift.js';

function isRaised(e) { return e.storedStyle.zIndex !== 0 || (e.kind.isTransparent && e.raisesChildren); }

function stackedByDepth(children) {
    if (!children.some(c => c.style.zIndex !== 0)) return children;
    const indexed = children.map((element, offset) => ({ element, offset, z: element.style.zIndex }));
    return sortBy(indexed, (a, b) => (a.z !== b.z ? a.z < b.z : a.offset < b.offset)).map(x => x.element);
}

export function install() {
    Object.defineProperties(Element.prototype, {
        hasChildren: { configurable: true, get() { return this.storedChildren.length !== 0; } },
        raisesChildren: { configurable: true, get() { return this.storedChildren.some(isRaised); } },
    });
    Element.stackedByDepth = stackedByDepth;
}
