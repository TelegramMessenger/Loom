export const Int = {
    max: Number.MAX_SAFE_INTEGER,
    min: Number.MIN_SAFE_INTEGER,
};
export const Int32 = { max: 2147483647, min: -2147483648 };
export const UInt32 = { max: 4294967295 };
export const UInt8 = { max: 255 };
export const CGFloat = { greatestFiniteMagnitude: Number.MAX_VALUE, infinity: Infinity, pi: Math.PI };

export function intExactly(d) {
    return Number.isInteger(d) && Number.isSafeInteger(d) ? d : null;
}

export function intTrunc(d) {
    if (Number.isNaN(d)) return 0;
    const t = Math.trunc(d);
    return t > Int.max ? Int.max : t < Int.min ? Int.min : t;
}

export function addExact(a, b) { const r = a + b; return Number.isSafeInteger(r) ? r : null; }
export function subExact(a, b) { const r = a - b; return Number.isSafeInteger(r) ? r : null; }
export function mulExact(a, b) { const r = a * b; return Number.isSafeInteger(r) ? r : null; }
export function idiv(a, b) { return Math.trunc(a / b); }
export function wrapAdd(a, b) { const r = a + b; return Number.isSafeInteger(r) ? r : 0; }

export const float = Math.fround;

export function clamp(v, lo, hi) { return Math.min(Math.max(v, lo), hi); }

export function rounded(d, rule = 'toNearestOrAwayFromZero') {
    switch (rule) {
        case 'toNearestOrAwayFromZero': return d < 0 ? -Math.round(-d) : Math.round(d);
        case 'toNearestOrEven': {
            const f = Math.floor(d), diff = d - f;
            if (diff < 0.5) return f;
            if (diff > 0.5) return f + 1;
            return f % 2 === 0 ? f : f + 1;
        }
        case 'up': return Math.ceil(d);
        case 'down': return Math.floor(d);
        case 'towardZero': return Math.trunc(d);
        case 'awayFromZero': return d < 0 ? Math.floor(d) : Math.ceil(d);
        default: throw new Error(`rounding rule ${rule}`);
    }
}

export function doubleText(d) {
    if (Number.isNaN(d)) return 'nan';
    if (d === Infinity) return 'inf';
    if (d === -Infinity) return '-inf';
    if (d === 0) return Object.is(d, -0) ? '-0.0' : '0.0';
    const a = Math.abs(d);
    if (a < 1e-4 || a > 2 ** 53) {
        const [mantissa, exponent] = d.toExponential().split('e');
        const e = Number(exponent);
        const digits = String(Math.abs(e)).padStart(2, '0');
        return `${mantissa}e${e < 0 ? '-' : '+'}${digits}`;
    }
    const s = String(d);
    return s.includes('.') || s.includes('e') ? s : `${s}.0`;
}

export function floatText(f) {
    if (!Number.isFinite(f)) return doubleText(f);
    for (let p = 1; p <= 9; p++) {
        const s = Number(f.toPrecision(p));
        if (Math.fround(s) === f) return doubleText(s);
    }
    return doubleText(f);
}

const encoder = new TextEncoder();
const decoder = new TextDecoder();
let segmenter = null;

export function utf8(s) { return encoder.encode(s); }
export function fromUTF8(bytes) { return decoder.decode(bytes); }
export function utf8Count(s) {
    let n = 0;
    for (let i = 0; i < s.length; i++) {
        const c = s.charCodeAt(i);
        if (c < 0x80) n += 1;
        else if (c < 0x800) n += 2;
        else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) { n += 4; i++; }
        else n += 3;
    }
    return n;
}
export function utf16Count(s) { return s.length; }

export function characters(s) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    const out = [];
    for (const { segment } of segmenter.segment(s)) out.push(segment);
    return out;
}
export function characterCount(s) {
    if (!/[^\x00-\x7e]|\r\n/.test(s)) return s.length;
    return characters(s).length;
}
export function scalars(s) {
    const out = [];
    for (const ch of s) out.push(ch.codePointAt(0));
    return out;
}
export function scalarCount(s) { let n = 0; for (const _ of s) n++; return n; }

export function prefix(s, n) { return characterCount(s) <= n ? s : characters(s).slice(0, Math.max(0, n)).join(''); }
export function suffix(s, n) { const c = characters(s); return c.slice(Math.max(0, c.length - n)).join(''); }
export function dropFirst(s, n = 1) { return characters(s).slice(n).join(''); }
export function dropLast(s, n = 1) { const c = characters(s); return c.slice(0, Math.max(0, c.length - n)).join(''); }

export function utf8Prefix(s, bytes) {
    const b = utf8(s);
    return b.length <= bytes ? s : fromUTF8(b.subarray(0, Math.max(0, bytes)));
}

export function compareStrings(a, b) {
    if (a === b) return 0;
    const n = Math.min(a.length, b.length);
    for (let i = 0; i < n; i++) {
        const x = a.charCodeAt(i), y = b.charCodeAt(i);
        if (x === y) continue;
        const sx = x >= 0xd800 && x <= 0xdfff, sy = y >= 0xd800 && y <= 0xdfff;
        if (sx !== sy) return sx ? 1 : -1;
        return x < y ? -1 : 1;
    }
    return a.length < b.length ? -1 : a.length > b.length ? 1 : 0;
}
export function lessString(a, b) { return compareStrings(a, b) < 0; }

export function parseDouble(s) {
    if (typeof s !== 'string' || s.length === 0 || /\s/.test(s[0]) || /\s/.test(s[s.length - 1])) return null;
    const lower = s.toLowerCase();
    if (lower === 'nan' || lower === '+nan' || lower === '-nan') return NaN;
    if (lower === 'inf' || lower === 'infinity' || lower === '+inf' || lower === '+infinity') return Infinity;
    if (lower === '-inf' || lower === '-infinity') return -Infinity;
    if (/^[+-]?0x[0-9a-f]+(\.[0-9a-f]*)?(p[+-]?\d+)?$/i.test(s)) {
        const m = s.match(/^([+-]?)0x([0-9a-f]+)(?:\.([0-9a-f]*))?(?:p([+-]?\d+))?$/i);
        let v = parseInt(m[2], 16);
        if (m[3]) for (let i = 0; i < m[3].length; i++) v += parseInt(m[3][i], 16) / 16 ** (i + 1);
        if (m[4]) v *= 2 ** Number(m[4]);
        return m[1] === '-' ? -v : v;
    }
    if (!/^[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?$/i.test(s)) return null;
    return Number(s);
}
export function parseInt64(s) {
    if (typeof s !== 'string' || !/^[+-]?\d+$/.test(s)) return null;
    const v = Number(s);
    return Number.isSafeInteger(v) ? v : null;
}

export function repeating(value, count) { return new Array(Math.max(0, count)).fill(value); }
export function range(a, b) { const out = []; for (let i = a; i < b; i++) out.push(i); return out; }

export class Range {
    constructor(lowerBound, upperBound) { this.lowerBound = lowerBound; this.upperBound = upperBound; }
    get count() { return Math.max(0, this.upperBound - this.lowerBound); }
    get isEmpty() { return this.upperBound <= this.lowerBound; }
    contains(i) { return i >= this.lowerBound && i < this.upperBound; }
    equals(o) { return o != null && o.lowerBound === this.lowerBound && o.upperBound === this.upperBound; }
    clamped(to) { return new Range(clamp(this.lowerBound, to.lowerBound, to.upperBound), clamp(this.upperBound, to.lowerBound, to.upperBound)); }
    overlaps(o) { return this.lowerBound < o.upperBound && o.lowerBound < this.upperBound && !this.isEmpty && !o.isEmpty; }
    *[Symbol.iterator]() { for (let i = this.lowerBound; i < this.upperBound; i++) yield i; }
}
export class ClosedRange {
    constructor(lowerBound, upperBound) { this.lowerBound = lowerBound; this.upperBound = upperBound; }
    contains(v) { return v >= this.lowerBound && v <= this.upperBound; }
    equals(o) { return o != null && o.lowerBound === this.lowerBound && o.upperBound === this.upperBound; }
    clamp(v) { return Math.min(Math.max(v, this.lowerBound), this.upperBound); }
    *[Symbol.iterator]() { for (let i = this.lowerBound; i <= this.upperBound; i++) yield i; }
}

export function eq(a, b) {
    if (a === b) return true;
    if (a == null || b == null) return false;
    if (typeof a === 'number' && typeof b === 'number') return a === b;
    if (Array.isArray(a)) {
        if (!Array.isArray(b) || a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) if (!eq(a[i], b[i])) return false;
        return true;
    }
    if (typeof a.equals === 'function') return a.equals(b);
    if (a instanceof Map) {
        if (!(b instanceof Map) || a.size !== b.size) return false;
        for (const [k, v] of a) if (!b.has(k) || !eq(v, b.get(k))) return false;
        return true;
    }
    return false;
}

export function hashString(s, h = 0x811c9dc5) {
    for (let i = 0; i < s.length; i++) h = Math.imul(h ^ s.charCodeAt(i), 0x01000193);
    return h >>> 0;
}
export function hashCombine(h, x) { return Math.imul(h ^ (x >>> 0), 0x01000193) >>> 0; }

export function sortBy(array, less) { return array.sort((a, b) => (less(a, b) ? -1 : less(b, a) ? 1 : 0)); }

export function fatal(message) { throw new Error(`Loom fatal: ${message}`); }

export function toFixed(v, digits) {
    if (!Number.isFinite(v)) return v !== v ? 'nan' : v > 0 ? 'inf' : '-inf';
    if (Math.abs(v) >= 1e21) return v.toFixed(digits);
    const exact = Math.abs(v).toFixed(Math.min(100, digits + 60));
    const dot = exact.indexOf('.');
    const tail = exact.slice(dot + 1 + digits);
    let s = v.toFixed(digits);
    if (/^50*$/.test(tail)) {
        const kept = exact.slice(0, dot + 1 + digits).replace(/\.$/, '');
        const last = Number(kept[kept.length - 1]);
        if (last % 2 === 0) s = (v < 0 ? '-' : '') + kept;
    }
    if (/^-0(\.0*)?$/.test(s) && !(v < 0)) s = s.slice(1);
    return s;
}

export function format(fmt, ...args) {
    let next = 0;
    return fmt.replace(/%([-+ 0#]*)(\*|\d+)?(?:\.(\*|\d+))?(?:hh|h|ll|l|q|z|t|j)?([diouxXfFeEgGsc@%])/g, (_, flags, width, precision, conv) => {
        if (conv === '%') return '%';
        if (width === '*') width = args[next++];
        if (precision === '*') precision = args[next++];
        let arg = args[next++];
        let s;
        const p = precision === undefined ? undefined : Number(precision);
        switch (conv) {
            case 'd': case 'i': case 'u': s = String(Math.trunc(Number(arg))); if (flags.includes('+') && Number(arg) >= 0) s = '+' + s; break;
            case 'x': s = (Number(arg) >>> 0).toString(16); break;
            case 'X': s = (Number(arg) >>> 0).toString(16).toUpperCase(); break;
            case 'o': s = (Number(arg) >>> 0).toString(8); break;
            case 'f': case 'F': s = toFixed(Number(arg), p ?? 6); if (flags.includes('+') && Number(arg) >= 0) s = '+' + s; break;
            case 'e': case 'E': {
                const [m, e] = Number(arg).toExponential(p ?? 6).split('e');
                s = `${m}e${e[0] === '-' ? '-' : '+'}${e.replace(/^[+-]/, '').padStart(2, '0')}`;
                if (conv === 'E') s = s.toUpperCase();
                break;
            }
            case 'g': case 'G': {
                const v = Number(arg);
                const prec = p === 0 ? 1 : p ?? 6;
                const exp = v === 0 ? 0 : Math.floor(Math.log10(Math.abs(v)));
                if (exp < -4 || exp >= prec) {
                    const [m, e] = v.toExponential(prec - 1).split('e');
                    s = `${flags.includes('#') ? m : m.replace(/\.?0+$/, '')}e${e[0] === '-' ? '-' : '+'}${e.replace(/^[+-]/, '').padStart(2, '0')}`;
                } else {
                    s = v.toFixed(Math.max(0, prec - 1 - exp));
                    if (!flags.includes('#') && s.includes('.')) s = s.replace(/\.?0+$/, '');
                }
                if (conv === 'G') s = s.toUpperCase();
                break;
            }
            case 'c': s = typeof arg === 'number' ? String.fromCodePoint(arg) : String(arg); break;
            default: s = arg == null ? '(null)' : typeof arg === 'object' && 'text' in arg ? arg.text : String(arg);
                if (p !== undefined && conv === 's') s = s.slice(0, p);
        }
        if (width !== undefined && s.length < Number(width)) {
            const w = Number(width);
            if (flags.includes('-')) s = s.padEnd(w);
            else if (flags.includes('0') && /[diouxXfFeEgG]/.test(conv)) {
                const sign = /^[+-]/.test(s) ? s[0] : '';
                s = sign + s.slice(sign.length).padStart(w - sign.length, '0');
            } else s = s.padStart(w);
        }
        return s;
    });
}

export const clock = { now: () => Date.now() / 1000 };
export const referenceDate = 978307200;
