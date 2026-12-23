import { LoomLazyAnchor } from '../core/LazyAnchor.js';

export class HeldView {
    constructor(element, runtime) {
        this.element = element;
        this.anchor = LoomLazyAnchor.capture(element, runtime);
    }

    clone() {
        const v = Object.create(HeldView.prototype);
        v.element = this.element;
        v.anchor = this.anchor;
        return v;
    }

    follow(runtime) {
        const anchor = this.anchor;
        if (anchor == null) return LoomLazyAnchor.isAttached(this.element, runtime) ? this.element : null;
        this.element = anchor.resolve(this.element, runtime);
        return this.element;
    }
}
