import { characters } from './swift.js';

const DECIMAL = /^\p{Nd}$/u;
const FORMAT = /^\p{Cf}$/u;
const isLetter = ch => /^\p{Alphabetic}/u.test(ch);
const isNumber = ch => /^\p{N}/u.test(ch);
const isWhitespace = ch => /^\p{White_Space}/u.test(ch);
const isCurrencySymbol = ch => /^\p{Sc}/u.test(ch);

function asciiValue(ch) {
    if (ch === '\r\n') return 0x0a;
    return ch.length === 1 && ch.charCodeAt(0) < 0x80 ? ch.charCodeAt(0) : null;
}

function decimal(ch) {
    const byte = asciiValue(ch);
    if (byte !== null) return byte >= 48 && byte <= 57 ? byte - 48 : null;
    const cp = ch.codePointAt(0);
    if (String.fromCodePoint(cp).length !== ch.length || !DECIMAL.test(ch)) return null;
    let k = 0;
    while (DECIMAL.test(String.fromCodePoint(cp - k - 1))) k++;
    return k % 10;
}

function compareScaled(negA, digitsA, expA, negB, digitsB, expB) {
    const a = digitsA.replace(/^0+/, ''), b = digitsB.replace(/^0+/, '');
    const signA = a.length === 0 ? 0 : negA ? -1 : 1, signB = b.length === 0 ? 0 : negB ? -1 : 1;
    if (signA !== signB) return signA < signB ? -1 : 1;
    if (signA === 0) return 0;
    let magnitude;
    if (a.length + expA !== b.length + expB) {
        magnitude = a.length + expA < b.length + expB ? -1 : 1;
    } else {
        const n = Math.max(a.length, b.length);
        const pa = a.padEnd(n, '0'), pb = b.padEnd(n, '0');
        magnitude = pa === pb ? 0 : pa < pb ? -1 : 1;
    }
    return signA * magnitude;
}

export class LoomCounterTextSegment {
    constructor(text, numeric) {
        this.text = text;
        this.numeric = numeric;
        this.decimalSeparator = !numeric && text === '\u066B';
    }

    static init$literal(literal) {
        const s = new LoomCounterTextSegment(literal, false);
        s.decimalSeparator = false;
        return s;
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomCounterTextSegment && this.text === o.text && this.numeric === o.numeric && this.decimalSeparator === o.decimalSeparator; }
}

export class LoomCounterTextMatch {
    constructor(old, next) {
        this.source = [];
        this.same = [];
        this.removed = [];
        const o = old.length, n = next.length;
        let prefix = 0;
        while (prefix < Math.min(o, n) && old[prefix] === next[prefix]) prefix += 1;
        let suffix = 0;
        while (suffix < Math.min(o, n) - prefix && old[o - 1 - suffix] === next[n - 1 - suffix]) suffix += 1;
        this.source = new Array(n).fill(-1);
        this.same = new Array(n).fill(false);
        const hit = new Array(o).fill(false);
        let hits = 0;
        for (let j = 0; j < n; j++) {
            let i;
            if (j < prefix) i = j; else if (j >= n - suffix) i = j - n + o; else i = j + o - n;
            if (!(i >= 0 && i < o && (j < prefix || j >= n - suffix || i >= prefix))) continue;
            if (!hit[i]) { hit[i] = true; hits += 1; }
            this.source[j] = i;
            this.same[j] = old[i] === next[j];
        }
        if (hits < o) {
            for (let i = 0; i < o; i++) if (!hit[i]) this.removed.push(i);
        }
    }

    kept$_(j) { return this.source[j] >= 0 && this.same[j] ? this.source[j] : null; }
    replaced$_(j) { return this.source[j] >= 0 && !this.same[j] ? this.source[j] : null; }

    get kept() {
        const out = new Map();
        for (let j = 0; j < this.source.length; j++) { const i = this.kept$_(j); if (i !== null) out.set(j, i); }
        return out;
    }

    get replaced() {
        const out = new Map();
        for (let j = 0; j < this.source.length; j++) { const i = this.replaced$_(j); if (i !== null) out.set(j, i); }
        return out;
    }
}

const GROUPS = ['.', ',', ' ', '\u00A0', '\u202F', '\u2009', "'", '\u2019'];

export class LoomCounterText {
    static get Segment() { return LoomCounterTextSegment; }
    static get Match() { return LoomCounterTextMatch; }

    static decimal(ch) { return decimal(ch); }

    static segments(text, count) {
        const out = [];
        const appendCount = value => {
            const start = out.length;
            let hasDigits = false;
            for (const ch of characters(value)) {
                const numeric = decimal(ch) !== null;
                if (numeric && !hasDigits) {
                    hasDigits = true;
                    const point = out.length - 1;
                    if (point >= start && (out[point].text === '.' || out[point].text === ',')
                        && (point === start || LoomCounterText.startsFraction(out[point - 1].text))) {
                        out[point].decimalSeparator = true;
                    }
                }
                out.push(new LoomCounterTextSegment(ch, numeric));
            }
        };
        if (count.length !== 0 && count === text) {
            appendCount(text);
            return out;
        }
        const at = count.length === 0 ? -1 : text.indexOf(count);
        if (at >= 0) {
            out.push(LoomCounterTextSegment.init$literal(text.slice(0, at)));
            appendCount(text.slice(at, at + count.length));
            out.push(LoomCounterTextSegment.init$literal(text.slice(at + count.length)));
        } else {
            out.push(LoomCounterTextSegment.init$literal(text));
        }
        return out.filter(s => s.text.length !== 0);
    }

    static startsFraction(text) {
        const ch = characters(text)[0];
        if (ch === undefined) return false;
        return isWhitespace(ch) || isCurrencySymbol(ch) || ch === '+' || ch === '-' || ch === '\u2212';
    }

    static numericValue(segments) {
        return LoomCounterText.number(segments).value;
    }

    static isNondecreasing(old, next) {
        const a = LoomCounterText.number(old), b = LoomCounterText.number(next);
        const thousandsA = LoomCounterText.thousands(old), thousandsB = LoomCounterText.thousands(next);
        if (a.places === b.places && thousandsA === thousandsB) {
            return compareScaled(b.negative, b.digits, 0, a.negative, a.digits, 0) >= 0;
        }
        return compareScaled(b.negative, b.digits, thousandsB * 3 - b.places, a.negative, a.digits, thousandsA * 3 - a.places) >= 0;
    }

    static thousands(segments) {
        let last = -1;
        for (let i = segments.length - 1; i >= 0; i--) if (segments[i].numeric) { last = i; break; }
        if (last < 0) return 0;
        const tail = characters(segments.slice(last + 1).map(s => s.text).join(''));
        if (tail.length === 0) return 0;
        const unit = tail[0];
        if (tail.length > 1 && (isLetter(tail[1]) || isNumber(tail[1]))) return 0;
        switch (unit) {
            case 'K': return 1;
            case 'M': return 2;
            case 'B': return 3;
            case 'T': return 4;
            default: return 0;
        }
    }

    static number(segments) {
        const zero = { value: 0, places: 0, digits: '', negative: false };
        let magnitude = 0, digits = '';
        let remaining = 18;
        let fractional = false, places = 0;
        const point = LoomCounterText.decimalPoint(segments);
        outer: for (let index = 0; index < segments.length; index++) {
            const segment = segments[index];
            if (!segment.numeric) {
                if (segment.decimalSeparator || index === point) fractional = true;
                continue;
            }
            for (const ch of characters(segment.text)) {
                const digit = decimal(ch);
                if (digit === null) return zero;
                magnitude = magnitude * 10 + digit;
                digits += String(digit);
                if (fractional) places += 1;
                remaining -= 1;
                if (remaining === 0) break outer;
            }
        }
        const value = magnitude;
        let first = segments.findIndex(s => s.numeric);
        if (first < 0) first = segments.length;
        let prefix = segments.slice(0, first).map(s => s.text).join('');
        if (first > 0 && segments[first - 1].decimalSeparator === true) {
            const chars = characters(prefix);
            chars.pop();
            prefix = chars.join('');
        }
        const lead = characters(prefix).reverse();
        let symbol = 0;
        while (symbol < lead.length && lead[symbol] !== '-' && lead[symbol] !== '\u2212' && LoomCounterText.isCurrencyPart(lead[symbol])) symbol++;
        const positive = { value, places, digits, negative: false };
        if (!(symbol < lead.length && (lead[symbol] === '-' || lead[symbol] === '\u2212'))) return positive;
        if (symbol > 0 && isWhitespace(lead[symbol - 1])) return positive;
        if (symbol + 1 < lead.length && (isLetter(lead[symbol + 1]) || isNumber(lead[symbol + 1]))) return positive;
        return { value: value === 0 ? 0 : -value, places, digits, negative: true };
    }

    static isCurrencyPart(ch) {
        return isCurrencySymbol(ch) || isLetter(ch) || isWhitespace(ch) || ch === '.' || ch === '%' || ch === '\u066A'
            || [...ch].every(s => FORMAT.test(s));
    }

    static isGrouped(segments, point) {
        if (!(point >= 5)) return false;
        for (let i = point - 3; i < point; i++) if (!segments[i].numeric) return false;
        if (!segments[point - 5].numeric) return false;
        const group = segments[point - 4].text;
        return group !== segments[point].text && GROUPS.includes(group);
    }

    static decimalPoint(segments) {
        const separators = [];
        for (let i = 1; i < segments.length - 1; i++) {
            if ((segments[i].text === '.' || segments[i].text === ',') && segments[i - 1].numeric && segments[i + 1].numeric) separators.push(i);
        }
        if (separators.length === 0) return null;
        const last = separators[separators.length - 1];
        if (separators.filter(i => segments[i].text === segments[last].text).length !== 1) return null;
        let fractionDigits = 0;
        for (let i = last + 1; i < segments.length && segments[i].numeric; i++) fractionDigits++;
        const firstChar = characters(segments[last - 1].text)[0];
        const zeroWhole = (firstChar === undefined ? null : decimal(firstChar)) === 0 && (last < 2 || !segments[last - 2].numeric);
        return fractionDigits !== 3 || zeroWhole || LoomCounterText.isGrouped(segments, last) ? last : null;
    }
}
