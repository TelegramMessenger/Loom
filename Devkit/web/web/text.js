const ELLIPSIS = '\u2026';
const MAX_TEXT = 1 << 20;
const WORD = 48;

const SYSTEM = 'system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, "Noto Sans", sans-serif, "Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji"';
const MONO = 'ui-monospace, Menlo, Consolas, "DejaVu Sans Mono", "Liberation Mono", monospace';
const SERIF = 'ui-serif, Georgia, "Times New Roman", "DejaVu Serif", serif';
const FAMILIES = {
    '.SystemUIFont': SYSTEM,
    '.AppleSystemUIFont': SYSTEM,
    '.AppleSystemUIFontRounded': `ui-rounded, "SF Pro Rounded", ${SYSTEM}`,
    'Menlo': MONO,
    'Consolas': MONO,
    'DejaVu Sans Mono': MONO,
    'Times New Roman': `ui-serif, "Times New Roman", Georgia, "DejaVu Serif", serif`,
    'Georgia': SERIF,
    'DejaVu Serif': SERIF,
};

const graphemes = typeof Intl !== 'undefined' && Intl.Segmenter ? new Intl.Segmenter(undefined, { granularity: 'grapheme' }) : null;
const encoder = new TextEncoder();

export function finite(v) { return Number.isFinite(v) ? Math.min(1e6, Math.max(-1e6, v)) : 0; }

function family(name) {
    if (FAMILIES[name]) return FAMILIES[name];
    return `"${String(name).replace(/"/g, '')}", ${SYSTEM}`;
}

export function color(packed) {
    const r = (packed >>> 24) & 255, g = (packed >>> 16) & 255, b = (packed >>> 8) & 255, a = packed & 255;
    return a === 255 ? `rgb(${r},${g},${b})` : `rgba(${r},${g},${b},${(a / 255).toFixed(4)})`;
}

export function alpha(packed) { return (packed & 255) / 255; }

function utf8Length(text) {
    let bytes = 0;
    for (let i = 0; i < text.length; i++) {
        const c = text.charCodeAt(i);
        if (c < 0x80) bytes += 1;
        else if (c < 0x800) bytes += 2;
        else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length && (text.charCodeAt(i + 1) & 0xfc00) === 0xdc00) {
            bytes += 4;
            i++;
        } else bytes += 3;
    }
    return bytes;
}

export function rightToLeft(text) {
    for (let i = 0; i < text.length; i++) {
        const c = text.charCodeAt(i);
        if ((c >= 0x590 && c <= 0x8ff) || (c >= 0xfb1d && c <= 0xfdff) || (c >= 0xfe70 && c <= 0xfefc)) return true;
    }
    return false;
}

function isSpace(c) { return c === 0x20 || c === 0x09 || c === 0x0a || c === 0x0d || c === 0xa0 || c === 0x3000 || (c >= 0x2000 && c <= 0x200b); }

function isWide(c) {
    return (c >= 0x2e80 && c <= 0x9fff) || (c >= 0xac00 && c <= 0xd7af) || (c >= 0xf900 && c <= 0xfaff) || (c >= 0xff00 && c <= 0xffef) || (c >= 0x20000 && c <= 0x3134f);
}

function isClosing(c) { return ',.;:!?)]}\u3001\u3002\uff0c\uff0e\uff1a\uff1b\uff01\uff1f\uff09\u300d\u300f\u3011'.includes(String.fromCodePoint(c)); }

function isOpening(c) { return '([{\u300c\u300e\u3010\uff08'.includes(String.fromCodePoint(c)); }

function graphemeCuts(text) {
    const cuts = [];
    if (graphemes) {
        for (const s of graphemes.segment(text)) cuts.push(s.index);
    } else {
        for (let i = 0; i < text.length; i++) if ((text.charCodeAt(i) & 0xfc00) !== 0xdc00) cuts.push(i);
    }
    cuts.push(text.length);
    return cuts;
}

export function lineBreaks(text) {
    const breaks = [];
    let previous = -1, index = 0;
    for (const ch of text) {
        const c = ch.codePointAt(0);
        if (previous === 0x0a || (previous === 0x0d && c !== 0x0a)) breaks.push(index);
        else if (previous >= 0 && !isSpace(c) && !isClosing(c)) {
            if (isSpace(previous) || previous === 0x2d || previous === 0x2010 || previous === 0x2013 || previous === 0x2014 || previous === 0x2f ||
                ((isWide(previous) || isWide(c)) && !isOpening(previous))) breaks.push(index);
        }
        previous = c;
        index += ch.length;
    }
    if (text.length > 0) breaks.push(text.length);
    return breaks;
}

class Source {
    constructor(text) {
        this.text = text;
        const units = text.length;
        this.toByte = new Int32Array(units + 1);
        let bytes = 0;
        for (let i = 0; i < units; i++) {
            this.toByte[i] = bytes;
            const c = text.charCodeAt(i);
            if (c < 0x80) bytes += 1;
            else if (c < 0x800) bytes += 2;
            else if (c >= 0xd800 && c <= 0xdbff && i + 1 < units && (text.charCodeAt(i + 1) & 0xfc00) === 0xdc00) {
                this.toByte[i + 1] = bytes;
                bytes += 4;
                i++;
            } else bytes += 3;
        }
        this.toByte[units] = bytes;
        this.bytes = bytes;
        this.toUnit = new Int32Array(bytes + 1).fill(-1);
        for (let i = units; i >= 0; i--) this.toUnit[this.toByte[i]] = i;
        for (let b = 1; b <= bytes; b++) if (this.toUnit[b] < 0) this.toUnit[b] = this.toUnit[b - 1];
    }

    unit(byte) { return this.toUnit[Math.max(0, Math.min(this.bytes, byte))]; }
    byte(unit) { return this.toByte[Math.max(0, Math.min(this.text.length, unit))]; }
    slice(from, to) { return this.text.slice(this.unit(from), this.unit(to)); }
    boundary(byte) { return this.byte(this.unit(byte)) === byte; }

    trimmed(start, end) {
        const kept = this.slice(start, end).replace(/\s+$/u, '');
        return [start, this.byte(this.unit(start) + kept.length)];
    }
}

class Style {
    constructor(fields) { Object.assign(this, fields); }

    get font() {
        if (!this._font) {
            const weight = Math.round(Math.min(900, Math.max(100, this.weight)));
            this._font = `${this.italic ? 'italic ' : ''}${weight} ${this.size}px ${family(this.family)}`;
        }
        return this._font;
    }

    get key() { return this._key ??= `${this.font}|${this.kern}|${this.tabular ? 1 : 0}`; }
}

class Run {
    constructor(engine, start, end, text, style, gap) {
        this.start = start;
        this.end = end;
        this.text = text.replace(/[\n\r]/g, ' ');
        this.style = style;
        this.gap = gap;
        this.width = engine.width(style, this.text);
        this.rtl = rightToLeft(this.text);
        this.x = 0;
        this.engine = engine;
    }

    get grid() { return this._grid ??= this.engine.grid(this.style, this.text); }

    at(unit) {
        const { cuts, xs } = this.grid;
        let low = 0, high = cuts.length - 1;
        while (low < high) {
            const mid = (low + high + 1) >> 1;
            if (cuts[mid] <= unit) low = mid;
            else high = mid - 1;
        }
        return this.rtl ? this.x + this.width - xs[low] : this.x + xs[low];
    }

    edges(k) {
        const { xs } = this.grid;
        return this.rtl ? [this.x + this.width - xs[k + 1], this.x + this.width - xs[k]] : [this.x + xs[k], this.x + xs[k + 1]];
    }
}

class Segment {
    constructor(x, width, start, len, runs, text = '') {
        this.x = x;
        this.width = width;
        this.start = start;
        this.len = len;
        this.runs = runs;
        this.text = text;
    }

    offset(source, index) {
        if (!this.runs) return index >= this.len ? this.width : 0;
        if (this.rtl) {
            const run = this.runs.find(r => index < r.end) ?? this.runs[this.runs.length - 1];
            return run.at(this.unitIn(source, run, Math.min(index, run.end)));
        }
        if (index >= this.len) return this.width;
        if (index <= 0) return 0;
        for (const run of this.runs) {
            if (index < run.end) return index <= run.start ? run.x : run.at(this.unitIn(source, run, index));
        }
        return this.width;
    }

    unitIn(source, run, index) {
        if (this.own) return this.own.unit(index) - this.own.unit(run.start);
        return source.unit(this.start + index) - source.unit(this.start + run.start);
    }

    byteIn(source, run, unit) {
        if (this.own) return this.own.byte(this.own.unit(run.start) + unit);
        return source.byte(source.unit(this.start + run.start) + unit) - this.start;
    }

    clusters(source) {
        if (this._clusters) return this._clusters;
        const clusters = [];
        for (const run of this.runs ?? []) {
            const { cuts } = run.grid;
            for (let k = 0; k + 1 < cuts.length; k++) {
                const [left, right] = run.edges(k);
                clusters.push({ index: this.byteIn(source, run, cuts[k]), left, right, backward: false, glyphs: 1, first: run.text.slice(cuts[k], cuts[k + 1]) });
            }
        }
        clusters.sort((a, b) => a.index - b.index);
        const touches = (a, b) => Math.abs(a - b) < 0.01;
        for (let i = 0; i < clusters.length; i++) {
            const first = clusters[i].first.length > 0 ? String.fromCodePoint(clusters[i].first.codePointAt(0)) : '';
            clusters[i].backward = /^[\p{Alphabetic}\p{N}]/u.test(first)
                ? /^\p{Alphabetic}/u.test(first) && rightToLeft(first)
                : !!this.rtl || (i + 1 < clusters.length && touches(clusters[i + 1].right, clusters[i].left)) || (i > 0 && touches(clusters[i - 1].left, clusters[i].right));
        }
        this._clusters = clusters;
        return clusters;
    }

    stops(source) {
        const out = [];
        for (const run of this.runs) {
            const { cuts } = run.grid;
            for (let k = 0; k < cuts.length; k++) {
                const byte = this.byteIn(source, run, cuts[k]);
                out.push([byte, run.rtl ? run.x + run.width - run.grid.xs[k] : run.x + run.grid.xs[k]]);
            }
        }
        return out;
    }
}

class Line {
    constructor(start, end, width, segments) {
        this.start = start;
        this.end = end;
        this.width = width;
        this.segments = segments;
    }

    x(source, index) {
        for (const s of this.segments) {
            if (index < s.start + s.len) return s.x + s.offset(source, Math.max(0, index - s.start));
        }
        const last = this.segments[this.segments.length - 1];
        return last ? last.x + last.offset(source, last.len) : 0;
    }

    index(source, x) {
        const last = this.segments[this.segments.length - 1];
        const after = !last || x >= last.x + last.width;
        if (after || x < 0) return after === (this.x(source, this.start) > this.x(source, this.end)) ? this.start : this.end;
        for (const s of this.segments) {
            if (x < s.x + s.width) {
                const local = x - s.x;
                if (!s.runs) return local * 2 < s.width ? s.start : s.start + s.len;
                if (s.len === 0) return s.start;
                let best = 0, distance = Infinity;
                for (const [byte, at] of s.stops(source)) {
                    const d = Math.abs(at - local);
                    if (d < distance) {
                        distance = d;
                        best = byte;
                    }
                }
                return s.start + Math.min(best, s.len);
            }
        }
        return this.end;
    }

    glyph(source, index) {
        let i = -1;
        while (i + 1 < this.segments.length && this.segments[i + 1].start <= index) i++;
        if (i < 0) return { left: 0, right: 0, start: index, glyphs: 0, backwards: false };
        const s = this.segments[i];
        if ((s.len === 0 && index === s.start) || (!s.runs && index < s.start + s.len)) {
            return { left: s.x, right: s.x + s.width, start: s.start, glyphs: 1, backwards: !!s.rtl };
        }
        if (index < s.start + s.len) {
            const clusters = s.clusters(source);
            let at = 0;
            while (at < clusters.length && clusters[at].index <= index - s.start) at++;
            at = Math.max(0, at - 1);
            const c = clusters[at];
            if (c) return { left: s.x + c.left, right: s.x + c.right, start: s.start + (at === 0 ? 0 : c.index), glyphs: c.glyphs, backwards: c.backward };
        }
        const x = s.x + (s.len === 0 ? 0 : s.offset(source, s.len));
        return { left: x, right: x, start: index, glyphs: 0, backwards: !!s.rtl };
    }

    extents(source, from, to) {
        const extents = [];
        for (const s of this.segments) {
            if (!(s.len > 0 && s.start < to && from < s.start + s.len)) continue;
            const a = s.offset(source, Math.max(0, from - s.start)), b = s.offset(source, Math.min(to, s.start + s.len) - s.start);
            extents.push([s.x + Math.min(a, b), s.x + Math.max(a, b)]);
        }
        extents.sort((a, b) => a[0] - b[0]);
        const joined = [];
        for (const next of extents) {
            const last = joined[joined.length - 1];
            if (last && next[0] - last[1] < 0.01) last[1] = Math.max(last[1], next[1]);
            else joined.push(next);
        }
        return joined;
    }

    extent(source, start, end) {
        let left = Infinity, right = -Infinity, trailing = 0;
        const add = (a, b) => {
            left = Math.min(left, a);
            right = Math.max(right, b);
        };
        for (const s of this.segments) {
            if (s.len === 0) {
                if (s.start >= start && s.start < end) add(s.x, s.x + s.width);
                continue;
            }
            if (s.start >= end || s.start + s.len <= start) continue;
            if (!s.runs) {
                if (s.gap > 0 && s.start + s.len > start && s.start + s.len <= end) trailing += s.gap;
                add(s.x, s.x + s.width - s.gap);
                continue;
            }
            for (const run of s.runs) {
                const runEnd = s.start + run.end;
                if (run.gap > 0 && runEnd > start && runEnd <= end) trailing += run.gap;
                const { cuts } = run.grid;
                for (let k = 0; k + 1 < cuts.length; k++) {
                    const byte = s.start + s.byteIn(source, run, cuts[k]);
                    if (byte >= start && byte < end) {
                        const [a, b] = run.edges(k);
                        add(s.x + a, s.x + b);
                    }
                }
            }
        }
        return left > right ? { left: 0, right: 0, gap: 0 } : { left, right, gap: trailing };
    }
}

function slabs(positions, end) {
    const owners = [];
    for (let i = 0; i < positions.length; i++) {
        const next = i + 1 < positions.length ? positions[i + 1][0] : end;
        if (next > positions[i][0]) owners.push(positions[i]);
    }
    owners.sort((a, b) => a[0] - b[0]);
    const out = [];
    for (let i = 0; i < owners.length; i++) {
        const [x, selected] = owners[i];
        if (!selected) continue;
        const left = i === 0 ? -100000 : x;
        const right = i + 1 < owners.length ? owners[i + 1][0] : 100000;
        const last = out[out.length - 1];
        if (last && last[1] === left) last[1] = right;
        else if (left < right) out.push([left, right]);
    }
    return out;
}

export class TextEngine {
    constructor() {
        this.context = makeCanvas(4, 4).getContext('2d');
        this.blocks = new Map();
        this.next = 0;
        this.widths = new Map();
        this.grids = new Map();
        this.faces = new Map();
        this.features = new Map();
        this.clusters = [];
        this.breakList = [];
        this.reset();
    }

    reset() {
        this.pieces = [];
        this.spans = [];
        this.bytes = 0;
        this.rows = [];
        this.baseStyle = null;
    }

    measure(font, text) {
        if (text.length === 0) return 0;
        const key = font + '|' + text;
        let width = this.widths.get(key);
        if (width === undefined) {
            const ctx = this.context;
            ctx.font = font;
            if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
            width = ctx.measureText(text).width;
            if (this.widths.size > 100000) this.widths.clear();
            this.widths.set(key, width);
        }
        return width;
    }

    words(style, text) {
        const out = [];
        const pattern = style.tabular ? /\s+|[0-9]|[^\s0-9]+/g : /\s+|[^\s]+/g;
        for (const m of text.matchAll(pattern)) {
            const word = m[0], at = m.index;
            if (word.length <= WORD) {
                out.push([at, at + word.length]);
                continue;
            }
            const cuts = graphemeCuts(word);
            let from = 0;
            for (const cut of cuts) {
                if (cut - from >= WORD || (cut === word.length && cut > from)) {
                    out.push([at + from, at + cut]);
                    from = cut;
                }
            }
        }
        return out;
    }

    wordWidth(style, word) {
        if (style.tabular && word.length === 1 && word >= '0' && word <= '9') return this.measure(style.font, '0');
        return this.measure(style.font, word);
    }

    width(style, text) {
        if (text.length === 0) return 0;
        let width = 0;
        for (const [a, b] of this.words(style, text)) width += this.wordWidth(style, text.slice(a, b));
        if (style.kern !== 0) width += style.kern * (graphemeCuts(text).length - 1);
        return width;
    }

    grid(style, text) {
        const key = style.key + '|' + text;
        let found = this.grids.get(key);
        if (found) return found;
        const cuts = graphemeCuts(text);
        const xs = new Float64Array(cuts.length);
        const words = this.words(style, text);
        let w = 0, base = 0, k = 0;
        for (let i = 0; i < cuts.length; i++) {
            const cut = cuts[i];
            while (w < words.length && words[w][1] <= cut) {
                base += this.wordWidth(style, text.slice(words[w][0], words[w][1]));
                w++;
            }
            let x = base;
            if (w < words.length && words[w][0] < cut) {
                x += this.measure(style.font, text.slice(words[w][0], cut));
            }
            xs[i] = x + style.kern * k;
            k++;
        }
        found = { cuts, xs };
        if (this.grids.size > 20000) this.grids.clear();
        this.grids.set(key, found);
        return found;
    }

    face(style) {
        let found = this.faces.get(style.font);
        if (!found) {
            const ctx = this.context;
            ctx.font = style.font;
            const m = ctx.measureText('Hg');
            const ascent = m.fontBoundingBoxAscent ?? m.actualBoundingBoxAscent ?? style.size * 0.8;
            const descent = m.fontBoundingBoxDescent ?? m.actualBoundingBoxDescent ?? style.size * 0.2;
            const cap = ctx.measureText('H').actualBoundingBoxAscent ?? style.size * 0.7;
            found = { ascent: ascent / style.size, descent: Math.abs(descent) / style.size, cap: cap / style.size };
            this.faces.set(style.font, found);
        }
        return { ascent: found.ascent * style.size, descent: found.descent * style.size, cap_height: found.cap * style.size };
    }

    style(familyName, size, weight, flags, ink, gap, kern) {
        flags >>>= 0;
        const tags = this.features.get(flags >>> 16) ?? [];
        return new Style({
            family: familyName,
            size: Math.min(400, Math.max(1, finite(size))),
            weight: Math.min(900, Math.max(100, finite(weight))),
            italic: (flags & 1) !== 0,
            underline: (flags & 2) !== 0,
            strike: (flags & 4) !== 0,
            tabular: (flags & 8) !== 0 || tags.includes('tnum'),
            color: ink >>> 0,
            gap: Math.max(0, finite(gap)),
            kern: finite(kern),
            attachment: null,
        });
    }

    shape(text, familyName, size, weight, flags, kern) {
        this.clusters = [];
        if (text.length === 0 || utf8Length(text) > MAX_TEXT) return 0;
        const style = this.style(familyName, size, weight, flags, 0, 0, kern);
        const { cuts, xs } = this.grid(style, text.replace(/[\n\r]/g, ' '));
        for (let i = 0; i + 1 < cuts.length; i++) {
            const piece = text.slice(cuts[i], cuts[i + 1]);
            this.clusters.push({ start: cuts[i], length: cuts[i + 1] - cuts[i], advance: Math.fround(xs[i + 1] - xs[i]), rtl: rightToLeft(piece) });
        }
        return this.clusters.length;
    }

    cluster(index) { return this.clusters[index >>> 0] ?? { start: 0, length: 0, advance: 0, rtl: false }; }

    breaks(text) {
        this.breakList = lineBreaks(text);
        return this.breakList.length;
    }

    break(index) { return this.breakList[index >>> 0] ?? 0; }

    setFeatures(set, tags) { this.features.set(set >>> 0, tags.split(',')); }

    metrics(familyName, size, weight, flags) {
        const face = this.face(this.style(familyName, size, weight, flags, 0, 0, 0));
        return { ascent: Math.fround(face.ascent), descent: Math.fround(face.descent), cap_height: Math.fround(face.cap_height) };
    }

    begin() { this.reset(); }

    push(text, style) {
        const bytes = utf8Length(text);
        if (text.length === 0 || this.bytes + bytes > MAX_TEXT) return;
        this.pieces.push(text);
        this.spans.push({ start: this.bytes, end: this.bytes + bytes, style });
        this.bytes += bytes;
    }

    span(text, familyName, size, weight, flags, ink, gap, kern) {
        this.push(text, this.style(familyName, size, weight, flags, ink, gap, kern));
    }

    attachment(text, size, width, gap) {
        this.push(text, new Style({
            family: '.SystemUIFont', size: Math.min(400, Math.max(1, finite(size))), weight: 400, italic: false, underline: false, strike: false,
            tabular: false, color: 0, gap: Math.max(0, finite(gap)), kern: 0, attachment: Math.max(0, finite(width)),
        }));
    }

    base(familyName, size, weight, flags, ink) { this.baseStyle = this.style(familyName, size, weight, flags, ink, 0, 0); }

    line(start, end, truncated, head, tail) { this.rows.push([start >>> 0, end >>> 0, !!truncated, head >>> 0, tail >>> 0]); }

    end() {
        const base = this.baseStyle ?? this.spans[0]?.style ?? null;
        if (!base) {
            this.reset();
            return 0;
        }
        this.source = new Source(this.pieces.join(''));
        this.ranges = this.spans;
        const source = this.source;
        const place = (index, low) => {
            let at = Math.min(Math.max(index, low), Math.max(source.bytes, low));
            while (at < source.bytes && !source.boundary(at)) at++;
            return at;
        };
        const lines = this.rows.map(([a, b, cut, h, t]) => {
            const start = place(a, 0), end = place(b, start), head = Math.min(place(h, start), end);
            return this.layLine(start, end, cut ? [head, Math.min(place(t, head), end)] : null, base);
        });
        const face = this.face(base);
        const block = { lines, ascent: face.ascent, descent: face.descent, source };
        this.reset();
        return this.store(block);
    }

    store(block) {
        this.next = (this.next + 1) >>> 0 || 1;
        this.blocks.set(this.next, block);
        return this.next;
    }

    free(id) { this.blocks.delete(id >>> 0); }

    partition(list, predicate) {
        let low = 0, high = list.length;
        while (low < high) {
            const mid = (low + high) >> 1;
            if (predicate(list[mid])) low = mid + 1;
            else high = mid;
        }
        return low;
    }

    shapeRange(start, end) {
        const segments = [];
        const spans = this.ranges, source = this.source;
        let x = 0;
        let i = this.partition(spans, s => s.end <= start);
        while (i < spans.length && spans[i].start < end) {
            const first = spans[i].style;
            const from = Math.max(spans[i].start, start);
            let to = Math.min(spans[i].end, end);
            if (first.attachment !== null) {
                const segment = new Segment(x, first.attachment + first.gap, from, to - from, null);
                segment.gap = first.gap;
                segments.push(segment);
                x += segment.width;
                i++;
                continue;
            }
            const parts = [[from, to, first, spans[i].end > end ? 0 : first.gap]];
            i++;
            while (i < spans.length && spans[i].start < end && spans[i].style.attachment === null && spans[i].style.size === first.size && spans[i].style.kern === first.kern) {
                const next = Math.min(spans[i].end, end);
                parts.push([to, next, spans[i].style, spans[i].end > end ? 0 : spans[i].style.gap]);
                to = next;
                i++;
            }
            const runs = parts.map(([a, b, style, gap]) => new Run(this, a - from, b - from, source.slice(a, b), style, gap));
            const segment = this.place(x, from, to - from, runs, source.slice(from, to));
            x += segment.width;
            segments.push(segment);
        }
        return new Line(start, end, x, segments);
    }

    place(x, start, len, runs, text) {
        let width = 0;
        for (const run of runs) width += run.width + run.gap;
        const segment = new Segment(x, width, start, len, runs, text);
        segment.rtl = rightToLeft(text);
        let cursor = segment.rtl ? width : 0;
        for (const run of runs) {
            if (segment.rtl) {
                cursor -= run.width;
                run.x = cursor;
                cursor -= run.gap;
            } else {
                run.x = cursor;
                cursor += run.width + run.gap;
            }
        }
        return segment;
    }

    layLine(start, end, cut, base) {
        const source = this.source;
        if (!cut) {
            const line = this.shapeRange(start, end);
            const [a, b] = source.trimmed(start, end);
            if (b !== end) line.width = this.shapeRange(a, b).width;
            return line;
        }
        const head = this.shapeRange(start, cut[0]);
        let width = head.width;
        const segments = head.segments;
        const dots = this.place(width, cut[0], 0, [new Run(this, 0, 3, ELLIPSIS, base, 0)], ELLIPSIS);
        dots.own = new Source(ELLIPSIS);
        width += dots.width;
        segments.push(dots);
        const [a, b] = source.trimmed(cut[1], end);
        const tail = this.shapeRange(a, b);
        for (const segment of tail.segments) {
            segment.x += width;
            segments.push(segment);
        }
        width += tail.width;
        return new Line(start, end, width, segments);
    }

    block(id) { return this.blocks.get(id >>> 0) ?? null; }

    readLine(id, line, fallback, f) {
        const block = this.block(id);
        const found = block?.lines?.[line >>> 0];
        return found ? f(found, block) : fallback;
    }

    ascent(id) { return this.block(id)?.ascent ?? 0; }
    descent(id) { return this.block(id)?.descent ?? 0; }
    lineWidth(id, line) { return this.readLine(id, line, 0, l => l.width); }
    x(id, line, byte) { return this.readLine(id, line, 0, (l, b) => l.x(b.source, byte >>> 0)); }
    index(id, line, x) { return this.readLine(id, line, 0, (l, b) => l.index(b.source, finite(x))); }

    extent(id, line, start, end) {
        const found = this.readLine(id, line, null, (l, b) => l.extent(b.source, start >>> 0, end >>> 0));
        const e = found ?? { left: 0, right: 0, gap: 0 };
        return { left: Math.fround(e.left), right: Math.fround(e.right), gap: Math.fround(e.gap) };
    }

    glyph(id, line, byte) {
        const g = this.readLine(id, line, null, (l, b) => l.glyph(b.source, byte >>> 0)) ?? { left: 0, right: 0, start: 0, glyphs: 0, backwards: false };
        return { left: Math.fround(g.left), right: Math.fround(g.right), start: g.start >>> 0, glyphs: g.glyphs >>> 0, backwards: !!g.backwards };
    }

    rightToLeft(id, line) { return this.readLine(id, line, false, l => l.segments.some(s => !!s.rtl)); }

    extents(id, line, from, to) { return this.readLine(id, line, 0, (l, b) => l.extents(b.source, from >>> 0, to >>> 0).length); }

    extentEdge(id, line, from, to, index, end) {
        const found = this.readLine(id, line, null, (l, b) => l.extents(b.source, from >>> 0, to >>> 0)[index >>> 0] ?? null);
        return found ? Math.fround(end ? found[1] : found[0]) : 0;
    }

    passes(block, start, end, token) {
        const passes = [];
        const source = block.source;
        block.lines.forEach((row, line) => {
            row.segments.forEach((s, segment) => {
                if (!s.runs) return;
                const add = (part, clip = null) => passes.push({ line, segment, clip, ...part });
                if (s.len === 0) {
                    if (token && s.text.length > 0) add({ part: 'whole' });
                    return;
                }
                if (start >= end || start >= s.start + s.len || end <= s.start) return;
                if (start <= s.start && end >= s.start + s.len) {
                    add({ part: 'whole' });
                    return;
                }
                const selected = byte => byte >= start && byte < end;
                const glyphs = s.runs.map(run => {
                    const { cuts } = run.grid;
                    const list = [];
                    for (let k = 0; k + 1 < cuts.length; k++) list.push({ k, byte: s.start + s.byteIn(source, run, cuts[k]), x: s.x + run.edges(k)[0] });
                    return list;
                });
                if (s.runs.some(run => run.style.underline || run.style.strike)) {
                    const positions = glyphs.flat().map(g => [g.x, selected(g.byte)]).sort((a, b) => a[0] - b[0]);
                    for (const clip of slabs(positions, s.x + s.width)) add({ part: 'bars' }, clip);
                }
                s.runs.forEach((run, r) => {
                    const list = glyphs[r];
                    if (list.length === 0 || !list.some(g => selected(g.byte))) return;
                    if (list.every(g => selected(g.byte))) {
                        add({ part: 'glyphs', run: r, from: 0, to: list.length });
                        return;
                    }
                    let open = -1;
                    list.forEach((g, i) => {
                        if (selected(g.byte)) {
                            if (open < 0) open = i;
                        } else if (open >= 0) {
                            add({ part: 'glyphs', run: r, from: open, to: i });
                            open = -1;
                        }
                    });
                    if (open >= 0) add({ part: 'glyphs', run: r, from: open, to: list.length });
                });
            });
        });
        return passes;
    }

    piece(id, start, end, token) {
        const source = this.block(id);
        if (!source || source.passes) return { id: 0, count: 0 };
        const passes = this.passes(source, start >>> 0, end >>> 0, !!token);
        if (passes.length === 0) return { id: 0, count: 0 };
        const piece = { lines: [], passes, of: source, ascent: source.ascent, descent: source.descent, source: source.source };
        return { id: this.store(piece), count: passes.length };
    }

    pass(id, index) {
        const pass = this.block(id)?.passes?.[index >>> 0];
        if (!pass) return { line: 0, left: 0, right: 0 };
        return { line: pass.line, left: Math.fround(pass.clip ? pass.clip[0] : 0), right: Math.fround(pass.clip ? pass.clip[1] : 0) };
    }

    drawing(block, index) {
        if (block.passes) {
            const pass = block.passes[index];
            const line = pass && block.of.lines[pass.line];
            return line ? { segments: [line.segments[pass.segment]], pass } : null;
        }
        const line = block.lines[index];
        return line ? { segments: line.segments, pass: { part: 'whole' } } : null;
    }

    paint(ctx, id, index, x, baseline, scale, opacity, ink) {
        if (!(opacity > 0)) return;
        const block = this.block(id);
        const drawn = block && this.drawing(block, index >>> 0);
        if (!drawn) return;
        const { segments, pass } = drawn;
        ctx.save();
        ctx.translate(finite(x), finite(baseline));
        ctx.scale(finite(scale), finite(scale));
        ctx.textBaseline = 'alphabetic';
        ctx.textAlign = 'left';
        for (const s of segments) {
            if (!s.runs) continue;
            if (pass.part !== 'glyphs') {
                for (const run of s.runs) {
                    const style = run.style;
                    if (!style.underline && !style.strike) continue;
                    const a = s.offset(block.source, run.start), b = run.end >= Math.max(1, s.len) ? s.width : s.offset(block.source, run.end);
                    const fill = ink ?? style.color;
                    ctx.globalAlpha = opacity * alpha(fill);
                    ctx.fillStyle = color(fill | 255);
                    const left = s.x + Math.min(a, b), width = Math.abs(b - a);
                    const thickness = Math.max(style.size / 14, 1 / Math.max(scale, 1e-6));
                    if (style.underline) ctx.fillRect(left, style.size * 0.12, width, thickness);
                    if (style.strike) ctx.fillRect(left, -style.size * 0.28, width, thickness);
                }
            }
            if (pass.part === 'bars') continue;
            s.runs.forEach((run, r) => {
                if (pass.part === 'glyphs' && pass.run !== r) return;
                const { cuts } = run.grid;
                const from = pass.part === 'glyphs' ? pass.from : 0, to = pass.part === 'glyphs' ? pass.to : cuts.length - 1;
                if (from >= to) return;
                const fill = ink ?? run.style.color;
                ctx.globalAlpha = opacity * alpha(fill);
                ctx.fillStyle = color(fill | 255);
                ctx.font = run.style.font;
                if ('letterSpacing' in ctx) ctx.letterSpacing = '0px';
                ctx.direction = run.rtl ? 'rtl' : 'ltr';
                const spaced = run.style.kern !== 0 || (run.style.tabular && /[0-9]/.test(run.text));
                if (!spaced) {
                    const text = run.text.slice(cuts[from], cuts[to]);
                    const left = run.rtl ? run.edges(to - 1)[0] : run.edges(from)[0];
                    ctx.fillText(text, s.x + left, 0);
                    return;
                }
                for (let k = from; k < to; k++) {
                    const piece = run.text.slice(cuts[k], cuts[k + 1]);
                    const [a, b] = run.edges(k);
                    const advance = b - a - run.style.kern;
                    const shift = run.style.tabular && piece.length === 1 && piece >= '0' && piece <= '9' ? (advance - this.measure(run.style.font, piece)) / 2 : 0;
                    ctx.fillText(piece, s.x + a + shift, 0);
                }
            });
        }
        ctx.restore();
    }
}

export function makeCanvas(width, height) {
    if (typeof OffscreenCanvas !== 'undefined') return new OffscreenCanvas(width, height);
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    return canvas;
}
