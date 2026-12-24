import { Value } from './Value.js';
import { characters, sortBy } from './swift.js';

export class NSRange {
    constructor(location, length) {
        this.location = location;
        this.length = length;
    }
    get upperBound() { return this.location + this.length; }
    contains(i) { return i >= this.location && i < this.location + this.length; }
    clone() { return new NSRange(this.location, this.length); }
    equals(o) { return o != null && o.location === this.location && o.length === this.length; }
    hash() { return (Math.imul(this.location, 31) + this.length) >>> 0; }
}

const ASCII = /^[\x00-\x7f]*$/;
const PLAIN_ASCII = /^[\x00-\x0c\x0e-\x7f]*$/;
const ASCII_SINGLETONS = /[\u037e\u1fef\u212a]/;

export function swiftStringContains(text, part) {
    if (part.length === 0) return true;
    const at = text.indexOf(part);
    const asciiPart = ASCII.test(part);
    if (asciiPart && PLAIN_ASCII.test(text)) return at >= 0;
    if (at < 0 && asciiPart && !ASCII_SINGLETONS.test(text)) return false;
    const hay = characters(text).map(c => c.normalize('NFC'));
    const needle = characters(part).map(c => c.normalize('NFC'));
    return elementIndex(hay, needle) >= 0;
}

function elementIndex(hay, needle) {
    const n = needle.length;
    if (n === 0) return 0;
    const failure = new Array(n).fill(0);
    let k = 0;
    for (let i = 1; i < n; i++) {
        while (k > 0 && needle[i] !== needle[k]) k = failure[k - 1];
        if (needle[i] === needle[k]) k += 1;
        failure[i] = k;
    }
    let matched = 0;
    for (let i = 0; i < hay.length; i++) {
        while (matched > 0 && hay[i] !== needle[matched]) matched = failure[matched - 1];
        if (hay[i] === needle[matched]) matched += 1;
        if (matched === n) return i - n + 1;
    }
    return -1;
}

function utf16PrefixRepaired(s, n) {
    if (s.length <= n) return s;
    const cut = s.slice(0, Math.max(0, n));
    const last = cut.length > 0 ? cut.charCodeAt(cut.length - 1) : 0;
    return last >= 0xd800 && last <= 0xdbff ? cut.slice(0, -1) + '\ufffd' : cut;
}

export class LoomMarkdown {
    constructor(string, bold, links) {
        this.string = string;
        this.bold = bold;
        this.links = links;
    }

    clone() {
        return new LoomMarkdown(this.string, this.bold.map(r => r.clone ? r.clone() : new NSRange(r.location, r.length)),
            this.links.map(l => ({ range: new NSRange(l.range.location, l.range.length), target: l.target })));
    }

    static linksOnly = 'links';

    static needsParsing(text, bold = true) {
        return LoomMarkdown.mayHoldMarkers(text, false, bold) && (text.includes('[') || (bold && swiftStringContains(text, '**')));
    }

    static mayHoldMarkers(text, rich, bold = true) {
        for (let i = 0; i < text.length; i++) {
            switch (text.charCodeAt(i)) {
                case 0x5b: return true;
                case 0x2a: if (rich || bold) return true; break;
                case 0x60: case 0x7e: case 0x7c: case 0x5c: if (rich) return true; break;
                case 0x1fef: if (rich) return true; break;
                default: break;
            }
        }
        return false;
    }

    static parseBold(text, links = [], literalStars = new Set()) {
        const length = text.length;
        const nextMarker = from => {
            let start = from;
            while (start < length) {
                const found = text.indexOf('**', start);
                if (found < 0) return null;
                if (literalStars.size === 0) return found;
                const literal = literalStars.has(found + 1) ? found + 1 : literalStars.has(found) ? found : -1;
                if (literal < 0) return found;
                start = literal + 1;
            }
            return null;
        };
        let output = '';
        const bold = [];
        let cursor = 0;
        let offset = 0;
        let inside = false;
        const markers = [];
        let location;
        while ((location = nextMarker(cursor)) !== null) {
            const count = location - cursor;
            if (count > 0) {
                output += text.slice(cursor, location);
                if (inside) {
                    const last = bold.length > 0 ? bold[bold.length - 1] : null;
                    if (last !== null && last.location + last.length === offset) {
                        last.length += count;
                    } else {
                        bold.push(new NSRange(offset, count));
                    }
                }
                offset += count;
            }
            if (links.length > 0) markers.push(new NSRange(location, 2));
            cursor = location + 2;
            inside = !inside;
        }
        if (cursor < length) output += text.slice(cursor);
        let index = 0;
        let removed = 0;
        const position = boundary => {
            while (index < markers.length && markers[index].upperBound <= boundary) {
                removed += markers[index].length;
                index += 1;
            }
            const partial = index < markers.length ? Math.max(0, boundary - markers[index].location) : 0;
            return boundary - removed - partial;
        };
        const adjusted = [];
        for (const link of links) {
            const start = position(link.range.location);
            const end = position(link.range.location + link.range.length);
            LoomMarkdown.appendLink(link.target, new NSRange(start, end - start), adjusted);
        }
        return new LoomMarkdown(output, bold, adjusted);
    }

    static parse(text, detectBold = true) {
        if (!LoomMarkdown.needsParsing(text, detectBold)) return new LoomMarkdown(text, [], []);
        if (!text.includes('[')) return LoomMarkdown.parseBold(text);
        let out = '';
        const links = [];
        let offset = 0;
        const literalStars = new Set();
        LoomMarkdown.forEachSourceRun(text, true, (source, target) => {
            const label = target === null ? source : LoomMarkdown.unescape(source, p => literalStars.add(offset + p));
            const length = label.length;
            if (target !== null) LoomMarkdown.appendLink(target, new NSRange(offset, length), links);
            out += label;
            offset += length;
        });
        return detectBold ? LoomMarkdown.parseBold(out, links, literalStars) : new LoomMarkdown(out, [], links);
    }

    static forEachLinkRun(text, keepUnmatchedBrackets = true, append) {
        if (typeof keepUnmatchedBrackets === 'function') {
            append = keepUnmatchedBrackets;
            keepUnmatchedBrackets = true;
        }
        LoomMarkdown.forEachSourceRun(text, keepUnmatchedBrackets, (source, target) => {
            append(target === null ? source : LoomMarkdown.unescape(source), target);
        });
    }

    static forEachSourceRun(text, keepUnmatchedBrackets = true, append) {
        const marker = keepUnmatchedBrackets ? '](' : '[';
        if (!text.includes(marker)) {
            if (text.length > 0) append(text, null);
            return;
        }
        const count = text.length;
        const piece = (lo, hi) => text.slice(lo, hi);
        const plain = (lo, hi) => {
            let start = lo;
            if (!keepUnmatchedBrackets) {
                for (let i = lo; i < hi; i++) {
                    if (text.charCodeAt(i) !== 0x5b) continue;
                    if (start < i) append(piece(start, i), null);
                    start = i + 1;
                }
            }
            if (start < hi) {
                append(start === 0 && hi === count ? text : piece(start, hi), null);
            }
        };
        let start = 0;
        for (const link of LoomMarkdown.links(text)) {
            plain(start, link.open);
            append(piece(link.open + 1, link.close), LoomMarkdown.unescape(piece(link.close + 2, link.end)));
            start = link.end + 1;
        }
        plain(start, count);
    }

    static codeInteriors(units) {
        const at = unitReader(units);
        const n = units.length;
        const interior = new Array(n).fill(false);
        let i = 0;
        while (i < n) {
            if (at(i) === 96 && !escapedTerminator(at, i)) {
                let close = i + 1;
                while (close < n && at(close) !== 96) close += 1;
                if (!(close < n)) break;
                if (close > i + 1) {
                    for (let position = i + 1; position < close; position++) interior[position] = true;
                    i = close + 1;
                } else {
                    i = close;
                }
            } else {
                i += 1;
            }
        }
        return interior;
    }

    static links(units, ignoringCode = false) {
        const at = unitReader(units);
        const n = units.length;
        const isEscaped = i => escapedTerminator(at, i);
        const code = ignoringCode ? LoomMarkdown.codeInteriors(units) : [];
        const usable = i => !ignoringCode || !code[i];
        const links = [];
        let start = 0;
        let opens = [];
        const targets = new LinkTargets();
        for (let i = 0; i < n; i++) {
            if (i < start) continue;
            if (!usable(i)) continue;
            const u = at(i);
            if (u === 91 && !isEscaped(i)) {
                opens.push(i);
                continue;
            }
            if (u !== 93 || isEscaped(i) || opens.length === 0) continue;
            const open = opens.pop();
            if (!(i + 1 < n && at(i + 1) === 40)) continue;
            let first = -1;
            for (let j = i + 2; j < n; j++) {
                if (usable(j) && at(j) === 41 && !isEscaped(j)) { first = j; break; }
            }
            if (first < 0) break;
            const end = targets.end(units, i + 1, first, usable);
            links.push({ open, close: i, end });
            opens = [];
            start = end + 1;
        }
        return links;
    }

    static appendLink(target, range, links) {
        if (range.length <= 0) return;
        const last = links.length > 0 ? links[links.length - 1] : null;
        if (last !== null && last.range.location + last.range.length === range.location && last.target === target) {
            last.range.length += range.length;
        } else {
            links.push({ range, target });
        }
    }

    static isASCIIPunctuation(unit) {
        return (unit >= 33 && unit <= 47) || (unit >= 58 && unit <= 64) || (unit >= 91 && unit <= 96) || (unit >= 123 && unit <= 126);
    }

    static unescape(text, literalStar = () => {}) {
        const firstEscape = text.indexOf('\\');
        if (firstEscape < 0) return text;
        let result = text.slice(0, firstEscape);
        const n = text.length;
        let i = firstEscape;
        while (i < n) {
            const unit = text.charCodeAt(i);
            if (unit === 0x5c && i + 1 < n) {
                const next = text.charCodeAt(i + 1);
                if (!LoomMarkdown.isASCIIPunctuation(next)) result += '\\';
                if (next === 0x2a) literalStar(result.length);
                result += text[i + 1];
                i += 2;
            } else {
                result += text[i];
                i += 1;
            }
        }
        return result;
    }
}

function unitReader(units) {
    return typeof units === 'string' ? i => units.charCodeAt(i) : i => units[i];
}

function escapedTerminator(at, index) {
    let slashes = 0;
    let cursor = index;
    while (cursor > 0 && at(cursor - 1) === 92) {
        slashes += 1;
        cursor -= 1;
    }
    return slashes % 2 === 1;
}

export class LinkTargets {
    constructor() {
        this.pairs = null;
    }

    clone() {
        const t = new LinkTargets();
        t.pairs = this.pairs === null ? null : new Map(this.pairs);
        return t;
    }

    end(units, open, firstClose, usable = () => true) {
        const at = unitReader(units);
        let nested = false;
        for (let i = open + 1; i < firstClose; i++) {
            if (at(i) === 40) { nested = true; break; }
        }
        if (!nested) return firstClose;
        if (this.pairs === null) this.pairs = LinkTargets.pairs(units, usable);
        return this.pairs.get(open) ?? firstClose;
    }

    static pairs(units, usable = () => true) {
        const at = unitReader(units);
        const pairs = new Map();
        let opens = [];
        for (let i = 0; i < units.length; i++) {
            if (!usable(i)) continue;
            const u = at(i);
            if (u === 9 || u === 10 || u === 13 || u === 32) {
                opens = [];
            } else if (u === 40 && !escapedTerminator(at, i)) {
                opens.push(i);
            } else if (u === 41 && !escapedTerminator(at, i)) {
                if (opens.length > 0) pairs.set(opens.pop(), i);
            }
        }
        return pairs;
    }
}

function uuidHex() {
    if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID().replaceAll('-', '').toUpperCase();
    let s = '';
    for (let i = 0; i < 32; i++) s += Math.floor(Math.random() * 16).toString(16).toUpperCase();
    return s;
}

export class LoomMarkdownTemplate {
    constructor() {
        this.prefix = 'LMMDVALUE' + uuidHex();
        this.values = [];
        this.remainingUnits = 400_000;
    }

    insert(value) {
        if (!(this.values.length < 256 && this.remainingUnits > 0)) return '';
        const text = utf16PrefixRepaired(value, this.remainingUnits);
        this.remainingUnits -= text.length;
        const marker = this.prefix + `N${this.values.length}END`;
        this.values.push([marker, text]);
        return marker;
    }

    plainRuns(template, emphasizeLinks = false) {
        const parsed = LoomMarkdown.parse(template);
        const source = parsed.string;
        let emphasis = parsed.bold.slice();
        if (emphasizeLinks) {
            emphasis.push(...parsed.links.map(l => l.range));
            sortBy(emphasis, (a, b) => a.location < b.location);
        }
        const runs = [];
        let remaining = 400_000;
        const append = (location, length, bold) => {
            if (!(length > 0 && remaining > 0)) return;
            const text = this.substitute(source.substring(location, location + length), remaining);
            const bounded = utf16PrefixRepaired(text, remaining);
            remaining -= bounded.length;
            runs.push(Value.record({ text: Value.string(bounded), bold: Value.bool(bold) }));
        };
        let cursor = 0;
        for (const range of emphasis) {
            const upper = range.location + range.length;
            if (cursor < range.location) {
                append(cursor, range.location - cursor, false);
                cursor = range.location;
            }
            if (cursor < upper) {
                append(cursor, upper - cursor, true);
                cursor = upper;
            }
        }
        append(cursor, source.length - cursor, false);
        return Value.list(runs);
    }

    substituted(text) {
        return this.substitute(text, 400_000);
    }

    substitute(text, limit) {
        for (const [marker, value] of this.values) {
            let end = text.length;
            while (end > 0) {
                const from = end - marker.length;
                if (from < 0) break;
                const location = text.lastIndexOf(marker, from);
                if (location < 0) break;
                const available = Math.max(0, limit - text.length + marker.length);
                text = text.slice(0, location) + utf16PrefixRepaired(value, available) + text.slice(location + marker.length);
                end = location;
            }
        }
        return text;
    }
}
