import { CGRect } from './geometry.js';

class Obstacle {
    constructor($, fields) { this.$ = $; Object.assign(this, fields); Object.freeze(this); }
    static hidden(around) { return new Obstacle('hidden', { around }); }
    static clipped(by) { return new Obstacle('clipped', { by }); }
    equals(o) { return o instanceof Obstacle && o.$ === this.$ && o.around === this.around && o.by === this.by; }
}
Obstacle.empty = new Obstacle('empty', {});
Obstacle.outside = new Obstacle('outside', {});
Obstacle.covered = new Obstacle('covered', {});

class Advice {
    constructor(outside, clipped) { this.outside = outside; this.clipped = clipped; }
    clone() { return new Advice(this.outside, this.clipped); }
}

function whole(v) { return Number.isFinite(v) ? Math.trunc(Math.max(-1_000_000, Math.min(1_000_000, v))) : 0; }
function isHidden(e) { return e.style.hidden || e.style.opacity <= 0; }
function clips(e) { return e.kind.isScroll || e.style.clip; }

export class LoomElementReach {
    static Obstacle = Obstacle;
    static Advice = Advice;

    constructor(element, bounds, frame) {
        this.element = element;
        this.bounds = bounds;
        this.frame = frame;
    }

    get visibleFrame() {
        let shown = this.frame(this.element).intersection(this.bounds);
        let ancestor = this.element;
        while (ancestor != null) {
            const current = ancestor;
            if (isHidden(current)) return CGRect.null;
            if (current !== this.element && clips(current)) shown = shown.intersection(this.frame(current));
            ancestor = current.parent;
        }
        return shown;
    }

    get isVisible() {
        const shown = this.visibleFrame;
        return !shown.isNull && !shown.isEmpty;
    }

    get obstacle() {
        if (this.isVisible) return null;
        const element = this.element;
        let ancestor = element;
        while (ancestor != null) {
            const current = ancestor;
            if (isHidden(current)) return Obstacle.hidden(current === element ? null : current.style.id.length === 0 ? 'a view' : `#${current.style.id}`);
            ancestor = current.parent;
        }
        const wholeFrame = this.frame(element);
        if (wholeFrame.isEmpty) return Obstacle.empty;
        if (wholeFrame.intersection(this.bounds).isEmpty) return Obstacle.outside;
        ancestor = element.parent;
        while (ancestor != null) {
            const current = ancestor;
            if (clips(current) && wholeFrame.intersection(this.frame(current)).isEmpty) {
                const name = current.kind.isScroll ? 'its scroll view' : 'a clipping view around it';
                return Obstacle.clipped(current.style.id.length === 0 ? name : `#${current.style.id}`);
            }
            ancestor = current.parent;
        }
        return Obstacle.covered;
    }

    hiddenReason(advice) {
        const obstacle = this.obstacle;
        if (obstacle === null) return null;
        switch (obstacle.$) {
            case 'hidden': return `${obstacle.around !== null ? `${obstacle.around} around it` : 'it'} is hidden or fully transparent`;
            case 'empty': return `it has no size (${this.place})`;
            case 'outside': return `it is outside the ${whole(this.bounds.width)}×${whole(this.bounds.height)} viewport (${this.place}); ${advice.outside}`;
            case 'clipped': return `it is clipped by ${obstacle.by} (${this.place}); ${advice.clipped}`;
            case 'covered': return `it is not visible (${this.place})`;
        }
        return null;
    }

    tapProblem(advice, responds) {
        const hidden = this.hiddenReason(advice);
        if (hidden !== null) return hidden;
        if (!(!this.element.style.disabled && !responds(this.element))) return null;
        return 'it does not respond to taps; give it .onTap { … }, or tap the Button, Toggle or other control itself';
    }

    get place() {
        const r = this.frame(this.element);
        return `x ${whole(r.minX)}, y ${whole(r.minY)}, ${whole(r.width)}×${whole(r.height)}`;
    }
}
