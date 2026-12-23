import { Value } from './Value.js';
import { CGPoint } from './geometry.js';

class Cause {
    constructor(name) { this.name = name; Object.freeze(this); }
    static move = new Cause('move');
    static content = new Cause('content');
}

export class LoomHoverHandler {
    constructor(keepsElement = false) {
        this.current = null;
        this.kept = null;
        this.keepsElement = keepsElement;
        this.lastPoint = CGPoint.zero;
    }

    static get Cause() { return Cause; }

    get element() { return this.current; }
    set element(newValue) {
        this.current = newValue;
        if (this.keepsElement) this.kept = newValue;
    }

    update(found, cause, leave, perform, searchAgain) {
        const next = found?.element ?? null;
        if (this.element === next) {
            if (found != null && found.element.style.hoverPoint && (cause === Cause.move || !found.local.equals(this.lastPoint))) {
                this.send(true, found.element, found.local, perform);
            }
            return;
        }
        const old = this.element;
        if (old === null || old.style.onHover == null) {
            this.element = next;
            if (found != null) this.send(true, found.element, found.local, perform);
            return;
        }
        this.element = cause === Cause.move ? next : null;
        this.send(false, old, leave(old), perform);
        if (cause === Cause.content) {
            if (this.element === null) searchAgain();
        } else if (found != null) {
            this.send(true, found.element, found.local, perform);
        }
    }

    send(hovering, e, local, perform) {
        const action = e.style.onHover;
        if (action == null) return;
        if (!e.style.hoverPoint) return perform(action, e, [Value.bool(hovering)]);
        if (local != null) this.lastPoint = local;
        perform(action, e, [Value.bool(hovering), Value.double(this.lastPoint.x), Value.double(this.lastPoint.y)]);
    }
}
