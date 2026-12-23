import { Int, utf8, characters, characterCount, dropFirst, dropLast, parseDouble, floatText, rounded, prefix } from '../core/swift.js';
import { CGAffineTransform, CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { VectorLimits, VectorVerb, VectorPaint, VectorNode, VectorGradient, VectorClip, VectorContent, LoomVector } from '../core/Vector.js';
import { SVGStyleSheet } from './SVGStyleSheet.js';
import { SVGMarkers } from './SVGMarkers.js';
import { vectorSteps } from './SVGMarkerPath.js';

const utf8Decoder = new TextDecoder('utf-8', { ignoreBOM: true });
export function fromUTF8(bytes) { return utf8Decoder.decode(bytes); }

const fround = Math.fround;

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function isZs(c) { return c === 0x20 || c === 0xa0 || c === 0x1680 || (c >= 0x2000 && c <= 0x200a) || c === 0x202f || c === 0x205f || c === 0x3000; }
function isWhitespaceScalar(c) { return c === 0x09 || isZs(c); }
function isWhitespaceOrNewline(c) { return isWhitespaceScalar(c) || (c >= 0x0a && c <= 0x0d) || c === 0x85 || c === 0x2028 || c === 0x2029; }
function trimWith(s, pred) {
    let a = 0, b = s.length;
    while (a < b && pred(s.charCodeAt(a))) a++;
    while (b > a && pred(s.charCodeAt(b - 1))) b--;
    return a === 0 && b === s.length ? s : s.slice(a, b);
}
export function trimWS(s) { return trimWith(s, isWhitespaceScalar); }
export function trimWSNL(s) { return trimWith(s, isWhitespaceOrNewline); }

export function isCharacterWhitespace(ch) {
    const c = ch.codePointAt(0);
    return (c >= 0x09 && c <= 0x0d) || c === 0x20 || c === 0x85 || c === 0xa0 || c === 0x1680 || (c >= 0x2000 && c <= 0x200a)
        || c === 0x2028 || c === 0x2029 || c === 0x202f || c === 0x205f || c === 0x3000;
}

function isBoundary(s, i) {
    if (i <= 0 || i >= s.length) return true;
    const p = s.charCodeAt(i - 1), n = s.charCodeAt(i);
    if (p < 0x300 && n < 0x300) return !(p === 13 && n === 10);
    let pos = 0;
    for (const ch of characters(s)) {
        if (pos === i) return true;
        if (pos > i) return false;
        pos += ch.length;
    }
    return pos === i;
}
export function hasPrefix(s, p) { return s.startsWith(p) && isBoundary(s, p.length); }
export function hasSuffix(s, p) { return s.endsWith(p) && isBoundary(s, s.length - p.length); }
export function indexOfChar(s, ch, from = 0) {
    let i = s.indexOf(ch, from);
    while (i >= 0 && !(isBoundary(s, i) && isBoundary(s, i + ch.length))) i = s.indexOf(ch, i + 1);
    return i;
}
export function lastIndexOfChar(s, ch) {
    let i = s.lastIndexOf(ch);
    while (i >= 0 && !(isBoundary(s, i) && isBoundary(s, i + ch.length))) i = i === 0 ? -1 : s.lastIndexOf(ch, i - 1);
    return i;
}
export function isPlain(s) { return !/[^\x00-\x7f]/.test(s) && !s.includes('\r\n'); }
export function splitChars(s, isSeparator) {
    const out = [];
    let cur = '';
    const chars = isPlain(s) ? s : characters(s);
    for (const ch of chars) {
        if (isSeparator(ch)) {
            if (cur.length > 0) out.push(cur);
            cur = '';
        } else {
            cur += ch;
        }
    }
    if (cur.length > 0) out.push(cur);
    return out;
}

function splitBytes(bytes, isSeparator) {
    const out = [];
    let start = 0;
    for (let k = 0; k <= bytes.length; k++) {
        if (k === bytes.length || isSeparator(bytes[k])) {
            if (k > start) out.push(bytes.subarray(start, k));
            start = k + 1;
        }
    }
    return out;
}

const fmaView = new DataView(new ArrayBuffer(8));
function doubleParts(x) {
    fmaView.setFloat64(0, x);
    const bits = fmaView.getBigUint64(0);
    const negative = (bits >> 63n) !== 0n;
    const exponent = Number((bits >> 52n) & 0x7ffn);
    const fraction = bits & 0xf_ffff_ffff_ffffn;
    const m = exponent === 0 ? fraction : fraction | 0x10_0000_0000_0000n;
    return [negative ? -m : m, exponent === 0 ? -1074 : exponent - 1075];
}
function productIsExact(a, b, p) {
    const aa = Math.abs(a), ab = Math.abs(b), ap = Math.abs(p);
    if (!(aa < 2 ** 500 && ab < 2 ** 500 && aa > 2 ** -500 && ab > 2 ** -500 && ap > 2 ** -900)) return false;
    const SPLIT = 134217729;
    let t = SPLIT * a;
    const ah = t - (t - a), al = a - ah;
    t = SPLIT * b;
    const bh = t - (t - b), bl = b - bh;
    return ((ah * bh - p) + ah * bl + al * bh) + al * bl === 0;
}
function fma(a, b, c) {
    const p = a * b;
    if (!Number.isFinite(a) || !Number.isFinite(b) || !Number.isFinite(c) || a === 0 || b === 0 || c === 0 || !Number.isFinite(p)) return p + c;
    if (productIsExact(a, b, p)) return p + c;
    const [ma, ea] = doubleParts(a), [mb, eb] = doubleParts(b), [mc, ec] = doubleParts(c);
    const ep = ea + eb;
    const e = Math.min(ep, ec);
    const n = ((ma * mb) << BigInt(ep - e)) + (mc << BigInt(ec - e));
    if (n === 0n) return p + c;
    const negative = n < 0n;
    const magnitude = negative ? -n : n;
    let shift = Math.max(magnitude.toString(2).length - 53, -1074 - e);
    let q = magnitude;
    if (shift > 0) {
        const s = BigInt(shift);
        q = magnitude >> s;
        const rest = magnitude & ((1n << s) - 1n), half = 1n << (s - 1n);
        if (rest > half || (rest === half && (q & 1n) !== 0n)) q += 1n;
    } else {
        shift = 0;
    }
    const k = e + shift, k1 = Math.max(k, -1000);
    const v = Number(q) * 2 ** k1 * 2 ** (k - k1);
    return negative ? -v : v;
}
export function concat(t1, t2) {
    return new CGAffineTransform(
        fma(t1.a, t2.a, t1.b * t2.c), fma(t1.a, t2.b, t1.b * t2.d),
        fma(t1.c, t2.a, t1.d * t2.c), fma(t1.c, t2.b, t1.d * t2.d),
        fma(t1.tx, t2.a, t1.ty * t2.c) + t2.tx, fma(t1.tx, t2.b, t1.ty * t2.d) + t2.ty);
}

export class SVGError extends Error {
    constructor(message) {
        super(message);
        this.name = 'SVGError';
    }
    get description() { return `svg: ${this.message}`; }
    toString() { return this.description; }
}

export class LoomSVG {
    static compile(source, limits = VectorLimits.app) {
        const bytes = utf8(source);
        if (!(bytes.length <= limits.maxSourceBytes)) throw new SVGError(`document is larger than ${limits.maxSourceBytes} bytes`);
        const reader = new XMLReader(bytes, limits.maxNodes * 4 + 64, limits.maxDepth + 16);
        const root = reader.parse();
        if (!(root.name === 'svg')) throw new SVGError(`the root element is <${root.name}>, not <svg>`);
        const builder = new SVGBuilder(limits);
        builder.build(root);
        const problem = builder.c.validate(limits);
        if (problem !== null) throw new SVGError(problem);
        return { vector: new LoomVector(builder.c), warnings: builder.warnings };
    }

    static bundleReader = null;

    static bundleResource(name) {
        if (!LoomSVG.isSafeResourceName(name) || LoomSVG.bundleReader === null) return null;
        try {
            return LoomSVG.bundleReader(name) ?? null;
        } catch {
            return null;
        }
    }

    static isSafeResourceName(name) {
        return name.length !== 0 && characterCount(name) <= 256 && !name.startsWith('/') && !name.includes('..') && !name.includes('\\') && !name.includes(':');
    }

    static fileResolver(base, reader) {
        return name => {
            if (!LoomSVG.isSafeResourceName(name)) return null;
            const path = base.length === 0 ? name : base.endsWith('/') ? base + name : `${base}/${name}`;
            try {
                return reader(path) ?? null;
            } catch {
                return null;
            }
        };
    }
}

let elementSerial = 0;

export class XMLElement {
    constructor(name, attrs) {
        this.name = name;
        this.attrs = attrs;
        this.children = [];
        this.parent = null;
        this.text = '';
        this.objectIdentifier = ++elementSerial;
    }
}

const LT = 0x3c, GT = 0x3e, SLASH = 0x2f, EQUALS = 0x3d, QUOTE = 0x22, APOS = 0x27, AMP = 0x26;

class Namespaces {
    constructor(svg = new Set(['svg']), xlink = new Set(['xlink'])) {
        this.svg = svg;
        this.xlink = xlink;
    }

    clone() { return new Namespaces(new Set(this.svg), new Set(this.xlink)); }

    apply(attrs) {
        for (const [key, value] of attrs) {
            if (!hasPrefix(key, 'xmlns:')) continue;
            const prefix = dropFirst(key, 6);
            if (value === 'http://www.w3.org/2000/svg') this.svg.add(prefix); else this.svg.delete(prefix);
            if (value === 'http://www.w3.org/1999/xlink') this.xlink.add(prefix); else this.xlink.delete(prefix);
        }
        if (this.xlink.has('xlink')) {
            if (this.xlink.size === 1 || attrs.has('xlink:href')) return;
        } else {
            attrs.delete('xlink:href');
        }
        for (const [key, value] of [...attrs]) {
            if (key.endsWith(':href') && this.xlink.has(key.slice(0, -5))) {
                attrs.set('xlink:href', value);
                break;
            }
        }
    }

    local(name) {
        const colon = indexOfChar(name, ':');
        if (colon < 0 || !this.svg.has(name.slice(0, colon))) return name;
        return name.slice(colon + 1);
    }
}

export class XMLReader {
    constructor(bytes, maxElements, maxDepth) {
        this.bytes = bytes;
        this.maxElements = maxElements;
        this.maxDepth = maxDepth;
        this.i = 0;
        this.elements = 0;
    }

    starts(s) {
        const count = s.length;
        if (!(this.i + count <= this.bytes.length)) return false;
        for (let k = 0; k < count; k++) if (this.bytes[this.i + k] !== s.charCodeAt(k)) return false;
        return true;
    }

    skip(s) {
        const count = s.length;
        while (this.i + count <= this.bytes.length) {
            let match = true;
            for (let k = 0; k < count; k++) {
                if (this.bytes[this.i + k] !== s.charCodeAt(k)) { match = false; break; }
            }
            if (match) { this.i += count; return; }
            this.i += 1;
        }
        throw new SVGError('unterminated markup');
    }

    static isSpace(b) { return b === 0x20 || b === 0x09 || b === 0x0a || b === 0x0d; }

    skipSpace() { while (this.i < this.bytes.length && XMLReader.isSpace(this.bytes[this.i])) this.i += 1; }

    name() {
        const start = this.i;
        const bytes = this.bytes;
        while (this.i < bytes.length) {
            const b = bytes[this.i];
            if (XMLReader.isSpace(b) || b === SLASH || b === GT || b === EQUALS) break;
            this.i += 1;
        }
        if (!(this.i > start && this.i - start <= 128)) throw new SVGError('bad name');
        return fromUTF8(bytes.subarray(start, this.i));
    }

    parse() {
        const bytes = this.bytes;
        const document = new XMLElement('#document', new Map());
        const stack = [{ element: document, namespaces: new Namespaces() }];
        while (this.i < bytes.length) {
            if (bytes[this.i] !== LT) {
                const start = this.i;
                while (this.i < bytes.length && bytes[this.i] !== LT) this.i += 1;
                const parent = stack[stack.length - 1]?.element;
                if (parent !== undefined && parent.name === 'style') parent.text += XMLReader.decodeEntities(bytes.subarray(start, this.i));
                continue;
            }
            if (this.starts('<!--')) {
                this.i += 4;
                this.skip('-->');
            } else if (this.starts('<![CDATA[')) {
                this.i += 9;
                const start = this.i;
                this.skip(']]>');
                const parent = stack[stack.length - 1]?.element;
                if (parent !== undefined && parent.name === 'style') parent.text += fromUTF8(bytes.subarray(start, this.i - 3));
            } else if (this.starts('<!')) {
                let bracket = 0;
                while (this.i < bytes.length) {
                    const b = bytes[this.i];
                    this.i += 1;
                    if (b === 0x5b) bracket += 1;
                    if (b === 0x5d) bracket -= 1;
                    if (b === GT && bracket <= 0) break;
                }
            } else if (this.starts('<?')) {
                this.skip('?>');
            } else if (this.starts('</')) {
                this.i += 2;
                const n = this.name();
                this.skip('>');
                const opened = stack[stack.length - 1];
                if (!(stack.length > 1 && opened.element.name === opened.namespaces.local(n))) throw new SVGError(`mismatched </${n}>`);
                stack.pop();
            } else {
                this.i += 1;
                const n = this.name();
                const attrs = new Map();
                let closed = false;
                while (true) {
                    this.skipSpace();
                    if (!(this.i < bytes.length)) throw new SVGError(`unterminated <${n}>`);
                    if (bytes[this.i] === GT) { this.i += 1; break; }
                    if (this.starts('/>')) { this.i += 2; closed = true; break; }
                    const key = this.name();
                    if (attrs.has(key)) throw new SVGError(`duplicate attribute ${key}`);
                    this.skipSpace();
                    if (!(this.i < bytes.length && bytes[this.i] === EQUALS)) throw new SVGError(`unquoted attribute ${key}`);
                    this.i += 1;
                    this.skipSpace();
                    if (!(this.i < bytes.length && (bytes[this.i] === QUOTE || bytes[this.i] === APOS))) throw new SVGError(`unquoted attribute ${key}`);
                    const quote = bytes[this.i];
                    this.i += 1;
                    const start = this.i;
                    while (this.i < bytes.length && bytes[this.i] !== quote) this.i += 1;
                    if (!(this.i < bytes.length)) throw new SVGError(`unterminated attribute ${key}`);
                    if (!(attrs.size < 256)) throw new SVGError('too many attributes');
                    attrs.set(key, XMLReader.decodeEntities(XMLReader.normalizeSpace(bytes.subarray(start, this.i))));
                    this.i += 1;
                }
                this.elements += 1;
                if (!(this.elements <= this.maxElements)) throw new SVGError(`more than ${this.maxElements} elements`);
                const namespaces = stack[stack.length - 1].namespaces.clone();
                namespaces.apply(attrs);
                const e = new XMLElement(namespaces.local(n), attrs);
                const parent = stack[stack.length - 1]?.element;
                if (parent !== undefined) {
                    e.parent = parent;
                    parent.children.push(e);
                }
                if (!closed) {
                    stack.push({ element: e, namespaces });
                    if (!(stack.length <= this.maxDepth)) throw new SVGError(`elements nested deeper than ${this.maxDepth}`);
                }
            }
        }
        if (stack.length !== 1) throw new SVGError(`unclosed <${stack[stack.length - 1]?.element.name ?? ''}>`);
        const root = document.children[0];
        if (root === undefined) throw new SVGError('no root element');
        return root;
    }

    static normalizeSpace(raw) {
        if (!raw.some(b => b !== 0x20 && XMLReader.isSpace(b))) return raw;
        return raw.map(b => XMLReader.isSpace(b) ? 0x20 : b);
    }

    static decodeEntities(raw) {
        if (!raw.includes(AMP)) return fromUTF8(raw);
        const chars = characters(fromUTF8(raw));
        let out = '';
        let rest = 0;
        while (true) {
            let amp = -1;
            for (let k = rest; k < chars.length; k++) if (chars[k] === '&') { amp = k; break; }
            if (amp < 0) break;
            for (let k = rest; k < amp; k++) out += chars[k];
            const after = amp + 1;
            let semi = -1;
            for (let k = after; k < Math.min(chars.length, after + 12); k++) if (chars[k] === ';') { semi = k; break; }
            if (semi < 0) {
                out += '&';
                rest = after;
                continue;
            }
            const entity = chars.slice(after, semi).join('');
            let replacement = null;
            switch (entity) {
                case 'lt': replacement = '<'; break;
                case 'gt': replacement = '>'; break;
                case 'amp': replacement = '&'; break;
                case 'quot': replacement = '"'; break;
                case 'apos': replacement = "'"; break;
                default: {
                    let v = null;
                    if (hasPrefix(entity, '#x') || hasPrefix(entity, '#X')) v = parseUInt32(dropFirst(entity, 2), 16);
                    else if (hasPrefix(entity, '#')) v = parseUInt32(dropFirst(entity, 1), 10);
                    if (v !== null && !(v >= 0xd800 && v <= 0xdfff) && v <= 0x10ffff) replacement = String.fromCodePoint(v);
                }
            }
            if (replacement !== null) {
                out += replacement;
                rest = semi + 1;
            } else {
                out += '&';
                rest = after;
            }
        }
        for (let k = rest; k < chars.length; k++) out += chars[k];
        return out;
    }
}

function parseUInt32(text, radix) {
    let k = 0;
    let negative = false;
    if (text[0] === '+' || text[0] === '-') { negative = text[0] === '-'; k = 1; }
    if (k >= text.length) return null;
    let v = 0;
    for (; k < text.length; k++) {
        const c = text.charCodeAt(k);
        let d;
        if (c >= 0x30 && c <= 0x39) d = c - 0x30;
        else if (c >= 0x61 && c <= 0x7a) d = c - 0x61 + 10;
        else if (c >= 0x41 && c <= 0x5a) d = c - 0x41 + 10;
        else return null;
        if (d >= radix) return null;
        v = v * radix + d;
        if (v > 0xffff_ffff) return null;
    }
    if (negative && v !== 0) return null;
    return v;
}

export class NumberScanner {
    constructor(s) {
        this.b = utf8(s);
        this.i = 0;
    }

    get atEnd() { return this.i >= this.b.length; }

    skipSeparators() {
        const b = this.b;
        while (this.i < b.length && (XMLReader.isSpace(b[this.i]) || b[this.i] === 0x2c)) this.i += 1;
    }

    skipSpace() {
        while (this.i < this.b.length && XMLReader.isSpace(this.b[this.i])) this.i += 1;
    }

    isDigit(k) { return k < this.b.length && this.b[k] >= 0x30 && this.b[k] <= 0x39; }

    number() {
        this.skipSeparators();
        return this.numberHere();
    }

    numberHere() {
        const b = this.b;
        const start = this.i;
        let k = this.i;
        if (k < b.length && (b[k] === 0x2b || b[k] === 0x2d)) k += 1;
        const integerStart = k;
        let digits = false;
        while (this.isDigit(k)) { k += 1; digits = true; }
        const integerEnd = k;
        if (k < b.length && b[k] === 0x2e) {
            k += 1;
            while (this.isDigit(k)) { k += 1; digits = true; }
        }
        if (!digits) return null;
        const significandEnd = k;
        if (k < b.length && (b[k] === 0x65 || b[k] === 0x45)) {
            let e = k + 1;
            if (e < b.length && (b[e] === 0x2b || b[e] === 0x2d)) e += 1;
            if (this.isDigit(e)) {
                while (this.isDigit(e)) e += 1;
                k = e;
            }
        }
        this.i = k;
        if (k === significandEnd && k - integerStart <= 15) {
            let significand = 0;
            let scale = 1;
            for (let index = integerStart; index < k; index++) {
                if (index === integerEnd) continue;
                significand = significand * 10 + (b[index] - 0x30);
                if (index > integerEnd) scale *= 10;
            }
            const magnitude = significand / scale;
            return b[start] === 0x2d ? -magnitude : magnitude;
        }
        const v = parseDouble(fromUTF8(b.subarray(start, k)));
        if (v === null || !Number.isFinite(v)) return null;
        return v;
    }

    unit(units) {
        for (const [name, scale] of units) {
            if (!(this.i + name.length <= this.b.length)) continue;
            let match = true;
            for (let k = 0; k < name.length; k++) if (this.b[this.i + k] !== name.charCodeAt(k)) { match = false; break; }
            if (!match) continue;
            this.i += name.length;
            return scale;
        }
        return 1;
    }

    flag() {
        this.skipSeparators();
        if (!(this.i < this.b.length && (this.b[this.i] === 0x30 || this.b[this.i] === 0x31))) return null;
        const result = this.b[this.i] === 0x31;
        this.i += 1;
        return result;
    }

    letter() {
        this.skipSeparators();
        if (!(this.i < this.b.length)) return null;
        const c = this.b[this.i] | 0x20;
        if (!(c >= 0x61 && c <= 0x7a && c !== 0x65)) return null;
        this.i += 1;
        return this.b[this.i - 1];
    }

    rest() {
        this.skipSpace();
        const s = fromUTF8(this.b.subarray(this.i));
        this.i = this.b.length;
        return s;
    }
}

export class SVGPaint {
    constructor($, fields) {
        this.$ = $;
        if (fields) Object.assign(this, fields);
        Object.freeze(this);
    }
    static color(c) { return new SVGPaint('color', { _0: c >>> 0 }); }
    static url(id, fallback) { return new SVGPaint('url', { _0: id, fallback }); }
    static context(paint) { return new SVGPaint('context', { _0: paint }); }
}
SVGPaint.none = new SVGPaint('none');
SVGPaint.current = new SVGPaint('current');

export class SVGStyle {
    constructor() {
        this.fill = SVGPaint.color(0x0000_00ff);
        this.fillOpacity = 1;
        this.evenOdd = false;
        this.stroke = SVGPaint.none;
        this.strokeOpacity = 1;
        this.strokeWidth = 1;
        this.cap = 0;
        this.join = 0;
        this.miter = 4;
        this.strokeFirst = false;
        this.markerIndex = 2;
        this.markers = new SVGMarkers();
        this.dash = [];
        this.dashOffset = 0;
        this.color = null;
        this.visible = true;
        this.clipEvenOdd = false;
        this.fontSize = 16;
    }

    clone() {
        const s = Object.assign(new SVGStyle(), this);
        s.markers = this.markers.clone();
        s.dash = this.dash.slice();
        return s;
    }
}

const lengthUnits = [
    ['px', 1], ['pt', 4.0 / 3], ['pc', 16], ['q', 96 / 101.6], ['mm', 96 / 25.4], ['cm', 96 / 2.54], ['in', 96], ['rem', 16], ['em', 16], ['ex', 8],
];
const transformUnits = [...lengthUnits, ['deg', 1], ['grad', 0.9], ['rad', 180 / Math.PI], ['turn', 360]];

let namedColorTable = null;

const ignoredSilently = new Set(['title', 'desc', 'metadata', 'defs', 'linearGradient', 'radialGradient', 'clipPath', 'marker', 'symbol', 'stop', 'style']);
const unsupported = new Map([
    ['script', 'scripts are never run and are ignored'],
    ['foreignObject', 'foreignObject is not supported and is ignored'],
    ['image', 'images are not supported and are ignored'],
    ['filter', 'filters are not supported and are ignored'],
    ['mask', 'masks are not supported and are ignored'],
    ['pattern', 'patterns are not supported and are ignored'],
    ['text', 'text is not supported; convert it to paths'],
    ['animate', 'SVG animations are ignored; animate with Loom modifiers'],
    ['animateTransform', 'SVG animations are ignored; animate with Loom modifiers'],
    ['animateMotion', 'SVG animations are ignored; animate with Loom modifiers'],
    ['set', 'SVG animations are ignored; animate with Loom modifiers'],
    ['iframe', 'iframe is not supported and is ignored'],
    ['video', 'video is not supported and is ignored'],
    ['audio', 'audio is not supported and is ignored'],
]);
const drawable = new Set(['g', 'svg', 'a', 'switch', 'use', 'path', 'rect', 'circle', 'ellipse', 'line', 'polyline', 'polygon']);

let nanKeySerial = 0;
export function paintKeyString(element, width, height, fontSize = 0) {
    const key = `${element.objectIdentifier}|${width}|${height}|${fontSize}`;
    return Number.isNaN(width) || Number.isNaN(height) || Number.isNaN(fontSize) ? `${key}|${++nanKeySerial}` : key;
}

const FILL_RULES = new Map([['nonzero', false], ['evenodd', true], ['initial', false]]);
const VISIBILITIES = new Map([['visible', true], ['hidden', false], ['collapse', false], ['initial', true]]);

export class SVGBuilder {
    constructor(limits) {
        this.c = new VectorContent();
        this.warnings = [];
        this.limits = limits;
        this.ids = new Map();
        this.gradientIndex = new Map();
        this.clipIndex = new Map();
        this.outerClips = new Map();
        this.innerClips = [];
        this.expanding = new Set();
        this.useDepth = 0;
        this.markerContext = null;
        this.boxClipDepth = 0;
        this.viewport = new CGSize(300, 150);
        this.fontSize = 16;
        this.budget = limits.maxNodes;
        const capped = smin(smax(limits.maxNodes, 0), Math.floor(Int.max / 4) - 16);
        this.visitLimit = capped * 4 + 64;
        this.visitBudget = this.visitLimit;
    }

    static get ignoredSilently() { return ignoredSilently; }
    static get unsupported() { return unsupported; }
    static get drawable() { return drawable; }
    static get namedColors() {
        if (namedColorTable === null) {
            const table = 'aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22 fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080 grey 808080 green 008000 greenyellow adff2f honeydew f0fff0 hotpink ff69b4 indianred cd5c5c indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00 lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3 lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1 lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32 linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3 mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585 midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080 oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6 palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9 peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399 red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460 seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3 white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32';
            const out = new Map();
            const words = table.split(' ');
            let k = 0;
            while (k + 1 < words.length) {
                out.set(words[k], parseUInt32(words[k + 1], 16));
                k += 2;
            }
            namedColorTable = out;
        }
        return namedColorTable;
    }

    warn(m) {
        if (!this.warnings.includes(m) && this.warnings.length < 32) this.warnings.push(m);
    }

    collectIds(e) {
        const id = e.attrs.get('id');
        if (id !== undefined && !this.ids.has(id)) this.ids.set(id, e);
        for (const c of e.children) this.collectIds(c);
    }

    applyStyleSheets(root) {
        const sheet = new SVGStyleSheet(this.limits.maxNodes * 64);
        const read = e => {
            if (e.name === 'style') sheet.add(e);
            for (const child of e.children) read(child);
        };
        read(root);
        for (const message of sheet.warnings) this.warn(message);
        sheet.apply(root);
    }

    build(root) {
        this.collectIds(root);
        this.applyStyleSheets(root);
        const rawFontSize = this.props(root).get('font-size');
        if (rawFontSize !== undefined) {
            const size = SVGBuilder.resolveFontSize(rawFontSize, this.fontSize);
            if (size !== null) this.fontSize = size;
        }
        const box = SVGBuilder.numbers(root.attrs.get('viewBox') ?? '');
        const w = this.rootLength(root, 'width');
        const h = this.rootLength(root, 'height');
        let vb;
        if (box.length === 4 && box[2] > 0 && box[3] > 0) {
            vb = box;
        } else {
            if (root.attrs.has('viewBox')) this.warn('viewBox ignored: it needs four numbers with a positive size');
            vb = [0, 0, w ?? 300, h ?? 150];
        }
        let width = w ?? (h !== null ? h * vb[2] / vb[3] : vb[2]);
        let height = h ?? (w !== null ? w * vb[3] / vb[2] : vb[3]);
        if (width <= 0 || height <= 0) { width = vb[2]; height = vb[3]; }
        this.c.viewBox = vb.map(fround);
        this.c.width = fround(smin(width, 100_000));
        this.c.height = fround(smin(height, 100_000));
        [this.c.align, this.c.slice] = SVGBuilder.aspect(root.attrs.get('preserveAspectRatio') ?? null);
        this.viewport = new CGSize(vb[2], vb[3]);
        this.element(root, true, new SVGStyle(), CGAffineTransform.identity);
    }

    rootLength(root, name) {
        const raw = this.props(root).get(name);
        const styled = raw === undefined ? null : SVGBuilder.absoluteLength(raw, this.fontSize);
        if (styled !== null) return styled;
        const attr = root.attrs.get(name);
        return attr === undefined ? null : SVGBuilder.absoluteLength(attr, this.fontSize);
    }

    scanUnsafe(attrs) {
        for (const k of attrs.keys()) if (hasPrefix(k.toLowerCase(), 'on')) this.warn('event attributes are ignored');
    }

    props(e) {
        const style = e.attrs.get('style');
        if (style === undefined || style.length === 0) return e.attrs;
        const out = new Map(e.attrs);
        const important = new Set();
        const declarations = SVGStyleSheet.inlineDeclarations(SVGStyleSheet.withoutComments(utf8(style)));
        for (const decl of declarations) {
            const colon = indexOfChar(decl, ':');
            if (colon < 0) continue;
            const key = trimWSNL(decl.slice(0, colon)).toLowerCase();
            if (key.length === 0) continue;
            const { value, isImportant } = SVGStyleSheet.stripImportant(trimWSNL(decl.slice(colon + 1)));
            if (!(!SVGStyleSheet.paints.has(key) || SVGStyleSheet.isPaint(value))) {
                this.warn(`unknown paint ${prefix(value, 32)}`);
                continue;
            }
            for (const name of SVGStyleSheet.expandedNames(key)) {
                if (isImportant) important.add(name); else if (important.has(name)) continue;
                out.set(name, value);
            }
        }
        return out;
    }

    inherit(parent, p) {
        const s = parent.clone();
        const savedFontSize = this.fontSize;
        try {
            let v;
            if ((v = p.get('font-size')) !== undefined) {
                const size = SVGBuilder.resolveFontSize(v, parent.fontSize);
                if (size !== null) s.fontSize = size;
            }
            this.fontSize = s.fontSize;
            if ((v = p.get('color')) !== undefined && !SVGBuilder.isInherit(v)) {
                const col = SVGBuilder.color(v, parent.color);
                if (col !== null) s.color = col;
            }
            if ((v = p.get('fill')) !== undefined && !SVGBuilder.isInherit(v)) {
                const fill = this.paint(v, s.color);
                if (fill !== null) s.fill = fill;
            }
            if ((v = p.get('fill-opacity')) !== undefined) {
                const f = SVGBuilder.fraction(v);
                if (f !== null) s.fillOpacity = f;
            }
            if ((v = p.get('fill-rule')) !== undefined && FILL_RULES.has(SVGBuilder.keyword(v))) s.evenOdd = FILL_RULES.get(SVGBuilder.keyword(v));
            if ((v = p.get('clip-rule')) !== undefined && FILL_RULES.has(SVGBuilder.keyword(v))) s.clipEvenOdd = FILL_RULES.get(SVGBuilder.keyword(v));
            if ((v = p.get('stroke')) !== undefined && !SVGBuilder.isInherit(v)) {
                const stroke = this.paint(v, s.color);
                if (stroke !== null) s.stroke = stroke;
            }
            if ((v = p.get('stroke-opacity')) !== undefined) {
                const f = SVGBuilder.fraction(v);
                if (f !== null) s.strokeOpacity = f;
            }
            if ((v = p.get('stroke-width')) !== undefined) {
                const f = this.length(v, 2);
                if (f !== null && f >= 0) s.strokeWidth = fround(f);
            }
            if ((v = p.get('paint-order')) !== undefined && !SVGBuilder.isInherit(v)) {
                const order = splitChars(v.toLowerCase(), isCharacterWhitespace);
                s.strokeFirst = (order.find(o => o === 'fill' || o === 'stroke') ?? null) === 'stroke';
                const markers = order.indexOf('markers');
                s.markerIndex = markers >= 0 ? markers : 2;
            }
            if ((v = p.get('stroke-linecap')) !== undefined) {
                switch (trimWS(v).toLowerCase()) {
                    case 'butt': s.cap = 0; break;
                    case 'round': s.cap = 1; break;
                    case 'square': s.cap = 2; break;
                    default: break;
                }
            }
            if ((v = p.get('stroke-linejoin')) !== undefined) {
                switch (trimWS(v).toLowerCase()) {
                    case 'miter': case 'miter-clip': case 'arcs': s.join = 0; break;
                    case 'round': s.join = 1; break;
                    case 'bevel': s.join = 2; break;
                    default: break;
                }
            }
            if ((v = p.get('stroke-miterlimit')) !== undefined) {
                const f = parseDouble(trimWS(v));
                if (f !== null && f >= 1 && f < 1e4) s.miter = fround(f);
            }
            if ((v = p.get('stroke-dasharray')) !== undefined && !SVGBuilder.isInherit(v)) {
                if (trimWS(v).toLowerCase() === 'none') {
                    s.dash = [];
                } else {
                    let parsed = [];
                    let valid = !SVGBuilder.hasEmptyCommaComponent(v);
                    let hasNonZero = false;
                    for (const token of splitChars(v, ch => ch === ',' || ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\r\n')) {
                        const len = this.length(token, 2);
                        if (!(len !== null && len >= 0)) {
                            valid = false;
                            break;
                        }
                        if (len !== 0) hasNonZero = true;
                        parsed.push(fround(len));
                    }
                    if (parsed.length === 0) valid = false;
                    if (valid) {
                        if (!hasNonZero) {
                            s.dash = [];
                        } else {
                            if (parsed.length % 2 === 1) parsed = parsed.concat(parsed);
                            if (parsed.length > this.limits.maxDash) {
                                this.warn(`stroke-dasharray longer than ${this.limits.maxDash} is cut`);
                                parsed = parsed.slice(0, Math.max(0, this.limits.maxDash - this.limits.maxDash % 2));
                            }
                            s.dash = parsed;
                        }
                    }
                }
            }
            if ((v = p.get('stroke-dashoffset')) !== undefined) {
                const f = this.length(v, 2);
                if (f !== null) s.dashOffset = fround(f);
            }
            if ((v = p.get('visibility')) !== undefined && VISIBILITIES.has(SVGBuilder.keyword(v))) s.visible = VISIBILITIES.get(SVGBuilder.keyword(v));
            if ((v = p.get('filter')) !== undefined && trimWS(v).toLowerCase() !== 'none') this.warn('filters are not supported and are ignored');
            if ((v = p.get('mask')) !== undefined && trimWS(v).toLowerCase() !== 'none') this.warn('masks are not supported and are ignored');
            if ((v = p.get('marker-start') ?? p.get('marker')) !== undefined && !SVGBuilder.isInherit(v)) s.markers.start = this.reference(v, 'marker');
            if ((v = p.get('marker-mid') ?? p.get('marker')) !== undefined && !SVGBuilder.isInherit(v)) s.markers.mid = this.reference(v, 'marker');
            if ((v = p.get('marker-end') ?? p.get('marker')) !== undefined && !SVGBuilder.isInherit(v)) s.markers.end = this.reference(v, 'marker');
            return s;
        } finally {
            this.fontSize = savedFontSize;
        }
    }

    inheritedStyle(e) {
        const parentStyle = e.parent !== null ? this.inheritedStyle(e.parent) : new SVGStyle();
        return this.inherit(parentStyle, this.props(e));
    }

    paint(raw, current) {
        const v = trimWS(raw);
        const lower = v.toLowerCase();
        const context = this.markerContext;
        if (context !== null && (lower === 'context-fill' || lower === 'context-stroke')) {
            const paint = lower === 'context-fill' ? context.fill : context.stroke;
            if (paint.$ === 'gradient') {
                this.warn('gradient context paint on markers is ignored');
                return SVGPaint.none;
            }
            return SVGPaint.context(paint);
        }
        if (lower === 'none' || hasPrefix(lower, 'context-')) return SVGPaint.none;
        if (lower === 'currentcolor') return SVGPaint.current;
        if (hasPrefix(lower, 'url(')) {
            const close = indexOfChar(v, ')');
            if (close < 0) return SVGPaint.none;
            let ref = trimWS(v.slice(4, close));
            if (hasPrefix(ref, '"') || hasPrefix(ref, "'")) ref = dropLast(dropFirst(ref));
            const spare = trimWS(v.slice(close + 1));
            let fallback;
            if (spare.toLowerCase() === 'currentcolor') {
                fallback = VectorPaint.current;
            } else {
                const col = SVGBuilder.color(spare, current);
                fallback = col !== null ? VectorPaint.color(col) : VectorPaint.none;
            }
            if (!hasPrefix(ref, '#')) {
                this.warn('external references are ignored');
                switch (fallback.$) {
                    case 'color': return SVGPaint.color(fallback._0);
                    case 'current': return SVGPaint.current;
                    default: return SVGPaint.none;
                }
            }
            return SVGPaint.url(dropFirst(ref), fallback);
        }
        if (hasPrefix(lower, 'var(')) {
            this.warn('CSS variables are not supported');
            return SVGPaint.none;
        }
        const col = SVGBuilder.color(v, current);
        if (col !== null) return SVGPaint.color(col);
        this.warn(`unknown paint ${prefix(v, 32)}`);
        return null;
    }

    length(raw, axis) {
        const v = trimWS(raw);
        if (hasSuffix(v, '%')) {
            const n = parseDouble(dropLast(v));
            if (n === null || !Number.isFinite(n)) return null;
            let base;
            switch (axis) {
                case 0: base = this.viewport.width; break;
                case 1: base = this.viewport.height; break;
                default: base = Math.sqrt((this.viewport.width * this.viewport.width + this.viewport.height * this.viewport.height) / 2);
            }
            return n / 100 * base;
        }
        return SVGBuilder.absoluteLength(v, this.fontSize);
    }

    static get lengthUnits() { return lengthUnits; }

    static absoluteLength(raw, fontSize = 16) {
        const v = trimWS(raw).toLowerCase();
        if (hasSuffix(v, '%')) return null;
        for (const [u, k] of lengthUnits) {
            if (!hasSuffix(v, u)) continue;
            const n = parseDouble(trimWS(dropLast(v, u.length)));
            if (n === null || !Number.isFinite(n)) return null;
            if (u === 'em') return n * fontSize;
            if (u === 'ex') return n * fontSize * 0.5;
            return n * k;
        }
        const n = parseDouble(v);
        if (n === null || !Number.isFinite(n)) return null;
        return n;
    }

    static resolveFontSize(raw, parent) {
        const v = trimWS(raw).toLowerCase();
        if (v === 'inherit') return parent;
        if (hasSuffix(v, '%')) {
            const n = parseDouble(trimWS(dropLast(v)));
            if (n === null || !Number.isFinite(n) || !(n >= 0)) return null;
            return n / 100 * parent;
        }
        const size = SVGBuilder.absoluteLength(v, parent);
        if (size === null || !(size >= 0)) return null;
        return size;
    }

    static keyword(raw) {
        return trimWS(raw).toLowerCase();
    }

    static isInherit(raw) {
        return SVGBuilder.keyword(raw) === 'inherit';
    }

    static hasEmptyCommaComponent(raw) {
        let sawComma = false;
        let hasValue = false;
        for (const character of characters(raw)) {
            if (character === ',') {
                if (!hasValue) return true;
                hasValue = false;
                sawComma = true;
            } else if (!(character === ' ' || character === '\t' || character === '\n' || character === '\r' || character === '\f')) {
                hasValue = true;
            }
        }
        return sawComma && !hasValue;
    }

    static fraction(raw) {
        const v = trimWS(raw);
        if (hasSuffix(v, '%')) {
            const n = parseDouble(dropLast(v));
            if (n === null || !Number.isFinite(n)) return null;
            return fround(smax(0, smin(1, n / 100)));
        }
        const n = parseDouble(v);
        if (n === null || !Number.isFinite(n)) return null;
        return fround(smax(0, smin(1, n)));
    }

    static numbers(s) {
        const scanner = new NumberScanner(s);
        const out = [];
        let n;
        while ((n = scanner.number()) !== null) out.push(n);
        return out;
    }

    static aspect(raw) {
        if (raw === null || raw === undefined) return [5, false];
        let alignPart = null;
        let secondPart = null;
        for (const bytes of splitBytes(utf8(raw), XMLReader.isSpace)) {
            const token = fromUTF8(bytes);
            if (token === 'defer') continue;
            if (alignPart === null) {
                alignPart = token;
            } else {
                secondPart = token;
                break;
            }
        }
        if (alignPart === null) return [5, false];
        const a = alignPart;
        const slice = secondPart === 'slice';
        if (a === 'none') return [0, false];
        if (characterCount(a) !== 8) return [5, slice];
        const chars = characters(a);
        let x;
        switch (chars.slice(0, 4).join('')) {
            case 'xMin': x = 0; break;
            case 'xMid': x = 1; break;
            case 'xMax': x = 2; break;
            default: return [5, slice];
        }
        let y;
        switch (chars.slice(4).join('')) {
            case 'YMin': y = 0; break;
            case 'YMid': y = 1; break;
            case 'YMax': y = 2; break;
            default: return [5, slice];
        }
        return [1 + x + 3 * y, slice];
    }

    static rgba(r, g, b, a) {
        const byte = v => smax(0, smin(255, rounded(v))) >>> 0;
        return ((byte(r) << 24) | (byte(g) << 16) | (byte(b) << 8) | byte(a * 255)) >>> 0;
    }

    static hexNibble(byte) {
        if (byte >= 48 && byte <= 57) return byte - 48;
        if (byte >= 65 && byte <= 70) return byte - 55;
        if (byte >= 97 && byte <= 102) return byte - 87;
        return null;
    }

    static parseHexColor(raw) {
        const bytes = utf8(raw);
        const count = bytes.length - 1;
        if (!(count === 3 || count === 4 || count === 6 || count === 8)) return null;
        let n = 0;
        for (let k = 1; k < bytes.length; k++) {
            const nibble = SVGBuilder.hexNibble(bytes[k]);
            if (nibble === null) return null;
            n = ((n << 4) | nibble) >>> 0;
        }
        switch (count) {
            case 3: return ((SVGBuilder.expand(n, 3) << 8) | 0xff) >>> 0;
            case 4: return SVGBuilder.expand(n, 4);
            case 6: return ((n << 8) | 0xff) >>> 0;
            case 8: return n;
            default: return null;
        }
    }

    static color(raw, current) {
        const v = trimWS(raw);
        if (v.length === 0) return null;
        if (v.charCodeAt(0) === 35) return SVGBuilder.parseHexColor(v);
        const lower = v.toLowerCase();
        if (lower === 'currentcolor') return current;
        if (lower === 'transparent') return 0;
        const open = indexOfChar(lower, '(');
        if (open >= 0 && hasSuffix(lower, ')')) {
            const fn = lower.slice(0, open);
            const body = lower.slice(open + 1, lower.length - 1);
            const items = [];
            let item = '';
            const flushItem = () => {
                if (item.length === 0) return;
                items.push(item);
                item = '';
            };
            for (const scalar of body) {
                switch (scalar) {
                    case ',': case '/':
                        flushItem();
                        items.push(scalar);
                        break;
                    case ' ': case '\t': case '\n': case '\r': case '\f':
                        flushItem();
                        break;
                    default:
                        item += scalar;
                }
            }
            flushItem();
            const colorValue = it => it === ',' || it === '/' ? null : it;
            let parts;
            if (items.includes(',')) {
                if (!(items.length === 5 || items.length === 7)) return null;
                const separated = [];
                for (let index = 0; index < items.length; index++) {
                    if (index % 2 === 1) {
                        if (items[index] !== ',') return null;
                    } else {
                        const value = colorValue(items[index]);
                        if (value === null) return null;
                        separated.push(value);
                    }
                }
                parts = separated;
            } else if (items.includes('/')) {
                const slash = items.indexOf('/');
                if (!(slash === 3 && items.length === 5)) return null;
                const separated = [];
                for (const it of [...items.slice(0, slash), ...items.slice(slash + 1)]) {
                    const value = colorValue(it);
                    if (value === null) return null;
                    separated.push(value);
                }
                parts = separated;
            } else {
                if (items.length !== 3) return null;
                parts = items;
            }
            const legacyColor = indexOfChar(body, ',') >= 0;
            const channel = (str, scale) => {
                if (!legacyColor && str === 'none') return 0;
                if (hasSuffix(str, '%')) {
                    const value = parseDouble(dropLast(str));
                    if (value === null || !Number.isFinite(value)) return null;
                    return value / 100 * scale;
                }
                const value = parseDouble(str);
                if (value === null || !Number.isFinite(value)) return null;
                return value;
            };
            let alpha;
            if (parts.length === 4) {
                const parsed = channel(parts[3], 1);
                if (parsed === null) return null;
                alpha = parsed;
            } else {
                alpha = 1;
            }
            const hslComponent = str => {
                if (!legacyColor && str === 'none') return 0;
                if (legacyColor && !hasSuffix(str, '%')) return null;
                const digits = hasSuffix(str, '%') ? dropLast(str) : str;
                const value = parseDouble(digits);
                if (value === null || !Number.isFinite(value)) return null;
                return value / 100;
            };
            const hue = str => {
                if (!legacyColor && str === 'none') return 0;
                for (const [unit, period] of [['deg', 360.0], ['grad', 400.0], ['rad', 2 * Math.PI], ['turn', 1.0]]) {
                    if (!hasSuffix(str, unit)) continue;
                    const value = parseDouble(dropLast(str, unit.length));
                    if (value === null || !Number.isFinite(value)) return null;
                    return (value % period) * (360 / period);
                }
                const value = parseDouble(str);
                if (value === null || !Number.isFinite(value)) return null;
                return value;
            };
            switch (fn) {
                case 'rgb': case 'rgba': {
                    if (legacyColor) {
                        const percentages = parts.slice(0, 3).map(part => hasSuffix(part, '%'));
                        if (!(percentages.every(x => x) || percentages.every(x => !x))) return null;
                    }
                    const r = channel(parts[0], 255), g = channel(parts[1], 255), b = channel(parts[2], 255);
                    if (r === null || g === null || b === null) return null;
                    return SVGBuilder.rgba(r, g, b, smax(0, smin(1, alpha)));
                }
                case 'hsl': case 'hsla': {
                    const h = hue(parts[0]), s = hslComponent(parts[1]), l = hslComponent(parts[2]);
                    if (h === null || s === null || l === null) return null;
                    const [r, g, b] = SVGBuilder.hsl(h, s, l);
                    return SVGBuilder.rgba(r * 255, g * 255, b * 255, smax(0, smin(1, alpha)));
                }
                default: return null;
            }
        }
        const named = SVGBuilder.namedColors.get(lower);
        return named !== undefined ? ((named << 8) | 0xff) >>> 0 : null;
    }

    static expand(n, digits) {
        let out = 0;
        for (let k = digits - 1; k >= 0; k--) {
            const d = (n >>> (k * 4)) & 0xf;
            out = ((out << 8) | ((d << 4) | d)) >>> 0;
        }
        return out;
    }

    static hsl(h, s, l) {
        const hh = ((h % 360) + 360) % 360 / 360;
        s = smax(0, s);
        const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
        const p = 2 * l - q;
        const f = t0 => {
            let t = t0;
            if (t < 0) t += 1;
            if (t > 1) t -= 1;
            if (t < 1.0 / 6) return p + (q - p) * 6 * t;
            if (t < 0.5) return q;
            if (t < 2.0 / 3) return p + (q - p) * (2.0 / 3 - t) * 6;
            return p;
        };
        return [f(hh + 1.0 / 3), f(hh), f(hh - 1.0 / 3)];
    }

    static transform(raw) {
        if (raw === null || raw === undefined || raw.length === 0) return CGAffineTransform.identity;
        const scanner = new NumberScanner(raw);
        let result = CGAffineTransform.identity;
        const b = scanner.b;

        const consume = byte => {
            if (!(scanner.i < b.length && b[scanner.i] === byte)) return false;
            scanner.i += 1;
            return true;
        };

        const transformName = () => {
            const start = scanner.i;
            while (scanner.i < b.length) {
                const byte = b[scanner.i];
                if (!((byte >= 0x61 && byte <= 0x7a) || (byte >= 0x41 && byte <= 0x5a))) break;
                scanner.i += 1;
            }
            if (!(scanner.i > start)) return null;
            return fromUTF8(b.subarray(start, scanner.i));
        };

        const args = () => {
            const values = [];
            scanner.skipSpace();
            if (consume(0x29)) return values;
            while (true) {
                const value = scanner.numberHere();
                if (value === null) return null;
                values.push(value * scanner.unit(transformUnits));
                scanner.skipSpace();
                if (consume(0x29)) return values;
                if (consume(0x2c)) scanner.skipSpace();
            }
        };

        scanner.skipSpace();
        while (!scanner.atEnd) {
            const name = transformName();
            if (name === null) return CGAffineTransform.identity;
            scanner.skipSpace();
            if (!consume(0x28)) return CGAffineTransform.identity;
            const a = args();
            if (a === null) return CGAffineTransform.identity;

            let t;
            if (name === 'matrix' && a.length === 6) {
                t = new CGAffineTransform(a[0], a[1], a[2], a[3], a[4], a[5]);
            } else if (name === 'translate' && (a.length === 1 || a.length === 2)) {
                t = CGAffineTransform.translation(a[0], a.length > 1 ? a[1] : 0);
            } else if (name === 'scale' && (a.length === 1 || a.length === 2)) {
                t = CGAffineTransform.scale(a[0], a.length > 1 ? a[1] : a[0]);
            } else if (name === 'translateX' && a.length === 1) {
                t = CGAffineTransform.translation(a[0], 0);
            } else if (name === 'translateY' && a.length === 1) {
                t = CGAffineTransform.translation(0, a[0]);
            } else if (name === 'scaleX' && a.length === 1) {
                t = CGAffineTransform.scale(a[0], 1);
            } else if (name === 'scaleY' && a.length === 1) {
                t = CGAffineTransform.scale(1, a[0]);
            } else if (name === 'rotate' && (a.length === 1 || a.length === 3)) {
                const angle = a[0] * Math.PI / 180;
                if (a.length === 3) {
                    t = concat(concat(CGAffineTransform.translation(-a[1], -a[2]), CGAffineTransform.rotation(angle)), CGAffineTransform.translation(a[1], a[2]));
                } else {
                    t = CGAffineTransform.rotation(angle);
                }
            } else if (name === 'skewX' && a.length === 1) {
                t = new CGAffineTransform(1, 0, Math.tan(a[0] * Math.PI / 180), 1, 0, 0);
            } else if (name === 'skewY' && a.length === 1) {
                t = new CGAffineTransform(1, Math.tan(a[0] * Math.PI / 180), 0, 1, 0, 0);
            } else {
                return CGAffineTransform.identity;
            }
            result = concat(t, result);

            scanner.skipSpace();
            if (consume(0x2c)) {
                scanner.skipSpace();
                if (scanner.atEnd) return CGAffineTransform.identity;
            }
        }
        return result;
    }

    transform(p) {
        const t = SVGBuilder.transform(p.get('transform') ?? null);
        if (t.isIdentity) return t;
        const raw = p.get('transform-origin');
        if (raw === undefined) return t;
        const origin = this.transformOrigin(raw);
        if (origin === null) return t;
        const rawBox = p.get('transform-box');
        if (rawBox !== undefined) {
            const box = trimWS(rawBox).toLowerCase();
            if (box !== 'view-box') {
                this.warn(`transform-origin is ignored with transform-box ${prefix(box, 32)}`);
                return t;
            }
        }
        return concat(concat(CGAffineTransform.translation(-origin.x, -origin.y), t), CGAffineTransform.translation(origin.x, origin.y));
    }

    transformOrigin(raw) {
        const parts = splitChars(raw.toLowerCase(), isCharacterWhitespace);
        if (!(parts.length >= 1 && parts.length <= 3)) return null;
        if (parts.length === 1) parts.push('center');
        if (['top', 'bottom'].includes(parts[0]) || ['left', 'right'].includes(parts[1])) [parts[0], parts[1]] = [parts[1], parts[0]];
        const position = (part, axis, low, high) => {
            const keyword = part === low ? '0%' : part === 'center' ? '50%' : part === high ? '100%' : part;
            return this.length(keyword, axis);
        };
        const x = position(parts[0], 0, 'left', 'right');
        if (x === null) return null;
        const y = position(parts[1], 1, 'top', 'bottom');
        if (y === null) return null;
        return new CGPoint(x, y);
    }

    addTransform(t) {
        if (t.isIdentity) return -1;
        const values = [t.a, t.b, t.c, t.d, t.tx, t.ty].map(fround);
        if (!values.every(v => Number.isFinite(v) && Math.abs(v) < 1e7)) return -1;
        for (const v of values) this.c.transforms.push(v);
        return Math.trunc(this.c.transforms.length / 6) - 1;
    }

    spend() {
        this.budget -= 1;
        if (!(this.budget >= 0)) throw new SVGError(`more than ${this.limits.maxNodes} drawn elements`);
    }

    spendVisit() {
        this.visitBudget -= 1;
        if (!(this.visitBudget >= 0)) throw new SVGError(`more than ${this.visitLimit} expanded elements`);
    }

    static switchChoice(e) {
        const eligible = e.children.filter(c => !c.attrs.has('requiredExtensions') && !ignoredSilently.has(c.name));
        const chosen = eligible.find(c => drawable.has(c.name)) ?? eligible[0];
        return chosen !== undefined ? [chosen] : [];
    }

    element(e, isRoot = false, parentStyle, pending, extra = CGAffineTransform.identity) {
        this.spendVisit();
        if (ignoredSilently.has(e.name)) return;
        const message = unsupported.get(e.name);
        if (message !== undefined) { this.warn(message); return; }
        let p = this.props(e);
        this.scanUnsafe(e.attrs);
        const display = p.get('display');
        if (display !== undefined && trimWS(display).toLowerCase() === 'none') return;
        const parentFontSize = this.fontSize;
        const parentViewport = this.viewport;
        let clipsToBox = false;
        const groups = [];
        try {
            const style = this.inherit(parentStyle, p);
            this.fontSize = style.fontSize;
            let local = concat(this.transform(p), extra);
            const opacity = SVGBuilder.fraction(p.get('opacity') ?? '1') ?? 1;
            const clip = this.clipReference(p.get('clip-path') ?? null), outer = this.outerClips.get(clip) ?? [];
            clipsToBox = [...outer, clip].some(k => k >= 0 && !this.c.clips[k].userSpace);
            if (clipsToBox) this.boxClipDepth += 1;
            let visible = null;
            if (e.name === 'svg' && !isRoot) {
                const nested = this.nestedViewport(e, p);
                if (nested === null) return;
                local = concat(nested.fit, local);
                visible = nested.visible;
            } else if (e.name === 'use' && outer.length !== 0) {
                local = concat(this.usePlacement(p), local);
                if (p === e.attrs) p = new Map(p);
                p.delete('x');
                p.delete('y');
            }
            for (const outerClip of outer) {
                this.spend();
                const n = new VectorNode();
                n.group = true;
                n.transform = this.addTransform(concat(local, pending));
                n.clip = outerClip;
                groups.push(this.c.nodes.length);
                this.c.nodes.push(n);
                [local, pending] = [CGAffineTransform.identity, CGAffineTransform.identity];
            }
            const c = this.c;
            switch (e.name) {
                case 'g': case 'svg': case 'a': case 'switch': {
                    if (e.name === 'a') this.warn('links are not followed; <a> draws as a group');
                    const start = c.nodes.length;
                    const children = e.name === 'switch' ? SVGBuilder.switchChoice(e) : e.children;
                    if (opacity < 1 || clip >= 0) {
                        this.spend();
                        const index = c.nodes.length;
                        const n = new VectorNode();
                        n.group = true;
                        n.transform = this.addTransform(concat(local, pending));
                        n.opacity = opacity;
                        n.clip = clip;
                        c.nodes.push(n);
                        for (const child of children) this.element(child, false, style, CGAffineTransform.identity);
                        this.closeGroup(index);
                    } else {
                        const t = concat(local, pending);
                        for (const child of children) this.element(child, false, style, t);
                    }
                    if (visible !== null) this.clipContents(start, visible, concat(local, pending));
                    break;
                }
                case 'use':
                    this.use(e, p, style, local, pending, opacity, clip);
                    break;
                case 'path': case 'rect': case 'circle': case 'ellipse': case 'line': case 'polyline': case 'polygon': {
                    if (!(style.visible || this.boxClipDepth > 0)) return;
                    const fill = style.visible ? this.resolve(style.fill, style.color) : VectorPaint.none;
                    const hasMarkers = style.visible && !style.markers.isEmpty;
                    const marked = hasMarkers && this.boxClipDepth === 0;
                    if (hasMarkers && !marked) this.warn('markers under an objectBoundingBox clip are ignored');
                    const stroke = style.visible && (style.strokeWidth > 0 || marked) ? this.resolve(style.stroke, style.color) : VectorPaint.none;
                    if (!(!fill.isNone || !stroke.isNone || marked || this.boxClipDepth > 0)) return;
                    const verbStart = c.verbs.length, pointStart = c.points.length;
                    const joins = this.shape(e, p, marked);
                    const verbCount = c.verbs.length - verbStart;
                    if (!(verbCount > 0)) return;
                    const n = new VectorNode();
                    n.transform = this.addTransform(concat(local, pending));
                    n.opacity = opacity;
                    n.clip = clip;
                    n.verbStart = verbStart;
                    n.verbCount = verbCount;
                    n.pointStart = pointStart;
                    n.fill = fill;
                    n.fillOpacity = style.fillOpacity;
                    n.evenOdd = style.evenOdd;
                    n.stroke = stroke;
                    n.strokeOpacity = style.strokeOpacity;
                    n.strokeWidth = style.strokeWidth;
                    n.cap = style.cap;
                    n.join = style.join;
                    n.miter = style.miter;
                    if (style.dash.length !== 0 && !n.stroke.isNone) {
                        n.dashStart = c.dashes.length;
                        n.dashCount = style.dash.length;
                        const scale = this.dashScale(e, n, style);
                        for (const d of style.dash) c.dashes.push(fround(d * scale));
                        n.dashOffset = fround(style.dashOffset * scale);
                    }
                    if (marked || (style.strokeFirst && !fill.isNone && !stroke.isNone)) {
                        this.appendLayers(n, style, marked, joins);
                    } else {
                        this.appendShape(n);
                    }
                    break;
                }
                default:
                    if (!e.name.includes(':')) this.warn(`<${e.name}> is not supported and is ignored`);
            }
        } finally {
            for (let k = groups.length - 1; k >= 0; k--) this.closeGroup(groups[k]);
            this.viewport = parentViewport;
            if (clipsToBox) this.boxClipDepth -= 1;
            this.fontSize = parentFontSize;
        }
    }

    closeGroup(index) {
        this.c.nodes[index].end = this.c.nodes.length;
        if (this.c.nodes.length === index + 1) this.c.nodes.pop();
    }

    appendShape(shape) {
        this.spend();
        const node = shape.clone();
        if (node.stroke.isNone) {
            [node.strokeOpacity, node.strokeWidth, node.cap, node.join, node.miter] = [1, 1, 0, 0, 4];
            [node.dashStart, node.dashCount, node.dashOffset] = [0, 0, 0];
        }
        node.end = this.c.nodes.length + 1;
        this.c.nodes.push(node);
    }

    dashScale(e, n, style) {
        const raw = e.attrs.get('pathLength');
        const authored = raw === undefined ? null : parseDouble(trimWS(raw));
        if (!(authored !== null && authored > 0)) return 1;
        const scale = fround(outlineLength(this.c, n) / authored);
        let longest = null;
        for (const d of [...style.dash, Math.abs(style.dashOffset)]) if (longest === null || longest < d) longest = d;
        longest = longest ?? 0;
        return scale > 0 && fround(longest * scale) < 1e7 ? scale : 1;
    }

    nestedViewport(e, p) {
        const len = (k, axis) => { const v = p.get(k); return v === undefined ? null : this.length(v, axis); };
        const x = len('x', 0) ?? 0;
        const y = len('y', 1) ?? 0;
        const box = SVGBuilder.numbers(e.attrs.get('viewBox') ?? '');
        const vw = len('width', 0) ?? this.viewport.width;
        const vh = len('height', 1) ?? this.viewport.height;
        if (!(vw !== 0 && vh !== 0)) return null;
        this.viewport = new CGSize(vw, vh);
        let t = CGAffineTransform.translation(x, y);
        if (box.length === 4 && box[2] > 0 && box[3] > 0 && vw > 0 && vh > 0) {
            const [align, slice] = SVGBuilder.aspect(e.attrs.get('preserveAspectRatio') ?? null);
            const fit = SVGBuilder.fit(new CGRect(box[0], box[1], box[2], box[3]), new CGSize(vw, vh), align, slice);
            t = concat(fit, t);
            this.viewport = new CGSize(box[2], box[3]);
        }
        const overflowValue = this.props(e).get('overflow');
        const overflow = overflowValue === undefined ? null : trimWS(overflowValue).toLowerCase();
        if (!(vw > 0 && vh > 0 && overflow !== 'visible' && overflow !== 'auto')) return { fit: t, visible: null };
        return { fit: t, visible: new CGRect(x, y, vw, vh).applying(t.inverted()) };
    }

    reachesOutside(visible, start, toViewport) {
        const c = this.c;
        const slack = Math.max(visible.width, visible.height) / 10_000;
        const groups = [];
        for (let index = start; index < c.nodes.length; index++) {
            while (groups.length > 0 && groups[groups.length - 1].end <= index) groups.pop();
            const n = c.nodes[index];
            const t = concat(c.transform(n.transform), groups.length > 0 ? groups[groups.length - 1].transform : toViewport);
            if (n.group) {
                groups.push({ end: n.end, transform: t });
                continue;
            }
            const edge = n.stroke.isNone ? 0 : n.strokeWidth / 2;
            let point = n.pointStart;
            for (let k = n.verbStart; k < n.verbStart + n.verbCount; k++) {
                const count = VectorVerb.fromRaw(c.verbs[k])?.pointCount ?? 0;
                for (let q = 0; q < count; q++) {
                    const box = new CGRect(c.points[point] - edge, c.points[point + 1] - edge, edge * 2, edge * 2).applying(t);
                    if (!(box.minX >= visible.minX - slack && box.minY >= visible.minY - slack
                        && box.maxX <= visible.maxX + slack && box.maxY <= visible.maxY + slack)) return true;
                    point += 2;
                }
            }
        }
        return false;
    }

    clipContents(start, visible, t) {
        if (!this.reachesOutside(visible, start, t.inverted())) return;
        this.spend();
        const clip = this.rectangleClip(visible, this.addTransform(t));
        for (let index = start; index < this.c.nodes.length; index++) this.c.nodes[index].end += 1;
        const group = new VectorNode();
        group.group = true;
        group.end = this.c.nodes.length + 1;
        group.clip = clip;
        this.c.nodes.splice(start, 0, group);
    }

    static fit(v, size, align, slice) {
        let sx = size.width / v.width, sy = size.height / v.height;
        let tx = 0, ty = 0;
        if (align !== 0) {
            const k = slice ? smax(sx, sy) : smin(sx, sy);
            sx = k;
            sy = k;
            const ax = ((align - 1) % 3) / 2, ay = Math.trunc((align - 1) / 3) / 2;
            tx = (size.width - v.width * k) * ax;
            ty = (size.height - v.height * k) * ay;
        }
        return new CGAffineTransform(sx, 0, 0, sy, tx - v.minX * sx, ty - v.minY * sy);
    }

    use(e, p, style, local, pending, opacity, clip) {
        const href = e.attrs.get('href') ?? e.attrs.get('xlink:href');
        if (href === undefined) return;
        if (!hasPrefix(href, '#')) { this.warn('external references are ignored'); return; }
        const target = this.ids.get(dropFirst(href));
        if (target === undefined) return;
        const id = target;
        if (this.expanding.has(id)) { this.warn('a <use> cycle is ignored'); return; }
        if (!(this.useDepth < this.limits.maxUseDepth)) throw new SVGError(`<use> nested deeper than ${this.limits.maxUseDepth}`);
        this.expanding.add(id);
        this.useDepth += 1;
        const outer = this.viewport;
        try {
            const placement = concat(this.usePlacement(p), local);
            let content = CGAffineTransform.identity;
            let visible = null;
            const start = this.c.nodes.length;
            const g = new XMLElement('g', new Map());
            if (target.name === 'symbol' || target.name === 'svg') {
                const geometry = new Map();
                for (const [key, value] of this.props(target)) {
                    if (key === 'width' || key === 'height' || (target.name === 'svg' && (key === 'x' || key === 'y'))) geometry.set(key, value);
                }
                for (const [key, value] of p) {
                    if (key === 'width' || key === 'height') geometry.set(key, value);
                }
                const nested = this.nestedViewport(target, geometry);
                if (nested === null) return;
                content = nested.fit;
                visible = nested.visible;
                g.children = target.children;
                const attrs = new Map(target.attrs);
                attrs.delete('transform');
                attrs.delete('viewBox');
                if (target.name === 'symbol') attrs.set('style', (attrs.get('style') ?? '') + ';display:inline !important');
                g.attrs = attrs;
            } else {
                g.children = [target];
            }
            let shown = g;
            if (opacity < 1) {
                if (this.props(g).has('opacity')) {
                    shown = new XMLElement('g', new Map());
                    shown.children = [g];
                }
                shown.attrs.set('opacity', floatText(opacity));
            }
            if (clip >= 0) {
                this.spend();
                const index = this.c.nodes.length;
                const n = new VectorNode();
                n.group = true;
                n.transform = this.addTransform(concat(placement, pending));
                n.clip = clip;
                this.c.nodes.push(n);
                this.element(shown, false, style, CGAffineTransform.identity, content);
                this.c.nodes[index].end = this.c.nodes.length;
            } else {
                this.element(shown, false, style, pending, concat(content, placement));
            }
            if (visible !== null) this.clipContents(start, visible, concat(concat(content, placement), pending));
        } finally {
            this.viewport = outer;
            this.expanding.delete(id);
            this.useDepth -= 1;
        }
    }

    usePlacement(p) {
        const xv = p.get('x'), yv = p.get('y');
        const x = (xv === undefined ? null : this.length(xv, 0)) ?? 0;
        const y = (yv === undefined ? null : this.length(yv, 1)) ?? 0;
        return CGAffineTransform.translation(x, y);
    }

    resolve(paint, current) {
        switch (paint.$) {
            case 'none': return VectorPaint.none;
            case 'color': return VectorPaint.color(paint._0);
            case 'current': return current !== null ? VectorPaint.color(current) : VectorPaint.current;
            case 'context': return paint._0;
            case 'url': {
                const target = this.ids.get(paint._0);
                if (target !== undefined) {
                    if (target.name === 'linearGradient' || target.name === 'radialGradient') return this.gradient(target);
                    if (target.name === 'pattern') this.warn('patterns are not supported and are ignored');
                }
                return paint.fallback.equals(VectorPaint.current) ? this.resolve(SVGPaint.current, current) : paint.fallback;
            }
        }
        return VectorPaint.none;
    }

    chain(e) {
        const out = [e];
        let cur = e;
        while (out.length < 8) {
            const href = cur.attrs.get('href') ?? cur.attrs.get('xlink:href');
            if (href === undefined || !hasPrefix(href, '#')) break;
            const next = this.ids.get(dropFirst(href));
            if (next === undefined || out.includes(next) || !hasSuffix(next.name, 'Gradient')) break;
            out.push(next);
            cur = next;
        }
        return out;
    }

    paintKey(e, userSpace) {
        const size = userSpace ? this.viewport : new CGSize(0, 0);
        return paintKeyString(e, size.width, size.height, userSpace ? this.fontSize : 0);
    }

    gradient(e) {
        const links = this.chain(e);
        const attr = name => {
            for (const l of links) {
                const v = l.attrs.get(name);
                if (v !== undefined) return v;
            }
            return null;
        };
        const g = new VectorGradient();
        g.radial = e.name === 'radialGradient';
        g.userSpace = attr('gradientUnits') === 'userSpaceOnUse';
        const key = this.paintKey(e, g.userSpace);
        const cached = this.gradientIndex.get(key);
        if (cached !== undefined) return cached >= 0 ? VectorPaint.gradient(cached) : VectorPaint.none;
        switch (attr('spreadMethod')) {
            case 'reflect': g.spread = 1; break;
            case 'repeat': g.spread = 2; break;
            default: g.spread = 0;
        }
        const gt = SVGBuilder.transform(attr('gradientTransform'));
        const coord = (name, fallback, axis) => {
            const v = attr(name);
            if (v === null) return fround(fallback);
            if (g.userSpace) return fround(this.length(v, axis) ?? fallback);
            const t = trimWS(v);
            if (hasSuffix(t, '%')) return fround((parseDouble(dropLast(t)) ?? fallback * 100) / 100);
            return fround(parseDouble(t) ?? fallback);
        };
        const w = this.viewport.width, h = this.viewport.height, d = Math.sqrt(w * w + h * h) / Math.sqrt(2);
        if (g.radial) {
            const cx = coord('cx', g.userSpace ? w / 2 : 0.5, 0), cy = coord('cy', g.userSpace ? h / 2 : 0.5, 1);
            const r = coord('r', g.userSpace ? d / 2 : 0.5, 2);
            g.coords = [cx, cy, r, coord('fx', cx, 0), coord('fy', cy, 1), coord('fr', 0, 2)];
        } else {
            g.coords = [coord('x1', 0, 0), coord('y1', 0, 1), coord('x2', g.userSpace ? w : 1, 0), coord('y2', 0, 1)];
        }
        const stopsOwner = links.find(l => l.children.some(c => c.name === 'stop'));
        let last = 0;
        for (const s of stopsOwner?.children ?? []) {
            if (s.name !== 'stop') continue;
            const sp = this.props(s);
            let offset = 0;
            const rawOffset = sp.get('offset');
            if (rawOffset !== undefined) {
                const o = trimWS(rawOffset);
                if (hasSuffix(o, '%')) offset = fround((parseDouble(dropLast(o)) ?? 0) / 100);
                else offset = fround(parseDouble(o) ?? 0);
            }
            offset = smax(last, smin(1, smax(0, offset)));
            last = offset;
            let col = SVGBuilder.color(sp.get('stop-color') ?? 'black', null) ?? 0x0000_00ff;
            if ((sp.get('stop-color') ?? '').toLowerCase() === 'currentcolor') this.warn('currentColor in gradient stops draws black');
            const alpha = fround(fround(fround(col & 0xff) / 255) * (SVGBuilder.fraction(sp.get('stop-opacity') ?? '1') ?? 1));
            col = ((col & 0xffff_ff00) | (smax(0, smin(255, rounded(fround(alpha * 255)))) >>> 0)) >>> 0;
            g.offsets.push(offset);
            g.colors.push(col);
            if (!(g.offsets.length <= this.limits.maxStops)) throw new SVGError(`a gradient has more than ${this.limits.maxStops} stops`);
        }
        let result;
        if (g.offsets.length === 0) {
            result = VectorPaint.none;
            this.gradientIndex.set(key, -1);
        } else if (g.offsets.length === 1 || (g.radial ? g.coords[2] === 0 : g.coords[0] === g.coords[2] && g.coords[1] === g.coords[3])) {
            result = VectorPaint.color(g.colors[g.colors.length - 1]);
        } else {
            if (!(this.c.gradients.length < this.limits.maxGradients)) throw new SVGError(`more than ${this.limits.maxGradients} gradients`);
            g.transform = this.addTransform(gt);
            this.c.gradients.push(g);
            const index = this.c.gradients.length - 1;
            this.gradientIndex.set(key, index);
            result = VectorPaint.gradient(index);
        }
        return result;
    }

    reference(rawValue, kind) {
        if (rawValue === null || rawValue === undefined) return null;
        const raw = trimWS(rawValue);
        if (!hasPrefix(raw.toLowerCase(), 'url(')) return null;
        const close = indexOfChar(raw, ')');
        if (close < 0) return null;
        let ref = trimWS(raw.slice(4, close));
        if (hasPrefix(ref, '"') || hasPrefix(ref, "'")) ref = dropLast(dropFirst(ref));
        if (!hasPrefix(ref, '#')) { this.warn('external references are ignored'); return null; }
        const target = this.ids.get(dropFirst(ref));
        if (target === undefined || target.name !== kind) {
            if (kind === 'marker') this.warn('missing marker reference');
            return null;
        }
        return target;
    }

    clipReference(raw) {
        const target = this.reference(raw, 'clipPath');
        if (target === null) return -1;
        const userSpace = target.attrs.get('clipPathUnits') !== 'objectBoundingBox';
        const key = this.paintKey(target, userSpace), id = target;
        const cached = this.clipIndex.get(key);
        if (cached !== undefined) return cached;
        if (this.expanding.has(id)) { this.warn('a clip-path cycle is ignored'); return -1; }
        this.expanding.add(id);
        const siblings = this.innerClips;
        this.innerClips = [];
        const outer = this.viewport;
        try {
            const own = this.transform(target.attrs);
            let around = this.clips(this.props(target).get('clip-path') ?? null, own);
            const k = new VectorClip();
            k.userSpace = userSpace;
            k.transform = this.addTransform(own);
            k.start = this.c.clipNodes.length;
            const base = this.inheritedStyle(target);
            if (!userSpace) this.viewport = new CGSize(1, 1);
            this.clipShapes(target.children, base, CGAffineTransform.identity, 0);
            k.end = this.c.clipNodes.length;
            if (k.end - k.start === 1) {
                for (const inner of this.innerClips) around = around.concat(this.clips(inner.reference, concat(inner.transform, own), userSpace));
            } else if (this.innerClips.length !== 0) {
                this.warn('clip-path on one of several shapes in a clipPath is ignored');
            }
            const index = this.addClip(k);
            this.clipIndex.set(key, index);
            this.outerClips.set(index, around);
            return index;
        } finally {
            this.viewport = outer;
            this.expanding.delete(id);
            this.innerClips = siblings;
        }
    }

    addClip(clip) {
        if (!(this.c.clips.length < this.limits.maxClips)) throw new SVGError(`more than ${this.limits.maxClips} clip paths`);
        this.c.clips.push(clip);
        return this.c.clips.length - 1;
    }

    clips(reference, transform, userSpace = true) {
        const index = this.clipReference(reference);
        if (!(index >= 0)) return [];
        return [...(this.outerClips.get(index) ?? []), index].map(index => {
            const clip = this.c.clips[index].clone();
            if (!(clip.userSpace && (!transform.isIdentity || !userSpace))) return index;
            clip.userSpace = userSpace;
            clip.transform = this.addTransform(concat(this.c.transform(clip.transform), transform));
            return this.addClip(clip);
        });
    }

    clipShapes(list, style, pending, depth) {
        if (!(depth < 8)) return;
        const c = this.c;
        const savedFontSize = this.fontSize;
        try {
            for (const e of list) {
                this.spendVisit();
                const p = this.props(e);
                const display = p.get('display');
                if (display !== undefined && trimWS(display).toLowerCase() === 'none') continue;
                const s = this.inherit(style, p);
                this.fontSize = s.fontSize;
                const t = concat(this.transform(p), pending);
                switch (e.name) {
                    case 'path': case 'rect': case 'circle': case 'ellipse': case 'line': case 'polyline': case 'polygon': {
                        if (!s.visible) continue;
                        const verbStart = c.verbs.length, pointStart = c.points.length;
                        this.shape(e, p);
                        if (!(c.verbs.length > verbStart)) continue;
                        this.spend();
                        const n = new VectorNode();
                        n.end = c.clipNodes.length + 1;
                        n.transform = this.addTransform(t);
                        n.verbStart = verbStart;
                        n.verbCount = c.verbs.length - verbStart;
                        n.pointStart = pointStart;
                        n.evenOdd = s.clipEvenOdd;
                        n.stroke = VectorPaint.none;
                        c.clipNodes.push(n);
                        const reference = p.get('clip-path');
                        if (reference !== undefined && reference.toLowerCase().includes('url(')) this.innerClips.push({ reference, transform: t });
                        break;
                    }
                    case 'use': {
                        const href = e.attrs.get('href') ?? e.attrs.get('xlink:href');
                        if (href === undefined || !hasPrefix(href, '#')) continue;
                        const target = this.ids.get(dropFirst(href));
                        if (target === undefined) continue;
                        const id = target;
                        if (this.expanding.has(id)) { this.warn('a <use> cycle is ignored'); continue; }
                        if (!(this.useDepth < this.limits.maxUseDepth)) throw new SVGError(`<use> nested deeper than ${this.limits.maxUseDepth}`);
                        this.expanding.add(id);
                        this.useDepth += 1;
                        try {
                            const placed = concat(this.usePlacement(p), t);
                            const reference = p.get('clip-path');
                            if (reference !== undefined && reference.toLowerCase().includes('url(')) this.innerClips.push({ reference, transform: placed });
                            this.clipShapes([target], s, placed, depth + 1);
                        } finally {
                            this.expanding.delete(id);
                            this.useDepth -= 1;
                        }
                        break;
                    }
                    case 'g':
                        this.clipShapes(e.children, s, t, depth + 1);
                        break;
                    case 'text':
                        this.warn('text is not supported; convert it to paths');
                        break;
                    default:
                        continue;
                }
            }
        } finally {
            this.fontSize = savedFontSize;
        }
    }

    shape(e, p, marked = false) {
        const len = (k, axis) => { const v = p.get(k); return v === undefined ? null : this.length(v, axis); };
        const path = new PathSink(this.c.points, this.c.verbs, marked ? new Set() : null);
        switch (e.name) {
            case 'path': {
                const d = p.get('d');
                if (d !== undefined) {
                    if (!path.parse(d, this.limits.maxPoints * 2 - path.points.length)) this.warn('path data has an error; drawn up to it');
                }
                break;
            }
            case 'rect': {
                const x = len('x', 0) ?? 0, y = len('y', 1) ?? 0;
                const w = len('width', 0), h = len('height', 1);
                if (!(w !== null && h !== null && w > 0 && h > 0)) break;
                const rawRx = len('rx', 0);
                const rawRy = len('ry', 1);
                const validRx = rawRx !== null && rawRx >= 0 ? rawRx : null;
                const validRy = rawRy !== null && rawRy >= 0 ? rawRy : null;
                const rx = validRx ?? validRy ?? 0;
                const ry = validRy ?? rx;
                path.rect(x, y, w, h, smin(rx, w / 2), smin(ry, h / 2));
                break;
            }
            case 'circle': {
                const r = len('r', 2);
                if (!(r !== null && r > 0)) break;
                path.ellipse(len('cx', 0) ?? 0, len('cy', 1) ?? 0, r, r);
                break;
            }
            case 'ellipse': {
                let rx = len('rx', 0), ry = len('ry', 1);
                if (rx === null) rx = ry;
                if (ry === null) ry = rx;
                if (!(rx !== null && ry !== null && rx > 0 && ry > 0)) break;
                path.ellipse(len('cx', 0) ?? 0, len('cy', 1) ?? 0, rx, ry);
                break;
            }
            case 'line':
                path.move(len('x1', 0) ?? 0, len('y1', 1) ?? 0);
                path.line(len('x2', 0) ?? 0, len('y2', 1) ?? 0);
                break;
            case 'polyline': case 'polygon': {
                const n = SVGBuilder.numbers(p.get('points') ?? '');
                let k = 0;
                while (k + 1 < n.length && path.points.length < this.limits.maxPoints * 2) {
                    if (k === 0) path.move(n[k], n[k + 1]); else path.line(n[k], n[k + 1]);
                    k += 2;
                }
                if (e.name === 'polygon' && k > 0) path.close();
                break;
            }
            default:
                break;
        }
        return path.joins ?? new Set();
    }
}

export class PathSink {
    constructor(points, verbs, joins = null) {
        this.points = points;
        this.verbs = verbs;
        this.joins = joins;
        this.x = 0; this.y = 0;
        this.sx = 0; this.sy = 0;
    }

    move(px, py) {
        this.verbs.push(VectorVerb.move.rawValue);
        this.points.push(fround(px), fround(py));
        this.x = px; this.y = py; this.sx = px; this.sy = py;
    }

    line(px, py) {
        this.verbs.push(VectorVerb.line.rawValue);
        this.points.push(fround(px), fround(py));
        this.x = px; this.y = py;
    }

    cubic(a, b, c, d, px, py) {
        this.verbs.push(VectorVerb.cubic.rawValue);
        this.points.push(fround(a), fround(b), fround(c), fround(d), fround(px), fround(py));
        this.x = px; this.y = py;
    }

    quad(a, b, px, py) {
        this.verbs.push(VectorVerb.quad.rawValue);
        this.points.push(fround(a), fround(b), fround(px), fround(py));
        this.x = px; this.y = py;
    }

    close() {
        this.verbs.push(VectorVerb.close.rawValue);
        this.x = this.sx; this.y = this.sy;
    }

    static kappa = 0.5522847498307936;

    ellipse(cx, cy, rx, ry) {
        const kx = rx * PathSink.kappa, ky = ry * PathSink.kappa;
        this.move(cx + rx, cy);
        this.cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry);
        this.cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy);
        this.cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry);
        this.cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy);
        this.joins?.add(this.verbs.length - 1);
        this.close();
    }

    rect(x0, y0, w, h, rx, ry) {
        if (!(rx > 0 && ry > 0)) {
            this.move(x0, y0); this.line(x0 + w, y0); this.line(x0 + w, y0 + h); this.line(x0, y0 + h); this.close();
            return;
        }
        const kx = rx * (1 - PathSink.kappa), ky = ry * (1 - PathSink.kappa);
        this.move(x0 + rx, y0);
        this.line(x0 + w - rx, y0);
        this.cubic(x0 + w - kx, y0, x0 + w, y0 + ky, x0 + w, y0 + ry);
        this.line(x0 + w, y0 + h - ry);
        this.cubic(x0 + w, y0 + h - ky, x0 + w - kx, y0 + h, x0 + w - rx, y0 + h);
        this.line(x0 + rx, y0 + h);
        this.cubic(x0 + kx, y0 + h, x0, y0 + h - ky, x0, y0 + h - ry);
        this.line(x0, y0 + ry);
        this.cubic(x0, y0 + ky, x0 + kx, y0, x0 + rx, y0);
        this.joins?.add(this.verbs.length - 1);
        this.close();
    }

    parse(d, maxPoints) {
        const s = new NumberScanner(d);
        let command = 0;
        let lastCubic = null;
        let lastQuad = null;
        const start = this.points.length;
        let opened = false;
        while (true) {
            s.skipSeparators();
            if (s.atEnd) return true;
            if (!(this.points.length - start < maxPoints)) return false;
            const save = s.i;
            const l = s.letter();
            if (l !== null) {
                command = l;
            } else {
                s.i = save;
                if (!(command !== 0 && (command | 0x20) !== 0x7a)) return false;
            }
            const rel = command >= 0x61;
            const ox = rel ? this.x : 0, oy = rel ? this.y : 0;
            const upper = command & 0xdf;
            if (upper !== 0x4d && !opened) {
                if (upper === 0x5a) continue;
                return false;
            }
            let nextCubic = null;
            let nextQuad = null;
            switch (upper) {
                case 0x4d: {
                    const a = s.number(); if (a === null) return false;
                    const b = s.number(); if (b === null) return false;
                    this.move(ox + a, oy + b);
                    opened = true;
                    command = rel ? 0x6c : 0x4c;
                    break;
                }
                case 0x4c: {
                    const a = s.number(); if (a === null) return false;
                    const b = s.number(); if (b === null) return false;
                    this.line(ox + a, oy + b);
                    break;
                }
                case 0x48: {
                    const a = s.number(); if (a === null) return false;
                    this.line(ox + a, this.y);
                    break;
                }
                case 0x56: {
                    const b = s.number(); if (b === null) return false;
                    this.line(this.x, oy + b);
                    break;
                }
                case 0x43: {
                    const a = s.number(); if (a === null) return false;
                    const b = s.number(); if (b === null) return false;
                    const c1 = s.number(); if (c1 === null) return false;
                    const d1 = s.number(); if (d1 === null) return false;
                    const e = s.number(); if (e === null) return false;
                    const f = s.number(); if (f === null) return false;
                    this.cubic(ox + a, oy + b, ox + c1, oy + d1, ox + e, oy + f);
                    nextCubic = [ox + c1, oy + d1];
                    break;
                }
                case 0x53: {
                    const c1 = s.number(); if (c1 === null) return false;
                    const d1 = s.number(); if (d1 === null) return false;
                    const e = s.number(); if (e === null) return false;
                    const f = s.number(); if (f === null) return false;
                    const r = lastCubic !== null ? [2 * this.x - lastCubic[0], 2 * this.y - lastCubic[1]] : [this.x, this.y];
                    this.cubic(r[0], r[1], ox + c1, oy + d1, ox + e, oy + f);
                    nextCubic = [ox + c1, oy + d1];
                    break;
                }
                case 0x51: {
                    const a = s.number(); if (a === null) return false;
                    const b = s.number(); if (b === null) return false;
                    const e = s.number(); if (e === null) return false;
                    const f = s.number(); if (f === null) return false;
                    this.quad(ox + a, oy + b, ox + e, oy + f);
                    nextQuad = [ox + a, oy + b];
                    break;
                }
                case 0x54: {
                    const e = s.number(); if (e === null) return false;
                    const f = s.number(); if (f === null) return false;
                    const r = lastQuad !== null ? [2 * this.x - lastQuad[0], 2 * this.y - lastQuad[1]] : [this.x, this.y];
                    this.quad(r[0], r[1], ox + e, oy + f);
                    nextQuad = r;
                    break;
                }
                case 0x41: {
                    const rx = s.number(); if (rx === null) return false;
                    const ry = s.number(); if (ry === null) return false;
                    const phi = s.number(); if (phi === null) return false;
                    const large = s.flag(); if (large === null) return false;
                    const sweep = s.flag(); if (sweep === null) return false;
                    const e = s.number(); if (e === null) return false;
                    const f = s.number(); if (f === null) return false;
                    this.arc(rx, ry, phi, large, sweep, ox + e, oy + f);
                    break;
                }
                case 0x5a:
                    this.close();
                    break;
                default:
                    return false;
            }
            lastCubic = nextCubic;
            lastQuad = nextQuad;
        }
    }

    arc(rx0, ry0, angle, large, sweep, x2, y2) {
        const x1 = this.x, y1 = this.y;
        if (x1 === x2 && y1 === y2) return;
        let rx = Math.abs(rx0), ry = Math.abs(ry0);
        if (rx === 0 || ry === 0) { this.line(x2, y2); return; }
        const phi = angle * Math.PI / 180;
        const cphi = Math.cos(phi), sphi = Math.sin(phi);
        const dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2;
        const x1p = cphi * dx2 + sphi * dy2;
        const y1p = -sphi * dx2 + cphi * dy2;
        const lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
        if (lambda > 1) {
            const k = Math.sqrt(lambda);
            rx *= k;
            ry *= k;
        }
        const num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p;
        const den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
        let coef = den > 0 ? Math.sqrt(smax(0, num / den)) : 0;
        if (large === sweep) coef = -coef;
        const cxp = coef * rx * y1p / ry;
        const cyp = -coef * ry * x1p / rx;
        const cx = cphi * cxp - sphi * cyp + (x1 + x2) / 2;
        const cy = sphi * cxp + cphi * cyp + (y1 + y2) / 2;
        const angleBetween = (ux, uy, vx, vy) => Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy);
        const ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry;
        const vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry;
        const theta1 = angleBetween(1, 0, ux, uy);
        let delta = angleBetween(ux, uy, vx, vy);
        if (!sweep && delta > 0) delta -= 2 * Math.PI;
        if (sweep && delta < 0) delta += 2 * Math.PI;
        if (!Number.isFinite(delta)) { this.line(x2, y2); return; }
        const segments = smax(1, Math.ceil(Math.abs(delta) / (Math.PI / 2)));
        const step = delta / segments;
        const t = 4.0 / 3 * Math.tan(step / 4);
        const map = (px, py) => [cx + rx * px * cphi - ry * py * sphi, cy + rx * px * sphi + ry * py * cphi];
        let a = theta1;
        for (let k = 0; k < segments; k++) {
            const b = a + step;
            const ca = Math.cos(a), sa = Math.sin(a), cb = Math.cos(b), sb = Math.sin(b);
            const c1 = map(ca - t * sa, sa + t * ca);
            const c2 = map(cb + t * sb, sb - t * cb);
            const end = k === segments - 1 ? [x2, y2] : map(cb, sb);
            this.cubic(c1[0], c1[1], c2[0], c2[1], end[0], end[1]);
            if (k + 1 < segments) this.joins?.add(this.verbs.length - 1);
            a = b;
        }
    }
}

function outlineLength(c, n) {
    let total = 0.0;
    let start = { x: 0, y: 0 }, last = start;
    const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
    vectorSteps(c, n, (verb, points) => {
        const p = points;
        const origin = last;
        last = p.length > 0 ? p[p.length - 1] : start;
        switch (verb) {
            case VectorVerb.move: start = last; break;
            case VectorVerb.line: case VectorVerb.close: total += distance(origin, last); break;
            case VectorVerb.quad: case VectorVerb.cubic: {
                const steps = 64;
                let from = origin;
                for (let step = 1; step <= steps; step++) {
                    const t = step / steps, u = 1 - t;
                    const first = { x: u * origin.x + t * p[0].x, y: u * origin.y + t * p[0].y };
                    const second = { x: u * p[0].x + t * p[1].x, y: u * p[0].y + t * p[1].y };
                    let to = { x: u * first.x + t * second.x, y: u * first.y + t * second.y };
                    if (verb === VectorVerb.cubic) {
                        const inner = { x: u * p[1].x + t * p[2].x, y: u * p[1].y + t * p[2].y };
                        const outer = { x: u * second.x + t * inner.x, y: u * second.y + t * inner.y };
                        to = { x: u * to.x + t * outer.x, y: u * to.y + t * outer.y };
                    }
                    total += distance(from, to);
                    from = to;
                }
                break;
            }
        }
    });
    return total;
}
