import { eq, hashString, hashCombine, utf8Count, characterCount, parseDouble, doubleText, intTrunc, rounded } from './swift.js';
import { CGPoint, CGRect } from './geometry.js';
import { Value, K } from './Value.js';
import { LoomRuntimeLimits } from './Limits.js';
import { PropKey } from './Document.js';
import { LoomCurve, LoomKeyframes } from './Motion.js';
import { LoomSpans } from './Spans.js';
import { LayoutEngine } from './Layout.js';

function smax(x, y) { return y >= x ? y : x; }
function smin(x, y) { return y < x ? y : x; }
function isFinite(d) { return Number.isFinite(d); }

function parseUInt32Hex(text) {
    let i = 0;
    let negative = false;
    if (text[0] === '+' || text[0] === '-') {
        negative = text[0] === '-';
        i = 1;
    }
    if (i >= text.length) return null;
    let n = 0;
    for (; i < text.length; i++) {
        const c = text.charCodeAt(i);
        let d;
        if (c >= 0x30 && c <= 0x39) d = c - 0x30;
        else if (c >= 0x41 && c <= 0x46) d = c - 0x41 + 10;
        else if (c >= 0x61 && c <= 0x66) d = c - 0x61 + 10;
        else return null;
        n = n * 16 + d;
        if (n > 0xffffffff) return null;
    }
    if (negative && n !== 0) return null;
    return n;
}

function hashAny(v) {
    if (v === null || v === undefined) return 0x9e3779b1;
    switch (typeof v) {
        case 'number': return hashString('n' + String(v));
        case 'string': return hashString('s' + v);
        case 'boolean': return v ? 0x51ed27 : 0x2f1a73;
    }
    if (Array.isArray(v)) {
        let h = 0x811c9dc5;
        for (const x of v) h = hashCombine(h, hashAny(x));
        return h;
    }
    if (typeof v.hash === 'function') return v.hash();
    if (typeof v.rawValue === 'number') return hashCombine(0x1234567, v.rawValue);
    if (v instanceof CGPoint) return hashCombine(hashAny(v.x), hashAny(v.y));
    if (v instanceof CGRect) return hashCombine(hashCombine(hashAny(v.origin.x), hashAny(v.origin.y)), hashCombine(hashAny(v.size.width), hashAny(v.size.height)));
    return 0;
}

export class ColorRef {
    constructor($, _0, _1 = null, _2 = null) {
        this.$ = $;
        this._0 = _0;
        this._1 = _1;
        this._2 = _2;
        Object.freeze(this);
    }

    static token(s) { return new ColorRef('token', s); }
    static rgba(v) { return new ColorRef('rgba', v >>> 0); }
    static themed(light, dark) { return new ColorRef('themed', light, dark); }
    static alpha(c, o) { return new ColorRef('alpha', c, o); }
    static shade(c, k) { return new ColorRef('shade', c, k); }
    static mix(a, b, t) { return new ColorRef('mix', a, b, t); }
    static mixColors(a, b, t) { return new ColorRef('mixColors', a, b, t); }
    static mixHSB(a, b, t) { return new ColorRef('mixHSB', a, b, t); }
    static fixed(c, o) { return new ColorRef('fixed', c, o); }

    static maxLength = 64;
    static maxMixedLength = 160;
    static shadeAmount = 0.15;

    static init$_(v) {
        if (v.k !== K.string) return null;
        return ColorRef.init$string(v.v);
    }

    static fits(s) {
        const n = utf8Count(s);
        return n <= ColorRef.maxLength || (n <= ColorRef.maxMixedLength && (s.startsWith('mix') || s.includes('|mix')));
    }

    static packedHex(text) {
        if (text.length !== 9 || text.charCodeAt(0) !== 0x23) return null;
        let packed = 0;
        for (let i = 1; i < 9; i++) {
            const c = text.charCodeAt(i);
            let digit;
            if (c >= 0x30 && c <= 0x39) digit = c - 0x30;
            else if (c >= 0x41 && c <= 0x46) digit = c - 0x41 + 10;
            else if (c >= 0x61 && c <= 0x66) digit = c - 0x61 + 10;
            else return null;
            packed = ((packed << 4) | digit) >>> 0;
        }
        return packed;
    }

    static init$string(s) {
        const packed = ColorRef.packedHex(s);
        if (packed !== null) return ColorRef.rgba(packed);
        if (!(s.length !== 0 && s !== 'clear' && s !== 'none' && ColorRef.fits(s))) return null;
        const bar = s.indexOf('|');
        if (bar >= 0) {
            const rest = s.slice(bar + 1);
            if (rest.includes('|')) return null;
            const light = ColorRef.init$side(s.slice(0, bar));
            if (light === null) return null;
            const dark = ColorRef.init$side(rest);
            if (dark === null) return null;
            return ColorRef.themed(light, dark);
        }
        return ColorRef.init$side(s);
    }

    static init$side(side) {
        const hsb = side.startsWith('mixhsb(');
        if (hsb || side.startsWith('mix(')) {
            let args = side.slice(hsb ? 7 : 4);
            const nextColor = () => {
                let depth = 0;
                for (let i = 0; i < args.length; i++) {
                    switch (args.charCodeAt(i)) {
                        case 0x28: depth += 1; break;
                        case 0x29:
                            if (!(depth > 0)) return null;
                            depth -= 1;
                            break;
                        case 0x2c:
                            if (depth === 0) {
                                const part = args.slice(0, i);
                                args = args.slice(i + 1);
                                return ColorRef.init$side(part);
                            }
                            break;
                    }
                }
                return null;
            };
            const from = nextColor();
            if (from === null) return null;
            const to = nextColor();
            if (to === null) return null;
            const close = args.indexOf(')');
            if (close < 0) return null;
            const fraction = parseDouble(args.slice(0, close));
            if (fraction === null || !isFinite(fraction)) return null;
            const rest = args.slice(close + 1);
            const clamped = smax(0, smin(1, fraction));
            const mixed = hsb ? ColorRef.mixHSB(from, to, clamped) : ColorRef.mixColors(from, to, clamped);
            if (rest.length === 0) return mixed;
            if (!rest.startsWith('@')) return null;
            return ColorRef.faded(mixed, rest.slice(1));
        }
        const plus = side.indexOf('+');
        if (plus >= 0) {
            const rest = side.slice(plus + 1);
            if (rest.includes('+')) return null;
            const tilde = rest.lastIndexOf('~');
            if (tilde < 0) return null;
            const a = ColorRef.init$operand(side.slice(0, plus));
            if (a === null) return null;
            const b = ColorRef.init$operand(rest.slice(0, tilde));
            if (b === null) return null;
            if (a.isMix || b.isMix) return null;
            const t = parseDouble(rest.slice(tilde + 1));
            if (t === null || !isFinite(t)) return null;
            return ColorRef.mixed(a, b, t);
        }
        return ColorRef.init$operand(side);
    }

    static init$operand(operand) {
        const at = operand.indexOf('@');
        if (at >= 0) {
            const base = ColorRef.init$shaded(operand.slice(0, at));
            if (base === null) return null;
            return ColorRef.faded(base, operand.slice(at + 1));
        }
        return ColorRef.init$shaded(operand);
    }

    static init$shaded(shaded) {
        const star = shaded.indexOf('*');
        if (star < 0) return ColorRef.init$base(shaded);
        const base = ColorRef.init$base(shaded.slice(0, star));
        if (base === null) return null;
        const k = parseDouble(shaded.slice(star + 1));
        if (k === null) return null;
        return ColorRef.shaded(base, k);
    }

    get isMix() {
        switch (this.$) {
            case 'mix': case 'mixColors': case 'mixHSB': return true;
            case 'alpha': case 'fixed': case 'shade': return this._0.isMix;
            case 'themed': return this._0.isMix || this._1.isMix;
            default: return false;
        }
    }

    static operand(v) {
        if (v.k === K.string && (v.v === 'clear' || v.v === 'none')) return ColorRef.rgba(0);
        return ColorRef.init$_(v);
    }

    static shaded(c, factor) {
        if (!isFinite(factor)) return null;
        const k = smax(0, smin(4, factor));
        if (k === 1) return c;
        switch (c.$) {
            case 'rgba': return ColorRef.rgba(ColorRef.scaledBrightness(c._0, k));
            case 'token': return ColorRef.shade(c, k);
            case 'shade': return ColorRef.shaded(c._0, c._1 * k);
            case 'alpha': {
                const s = ColorRef.shaded(c._0, k);
                return s === null ? null : ColorRef.withOpacity(s, c._1);
            }
            case 'fixed': {
                const s = ColorRef.shaded(c._0, k);
                return s === null ? null : ColorRef.withAlpha(s, c._1);
            }
            case 'themed': {
                const light = ColorRef.shaded(c._0, k);
                if (light === null) return null;
                const dark = ColorRef.shaded(c._1, k);
                if (dark === null) return null;
                return ColorRef.themed(light, dark);
            }
            case 'mix': {
                const a = ColorRef.shaded(c._0, k);
                if (a === null) return null;
                const b = ColorRef.shaded(c._1, k);
                if (b === null) return null;
                return ColorRef.mixed(a, b, c._2);
            }
            case 'mixColors': {
                const a = ColorRef.shaded(c._0, k);
                if (a === null) return null;
                const b = ColorRef.shaded(c._1, k);
                if (b === null) return null;
                return ColorRef.mixColors(a, b, c._2);
            }
            case 'mixHSB': {
                const a = ColorRef.shaded(c._0, k);
                if (a === null) return null;
                const b = ColorRef.shaded(c._1, k);
                if (b === null) return null;
                return ColorRef.mixHSB(a, b, c._2);
            }
        }
        return null;
    }

    static mixed(a, b, amount) {
        if (!isFinite(amount)) return null;
        const t = smax(0, smin(1, amount));
        if (a.$ === 'themed' && b.$ === 'themed') {
            const light = ColorRef.mixed(a._0, b._0, t);
            if (light === null) return null;
            const dark = ColorRef.mixed(a._1, b._1, t);
            if (dark === null) return null;
            return ColorRef.themed(light, dark);
        }
        if (a.$ === 'themed') {
            const light = ColorRef.mixed(a._0, b, t);
            if (light === null) return null;
            const dark = ColorRef.mixed(a._1, b, t);
            if (dark === null) return null;
            return ColorRef.themed(light, dark);
        }
        if (b.$ === 'themed') {
            const light = ColorRef.mixed(a, b._0, t);
            if (light === null) return null;
            const dark = ColorRef.mixed(a, b._1, t);
            if (dark === null) return null;
            return ColorRef.themed(light, dark);
        }
        if (t === 0) return a;
        if (t === 1) return b;
        if (a.$ === 'rgba' && b.$ === 'rgba') return ColorRef.rgba(ColorRef.mixedRGBA(a._0, b._0, t));
        if (a.isMix || b.isMix) return null;
        return ColorRef.mix(a, b, t);
    }

    static mixedComponents(a, b, t) {
        const alpha = a[3] + (b[3] - a[3]) * t;
        if (!(alpha > 0)) return [0, 0, 0, 0];
        const out = [];
        for (let i = 0; i < 3; i++) out.push((a[i] * a[3] + (b[i] * b[3] - a[i] * a[3]) * t) / alpha);
        out.push(alpha);
        return out;
    }

    static components(v) {
        return [v >>> 24, (v >>> 16) & 0xff, (v >>> 8) & 0xff, v & 0xff].map(x => x / 255);
    }

    static packed(c) {
        let acc = 0;
        for (const x of c) acc = ((acc << 8) | rounded(smax(0, smin(1, x)) * 255)) >>> 0;
        return acc;
    }

    static mixedRGBA(a, b, t) {
        return ColorRef.packed(ColorRef.mixedComponents(ColorRef.components(a), ColorRef.components(b), t));
    }

    static scaledBrightness(c, k) {
        if (!Array.isArray(c)) return ColorRef.packed(ColorRef.scaledBrightness(ColorRef.components(c), k));
        const value = smax(smax(c[0], c[1]), c[2]);
        if (!(value > 0)) return c;
        const ratio = smin(1, value * k) / value;
        return [c[0] * ratio, c[1] * ratio, c[2] * ratio, c[3]];
    }

    static init$base(base) {
        if (base.length === 0) return null;
        if (base.startsWith('#')) {
            const hex = base.slice(1);
            let n = parseUInt32Hex(hex);
            if (n === null) return null;
            switch (characterCount(hex)) {
                case 6: n = ((n << 8) | 0xff) >>> 0; break;
                case 8: break;
                case 3: {
                    const r = (n >>> 8) & 0xf, g = (n >>> 4) & 0xf, b = n & 0xf;
                    n = (((r * 17) << 24) | ((g * 17) << 16) | ((b * 17) << 8) | 0xff) >>> 0;
                    break;
                }
                default: return null;
            }
            return ColorRef.rgba(n);
        }
        return ColorRef.token(base);
    }

    static faded(base, text) {
        if (text.startsWith('=')) {
            const d = parseDouble(text.slice(1));
            return d === null ? null : ColorRef.withAlpha(base, d);
        }
        const o = parseDouble(text);
        if (o === null || !isFinite(o)) return null;
        return ColorRef.withOpacity(base, o);
    }

    static withAlpha(c, alpha) {
        if (!isFinite(alpha)) return null;
        const a = smax(0, smin(1, alpha));
        switch (c.$) {
            case 'rgba': {
                const byte = a * 255;
                return byte === rounded(byte) ? ColorRef.rgba(((c._0 & 0xffffff00) | byte) >>> 0) : ColorRef.fixed(c, a);
            }
            case 'alpha': case 'fixed': return ColorRef.withAlpha(c._0, a);
            case 'themed': {
                const light = ColorRef.withAlpha(c._0, a);
                if (light === null) return null;
                const dark = ColorRef.withAlpha(c._1, a);
                if (dark === null) return null;
                return ColorRef.themed(light, dark);
            }
            case 'token': case 'shade': case 'mixColors': case 'mixHSB': return ColorRef.fixed(c, a);
            case 'mix': return null;
        }
        return null;
    }

    static withOpacity(c, opacity) {
        const o = isFinite(opacity) ? smax(0, smin(1, opacity)) : 1;
        switch (c.$) {
            case 'rgba': {
                const a = rounded((c._0 & 0xff) * o);
                return ColorRef.rgba(((c._0 & 0xffffff00) | a) >>> 0);
            }
            case 'alpha': return o === 1 ? c : ColorRef.alpha(c._0, c._1 * o);
            case 'fixed': return o === 1 ? c : ColorRef.fixed(c._0, c._1 * o);
            case 'themed': return ColorRef.themed(ColorRef.withOpacity(c._0, o), ColorRef.withOpacity(c._1, o));
            case 'token': case 'shade': case 'mixColors': case 'mixHSB': return o === 1 ? c : ColorRef.alpha(c, o);
            case 'mix': return ColorRef.mix(ColorRef.withOpacity(c._0, o), ColorRef.withOpacity(c._1, o), c._2);
        }
        return c;
    }

    static mixedGenericRGB(from, to, fraction, hsb = false) {
        const f = isFinite(fraction) ? smax(0, smin(1, fraction)) : 0;
        if (from.$ === 'themed') {
            const other = to;
            if (other.$ === 'themed') return ColorRef.themed(ColorRef.mixedGenericRGB(from._0, other._0, f, hsb), ColorRef.mixedGenericRGB(from._1, other._1, f, hsb));
            return ColorRef.themed(ColorRef.mixedGenericRGB(from._0, other, f, hsb), ColorRef.mixedGenericRGB(from._1, other, f, hsb));
        }
        if (to.$ === 'themed') return ColorRef.themed(ColorRef.mixedGenericRGB(from, to._0, f, hsb), ColorRef.mixedGenericRGB(from, to._1, f, hsb));
        return f === 0 ? from : (f === 1 ? to : (hsb ? ColorRef.mixHSB(from, to, f) : ColorRef.mixColors(from, to, f)));
    }

    get string() {
        switch (this.$) {
            case 'token': return this._0;
            case 'rgba': return ColorRef.hex(this._0);
            case 'themed': return this._0.string + '|' + this._1.string;
            case 'alpha': return this._0.string + '@' + ColorRef.format(this._1);
            case 'fixed': return this._0.string + '@=' + ColorRef.format(this._1);
            case 'shade': return this._0.string + '*' + ColorRef.format(this._1);
            case 'mix': return this._0.string + '+' + this._1.string + '~' + ColorRef.format(this._2);
            case 'mixColors': return 'mix(' + this._0.string + ',' + this._1.string + ',' + ColorRef.format(this._2) + ')';
            case 'mixHSB': return 'mixhsb(' + this._0.string + ',' + this._1.string + ',' + ColorRef.format(this._2) + ')';
        }
        return '';
    }

    static hex(v) {
        const digits = (v >>> 0).toString(16);
        return '#' + '0'.repeat(8 - digits.length) + digits;
    }

    static format(o) {
        const r = rounded(o * 10000) / 10000;
        return r === rounded(r) ? String(intTrunc(r)) : doubleText(r);
    }

    static hsl(h, s, l, a = 1) {
        const clamp = x => (isFinite(x) ? smax(0, smin(1, x)) : 0);
        const hue = isFinite(h) ? (((h % 360) + 360) % 360) / 360 : 0;
        const sat = clamp(s / 100), lig = clamp(l / 100);
        const q = lig < 0.5 ? lig * (1 + sat) : lig + sat - lig * sat;
        const p = 2 * lig - q;
        const channel = t0 => {
            let t = t0;
            if (t < 0) t += 1;
            if (t > 1) t -= 1;
            let v;
            if (t < 1.0 / 6) v = p + (q - p) * 6 * t;
            else if (t < 0.5) v = q;
            else if (t < 2.0 / 3) v = p + (q - p) * (2.0 / 3 - t) * 6;
            else v = p;
            return rounded(clamp(v) * 255);
        };
        return ((channel(hue + 1.0 / 3) << 24) | (channel(hue) << 16) | (channel(hue - 1.0 / 3) << 8) | rounded(clamp(a) * 255)) >>> 0;
    }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof ColorRef) || o.$ !== this.$) return false;
        return eq(this._0, o._0) && eq(this._1, o._1) && eq(this._2, o._2);
    }

    hash() {
        let h = hashString(this.$);
        h = hashCombine(h, hashAny(this._0));
        if (this._1 !== null) h = hashCombine(h, hashAny(this._1));
        if (this._2 !== null) h = hashCombine(h, hashAny(this._2));
        return h;
    }

    get key() {
        const part = x => (x instanceof ColorRef ? x.key : typeof x === 'string' ? JSON.stringify(x) : String(x));
        switch (this.$) {
            case 'token': case 'rgba': return this.$ + '(' + part(this._0) + ')';
            case 'themed': case 'alpha': case 'shade': case 'fixed': return this.$ + '(' + part(this._0) + ',' + part(this._1) + ')';
            default: return this.$ + '(' + part(this._0) + ',' + part(this._1) + ',' + part(this._2) + ')';
        }
    }

    toString() { return this.string; }
}

export class Align {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static start = new Align('start', 0);
    static center = new Align('center', 1);
    static end = new Align('end', 2);
    static stretch = new Align('stretch', 3);

    static fromRaw(n) {
        switch (n) {
            case 0: return Align.start;
            case 1: return Align.center;
            case 2: return Align.end;
            case 3: return Align.stretch;
        }
        return null;
    }

    static init$_$default(v, d) {
        switch (v.text) {
            case 'leading': case 'top': case 'start': return Align.start;
            case 'center': case 'middle': return Align.center;
            case 'trailing': case 'bottom': case 'end': return Align.end;
            case 'stretch': case 'fill': return Align.stretch;
            default: return d;
        }
    }

    hash() { return this.rawValue; }
    toString() { return `.${this.name}`; }
}

function trimWhitespaces(s) { return s.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, ''); }

const fontFeatureSets = [''];
const fontFeatureIndex = new Map();

export class LoomFontFeatures {
    static limit = 1024;

    static set(v) {
        let tags;
        switch (v.k) {
            case K.list: tags = []; for (const item of v.v) { const s = item.asString; if (s !== null) tags.push(s); } break;
            case K.string: tags = v.v.split(',').filter(t => t.length !== 0).map(trimWhitespaces); break;
            default: tags = [];
        }
        const valid = [];
        for (const tag of tags) if (LoomFontFeatures.isTag(tag) && !valid.includes(tag)) valid.push(tag);
        if (valid.length === 0) return 0;
        const joined = valid.join(',');
        const known = fontFeatureIndex.get(joined);
        if (known !== undefined) return known;
        if (!(fontFeatureSets.length < LoomFontFeatures.limit)) return 0;
        const set = fontFeatureSets.length;
        fontFeatureSets.push(joined);
        fontFeatureIndex.set(joined, set);
        return set;
    }

    static tags(set) {
        if (set === 0) return null;
        return set < fontFeatureSets.length ? fontFeatureSets[set] : null;
    }

    static isTag(tag) {
        return /^[0-9A-Za-z]{4}$/.test(tag);
    }
}

export class FontSpec {
    constructor(style = null, size = null, weight = null, monospaced = null, digits = null, lineHeightBits = 0, design = 0, features = null) {
        this.style = style;
        this.size = size;
        this.featureSet = 0;
        this.weight = weight;
        this.monospaced = monospaced;
        this.digits = digits;
        this.lineHeightBits = lineHeightBits;
        this.design = design;
        this.featureSet = features === null ? 0 : LoomFontFeatures.set(Value.string(features));
    }

    clone() {
        const f = new FontSpec(this.style, this.size, this.weight, this.monospaced, this.digits, this.lineHeightBits, this.design);
        f.featureSet = this.featureSet;
        return f;
    }

    merged(parent) {
        const style = this.style, monospaced = this.monospaced;
        const merged = new FontSpec(
            style ?? parent.style,
            this.size ?? (style === null ? parent.size : null),
            this.weight ?? (style === null ? parent.weight : null),
            monospaced ?? parent.monospaced,
            monospaced === null ? (this.digits ?? parent.digits) : this.digits,
            this.lineHeightBits !== 0 ? this.lineHeightBits : parent.lineHeightBits,
            this.design !== 0 ? this.design : parent.design);
        merged.featureSet = this.featureSet !== 0 ? this.featureSet : parent.featureSet;
        return merged;
    }

    get features() { return LoomFontFeatures.tags(this.featureSet); }

    static designNames = ['default', 'rounded', 'serif', 'monospaced', 'app'];

    static designCode(v) {
        if (v.k !== K.string) return 0;
        const name = v.v;
        if (name === 'mono') return 4;
        const i = FontSpec.designNames.indexOf(name);
        return i < 0 ? 0 : i + 1;
    }

    get designName() {
        return this.design > 1 && this.design <= FontSpec.designNames.length ? FontSpec.designNames[this.design - 1] : null;
    }

    get lineHeightMultiple() {
        return this.lineHeightBits !== 0 && (this.lineHeightBits & 0x8000) === 0 ? this.lineHeightBits / 1000 : null;
    }
    set lineHeightMultiple(v) {
        this.lineHeightBits = v === null ? 0 : smax(1, smin(32767, rounded(v * 1000)));
    }

    get lineHeightPoints() {
        return (this.lineHeightBits & 0x8000) !== 0 ? (this.lineHeightBits & 0x7fff) / 16 : null;
    }
    set lineHeightPoints(v) {
        this.lineHeightBits = v === null ? 0 : (0x8000 | smax(1, smin(32767, rounded(v * 16))));
    }

    lineHeight(pointSize) {
        const m = this.lineHeightMultiple;
        if (m !== null) return pointSize * m;
        return this.lineHeightPoints;
    }

    equals(o) {
        return o instanceof FontSpec && this.style === o.style && this.size === o.size && this.featureSet === o.featureSet && this.weight === o.weight
            && this.monospaced === o.monospaced && this.digits === o.digits && this.lineHeightBits === o.lineHeightBits && this.design === o.design;
    }

    hash() {
        let h = hashAny(this.style);
        for (const x of [this.size, this.featureSet, this.weight, this.monospaced, this.digits, this.lineHeightBits, this.design]) h = hashCombine(h, hashAny(x));
        return h;
    }
}

export class Insets {
    constructor(top = 0, leading = 0, bottom = 0, trailing = 0) {
        this.top = top;
        this.leading = leading;
        this.bottom = bottom;
        this.trailing = trailing;
    }
    clone() { return new Insets(this.top, this.leading, this.bottom, this.trailing); }
    get horizontal() { return this.leading + this.trailing; }
    get vertical() { return this.top + this.bottom; }
    equals(o) { return o instanceof Insets && this.top === o.top && this.leading === o.leading && this.bottom === o.bottom && this.trailing === o.trailing; }
    hash() { return hashCombine(hashCombine(hashAny(this.top), hashAny(this.leading)), hashCombine(hashAny(this.bottom), hashAny(this.trailing))); }
}

export class DropKinds {
    static files = 1;
    static image = 2;
    static text = 4;
    static all = 7;
    static names = [['files', 1], ['image', 2], ['text', 4]];

    static parse(v) {
        let names;
        switch (v.k) {
            case K.list: names = []; for (const item of v.v) { const s = item.asString; if (s !== null) names.push(s); } break;
            case K.string: names = v.v.split(/[, ]/).filter(n => n.length !== 0); break;
            default: return DropKinds.all;
        }
        let mask = 0;
        for (const n of names) {
            switch (n) {
                case 'files': case 'file': mask |= DropKinds.files; break;
                case 'image': case 'images': mask |= DropKinds.image; break;
                case 'text': case 'string': mask |= DropKinds.text; break;
                default: break;
            }
        }
        return mask === 0 ? DropKinds.all : mask;
    }

    static list(mask) {
        return Value.list(DropKinds.names.filter(n => (mask & n[1]) !== 0).map(n => Value.string(n[0])));
    }
}

export class LoomElastic {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static both = new LoomElastic('both', 0);
    static top = new LoomElastic('top', 1);
    static bottom = new LoomElastic('bottom', 2);
    static none = new LoomElastic('none', 3);

    static fromRaw(n) {
        switch (n) {
            case 0: return LoomElastic.both;
            case 1: return LoomElastic.top;
            case 2: return LoomElastic.bottom;
            case 3: return LoomElastic.none;
        }
        return null;
    }

    static init$_(v) {
        switch (v.k) {
            case K.bool: return v.v ? LoomElastic.both : LoomElastic.none;
            case K.null: return LoomElastic.both;
            default:
                switch (v.text) {
                    case 'none': case 'false': case 'off': return LoomElastic.none;
                    case 'top': return LoomElastic.top;
                    case 'bottom': return LoomElastic.bottom;
                    default: return LoomElastic.both;
                }
        }
    }
    static init(v) { return LoomElastic.init$_(v); }

    get top() { return this === LoomElastic.both || this === LoomElastic.top; }
    get bottom() { return this === LoomElastic.both || this === LoomElastic.bottom; }

    hash() { return this.rawValue; }
    toString() { return `.${this.name}`; }
}

export class LoomExitLifting {
    static used = false;
}

const VALUE_NULL = Symbol('Value.null');
const ZERO_POINT = Symbol('CGPoint.zero');

const RARE_DEFAULTS = {
    tint: null, borderColor: null, borderWidth: 0, shadow: 0, animation: 0, offsetX: 0, offsetY: 0,
    scale: 1, scaleX: 1, scaleY: 1, rotation: 0, id: '', pixelCenter: false, fractionalFrame: false,
    layoutDirection: 0, flipsForRightToLeft: false, roundCenter: false, roundCenterX: false, pixelShares: false,
    ceilShares: false, aboveNatives: false, aboveNativesInScroll: false, belowNatives: false, scrollIndicators: true,
    bendsBottom: false, yieldsToControls: false, declinesFocus: false, dragThreshold: null, longPressDelay: null,
    onAppear: null, onDisappear: null, flightSource: '', flightTarget: VALUE_NULL, rowPin: VALUE_NULL, onFlight: null,
    embedState: VALUE_NULL, symbol: VALUE_NULL, skipsTab: false, busy: false, hitThrough: false, roundHit: false,
    holdsFirst: false, linearGray: false, originalColors: false, greyTint: false, windowPointerPress: false,
    caretColor: null, morphRadius: VALUE_NULL, alignsOverflow: false, stripWheel: false, blocksPaging: false,
    swallowsScroll: false, controlled: false, hardEdges: false, hold: false,
    contentTransition: '', gradient: VALUE_NULL, shadowStyle: VALUE_NULL, blur: 0, alphaMorphology: VALUE_NULL,
    pointerTransform: VALUE_NULL, rotation3D: VALUE_NULL, mask: VALUE_NULL, pathData: '', particles: VALUE_NULL,
    replicate: VALUE_NULL, transform: VALUE_NULL, anchor: VALUE_NULL, blend: '', sampling: '', backdrop: VALUE_NULL,
    stroke: VALUE_NULL, dash: VALUE_NULL, lineCap: '', lineJoin: '', fillRule: '', speed: 1, timeOffset: 0,
    beginTime: 0, scrub: null, maskContent: false, preventsCapture: false, hidesBackface: false, cube: VALUE_NULL,
    vector: null, rasterize: VALUE_NULL, shader: VALUE_NULL, physics: VALUE_NULL, body: VALUE_NULL,
    joint: VALUE_NULL, scene3d: VALUE_NULL, node3d: VALUE_NULL, panel3d: VALUE_NULL, game: VALUE_NULL,
    sound: VALUE_NULL, audio: VALUE_NULL, snapshotSource: VALUE_NULL,
    placeholder: '', markdown: '', markdownInk: null, markdownLink: '', markdownLinkInk: null, placeholderLines: 1,
    strikethrough: false, underline: false, legacyStrike: false, selectable: false, selectWhole: false, justify: '',
    secure: false, limit: 0, secretField: '', secretText: '', secretFormat: '', allow: '', prefix: '', suffix: '', contentType: '',
    compact: false, overlapping: false, fit: false, glassSize: '', spans: VALUE_NULL, contentMode: '', crossfade: 0,
    crossfadesHosted: false, counter: '', counterCount: null, counterKerned: false, counterReversed: false,
    roll: VALUE_NULL, alongPath: VALUE_NULL, truncation: 0, firstLineIndent: 0, kerning: 0, glyphRange: VALUE_NULL,
    smoothFonts: false, rich: VALUE_NULL,
    minValue: 0, maxValue: 1, columns: 2, onChange: null, onDrag: null, onMove: null, steps: VALUE_NULL,
    markers: VALUE_NULL, progress: null, progressUpdateID: null, finishRingFadeOnUpdate: false, pager: false,
    elastic: LoomElastic.both, position: null, lineWidth: null, twist: true, clockwise: true, vertical: false,
    cancelIcon: '', iconOffset: ZERO_POINT, inset: 0, cutout: false, badge: null, animated: true, force: false,
    loading: false, step: null, reveal: VALUE_NULL, loadMore: VALUE_NULL, scrollBinding: null, geometryBinding: null,
    menuPoint: false, tapPoint: false, hoverPoint: false, onReveal: null, checkmark: '', offTint: null,
    disabledTint: null, blobs: VALUE_NULL, gridMode: false, rowSpacing: null, minCellWidth: 0,
    cellHeight: 0, glassWave: VALUE_NULL, glassGroup: -1,
    linear: VALUE_NULL, playback: VALUE_NULL, knob: null, origin: null,
    chartType: 'line', series: VALUE_NULL, axisX: VALUE_NULL, chartRange: VALUE_NULL, chartVisible: VALUE_NULL,
    chartOptions: VALUE_NULL, chartRangeBinding: null, chartVisibleBinding: null, onZoom: null, onZoomOut: null,
    accessibilityLabel: '', accessibilityRole: '', accessibilityValue: VALUE_NULL, accessibilityHelp: '',
    accessibilitySelected: null, accessibilityAction: '', accessibilityActions: Object.freeze([]),
    onAccessibilityAction: null, onAccessibilityPress: null, onAccessibilityAdjust: null,
    accessibilityUnclippedFrame: false,
    colorCurve: null, animationCurve: null, animationAppear: '', keyframes: null, matchedGeometry: '',
    transition: '', zIndex: 0,
    onMenu: null, onLink: null, pressColor: null, tapOnPress: false, moveDisabled: false, pressScale: 1,
    hoverColor: null, ripple: null, pressOpacity: 0.6, onLongPress: null, onSwipe: null, onHover: null,
    onRemove: null, onScrub: null, onPage: null, hoverImage: '', pressImage: '', hoverTint: null, pressTint: null,
    cursor: '', tooltip: '', onDrop: null, onDropHover: null, onFocus: null, dropKinds: DropKinds.all,
    onDoubleTap: null, onTextAction: null, onMagnify: null, onRotate: null, onPress: null, onScroll: null,
    onLook: null,
    aspect: null, priority: 0, minWidth: null, minHeight: null, margin: null, widthPercent: null,
    heightPercent: null, corners: VALUE_NULL, borderSides: VALUE_NULL, alignSelf: VALUE_NULL,
    contentInsets: VALUE_NULL, scrollerInsets: VALUE_NULL,
};
const RARE_FIELDS = new Set(Object.keys(RARE_DEFAULTS));

const MAIN_DEFAULTS = {
    rawText: '', spacing: null, alignCode: 0, _align: VALUE_NULL, width: null, height: null, maxWidth: null,
    maxHeight: null, grow: 0, background: null, foreground: null, cornerRadius: 0, opacity: 1, fontSet: false,
    lineLimit: 0, textAlign: Align.start, naturalTextAlignment: false, image: '', value: 0, onTap: null,
    binding: null, hidden: false, clip: false, disabled: false,
};

const DEFAULTS = Object.create(null);

function defineOwn(target, name, value) {
    Object.defineProperty(target, name, { value, writable: true, enumerable: true, configurable: true });
}

function raw(style, k) { return Object.hasOwn(style, k) ? style[k] : DEFAULTS[k]; }

function isNullValue(v) { return v.k === K.null; }
function valueIs(v, other) { return v.equals(other); }

export class Style {
    constructor() {}

    clone() {
        const s = Object.assign(Object.create(Style.prototype), this);
        if (Object.hasOwn(this, 'padding')) s.padding = this.padding.clone();
        if (Object.hasOwn(this, 'font')) s.font = this.font.clone();
        if (Object.hasOwn(this, 'margin') && this.margin !== null) s.margin = this.margin.clone();
        if (Object.hasOwn(this, 'iconOffset')) s.iconOffset = this.iconOffset.clone();
        if (Object.hasOwn(this, 'badge') && this.badge !== null) s.badge = this.badge.clone();
        return s;
    }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof Style)) return false;
        for (const k of Object.keys(this)) if (!eq(this[k], raw(o, k))) return false;
        for (const k of Object.keys(o)) if (!Object.hasOwn(this, k) && !eq(DEFAULTS[k], o[k])) return false;
        return true;
    }

    hash() {
        let h = 0;
        for (const k of Object.keys(this)) {
            const v = this[k];
            if (eq(v, DEFAULTS[k])) continue;
            h = (h + hashCombine(hashString(k), hashAny(v))) >>> 0;
        }
        return h;
    }

    get rare() {
        for (const k of Object.keys(this)) if (RARE_FIELDS.has(k)) return true;
        return null;
    }

    get pushesContent() {
        const t = this.contentTransition;
        if (t.length === 0) return false;
        return t.startsWith('push');
    }

    get drawsInFrame() {
        if (this.offsetX !== 0 || this.offsetY !== 0 || this.scale !== 1 || this.scaleX !== 1 || this.scaleY !== 1 || this.rotation !== 0 || this.animation !== 0) return false;
        if (this.maskContent || this.preventsCapture || this.hidesBackface || !isNullValue(this.cube) || !isNullValue(this.transform) || !isNullValue(this.alphaMorphology) || !isNullValue(this.pointerTransform) || !isNullValue(this.rotation3D) || !isNullValue(this.mask) || !isNullValue(this.physics) || !isNullValue(this.body) || !isNullValue(this.game) || !isNullValue(this.shader) || !isNullValue(this.particles) || !isNullValue(this.replicate)) return false;
        if (this.keyframes !== null || this.matchedGeometry.length !== 0 || (this.transition.length !== 0 && this.transition !== 'none')) return false;
        return true;
    }

    get hasStateContent() {
        return this.hoverImage.length !== 0 || this.pressImage.length !== 0 || this.hoverTint !== null || this.pressTint !== null;
    }

    static inheritedDirection = 0;
    static leftToRightDirection = 1;
    static rightToLeftDirection = 2;

    static direction(v) {
        switch (v.text) {
            case 'leftToRight': case 'ltr': return Style.leftToRightDirection;
            case 'rightToLeft': case 'rtl': return Style.rightToLeftDirection;
            default: return Style.inheritedDirection;
        }
    }

    get layoutBox() {
        const m = this.margin, w = this.widthPercent, h = this.heightPercent;
        if (m === null && w === null && h === null) return null;
        return { margin: m, width: w, height: h };
    }

    get alignSelfValue() {
        const a = this.alignSelf;
        return a.k === K.string ? a : null;
    }

    get hasBoxShape() {
        if (!isNullValue(this.corners) || !isNullValue(this.borderSides)) return true;
        if (!(this.borderWidth > 0)) return false;
        return !isNullValue(this.dash) && this.pathData.length === 0;
    }

    get hasEffects() {
        if (this.rare === null) return false;
        return this.hasNonShapeEffects || this.hasBoxShape;
    }

    get hasNonShapeEffects() {
        const mask = this.mask;
        return !isNullValue(this.shader) || !isNullValue(this.gradient) || !isNullValue(this.shadowStyle) || this.blur > 0 || !isNullValue(this.rotation3D)
            || (!isNullValue(mask) && !(mask.k === K.string && mask.v === 'row') && !(mask.k === K.string && mask.v === 'thumb'))
            || this.preventsCapture || this.hidesBackface || !isNullValue(this.cube) || this.pathData.length !== 0 || Style.surface(this);
    }

    get hasSurface() {
        return Style.surface(this);
    }

    static surface(f) {
        return !isNullValue(f.alphaMorphology) || !isNullValue(f.pointerTransform) || !isNullValue(f.particles) || !isNullValue(f.replicate) || !isNullValue(f.transform) || !isNullValue(f.anchor) || f.blend.length !== 0 || f.sampling.length !== 0 || !isNullValue(f.backdrop)
            || !isNullValue(f.stroke) || !isNullValue(f.dash) || f.lineCap.length !== 0 || f.lineJoin.length !== 0 || f.fillRule.length !== 0
            || f.speed !== 1 || f.timeOffset !== 0 || f.beginTime !== 0 || f.scrub !== null || f.maskContent;
    }

    get flightTargetId() {
        const t = this.flightTarget;
        let id;
        switch (t.k) {
            case K.string: id = t.v; break;
            case K.record: { const f = t.v.get('id'); id = f === null ? null : f.asString; break; }
            default: id = null;
        }
        return id !== null && id.length !== 0 ? id : null;
    }

    get hasPhysics() {
        return !(isNullValue(this.body) && isNullValue(this.physics) && isNullValue(this.joint) && isNullValue(this.panel3d) && isNullValue(this.game));
    }

    get needsLayer() {
        if (this.background !== null || this.opacity < 1 || this.clip) return true;
        if (this.rare === null) return false;
        if (this.flightTargetId !== null || !isNullValue(this.rowPin)) return true;
        if (this.borderWidth > 0 || this.shadow > 0 || this.scale !== 1 || this.scaleX !== 1 || this.scaleY !== 1 || this.rotation !== 0 || this.offsetX !== 0 || this.offsetY !== 0 || this.animation > 0) return true;
        if (this.pressColor !== null || this.hoverColor !== null || this.ripple !== null || this.pressScale !== 1) return true;
        if (this.colorCurve !== null || (this.transition.length !== 0 && this.transition !== 'none') || this.keyframes !== null || this.matchedGeometry.length !== 0 || this.zIndex !== 0) return true;
        if (this.contentTransition.length !== 0 || this.hasPhysics) return true;
        if (this.glassGroup >= 0 || (this.onReveal !== null && !isNullValue(this.reveal))) return true;
        return this.hasEffects;
    }

    get stepCount() {
        const l = this.steps.asList;
        return l === null ? 0 : l.length;
    }

    get stepsTitled() {
        const list = this.steps.asList;
        if (list === null) return false;
        return list.some(x => (x.k === K.record ? x.v.get('title') !== null : true));
    }

    get text() {
        if (this.rawText.length !== 0) return this.rawText;
        const s = this.spans;
        return s.k === K.null ? '' : LoomSpans.plainText(s);
    }
    set text(v) { this.rawText = v; }

    get align() { return this._align; }
    set align(v) {
        this._align = v;
        this.alignCode = v.k === K.null ? 0 : Style.alignUnparsed;
    }

    static alignUnparsed = 0x40;

    static alignCode(v) {
        if (v.k === K.null) return 0;
        return 0x80 | Align.init$_$axis(v, 0).rawValue | (Align.init$_$axis(v, 1).rawValue << 2) | (LayoutEngine.isBaseline(v) ? 0x10 : 0);
    }

    cacheAlignCode(code) {
        this.alignCode = code;
    }

    applyFont(key, v) {
        const font = this.font;
        switch (key) {
            case PropKey.font: {
                const size = v.asDouble;
                if (size !== null && v.asString === null) font.size = Style.fontSize(size); else font.style = v.k === K.null ? null : v.text;
                break;
            }
            case PropKey.fontSize: {
                const d = v.asDouble;
                font.size = d === null ? null : Style.fontSize(d);
                break;
            }
            case PropKey.fontWeight: font.weight = v.k === K.null ? null : v.text; break;
            case PropKey.fontDesign: font.design = FontSpec.designCode(v); break;
            case PropKey.fontFeatures: font.featureSet = LoomFontFeatures.set(v); break;
            default:
                if (v.asString === 'digits') {
                    font.monospaced = false;
                    font.digits = true;
                } else {
                    font.monospaced = v.k === K.null ? null : v.isTruthy;
                    font.digits = null;
                }
        }
    }

    editMargin(f) {
        const m = this.margin === null ? new Insets() : this.margin.clone();
        f(m);
        this.margin = m.equals(new Insets()) ? null : m;
    }

    static percent(v) {
        if (v.k !== K.string) return null;
        const s = v.v;
        if (!s.endsWith('%')) return null;
        const n = parseDouble(s.slice(0, -1));
        if (n === null || !isFinite(n) || !(n >= 0)) return null;
        return smin(n, 1000) / 100;
    }

    static length(v) {
        if (v.k === K.string && (v.v === 'infinity' || v.v === 'fill' || v.v === 'inf')) return Infinity;
        const d = v.asDouble;
        if (d === null || Number.isNaN(d)) return null;
        return d === Infinity ? Infinity : smax(-LoomRuntimeLimits.coordinate, smin(LoomRuntimeLimits.coordinate, d));
    }

    static number(v) {
        const d = v.asDouble;
        if (d === null || Number.isNaN(d)) return null;
        return d;
    }

    static finite(v) {
        const d = v.asDouble;
        if (d === null || !isFinite(d)) return null;
        return smax(-LoomRuntimeLimits.coordinate, smin(LoomRuntimeLimits.coordinate, d));
    }

    static fontSize(d) {
        return isFinite(d) ? smax(0, smin(LoomRuntimeLimits.fontSize, d)) : null;
    }

    apply(key, v) {
        switch (key) {
            case PropKey.text: this.text = v.text; break;
            case PropKey.spacing: this.spacing = Style.finite(v); break;
            case PropKey.align: this.align = v; break;
            case PropKey.padding: {
                const p = Style.finite(v) ?? 0;
                this.padding = new Insets(p, p, p, p);
                break;
            }
            case PropKey.paddingH: { const p = Style.finite(v) ?? 0; this.padding.leading = p; this.padding.trailing = p; break; }
            case PropKey.paddingV: { const p = Style.finite(v) ?? 0; this.padding.top = p; this.padding.bottom = p; break; }
            case PropKey.paddingTop: this.padding.top = Style.finite(v) ?? 0; break;
            case PropKey.paddingBottom: this.padding.bottom = Style.finite(v) ?? 0; break;
            case PropKey.paddingLeading: this.padding.leading = Style.finite(v) ?? 0; break;
            case PropKey.paddingTrailing: this.padding.trailing = Style.finite(v) ?? 0; break;
            case PropKey.width: {
                const pct = Style.percent(v);
                if (pct !== null) { this.width = null; this.widthPercent = pct; } else { this.width = Style.length(v); if (this.widthPercent !== null) this.widthPercent = null; }
                break;
            }
            case PropKey.height: {
                const pct = Style.percent(v);
                if (pct !== null) { this.height = null; this.heightPercent = pct; } else { this.height = Style.length(v); if (this.heightPercent !== null) this.heightPercent = null; }
                break;
            }
            case PropKey.minWidth: this.minWidth = Style.length(v); break;
            case PropKey.maxWidth: this.maxWidth = Style.length(v); break;
            case PropKey.minHeight: this.minHeight = Style.length(v); break;
            case PropKey.maxHeight: this.maxHeight = Style.length(v); break;
            case PropKey.grow: this.grow = Style.finite(v) ?? (v.isTruthy ? 1 : 0); break;
            case PropKey.background: this.background = ColorRef.init$_(v); break;
            case PropKey.foreground: this.foreground = ColorRef.operand(v); break;
            case PropKey.tint: this.tint = ColorRef.init$_(v); break;
            case PropKey.cornerRadius: this.cornerRadius = Style.finite(v) ?? 0; break;
            case PropKey.borderColor: this.borderColor = ColorRef.operand(v); break;
            case PropKey.borderWidth: this.borderWidth = Style.finite(v) ?? 0; break;
            case PropKey.opacity: this.opacity = Style.finite(v) ?? 1; break;
            case PropKey.shadow: this.shadow = Style.finite(v) ?? 0; break;
            case PropKey.font: case PropKey.fontSize: case PropKey.fontWeight: case PropKey.monospaced: case PropKey.fontDesign: case PropKey.fontFeatures:
                this.fontSet = true;
                this.applyFont(key, v);
                break;
            case PropKey.lineLimit: this.lineLimit = smax(0, v.asInt ?? 0); break;
            case PropKey.textAlign:
                this.textAlign = Align.init$_$default(v, Align.start);
                this.naturalTextAlignment = v.text === 'natural';
                break;
            case PropKey.image: this.image = v.text; break;
            case PropKey.value: this.value = Style.number(v) ?? 0; break;
            case PropKey.minValue: this.minValue = Style.number(v) ?? 0; break;
            case PropKey.maxValue: this.maxValue = Style.number(v) ?? 1; break;
            case PropKey.placeholder: this.placeholder = v.text; break;
            case PropKey.columns:
                this.columns = smax(1, smin(64, v.asInt ?? 2));
                this.gridMode = true;
                break;
            case PropKey.rowSpacing: this.rowSpacing = Style.finite(v); break;
            case PropKey.minCellWidth:
                this.minCellWidth = smax(0, Style.finite(v) ?? 0);
                this.gridMode = true;
                break;
            case PropKey.cellHeight: this.cellHeight = smax(0, Style.finite(v) ?? 0); break;
            case PropKey.hidden: this.hidden = v.isTruthy; break;
            case PropKey.clip: this.clip = v.isTruthy; break;
            case PropKey.animation: {
                const [duration, curve] = LoomCurve.parse(v);
                this.animation = duration;
                if (curve !== null || this.animationCurve !== null) this.animationCurve = curve;
                let appear = '';
                if (v.k === K.record) {
                    const a = v.v.get('appear');
                    if (a !== null) appear = a.text;
                }
                if (appear !== this.animationAppear) this.animationAppear = appear;
                break;
            }
            case PropKey.offsetX: this.offsetX = Style.finite(v) ?? 0; break;
            case PropKey.offsetY: this.offsetY = Style.finite(v) ?? 0; break;
            case PropKey.scale: this.scale = Style.finite(v) ?? 1; break;
            case PropKey.scaleX: this.scaleX = Style.finite(v) ?? 1; break;
            case PropKey.scaleY: this.scaleY = Style.finite(v) ?? 1; break;
            case PropKey.colorAnimation: {
                const [duration, curve] = LoomCurve.parse(v);
                this.colorCurve = duration > 0 ? (curve ?? new LoomCurve(LoomCurve.Kind.timing('default'), duration, 0)) : null;
                break;
            }
            case PropKey.contentTransition: {
                const name = v.text;
                if (name.length !== 0 || this.contentTransition.length !== 0) this.contentTransition = name;
                break;
            }
            case PropKey.placeholderLines: this.placeholderLines = smax(0, v.asInt ?? 1); break;
            case PropKey.rich: this.rich = v; break;
            case PropKey.blobs: this.blobs = v; break;
            case PropKey.glassWave: this.glassWave = v; break;
            case PropKey.glassGroup: this.glassGroup = v.k === K.null || valueIs(v, Value.false) ? -1 : smax(0, Style.finite(v) ?? 0); break;
            case PropKey.linear: this.linear = v; break;
            case PropKey.playback: this.playback = v; break;
            case PropKey.rotation: this.rotation = Style.finite(v) ?? 0; break;
            case PropKey.id: this.id = v.text; break;
            case PropKey.accessibilityLabel: this.accessibilityLabel = v.text; break;
            case PropKey.accessibilityRole: this.accessibilityRole = v.text; break;
            case PropKey.accessibilityValue: this.accessibilityValue = v; break;
            case PropKey.accessibilityHelp: this.accessibilityHelp = v.text; break;
            case PropKey.accessibilitySelected: this.accessibilitySelected = v.k === K.null ? null : v.isTruthy; break;
            case PropKey.accessibilityUnclippedFrame: this.accessibilityUnclippedFrame = v.isTruthy; break;
            case PropKey.keyframes: this.keyframes = LoomKeyframes.parse(v); break;
            case PropKey.matchedGeometry: this.matchedGeometry = v.text; break;
            case PropKey.transition:
                this.transition = v.text;
                if (!LoomExitLifting.used && this.transition.includes('+') && this.transition.includes('+lift')) LoomExitLifting.used = true;
                break;
            case PropKey.zIndex: this.zIndex = smax(-1000, smin(1000, v.asDouble ?? 0)); break;
            case PropKey.aspect: this.aspect = Style.finite(v); break;
            case PropKey.strikethrough: this.strikethrough = v.isTruthy; break;
            case PropKey.underline: this.underline = v.isTruthy; break;
            case PropKey.strikeStyle: this.legacyStrike = v.asString === 'legacy'; break;
            case PropKey.selectable:
                this.selectable = v.isTruthy;
                this.selectWhole = v.asString === 'all';
                break;
            case PropKey.priority: this.priority = Style.finite(v) ?? 0; break;
            case PropKey.disabled: this.disabled = v.isTruthy; break;
            case PropKey.pressColor: this.pressColor = ColorRef.init$_(v); break;
            case PropKey.tapOnPress: this.tapOnPress = v.isTruthy; break;
            case PropKey.moveDisabled: this.moveDisabled = v.isTruthy; break;
            case PropKey.pressScale: this.pressScale = Style.finite(v) ?? 1; break;
            case PropKey.hoverColor: this.hoverColor = ColorRef.init$_(v); break;
            case PropKey.ripple: this.ripple = ColorRef.init$_(v); break;
            case PropKey.pressOpacity: this.pressOpacity = Style.finite(v) ?? 0.6; break;
            case PropKey.justify: this.justify = v.text; break;
            case PropKey.markdown:
                switch (v.k) {
                    case K.bool:
                        this.markdown = v.v ? 'semibold' : '';
                        this.markdownInk = null;
                        this.markdownLink = '';
                        this.markdownLinkInk = null;
                        break;
                    case K.record: {
                        const r = v.v;
                        const links = r.get('links'), weight = r.get('weight'), color = r.get('color'), link = r.get('link'), linkColor = r.get('linkColor');
                        this.markdown = links !== null && links.isTruthy ? 'links' : (weight !== null ? weight.text : 'semibold');
                        this.markdownInk = color === null ? null : ColorRef.init$_(color);
                        this.markdownLink = link !== null ? link.text : '';
                        this.markdownLinkInk = linkColor === null ? null : ColorRef.init$_(linkColor);
                        break;
                    }
                    default:
                        this.markdown = v.text;
                        this.markdownInk = null;
                        this.markdownLink = '';
                        this.markdownLinkInk = null;
                }
                break;
            case PropKey.steps: this.steps = v; break;
            case PropKey.markers: this.markers = v; break;
            case PropKey.gradient: this.gradient = v; break;
            case PropKey.shadowStyle: this.shadowStyle = v; break;
            case PropKey.blur: this.blur = Style.finite(v) ?? 0; break;
            case PropKey.alphaMorphology: this.alphaMorphology = v; break;
            case PropKey.pointerTransform: this.pointerTransform = v; break;
            case PropKey.rotation3D: this.rotation3D = v; break;
            case PropKey.mask: this.mask = v; break;
            case PropKey.pathData: this.pathData = v.text; break;
            case PropKey.particles: this.particles = v; break;
            case PropKey.replicate: this.replicate = v; break;
            case PropKey.transform: this.transform = v; break;
            case PropKey.anchor: this.anchor = v; break;
            case PropKey.blend: this.blend = v.text; break;
            case PropKey.sampling: this.sampling = v.text; break;
            case PropKey.pixelSnap: this.fractionalFrame = valueIs(v, Value.false); break;
            case PropKey.layoutDirection: this.layoutDirection = Style.direction(v); break;
            case PropKey.flipsForRightToLeft: this.flipsForRightToLeft = v.k === K.null ? false : v.isTruthy; break;
            case PropKey.backdrop: this.backdrop = v; break;
            case PropKey.stroke: this.stroke = v; break;
            case PropKey.dash: this.dash = v; break;
            case PropKey.lineCap: this.lineCap = v.text; break;
            case PropKey.lineJoin: this.lineJoin = v.text; break;
            case PropKey.fillRule: this.fillRule = v.text; break;
            case PropKey.speed: this.speed = Style.finite(v) ?? 1; break;
            case PropKey.timeOffset: this.timeOffset = Style.finite(v) ?? 0; break;
            case PropKey.beginTime: this.beginTime = Style.finite(v) ?? 0; break;
            case PropKey.scrub:
                switch (v.k) {
                    case K.null: this.scrub = null; break;
                    case K.record: {
                        const by = v.v.get('by') ?? v.v.get('value');
                        this.scrub = (by === null ? null : Style.length(by)) ?? 0;
                        break;
                    }
                    default: this.scrub = Style.finite(v) ?? 0;
                }
                break;
            case PropKey.maskContent: this.maskContent = v.isTruthy; break;
            case PropKey.preventsCapture: this.preventsCapture = v.isTruthy; break;
            case PropKey.backface: this.hidesBackface = v.k === K.null ? false : !v.isTruthy; break;
            case PropKey.cube: this.cube = v; break;
            case PropKey.compact: this.compact = v.isTruthy; break;
            case PropKey.overlapping: this.overlapping = v.isTruthy; break;
            case PropKey.fit: this.fit = v.isTruthy; break;
            case PropKey.glassSize: this.glassSize = v.asString ?? ''; break;
            case PropKey.progress: {
                const options = v.asRecord;
                const value = options === null ? null : options.get('value');
                const d = value === null ? null : value.asDouble;
                if (d !== null) {
                    this.progress = d;
                    const id = options.get('updateID');
                    this.progressUpdateID = id === null ? null : id.asInt;
                    const fade = options.get('finishFadeOnUpdate');
                    this.finishRingFadeOnUpdate = fade !== null && valueIs(fade, Value.true);
                } else {
                    this.progress = v.asDouble;
                    if (this.progressUpdateID !== null) this.progressUpdateID = null;
                    if (this.finishRingFadeOnUpdate) this.finishRingFadeOnUpdate = false;
                }
                break;
            }
            case PropKey.pager: this.pager = v.isTruthy; break;
            case PropKey.elastic: this.elastic = LoomElastic.init$_(v); break;
            case PropKey.position: {
                const d = v.asDouble;
                this.position = v.k === K.null ? null : (d !== null && isFinite(d) ? d : null);
                break;
            }
            case PropKey.lineWidth: this.lineWidth = v.asCoordinate; break;
            case PropKey.knob: { const f = Style.finite(v); this.knob = f !== null && f > 0 ? f : null; break; }
            case PropKey.origin: this.origin = Style.finite(v); break;
            case PropKey.step: this.step = Style.number(v); break;
            case PropKey.accessibilityAction: {
                const names = v.asList;
                if (names !== null) {
                    this.accessibilityActions = names.map(n => n.text);
                    this.accessibilityAction = this.accessibilityActions.length !== 0 ? this.accessibilityActions[0] : '';
                } else {
                    if (this.accessibilityActions.length !== 0) this.accessibilityActions = [];
                    this.accessibilityAction = v.text;
                }
                break;
            }
            case PropKey.twist: this.twist = v.isTruthy; break;
            case PropKey.clockwise: this.clockwise = v.isTruthy; break;
            case PropKey.vertical: this.vertical = v.isTruthy; break;
            case PropKey.cancelIcon: this.cancelIcon = v.asString ?? ''; break;
            case PropKey.iconOffset: {
                const l = v.asList ?? [];
                this.iconOffset = new CGPoint((l.length > 0 ? l[0].asCoordinate : null) ?? 0, (l.length > 1 ? l[1].asCoordinate : null) ?? 0);
                break;
            }
            case PropKey.inset: this.inset = v.asCoordinate ?? 0; break;
            case PropKey.cutout: this.cutout = v.isTruthy; break;
            case PropKey.animated: this.animated = v.isTruthy; break;
            case PropKey.force: this.force = v.isTruthy; break;
            case PropKey.loading: this.loading = v.isTruthy; break;
            case PropKey.badge: {
                const l = (v.asList ?? []).map(x => x.asCoordinate ?? 0);
                this.badge = l.length === 4 ? new CGRect(l[0], l[1], l[2], l[3]) : null;
                break;
            }
            case PropKey.ceilShares: this.ceilShares = v.isTruthy; break;
            case PropKey.aboveNatives:
                if (v.k === K.record) {
                    const r = v.v;
                    const value = r.get('value'), inScroll = r.get('inScroll');
                    this.aboveNatives = value !== null ? value.isTruthy : true;
                    this.aboveNativesInScroll = this.aboveNatives && (inScroll !== null ? inScroll.isTruthy : false);
                } else {
                    this.aboveNatives = v.isTruthy;
                    if (this.aboveNativesInScroll) this.aboveNativesInScroll = false;
                }
                break;
            case PropKey.belowNatives: this.belowNatives = v.isTruthy; break;
            case PropKey.scrollIndicators: this.scrollIndicators = v.k === K.null || v.isTruthy; break;
            case PropKey.bendsBottom: this.bendsBottom = v.isTruthy; break;
            case PropKey.yieldsToControls: this.yieldsToControls = v.isTruthy; break;
            case PropKey.takesFocus: this.declinesFocus = v.k !== K.null && !v.isTruthy; break;
            case PropKey.dragThreshold: { const f = Style.finite(v); this.dragThreshold = f === null ? null : smax(0, f); break; }
            case PropKey.longPressDelay: { const f = Style.finite(v); this.longPressDelay = f === null ? null : smin(10, smax(0, f)); break; }
            case PropKey.focusable: this.skipsTab = v.k !== K.null && !v.isTruthy; break;
            case PropKey.busy: if (v.isTruthy || this.busy) this.busy = v.isTruthy; break;
            case PropKey.hitThrough: this.hitThrough = v.isTruthy; break;
            case PropKey.grayscale: if (v.isTruthy || this.linearGray) this.linearGray = v.isTruthy; break;
            case PropKey.greyTint: if (v.isTruthy || this.greyTint) this.greyTint = v.isTruthy; break;
            case PropKey.caretColor: if (v.k !== K.null || this.caretColor !== null) this.caretColor = ColorRef.init$_(v); break;
            case PropKey.morphRadius: {
                let next;
                switch (v.k) {
                    case K.null: next = Value.true; break;
                    case K.int: case K.double: next = Value.double(smax(0, v.asDouble ?? 0)); break;
                    default: next = Value.bool(v.isTruthy);
                }
                const nextFalse = valueIs(next, Value.false);
                if (!nextFalse || !isNullValue(this.morphRadius)) this.morphRadius = nextFalse ? Value.null : next;
                break;
            }
            case PropKey.windowPointerPress:
                if (v.k === K.null || v.isTruthy || this.windowPointerPress) this.windowPointerPress = v.k === K.null || v.isTruthy;
                break;
            case PropKey.renderingMode: {
                const original = v.k === K.string && v.v === 'original';
                if (original || this.originalColors) this.originalColors = original;
                break;
            }
            case PropKey.holdsFirst: {
                const holds = v.k === K.null || v.isTruthy;
                if (holds || this.holdsFirst) this.holdsFirst = holds;
                break;
            }
            case PropKey.hitShape: {
                const circle = v.k === K.string && v.v === 'circle';
                if (circle || this.roundHit) this.roundHit = circle;
                break;
            }
            case PropKey.alignsOverflow: this.alignsOverflow = v.isTruthy; break;
            case PropKey.stripWheel: this.stripWheel = v.isTruthy; break;
            case PropKey.blocksPaging: this.blocksPaging = v.isTruthy; break;
            case PropKey.swallowsScroll: this.swallowsScroll = v.isTruthy; break;
            case PropKey.controlled: this.controlled = v.isTruthy; break;
            case PropKey.scrollBinding: this.scrollBinding = int32Exactly(v.asInt); break;
            case PropKey.geometryBinding: this.geometryBinding = int32Exactly(v.asInt); break;
            case PropKey.menuPoint: this.menuPoint = v.isTruthy; break;
            case PropKey.tapPoint: this.tapPoint = v.isTruthy; break;
            case PropKey.hoverPoint: this.hoverPoint = v.isTruthy; break;
            case PropKey.pixelCenter:
                this.pixelCenter = v.isTruthy;
                this.roundCenter = v.asString === 'round';
                this.roundCenterX = v.asString === 'roundX';
                this.pixelShares = v.asString === 'shares';
                break;
            case PropKey.margin: {
                const p = Style.finite(v) ?? 0;
                this.margin = p === 0 ? null : new Insets(p, p, p, p);
                break;
            }
            case PropKey.marginH: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.leading = p; m.trailing = p; }); break; }
            case PropKey.marginV: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.top = p; m.bottom = p; }); break; }
            case PropKey.marginTop: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.top = p; }); break; }
            case PropKey.marginBottom: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.bottom = p; }); break; }
            case PropKey.marginLeading: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.leading = p; }); break; }
            case PropKey.marginTrailing: { const p = Style.finite(v) ?? 0; this.editMargin(m => { m.trailing = p; }); break; }
            case PropKey.lineHeight: case PropKey.lineHeightPoints: {
                this.fontSet = true;
                const d = v.asDouble;
                const n = d !== null && isFinite(d) && d > 0 ? d : null;
                if (key === PropKey.lineHeight) this.font.lineHeightMultiple = n; else this.font.lineHeightPoints = n;
                break;
            }
            case PropKey.corners: this.corners = v; break;
            case PropKey.borderSides: this.borderSides = v; break;
            case PropKey.contentInsets: this.contentInsets = v; break;
            case PropKey.scrollerInsets: this.scrollerInsets = v; break;
            case PropKey.alignSelf: this.alignSelf = v; break;
            case PropKey.rasterize: this.rasterize = v; break;
            case PropKey.svg: break;
            case PropKey.spans:
                this.spans = v;
                if (this.rawText.length !== 0) this.rawText = '';
                break;
            case PropKey.contentMode: this.contentMode = v.text; break;
            case PropKey.crossfade: {
                let seconds = v;
                let hosted = false;
                if (v.k === K.record) {
                    seconds = v.v.get('value') ?? Value.null;
                    const h = v.v.get('hosted');
                    hosted = h !== null ? h.isTruthy : false;
                }
                switch (seconds.k) {
                    case K.null: this.crossfade = 0.2; break;
                    case K.bool: this.crossfade = seconds.v ? 0.2 : 0; break;
                    default: this.crossfade = smax(0, seconds.asDouble ?? 0.2);
                }
                if (hosted || this.crossfadesHosted) this.crossfadesHosted = hosted;
                break;
            }
            case PropKey.counter:
                if (v.k === K.string) this.counter = v.v; else this.counter = v.isTruthy ? 'numeric' : '';
                break;
            case PropKey.counterCount: {
                if (v.k === K.null) { this.counterCount = null; break; }
                const s = v.asString;
                if (s !== null) { this.counterCount = s; break; }
                const i = v.asInt;
                this.counterCount = i === null ? null : String(i);
                break;
            }
            case PropKey.counterKerned: this.counterKerned = v.isTruthy; break;
            case PropKey.counterReversed: this.counterReversed = v.isTruthy; break;
            case PropKey.roll: this.roll = v; break;
            case PropKey.alongPath: this.alongPath = v; break;
            case PropKey.shader: this.shader = v; break;
            case PropKey.physics: this.physics = v; break;
            case PropKey.body: this.body = v; break;
            case PropKey.joint: this.joint = v; break;
            case PropKey.scene3d: this.scene3d = v; break;
            case PropKey.node3d: this.node3d = v; break;
            case PropKey.panel3d: this.panel3d = v; break;
            case PropKey.game: this.game = v; break;
            case PropKey.sound: this.sound = v; break;
            case PropKey.audio: this.audio = v; break;
            case PropKey.snapshotSource: this.snapshotSource = v; break;
            case PropKey.reveal: this.reveal = v; break;
            case PropKey.loadMore: this.loadMore = v; break;
            case PropKey.firstLineIndent: this.firstLineIndent = smax(0, Style.finite(v) ?? 0); break;
            case PropKey.kerning: this.kerning = smax(-100, smin(100, Style.finite(v) ?? 0)); break;
            case PropKey.glyphRange: this.glyphRange = v; break;
            case PropKey.truncation:
                switch (v.text) {
                    case 'middle': this.truncation = 1; break;
                    case 'head': case 'start': this.truncation = 2; break;
                    case 'balance': this.truncation = 3; break;
                    case 'clip': this.truncation = 4; break;
                    default: this.truncation = 0;
                }
                break;
            case PropKey.checkmark: this.checkmark = v.asString ?? ''; break;
            case PropKey.hoverImage: this.hoverImage = v.text; break;
            case PropKey.pressImage: this.pressImage = v.text; break;
            case PropKey.hoverTint: this.hoverTint = ColorRef.init$_(v); break;
            case PropKey.pressTint: this.pressTint = ColorRef.init$_(v); break;
            case PropKey.cursor: this.cursor = v.text; break;
            case PropKey.tooltip: this.tooltip = v.text; break;
            case PropKey.secure: this.secure = v.isTruthy; break;
            case PropKey.smoothFonts: this.smoothFonts = v.isTruthy; break;
            case PropKey.hardEdges: this.hardEdges = v.isTruthy; break;
            case PropKey.hold: this.hold = v.isTruthy; break;
            case PropKey.offTint: this.offTint = ColorRef.init$_(v); break;
            case PropKey.disabledTint: this.disabledTint = ColorRef.init$_(v); break;
            case PropKey.limit: this.limit = smax(0, v.asInt ?? 0); break;
            case PropKey.secretField: this.secretField = v.text; break;
            case PropKey.secretText: this.secretText = v.text; break;
            case PropKey.secretFormat: this.secretFormat = v.text; break;
            case PropKey.allow: this.allow = v.text; break;
            case PropKey.prefix: this.prefix = v.text; break;
            case PropKey.suffix: this.suffix = v.text; break;
            case PropKey.contentType: this.contentType = v.text; break;
            case PropKey.dropKinds: this.dropKinds = DropKinds.parse(v); break;
            case PropKey.chartType: this.chartType = v.text; break;
            case PropKey.series: this.series = v; break;
            case PropKey.axisX: this.axisX = v; break;
            case PropKey.chartRange: this.chartRange = v; break;
            case PropKey.chartVisible: this.chartVisible = v; break;
            case PropKey.chartOptions: this.chartOptions = v; break;
            case PropKey.onAppear: case PropKey.onDisappear: case PropKey.onFlight: break;
            case PropKey.flightSource: this.flightSource = v.text; break;
            case PropKey.flightTarget: this.flightTarget = v; break;
            case PropKey.rowPin: this.rowPin = v; break;
            case PropKey.embedState: this.embedState = v; break;
            case PropKey.symbol: this.symbol = v; break;
            default: break;
        }
    }
}

function int32Exactly(i) {
    return i !== null && i >= -2147483648 && i <= 2147483647 ? i : null;
}

for (const [k, v] of Object.entries(RARE_DEFAULTS)) if (v !== VALUE_NULL && v !== ZERO_POINT) Style.prototype[k] = v;
for (const [k, v] of Object.entries(MAIN_DEFAULTS)) if (v !== VALUE_NULL) Style.prototype[k] = v;

for (const [name, make] of [['padding', () => new Insets()], ['font', () => new FontSpec()]]) {
    Object.defineProperty(Style.prototype, name, {
        get() { const v = make(); defineOwn(this, name, v); return v; },
        set(v) { defineOwn(this, name, v); },
        enumerable: false,
        configurable: true,
    });
}

export function install() {
    const nullValue = Value.null;
    const zero = Object.freeze(CGPoint.zero);
    for (const [k, v] of Object.entries(RARE_DEFAULTS)) {
        const d = v === VALUE_NULL ? nullValue : v === ZERO_POINT ? zero : v;
        DEFAULTS[k] = d;
        Style.prototype[k] = d;
    }
    for (const [k, v] of Object.entries(MAIN_DEFAULTS)) {
        const d = v === VALUE_NULL ? nullValue : v;
        DEFAULTS[k] = d;
        Style.prototype[k] = d;
    }
    DEFAULTS.padding = Object.freeze(new Insets());
    DEFAULTS.font = Object.freeze(new FontSpec());
}
