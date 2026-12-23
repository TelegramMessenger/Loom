import { Value, K } from './Value.js';
import { ColorRef } from './Style.js';
import { prefix, utf8Count, hashString, hashCombine } from './swift.js';
import { LoomMarkdown, NSRange } from './Markdown.js';

function clampInt32(v) {
    return v > 2147483647 ? 2147483647 : v < -2147483648 ? -2147483648 : v;
}

function colorEq(a, b) {
    if (a === b) return true;
    if (a == null || b == null) return false;
    if (typeof a.equals === 'function') return a.equals(b);
    return JSON.stringify(a) === JSON.stringify(b);
}
function colorHash(c) {
    if (c == null) return 0;
    return typeof c.hash === 'function' ? c.hash() : hashString(JSON.stringify(c));
}
function doubleHash(d) {
    return d == null ? 0 : hashString(String(d === 0 ? 0 : d));
}
function stringHash(s) {
    return s == null ? 0 : hashString(s);
}

let segmenter = null;
function graphemes(s) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    return segmenter.segment(s);
}
function isComposedBoundary(s, i) {
    if (i <= 0 || i >= s.length) return true;
    return graphemes(s).containing(i).index === i;
}

function nsIntersection(a, b) {
    const lo = Math.max(a.location, b.location);
    const hi = Math.min(a.location + a.length, b.location + b.length);
    return hi > lo ? new NSRange(lo, hi - lo) : new NSRange(0, 0);
}

class QuoteBox {
    constructor(value) { this.value = value; }
    equals(o) { return this === o || (o instanceof QuoteBox && this.value.equals(o.value)); }
    hash() { return this.value.hash(); }
}

class Rare {
    constructor() {
        this.customWeight = null;
        this.color = null;
        this.background = null;
        this.link = null;
        this.emoji = null;
        this.image = null;
        this.quote = null;
        this.backgroundPadding = null;
        this.style = null;
        this.fontName = null;
        this.kern = null;
    }

    static init$copy(o) {
        const r = new Rare();
        r.customWeight = o.customWeight;
        r.color = o.color;
        r.background = o.background;
        r.link = o.link;
        r.emoji = o.emoji;
        r.image = o.image;
        r.quote = o.quote;
        r.backgroundPadding = o.backgroundPadding;
        r.style = o.style;
        r.fontName = o.fontName;
        r.kern = o.kern;
        return r;
    }

    get isDefault() {
        return this.customWeight === null && this.color === null && this.background === null && this.link === null && this.emoji === null && this.image === null && this.quote === null && this.backgroundPadding === null && this.style === null && this.fontName === null && this.kern === null;
    }

    equals(b) {
        const a = this;
        return a === b || (a.customWeight === b.customWeight && colorEq(a.color, b.color) && colorEq(a.background, b.background) && a.link === b.link  && a.emoji === b.emoji && a.image === b.image && (a.quote === b.quote || (a.quote !== null && b.quote !== null && a.quote.equals(b.quote))) && a.backgroundPadding === b.backgroundPadding && a.style === b.style && a.fontName === b.fontName && a.kern === b.kern);
    }

    hash() {
        let h = 0x811c9dc5;
        h = hashCombine(h, stringHash(this.customWeight));
        h = hashCombine(h, colorHash(this.color));
        h = hashCombine(h, colorHash(this.background));
        h = hashCombine(h, stringHash(this.link));
        h = hashCombine(h, stringHash(this.emoji));
        h = hashCombine(h, stringHash(this.image));
        h = hashCombine(h, this.quote === null ? 0 : this.quote.hash());
        h = hashCombine(h, doubleHash(this.backgroundPadding));
        h = hashCombine(h, stringHash(this.style));
        h = hashCombine(h, stringHash(this.fontName));
        h = hashCombine(h, doubleHash(this.kern));
        return h;
    }
}

const bitItalic = 1 << 0;
const bitMono = 1 << 1;
const bitRounded = 1 << 2;
const bitBadge = 1 << 3;
const bitBlock = 1 << 4;
const bitStrike = 1 << 5;
const bitUnderline = 1 << 6;
const bitCode = 1 << 7;
const bitSpoiler = 1 << 8;
const bitRGBAColor = 1 << 9;
const bitHasSize = 1 << 10;
const bitPill = 1 << 11;
const weightShift = 12;
const weightMask = 0xf << 12;

const weightNames = [null, 'regular', 'medium', 'semibold', 'bold', 'heavy', 'black', 'light', 'thin', 'ultralight'];
const weightCodes = new Map(weightNames.slice(1).map((n, i) => [n, i + 1]));

export class LoomRun {
    static QuoteBox = QuoteBox;
    static Rare = Rare;

    constructor(location, length) {
        this._location = clampInt32(location);
        this._length = clampInt32(length);
        this.flags = 0;
        this.rgbaColor = 0;
        this.sizeRaw = 0;
        this.rare = null;
    }

    clone() {
        const r = new LoomRun(this._location, this._length);
        r.flags = this.flags;
        r.rgbaColor = this.rgbaColor;
        r.sizeRaw = this.sizeRaw;
        r.rare = this.rare;
        return r;
    }

    get location() { return this._location; }
    set location(v) { this._location = clampInt32(v); }
    get length() { return this._length; }
    set length(v) { this._length = clampInt32(v); }

    mutateRare(f) {
        const fresh = this.rare === null ? new Rare() : Rare.init$copy(this.rare);
        this.rare = fresh;
        f(fresh);
    }

    setFlag(bit, value) {
        if (value) this.flags = (this.flags | bit) >>> 0;
        else this.flags = (this.flags & ~bit) >>> 0;
    }

    get weight() {
        const code = (this.flags & weightMask) >>> weightShift;
        if (code === 0) return null;
        if (code <= 9) return weightNames[code];
        return this.rare?.customWeight ?? null;
    }
    set weight(v) {
        if (v === null || v === undefined) {
            this.flags = (this.flags & ~weightMask) >>> 0;
            if ((this.rare?.customWeight ?? null) !== null) this.mutateRare(r => { r.customWeight = null; });
            return;
        }
        const code = weightCodes.get(v) ?? 15;
        this.flags = ((this.flags & ~weightMask) | (code << weightShift)) >>> 0;
        if (code === 15) {
            this.mutateRare(r => { r.customWeight = v; });
        } else if ((this.rare?.customWeight ?? null) !== null) {
            this.mutateRare(r => { r.customWeight = null; });
        }
    }

    get italic() { return (this.flags & bitItalic) !== 0; }
    set italic(v) { this.setFlag(bitItalic, v); }
    get mono() { return (this.flags & bitMono) !== 0; }
    set mono(v) { this.setFlag(bitMono, v); }
    get rounded() { return (this.flags & bitRounded) !== 0; }
    set rounded(v) { this.setFlag(bitRounded, v); }

    get size() { return (this.flags & bitHasSize) !== 0 ? this.sizeRaw : null; }
    set size(v) {
        if (v !== null && v !== undefined) {
            this.sizeRaw = v === 0 ? 0 : v;
            this.flags = (this.flags | bitHasSize) >>> 0;
        } else {
            this.sizeRaw = 0;
            this.flags = (this.flags & ~bitHasSize) >>> 0;
        }
    }

    get color() {
        if ((this.flags & bitRGBAColor) !== 0) return ColorRef.rgba(this.rgbaColor);
        return this.rare?.color ?? null;
    }
    set color(v) {
        if (v === undefined) v = null;
        if (v !== null && v.$ === 'rgba') {
            this.flags = (this.flags | bitRGBAColor) >>> 0;
            this.rgbaColor = v._0;
            if ((this.rare?.color ?? null) !== null) this.mutateRare(r => { r.color = null; });
        } else {
            this.flags = (this.flags & ~bitRGBAColor) >>> 0;
            this.rgbaColor = 0;
            if (v === null && this.rare === null) return;
            this.mutateRare(r => { r.color = v; });
        }
    }

    setRare(key, v) {
        if (v === undefined) v = null;
        if (v === null && this.rare === null) return;
        this.mutateRare(r => { r[key] = v; });
    }

    get background() { return this.rare?.background ?? null; }
    set background(v) { this.setRare('background', v); }
    get backgroundPadding() { return this.rare?.backgroundPadding ?? null; }
    set backgroundPadding(v) { this.setRare('backgroundPadding', v); }
    get fontName() { return this.rare?.fontName ?? null; }
    set fontName(v) { this.setRare('fontName', v); }
    get kern() { return this.rare?.kern ?? null; }
    set kern(v) { this.setRare('kern', v); }
    get badge() { return (this.flags & bitBadge) !== 0; }
    set badge(v) { this.setFlag(bitBadge, v); }
    get block() { return (this.flags & bitBlock) !== 0; }
    set block(v) { this.setFlag(bitBlock, v); }
    get pill() { return (this.flags & bitPill) !== 0; }
    set pill(v) { this.setFlag(bitPill, v); }
    get strike() { return (this.flags & bitStrike) !== 0; }
    set strike(v) { this.setFlag(bitStrike, v); }
    get underline() { return (this.flags & bitUnderline) !== 0; }
    set underline(v) { this.setFlag(bitUnderline, v); }
    get link() { return this.rare?.link ?? null; }
    set link(v) { this.setRare('link', v); }
    get code() { return (this.flags & bitCode) !== 0; }
    set code(v) { this.setFlag(bitCode, v); }
    get spoiler() { return (this.flags & bitSpoiler) !== 0; }
    set spoiler(v) { this.setFlag(bitSpoiler, v); }
    get emoji() { return this.rare?.emoji ?? null; }
    set emoji(v) { this.setRare('emoji', v); }
    get image() { return this.rare?.image ?? null; }
    set image(v) { this.setRare('image', v); }
    get style() { return this.rare?.style ?? null; }
    set style(v) { this.setRare('style', v); }

    get quote() { return this.rare?.quote?.value ?? null; }
    set quote(v) {
        if (v === undefined) v = null;
        if (v === null && this.rare === null) return;
        this.mutateRare(r => { r.quote = v === null ? null : new QuoteBox(v); });
    }

    get range() { return new NSRange(this._location, this._length); }

    get isPlain() { return this.flags === 0 && (this.rare?.isDefault ?? true); }

    static sameRare(a, b) {
        if (a === b) return true;
        if (a !== null && b !== null) return a.equals(b);
        if (a !== null) return a.isDefault;
        if (b !== null) return b.isDefault;
        return true;
    }

    get attributeBytes() {
        const rare = this.rare;
        if (rare === null) return 0;
        let bytes = 0;
        const add = text => { bytes += text == null ? 0 : utf8Count(text); };
        add(rare.customWeight);
        add(rare.link);
        add(rare.emoji);
        add(rare.image);
        add(rare.style);
        add(rare.fontName);
        const quote = rare.quote?.value ?? null;
        if (quote !== null) {
            add(quote.id);
            add(quote.icon);
            add(quote.header);
            add(quote.link);
        }
        return bytes;
    }

    sameStyle(o) {
        return this.flags === o.flags && this.sizeRaw === o.sizeRaw && this.rgbaColor === o.rgbaColor && LoomRun.sameRare(this.rare, o.rare);
    }

    equals(b) {
        if (!(b instanceof LoomRun)) return false;
        return this._location === b._location && this._length === b._length && this.flags === b.flags && this.sizeRaw === b.sizeRaw && this.rgbaColor === b.rgbaColor && LoomRun.sameRare(this.rare, b.rare);
    }

    hash() {
        let h = 0x811c9dc5;
        h = hashCombine(h, this._location);
        h = hashCombine(h, this._length);
        h = hashCombine(h, this.flags);
        h = hashCombine(h, doubleHash(this.sizeRaw));
        h = hashCombine(h, this.rgbaColor);
        if (this.rare !== null && !this.rare.isDefault) h = hashCombine(h, this.rare.hash());
        return h;
    }
}

export class LoomQuote {
    constructor(id, color) {
        this.id = id;
        this.color = color;
        this.secondary = null;
        this.tertiary = null;
        this.icon = null;
        this.space = 4;
        this.code = false;
        this.header = null;
        this.link = null;
        this.collapsible = false;
    }

    clone() {
        const q = new LoomQuote(this.id, this.color);
        q.secondary = this.secondary;
        q.tertiary = this.tertiary;
        q.icon = this.icon;
        q.space = this.space;
        q.code = this.code;
        q.header = this.header;
        q.link = this.link;
        q.collapsible = this.collapsible;
        return q;
    }

    equals(o) {
        return o instanceof LoomQuote && this.id === o.id && colorEq(this.color, o.color) && colorEq(this.secondary, o.secondary) && colorEq(this.tertiary, o.tertiary) && this.icon === o.icon && this.space === o.space && this.code === o.code && this.header === o.header && this.link === o.link && this.collapsible === o.collapsible;
    }

    hash() {
        let h = hashString(this.id);
        h = hashCombine(h, colorHash(this.color));
        h = hashCombine(h, colorHash(this.secondary));
        h = hashCombine(h, colorHash(this.tertiary));
        h = hashCombine(h, stringHash(this.icon));
        h = hashCombine(h, doubleHash(this.space));
        h = hashCombine(h, this.code ? 1 : 0);
        h = hashCombine(h, stringHash(this.header));
        h = hashCombine(h, stringHash(this.link));
        h = hashCombine(h, this.collapsible ? 1 : 0);
        return h;
    }

    static parse(v) {
        const r = v?.asRecord ?? null;
        if (r === null) return null;
        const id = r.get('id');
        const color = r.get('color');
        const q = new LoomQuote(id !== null ? id.text : '', (color !== null ? ColorRef.init$_(color) : null) ?? ColorRef.token('accent'));
        const secondary = r.get('secondary');
        q.secondary = secondary === null || secondary === Value.null ? null : ColorRef.init$_(secondary);
        const tertiary = r.get('tertiary');
        q.tertiary = tertiary === null || tertiary === Value.null ? null : ColorRef.init$_(tertiary);
        const i = r.get('icon');
        if (i !== null && i !== Value.null && i.text.length > 0) q.icon = i.text;
        const sp = r.get('space')?.asDouble ?? null;
        if (sp !== null && Number.isFinite(sp)) q.space = Math.max(0, Math.min(40, sp));
        q.code = r.get('code')?.isTruthy === true;
        const h = r.get('header');
        if (h !== null && h !== Value.null) q.header = prefix(h.text, 256);
        const l = r.get('link');
        if (l !== null && l !== Value.null && l.text.length > 0) q.link = l.text;
        q.collapsible = r.get('collapsible')?.isTruthy === true;
        return q;
    }
}

export class LoomRichText {
    constructor(string, runs) {
        this.string = string;
        this.runs = runs;
    }

    clone() { return new LoomRichText(this.string, this.runs.map(r => r.clone())); }

    equals(o) {
        if (!(o instanceof LoomRichText) || o.string !== this.string || o.runs.length !== this.runs.length) return false;
        for (let i = 0; i < this.runs.length; i++) if (!this.runs[i].equals(o.runs[i])) return false;
        return true;
    }

    hash() {
        let h = hashString(this.string);
        for (const r of this.runs) h = hashCombine(h, r.hash());
        return h;
    }

    slice(range) {
        const source = this.string;
        if (!(range.location >= 0 && range.location <= source.length && range.length > 0 &&
              range.length <= source.length - range.location &&
              isComposedBoundary(source, range.location) && isComposedBoundary(source, range.location + range.length))) return null;
        const selected = [];
        for (const run of this.runs) {
            if (!(run.location >= 0 && run.length > 0)) continue;
            const intersection = nsIntersection(range, run.range);
            if (!(intersection.length > 0)) continue;
            const part = run.clone();
            part.location = intersection.location - range.location;
            part.length = intersection.length;
            selected.push(part);
        }
        return new LoomRichText(source.substring(range.location, range.location + range.length), selected);
    }

    get links() {
        const length = this.string.length;
        const links = [];
        for (const run of this.runs) {
            const target = run.link;
            if (!(target !== null && run.location >= 0 && run.length > 0 && run.length <= length - run.location)) continue;
            LoomMarkdown.appendLink(target, run.range, links);
        }
        return links;
    }

    get emojis() {
        const out = [];
        for (const r of this.runs) { const e = r.emoji; if (e !== null) out.push({ range: r.range, id: e }); }
        return out;
    }

    get images() {
        const out = [];
        for (const r of this.runs) { const i = r.image; if (i !== null) out.push({ range: r.range, name: i }); }
        return out;
    }

    get quotes() {
        const out = [];
        for (const r of this.runs) {
            const q = r.quote;
            if (q === null) continue;
            const last = out.length > 0 ? out[out.length - 1] : null;
            if (last !== null && last.quote.equals(q) && last.range.location + last.range.length === r.location) {
                last.range.length += r.length;
            } else {
                out.push({ range: r.range, quote: q });
            }
        }
        return out;
    }

    get spoilers() {
        const out = [];
        for (const r of this.runs) {
            if (!r.spoiler) continue;
            const last = out.length > 0 ? out[out.length - 1] : null;
            if (last !== null && last.location + last.length === r.location) last.length += r.length;
            else out.push(r.range);
        }
        return out;
    }
}

const flagEmoji = 1 << 0;
const flagSpoiler = 1 << 1;
const flagUnderline = 1 << 2;
const flagPlain = 1 << 3;
const flagEmpty = 1 << 4;

let emptySpans = null;

export class LoomParsedSpans {
    constructor() {
        this.string = '';
        this.storedRuns = null;
        this.flags = flagPlain | flagEmpty;
        this.cachedHash = 0;
    }

    static get empty() { return (emptySpans ??= LoomParsedSpans.init$plain('')); }

    static init$plain(string) {
        const s = new LoomParsedSpans();
        s.string = string;
        s.storedRuns = null;
        const empty = string.length === 0;
        s.flags = flagPlain | (empty ? flagEmpty : 0);
        s.cachedHash = hashCombine(hashString(string), empty ? 0 : 1);
        return s;
    }

    static init$_(rich) {
        const s = new LoomParsedSpans();
        s.string = rich.string;
        const runs = rich.runs;
        if (runs.length === 0) {
            s.storedRuns = null;
            s.flags = flagPlain | flagEmpty;
            s.cachedHash = hashCombine(hashString(rich.string), 0);
            return s;
        }
        if (runs.length === 1 && runs[0].isPlain && runs[0].location === 0 && runs[0].length === rich.string.length) {
            s.storedRuns = null;
            s.flags = flagPlain;
            s.cachedHash = hashCombine(hashString(rich.string), 1);
            return s;
        }
        s.storedRuns = runs.map(r => r.clone());
        let f = 0;
        for (const r of runs) {
            if (r.emoji !== null) f |= flagEmoji;
            if (r.spoiler) f |= flagSpoiler;
            if (r.underline) f |= flagUnderline;
        }
        s.flags = f;
        let h = hashCombine(hashString(rich.string), runs.length);
        for (const r of runs) h = hashCombine(h, r.hash());
        s.cachedHash = h;
        return s;
    }

    get isPlain() { return (this.flags & flagPlain) !== 0; }
    get isEmpty() { return (this.flags & flagEmpty) !== 0; }
    get hasEmoji() { return (this.flags & flagEmoji) !== 0; }
    get hasSpoiler() { return (this.flags & flagSpoiler) !== 0; }
    get hasUnderline() { return (this.flags & flagUnderline) !== 0; }
    get count() { return this.storedRuns?.length ?? (this.isEmpty ? 0 : 1); }

    get rich() {
        if (this.storedRuns !== null) return new LoomRichText(this.string, this.storedRuns.map(r => r.clone()));
        if (this.isEmpty) return new LoomRichText(this.string, []);
        return new LoomRichText(this.string, [new LoomRun(0, this.string.length)]);
    }

    asValueList() {
        if (this.isEmpty) return Value.list([]);
        if (this.storedRuns === null) return Value.list([Value.record({ text: Value.string(this.string) })]);
        const rich = this.rich;
        const ns = rich.string;
        const items = [];
        for (const run of rich.runs) {
            if (!(run.location + run.length <= ns.length)) continue;
            const d = { text: Value.string(ns.substring(run.location, run.location + run.length)) };
            const w = run.weight;
            if (w !== null) d.weight = Value.string(w);
            if (run.italic) d.italic = Value.bool(true);
            if (run.mono) d.mono = Value.bool(true);
            if (run.rounded) d.rounded = Value.bool(true);
            if (run.code) d.code = Value.bool(true);
            const s = run.size;
            if (s !== null) d.size = Value.double(s);
            const c = run.color;
            if (c !== null) d.color = Value.string(c.string);
            const bg = run.background;
            if (bg !== null) d.background = Value.string(bg.string);
            const pad = run.backgroundPadding;
            if (pad !== null) d.backgroundPadding = Value.double(pad);
            const name = run.fontName;
            if (name !== null) d.name = Value.string(name);
            const kern = run.kern;
            if (kern !== null) d.kern = Value.double(kern);
            if (run.badge) d.badge = Value.bool(true);
            if (run.block) d.block = Value.bool(true);
            if (run.pill) d.pill = Value.bool(true);
            if (run.strike) d.strike = Value.bool(true);
            if (run.underline) d.underline = Value.bool(true);
            const l = run.link;
            if (l !== null) d.link = Value.string(l);
            if (run.spoiler) d.spoiler = Value.bool(true);
            const e = run.emoji;
            if (e !== null) d.emoji = Value.string(e);
            const i = run.image;
            if (i !== null) d.image = Value.string(i);
            const st = run.style;
            if (st !== null) d.style = Value.string(st);
            const q = run.quote;
            if (q !== null) {
                const qr = { id: Value.string(q.id), color: Value.string(q.color.string), space: Value.double(q.space) };
                if (q.secondary !== null) qr.secondary = Value.string(q.secondary.string);
                if (q.tertiary !== null) qr.tertiary = Value.string(q.tertiary.string);
                if (q.icon !== null) qr.icon = Value.string(q.icon);
                if (q.code) qr.code = Value.bool(true);
                if (q.collapsible) qr.collapsible = Value.bool(true);
                if (q.header !== null) qr.header = Value.string(q.header);
                if (q.link !== null) qr.link = Value.string(q.link);
                d.quote = Value.record(qr);
            }
            items.push(Value.record(d));
        }
        return Value.list(items);
    }

    equals(b) {
        const a = this;
        if (a === b) return true;
        if (!(b instanceof LoomParsedSpans)) return false;
        if (!(a.cachedHash === b.cachedHash && a.flags === b.flags && a.string === b.string)) return false;
        if (a.storedRuns === null || b.storedRuns === null) return a.storedRuns === b.storedRuns;
        if (a.storedRuns.length !== b.storedRuns.length) return false;
        for (let i = 0; i < a.storedRuns.length; i++) if (!a.storedRuns[i].equals(b.storedRuns[i])) return false;
        return true;
    }

    hash() { return this.cachedHash; }
}

export class LoomSpans {
    static maxSpans = 512;

    static hasSpoiler(v) {
        if (v.k === K.spans) return v.v.hasSpoiler;
        if (v.k !== K.list) return false;
        const items = v.v;
        const n = Math.min(items.length, LoomSpans.maxSpans);
        for (let i = 0; i < n; i++) {
            const r = items[i].asRecord;
            if (r !== null && r.get('spoiler')?.isTruthy === true) return true;
        }
        return false;
    }

    static hasEmoji(v) {
        if (v.k === K.spans) return v.v.hasEmoji;
        if (v.k !== K.list) return false;
        const items = v.v;
        const n = Math.min(items.length, LoomSpans.maxSpans);
        for (let i = 0; i < n; i++) {
            const r = items[i].asRecord;
            if (r === null) continue;
            const e = r.get('emoji');
            if (e !== null && e !== Value.null) return true;
        }
        return false;
    }

    static hasUnderline(v) {
        if (v.k === K.spans) return v.v.hasUnderline;
        if (v.k !== K.list) return false;
        const items = v.v;
        const n = Math.min(items.length, LoomSpans.maxSpans);
        for (let i = 0; i < n; i++) {
            const r = items[i].asRecord;
            if (r !== null && r.get('underline')?.isTruthy === true) return true;
        }
        return false;
    }

    static plainText(v) {
        if (v.k === K.spans) return v.v.string;
        if (v.k !== K.list) return '';
        const items = v.v;
        if (items.length === 1) return LoomSpans.text(items[0]);
        let out = '';
        const n = Math.min(items.length, LoomSpans.maxSpans);
        for (let i = 0; i < n; i++) out += LoomSpans.text(items[i]);
        return out;
    }

    static text(item) {
        switch (item.k) {
            case K.record: return item.v.get('text')?.text ?? '';
            case K.null: return '';
            default: return item.text;
        }
    }

    static parse$_$markdown$boldInk$linkWeight(spans, markdown, boldInk, linkWeight = '') {
        const parsed = LoomSpans.parse$_(spans);
        if (markdown.length === 0) return parsed;
        const rich = markdown === LoomRichMarkdown.mode;
        const bold = markdown !== LoomMarkdown.linksOnly;
        if (!LoomMarkdown.mayHoldMarkers(parsed.string, rich, bold)) return parsed;
        const ns = parsed.string;
        const singleFull = parsed.runs.length === 1 && parsed.runs[0].location === 0 && parsed.runs[0].length === ns.length;
        const sub = r => (singleFull ? ns : ns.substring(r.location, r.location + r.length));
        const any = parsed.runs.some(r => {
            const t = sub(r);
            if (!rich) return LoomMarkdown.needsParsing(t, bold);
            return LoomRichMarkdown.hasMarker(t);
        });
        if (!any) return parsed;
        let string = '';
        const runs = [];
        let location = 0;
        const append = (text, base, inner) => {
            const n = text.length;
            if (!(n > 0)) return;
            const run = base.clone();
            run.location = location;
            run.length = n;
            if (inner !== null) {
                const w = inner.weight;
                if (w !== null) run.weight = w;
                if (inner.italic) run.italic = true;
                if (inner.strike) run.strike = true;
                if (inner.spoiler) run.spoiler = true;
                if (inner.code) { run.code = true; run.mono = true; run.background = run.background ?? inner.background; }
                const l = inner.link;
                if (l !== null) run.link = l;
                if (inner.weight !== null && run.link === null && boldInk != null) run.color = boldInk;
            }
            string += text;
            location += n;
            runs.push(run);
        };
        for (const base of parsed.runs) {
            const t = sub(base);
            if (rich) {
                if (!LoomRichMarkdown.hasMarker(t)) {
                    append(t, base, null);
                } else {
                    const md = LoomRichMarkdown.parse(t);
                    if (md.runs.length === 1 && md.runs[0].location === 0 && md.runs[0].length === md.string.length) {
                        append(md.string, base, md.runs[0]);
                    } else {
                        const inner = md.string;
                        for (const r of md.runs) {
                            if (r.location + r.length <= inner.length) append(inner.substring(r.location, r.location + r.length), base, r);
                        }
                    }
                }
            } else if (LoomMarkdown.needsParsing(t, bold)) {
                const md = LoomMarkdown.parse(t, bold);
                const inner = md.string;
                const marks = new Array(inner.length).fill(null);
                for (const r of md.bold) {
                    const end = Math.min(r.location + r.length, inner.length);
                    for (let i = r.location; i < end; i++) {
                        const m = marks[i] !== null ? marks[i].clone() : new LoomRun(0, 0);
                        m.weight = markdown;
                        marks[i] = m;
                    }
                }
                for (const l of md.links) {
                    const end = Math.min(l.range.location + l.range.length, inner.length);
                    for (let i = l.range.location; i < end; i++) {
                        const m = marks[i] !== null ? marks[i].clone() : new LoomRun(0, 0);
                        m.link = l.target;
                        if (linkWeight.length > 0) m.weight = linkWeight;
                        marks[i] = m;
                    }
                }
                const same = (a, b) => (a === null || b === null ? a === b : a.equals(b));
                let i = 0;
                while (i < inner.length) {
                    let j = i + 1;
                    while (j < inner.length && same(marks[j], marks[i])) j += 1;
                    append(inner.substring(i, j), base, marks[i]);
                    i = j;
                }
            } else {
                append(t, base, null);
            }
        }
        return new LoomRichText(string, runs);
    }

    static parse$_(v) {
        if (v.k === K.spans) return v.v.rich;
        if (v.k !== K.list) return new LoomRichText('', []);
        const items = v.v;
        const limit = Math.min(items.length, LoomSpans.maxSpans);
        if (!(limit > 0)) return new LoomRichText('', []);
        let string = '';
        const runs = [];
        let location = 0;
        for (let idx = 0; idx < limit; idx++) {
            const item = items[idx];
            if (item.k === K.record) {
                const r = item.v;
                const keys = r.shape.keys;
                const values = r.values;
                let t = '';
                const run = new LoomRun(location, 0);
                const count = values.length;
                for (let k = 0; k < count; k++) {
                    const key = keys[k];
                    const val = values[k];
                    switch (key) {
                        case 'text': t = val.text; break;
                        case 'weight': if (val !== Value.null) run.weight = val.text; break;
                        case 'italic': run.italic = val.isTruthy; break;
                        case 'mono': run.mono = val.isTruthy; break;
                        case 'rounded': run.rounded = val.isTruthy; break;
                        case 'name': if (val !== Value.null) { const n = val.text; if (n.length > 0 && utf8Count(n) <= 128) run.fontName = n; } break;
                        case 'code': run.code = val.isTruthy; break;
                        case 'kern': { const x = val.asDouble; if (x !== null && Number.isFinite(x) && x !== 0) run.kern = Math.max(-100, Math.min(100, x)); break; }
                        case 'size': { const s = val.asDouble; if (s !== null && Number.isFinite(s)) run.size = Math.max(1, Math.min(200, s)); break; }
                        case 'color': run.color = ColorRef.operand(val); break;
                        case 'background': run.background = ColorRef.init$_(val); break;
                        case 'backgroundPadding': { const x = val.asDouble; if (x !== null && Number.isFinite(x)) run.backgroundPadding = Math.max(0, Math.min(16, x)); break; }
                        case 'badge': run.badge = val.isTruthy; break;
                        case 'block': run.block = val.isTruthy; break;
                        case 'pill': run.pill = val.isTruthy; break;
                        case 'strike': run.strike = val.isTruthy; break;
                        case 'underline': run.underline = val.isTruthy; break;
                        case 'link': if (val !== Value.null) { const l = val.text; if (l.length > 0) run.link = l; } break;
                        case 'spoiler': run.spoiler = val.isTruthy; break;
                        case 'emoji': if (val !== Value.null) { const e = val.text; if (e.length > 0) run.emoji = e; } break;
                        case 'image': if (val !== Value.null) { const i = val.text; if (i.length > 0) run.image = i; } break;
                        case 'style': if (val !== Value.null) { const st = val.text; if (st.length > 0 && utf8Count(st) <= 64) run.style = st; } break;
                        case 'quote': run.quote = LoomQuote.parse(val); break;
                        default: break;
                    }
                }
                const n = t.length;
                if (!(n > 0)) continue;
                run.length = n;
                if (location === 0) string = t; else string += t;
                location += n;
                runs.push(run);
            } else {
                const t = item === Value.null ? '' : item.text;
                const n = t.length;
                if (!(n > 0)) continue;
                if (location === 0) string = t; else string += t;
                runs.push(new LoomRun(location, n));
                location += n;
            }
        }
        return new LoomRichText(string, runs);
    }
}

let codeFillColor = null;

export class LoomRichMarkdown {
    static mode = 'rich';

    static get codeFill() { return (codeFillColor ??= ColorRef.alpha(ColorRef.token('secondary'), 0.12)); }

    static parse(text) {
        return LoomRichMarkdown.parse$inLinkLabel(text, false);
    }

    static hasMarker(text) {
        for (let i = 0; i < text.length; i++) {
            switch (text.charCodeAt(i)) {
                case 42: case 126: case 96: case 91: case 92: case 124: return true;
                default: break;
            }
        }
        return false;
    }

    static parse$inLinkLabel(text, inLinkLabel) {
        const star = 42, tilde = 126, tick = 96, open = 91, backslash = 92, pipe = 124;
        let foundMarker = false, hasTick = false, hasOpen = false;
        for (let k = 0; k < text.length; k++) {
            switch (text.charCodeAt(k)) {
                case 96: foundMarker = true; hasTick = true; break;
                case 91: foundMarker = true; hasOpen = true; break;
                case 42: case 126: case 92: case 124: foundMarker = true; break;
                default: break;
            }
        }
        if (!foundMarker) {
            const runs = text.length === 0 ? [] : [new LoomRun(0, text.length)];
            return new LoomRichText(text, runs);
        }
        const count = text.length;
        const s = new Uint16Array(count);
        for (let i = 0; i < count; i++) s[i] = text.charCodeAt(i);
        let out = '';
        const runs = [];
        let searchBudget = Math.min(count, 1 << 20) * 8;
        let bold = false, strike = false, italic = false, spoiler = false;
        let unclosed1 = false, unclosed2 = false;
        const ticks = [];
        if (hasTick) {
            for (let idx = 0; idx < count; idx++) if (s[idx] === tick) ticks.push(idx);
        }
        const codeEnd = i => {
            if (!(ticks.length > 1)) return null;
            let lo = 0, hi = ticks.length;
            while (lo < hi) {
                const mid = (lo + hi) >> 1;
                if (ticks[mid] < i) lo = mid + 1; else hi = mid;
            }
            if (!(lo + 1 < ticks.length && ticks[lo] === i)) return null;
            const next = ticks[lo + 1];
            return next > i + 1 ? next : null;
        };
        const linkList = hasOpen ? LoomMarkdown.links(s, true) : [];
        const linkAt = i => {
            if (linkList.length === 0) return null;
            let lo = 0, hi = linkList.length;
            while (lo < hi) {
                const mid = (lo + hi) >> 1;
                if (linkList[mid].open < i) lo = mid + 1; else hi = mid;
            }
            if (!(lo < linkList.length && linkList[lo].open === i)) return null;
            return linkList[lo];
        };

        const style = () => {
            const r = new LoomRun(out.length, 0);
            if (bold) r.weight = 'bold';
            r.strike = strike;
            r.italic = italic;
            r.spoiler = spoiler;
            return r;
        };
        const emit = (chars, r) => {
            if (chars.length === 0) return;
            const run = r.clone();
            run.location = out.length;
            run.length = chars.length;
            out += chars;
            const last = runs.length > 0 ? runs[runs.length - 1] : null;
            if (last !== null && last.sameStyle(run) && last.location + last.length === run.location) {
                last.length += run.length;
            } else {
                runs.push(run);
            }
        };
        const piece = (lo, hi) => (hi > lo ? text.slice(lo, hi) : '');
        const isKeycap = i => {
            if (!(s[i] === star && i + 1 < count)) return false;
            const enclosing = s[i + 1] === 0xfe0f ? i + 2 : i + 1;
            return enclosing < count && s[enclosing] === 0x20e3;
        };
        const pair = (c, i) => i + 1 < count && s[i] === c && s[i + 1] === c && !isKeycap(i + 1);
        const isSpace = i => {
            if (i < 0 || i >= count) return true;
            const u = s[i];
            if (u < 0x80) return u === 32 || (u >= 9 && u <= 13);
            if (u >= 0xd800 && u <= 0xdfff) return false;
            return WHITE_SPACE.test(String.fromCharCode(u));
        };
        const isEscapable = unit => {
            if (inLinkLabel) return LoomMarkdown.isASCIIPunctuation(unit);
            switch (unit) {
                case star: case tilde: case tick: case open: case 93: case backslash: case 95: case pipe: return true;
                default: return false;
            }
        };
        const find1 = (m0, from, closing = false) => {
            let j = from;
            const limit = count - 1;
            while (searchBudget > 0 && j <= limit) {
                searchBudget -= 1;
                const u = s[j];
                if (u === backslash) { j += 2; continue; }
                if (u === tick) { const close = codeEnd(j); if (close !== null) { j = close + 1; continue; } }
                if (u === open) { const link = linkAt(j); if (link !== null) { j = link.end + 1; continue; } }
                if (closing && pair(star, j)) { j += 2; continue; }
                if (u === m0 && !isKeycap(j) && (!closing || !isSpace(j - 1))) return j;
                j += 1;
            }
            return null;
        };
        const find2 = (m0, from, closing = false) => {
            let j = from;
            const limit = count - 2;
            while (searchBudget > 0 && j <= limit) {
                searchBudget -= 1;
                const u = s[j];
                if (u === backslash) { j += 2; continue; }
                if (u === tick) { const close = codeEnd(j); if (close !== null) { j = close + 1; continue; } }
                if (u === open) { const link = linkAt(j); if (link !== null) { j = link.end + 1; continue; } }
                if (u === m0 && s[j + 1] === m0 && !isKeycap(j + 1) && (!closing || !isSpace(j - 1))) return j;
                j += 1;
            }
            return null;
        };
        const toggles1 = (m0, i, isOpen) => {
            if (isOpen) return !isSpace(i - 1);
            if (isSpace(i + 1) || unclosed1) return false;
            if (find1(m0, i + 1, true) !== null) return true;
            unclosed1 = true;
            return false;
        };
        const toggles2 = (m0, i, isOpen) => {
            if (isOpen) return !isSpace(i - 1);
            if (isSpace(i + 2) || unclosed2) return false;
            if (find2(m0, i + 2, true) !== null) return true;
            unclosed2 = true;
            return false;
        };

        let i = 0;
        while (i < count) {
            const c = s[i];
            if (c === backslash && i + 1 < count && isEscapable(s[i + 1])) {
                emit(piece(i + 1, i + 2), style());
                i += 2;
                continue;
            }
            if (c === tick) {
                const close = codeEnd(i);
                if (close !== null) {
                    const r = style();
                    r.mono = true;
                    r.code = true;
                    r.background = LoomRichMarkdown.codeFill;
                    emit(piece(i + 1, close), r);
                    i = close + 1;
                    continue;
                }
            }
            if (pair(star, i)) {
                if (toggles2(star, i, bold)) bold = !bold; else emit(piece(i, i + 2), style());
                i += 2;
                continue;
            }
            if (pair(pipe, i)) {
                if (spoiler || find2(pipe, i + 2) !== null) spoiler = !spoiler; else emit(piece(i, i + 2), style());
                i += 2;
                continue;
            }
            if (pair(tilde, i)) {
                if (strike || find2(tilde, i + 2) !== null) strike = !strike; else emit(piece(i, i + 2), style());
                i += 2;
                continue;
            }
            if (c === star && !isKeycap(i)) {
                if (toggles1(star, i, italic)) italic = !italic; else emit(piece(i, i + 1), style());
                i += 1;
                continue;
            }
            if (c === open) {
                const link = linkAt(i);
                if (link !== null) {
                    const target = LoomMarkdown.unescape(piece(link.close + 2, link.end));
                    const label = LoomRichMarkdown.parse$inLinkLabel(piece(i + 1, link.close), true);
                    const units = label.string;
                    for (const inner of label.runs) {
                        const r = inner.clone();
                        if (bold) r.weight = 'bold';
                        r.strike = r.strike || strike;
                        r.italic = r.italic || italic;
                        r.spoiler = r.spoiler || spoiler;
                        r.link = target;
                        emit(units.slice(inner.location, inner.location + inner.length), r);
                    }
                    i = link.end + 1;
                    continue;
                }
            }
            let j = i + 1;
            while (j < count) {
                const u = s[j];
                if (u === star || u === tilde || u === tick || u === open || u === backslash || (u === pipe && pair(pipe, j))) break;
                j += 1;
            }
            emit(piece(i, j), style());
            i = j;
        }
        return new LoomRichText(out, runs);
    }
}

const WHITE_SPACE = /^\p{White_Space}$/u;
