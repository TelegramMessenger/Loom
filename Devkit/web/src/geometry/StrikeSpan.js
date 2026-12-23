import { CGRect } from '../core/geometry.js';

const smin = (x, y) => (y < x ? y : x);

export class StrikeSpan {
    constructor(start, end, lineEnd, lineWidth) {
        this.start = Math.floor(start);
        const e = Math.ceil(end);
        this.end = this.start > 0 && e === 0 && lineEnd > 0 ? Math.ceil(typeof lineWidth === 'function' ? lineWidth() : lineWidth) : e;
    }

    clone() { const s = Object.create(StrikeSpan.prototype); s.start = this.start; s.end = this.end; return s; }
    equals(o) { return o instanceof StrikeSpan && this.start === o.start && this.end === o.end; }

    rect(origin, capHeight) {
        return new CGRect(origin.x + smin(this.start, this.end), origin.y - capHeight / 2, Math.abs(this.end - this.start), 1);
    }
}
