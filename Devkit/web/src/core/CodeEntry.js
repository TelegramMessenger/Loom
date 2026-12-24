import { CGPoint, CGRect } from './geometry.js';
import { rounded, characters, eq } from './swift.js';

function smax(x, y) { return y >= x ? y : x; }

const DECIMAL = /^\p{Nd}$/u;

function decimalValue(ch) {
    const cp = ch.codePointAt(0);
    if (String.fromCodePoint(cp).length !== ch.length) return null;
    let k = 0;
    while (DECIMAL.test(String.fromCodePoint(cp - k - 1))) k++;
    return k % 10;
}

export class LoomCodeCells {
    static get side() { return 40; }
    static get gap() { return 8; }
    static get inset() { return 10; }

    constructor(count, size) {
        const n = count;
        const width = n * LoomCodeCells.side + smax(0, n - 1) * LoomCodeCells.gap + LoomCodeCells.inset * 2;
        this.count = count;
        this.origin = new CGPoint(rounded((size.width - width) / 2) + LoomCodeCells.inset, rounded((size.height - LoomCodeCells.side) / 2));
    }

    clone() { const c = Object.create(LoomCodeCells.prototype); c.count = this.count; c.origin = this.origin.clone(); return c; }
    equals(o) { return o instanceof LoomCodeCells && this.count === o.count && this.origin.equals(o.origin); }

    frame(index) {
        return new CGRect(this.origin.x + index * (LoomCodeCells.side + LoomCodeCells.gap), this.origin.y, LoomCodeCells.side, LoomCodeCells.side);
    }

    index(point) {
        for (let i = 0; i < this.count; i++) if (this.frame(i).contains(point)) return i;
        return null;
    }
}

export class LoomCodeEntry {
    constructor() {
        this.digits = [];
        this.focused = null;
    }

    clone() { const c = new LoomCodeEntry(); c.digits = this.digits.slice(); c.focused = this.focused; return c; }
    equals(o) { return o instanceof LoomCodeEntry && eq(this.digits, o.digits) && this.focused === o.focused; }

    get code() { return this.digits.filter(d => d !== null).map(d => String(d)).join(''); }
    get isComplete() { return this.digits.length !== 0 && this.digits.every(d => d !== null); }
    get firstEmpty() { const i = this.digits.findIndex(d => d === null); return i < 0 ? null : i; }
    get restingFocus() { return this.firstEmpty ?? smax(0, this.digits.length - 1); }

    static digits(text) {
        const out = [];
        for (const ch of characters(text)) {
            if (!DECIMAL.test(String.fromCodePoint(ch.codePointAt(0)))) continue;
            const v = decimalValue(ch);
            if (v !== null) out.push(v);
        }
        return out;
    }

    resize(count) {
        this.digits = this.digits.slice(0, Math.max(0, count)).concat(new Array(smax(0, count - this.digits.length)).fill(null));
        const index = this.focused;
        if (index !== null && index >= count) this.focused = count - 1;
    }

    set(digit, index) {
        if (!(index >= 0 && index < this.digits.length) || this.digits[index] === digit) return false;
        this.digits = this.digits.slice();
        this.digits[index] = digit;
        return true;
    }

    advance(index) {
        return {
            focus: index < this.digits.length - 1 ? index + 1 : this.firstEmpty,
            submits: this.isComplete && index === this.digits.length - 1,
        };
    }

    move(right) {
        if (this.digits.length === 0) return null;
        const last = this.digits.length - 1, current = this.focused ?? 0;
        return right
            ? { focus: current < last ? current + 1 : 0, submits: this.isComplete && current === last }
            : { focus: current > 0 ? current - 1 : last, submits: false };
    }
}
