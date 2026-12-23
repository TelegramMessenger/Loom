import { hypot } from './DiscPlacement.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomToggleDrag {
    static threshold = 3;
    static travel = 14;
    static stretch = 3;

    constructor(start, shown, value) {
        this.start = start;
        this.initial = shown;
        this.asked = shown === value ? null : shown;
        this.isDragged = false;
        this.side = shown;
        this.offset = 0;
    }

    clone() {
        const c = Object.create(LoomToggleDrag.prototype);
        Object.assign(c, this);
        c.start = this.start.clone();
        return c;
    }

    move(p, unit, mirrored = false) {
        const dx = (p.x - this.start.x) * (mirrored ? -1 : 1);
        this.isDragged = this.isDragged || hypot(dx, p.y - this.start.y) >= LoomToggleDrag.threshold;
        if (!this.isDragged) return false;
        const travel = smax(LoomToggleDrag.travel * unit, 0.001);
        const position = (this.initial ? 1 : 0) + dx / travel;
        this.side = position === 0.5 ? this.initial : position > 0.5;
        const displacement = (position - (this.side ? 1 : 0)) * travel;
        const limit = LoomToggleDrag.stretch * unit;
        this.offset = limit > 0 ? displacement / (Math.abs(displacement) + limit) * limit : 0;
        return true;
    }

    turns(shown, value) { return shown !== (this.asked ?? value); }
}
