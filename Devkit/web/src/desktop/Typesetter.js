import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { Int, Range, rounded, utf8Count } from '../core/swift.js';
import { Value, K } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { Align, ColorRef, FontSpec, Style } from '../core/Style.js';
import { NSRange } from '../core/Markdown.js';
import { LoomSpans, LoomParsedSpans } from '../core/Spans.js';
import { LoomTextMorph } from '../core/TextMorph.js';
import { LoomClusterText, LoomClusterBreaker } from '../core/ClusterLine.js';
import { LoomLineGrid, LoomTextFlow } from '../core/TextFlow.js';
import { TextQuoteLayout } from '../core/TextQuoteLayout.js';
import { LoomTextBaseline } from '../core/TextBaseline.js';
import { LoomTextDirection } from '../core/TextDirection.js';
import { LoomTextTruncation } from '../core/TextBackend.js';
import { LoomSpanBackground } from '../core/SpanBackground.js';
import { LoomSegmentOption } from '../core/SegmentOptions.js';
import { MetalGlassSegmentSize, MetalGlassSegmentedLayout } from '../core/MetalGlassControls.js';
import { StrikeSpan } from '../geometry/StrikeSpan.js';
import { Face, Ink, Palette } from './Theme.js';
import { HostTextShaper } from './TextShaper.js';
import { Mark } from './InlineImageLines.js';
import { QuoteBox } from './Quotes.js';
import { ElementText } from './ElementText.js';
import { Spoilers } from './Spoilers.js';
import { GlassSetting, GlassBackend } from './Glass.js';
import { SegmentsLayout } from './Segments.js';
import { TokenList } from './Tokens.js';
import { Field } from './Field.js';
import { Placed } from './TextSelection.js';
import { GlyphEdges, LaidText } from './TextQueries.js';
import { H, u32, bool, boolResult, f32, f32Result, u32Result } from './host.js';

function utf8Offsets(string) {
    if (utf8Count(string) === string.length) return offset => offset;
    const table = new Array(string.length + 1);
    let bytes = 0;
    table[0] = 0;
    for (let i = 0; i < string.length; i++) {
        const c = string.charCodeAt(i);
        if (c < 0x80) bytes += 1;
        else if (c < 0x800) bytes += 2;
        else if (c >= 0xd800 && c <= 0xdbff && i + 1 < string.length && (string.charCodeAt(i + 1) & 0xfc00) === 0xdc00) {
            table[i + 1] = bytes;
            bytes += 4;
            i++;
        } else bytes += 3;
        table[i + 1] = bytes;
    }
    return offset => table[Math.max(0, Math.min(string.length, offset))];
}

function decodeUTF16(s) {
    if (typeof s.toWellFormed === 'function') return s.toWellFormed();
    return s.replace(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, '\ufffd');
}

function restAt(breaker, start) {
    if (typeof breaker.rest$at === 'function') return breaker.rest$at(start);
    if (typeof breaker.rest$at$offset === 'function') return breaker.rest$at$offset(start, null);
    return breaker.rest(start);
}

function sameSize(a, b) { return a === null || b === null ? a === b : a.width === b.width && a.height === b.height; }

export class Span {
    constructor(text, face, flags = 0, ink = new Ink(0, 0, 0), gap = 0.0, kern = 0.0, attachment = null, legacyStrike = false) {
        this.text = text;
        this.face = face;
        this.flags = flags;
        this.ink = ink;
        this.gap = gap;
        this.kern = kern;
        this.attachment = attachment;
        this.legacyStrike = legacyStrike;
    }

    clone() { return new Span(this.text, this.face.clone(), this.flags, this.ink, this.gap, this.kern, this.attachment, this.legacyStrike); }

    equals(o) {
        return o != null && this.face.equals(o.face) && this.flags === o.flags && this.legacyStrike === o.legacyStrike && this.ink.equals(o.ink) && this.gap === o.gap
            && this.kern === o.kern && this.attachment === o.attachment && this.text === o.text;
    }

    shapes(other) {
        return this.face.equals(other.face) && (this.flags & 1) === (other.flags & 1) && this.kern === other.kern && this.gap === 0 && other.gap === 0
            && this.attachment === null && other.attachment === null;
    }

    get key() {
        return `${JSON.stringify(this.text)}\u0002${this.face.key}\u0002${this.flags}\u0002${this.ink.key}\u0002${this.gap}\u0002${this.kern}\u0002${this.attachment}\u0002${this.legacyStrike ? 1 : 0}`;
    }
}

export class TextLayout {
    constructor(key, headerWidths = [], shaper) {
        this.stamp = 0;
        const text = new LoomClusterText(key.spans.map(span =>
            new LoomClusterText.Run(span.text, shaper.style(span.face, (span.flags & 1) !== 0, span.kern, span.attachment, span.gap))), shaper);
        const face = key.base ?? key.spans[0]?.face ?? new Face('', 13, 400);
        this.face = face;
        const metrics = shaper.metrics(face);
        this.ascent = metrics.ascent;
        this.descent = metrics.descent;
        const ascent = this.ascent, descent = this.descent;
        let grid;
        if (key.lineHeight !== null) {
            grid = LoomLineGrid.init$ascent$descent$fixedHeight(ascent, descent, key.lineHeight);
        } else {
            const line = Math.floor(ascent + descent);
            grid = LoomLineGrid.init$height$spacing$lift(line, LoomTextBaseline.spacing(line), 0);
        }
        this.height = grid.advance;
        const width = key.width, shortens = key.truncation === Truncation.middle || key.truncation === Truncation.start;
        const limit = key.limit > 0 ? key.limit : shortens ? 1 : Int.max;
        const breaker = text.breaker();
        const measurer = new LoomClusterBreaker.Measurer(breaker);
        let lastRoom = width;
        const last = (start, count, room) => {
            lastRoom = room;
            return measurer.lastLine(start, count, room, key.truncation.cut,
                () => restAt(new LoomClusterText([new LoomClusterText.Run('\u2026', shaper.style(face))], shaper).breaker(), 0));
        };
        let flowed, origins, size;
        if (key.quotes.length === 0) {
            const flow = new LoomTextFlow(grid, width);
            flow.wrap(measurer, key.truncation === Truncation.balance && limit === Int.max ? measurer.balancedWidth(width) : width,
                Math.min(key.indent, Math.max(0, key.width - 1)), limit, key.truncation === Truncation.clip, (start, count, room) => {
                    const fitted = last(start, count, room);
                    return { line: fitted.line, source: fitted.source };
                });
            flowed = flow.lines;
            origins = flow.origins.slice();
            size = flow.size.clone();
            this.truncated = flow.truncated;
            this.boxes = [];
        } else {
            const layout = new TextQuoteLayout(measurer, text.length, width, limit, key.quotes.map(q => ({ range: q.range, quote: q.quote })),
                headerWidths, grid.lineHeight, grid.spacing, 0, key.truncation === Truncation.clip, (start, _, room) => {
                    const fitted = last(start, measurer.count(start, room), room);
                    return { line: fitted.line, truncated: fitted.isCut };
                });
            flowed = layout.lines;
            origins = layout.origins.slice();
            this.truncated = layout.truncated;
            size = new CGSize(Math.ceil(layout.width), layout.height);
            this.boxes = layout.boxes;
        }
        const string = text.string, isHardEnd = string.endsWith('\n');
        const byte = utf8Offsets(string);
        const end = line => {
            const upper = line.characterRange.location + line.characterRange.length;
            const e = byte(upper);
            return e > 0 && line.characterRange.length > 0 && string.charCodeAt(upper - 1) === 0x0a ? e - 1 : e;
        };
        const lastLine = flowed.length > 0 ? flowed[flowed.length - 1] : null;
        this.ellipsisAt = lastLine === null || lastLine.cut === null ? null
            : Math.min(text.length - 1, breaker.clusterEnd(lastLine.characterRange.location, lastRoom));
        const bounds = flowed.map(line => new Range(byte(line.characterRange.location), end(line)));
        const cuts = flowed.map(line => line.cut === null ? null : new Range(byte(line.cut.lowerBound), byte(line.cut.upperBound)));
        if (key.editing && isHardEnd && !this.truncated && bounds.length < limit) {
            const lastByte = utf8Count(string);
            bounds.push(new Range(lastByte, lastByte));
            cuts.push(null);
            origins.push(new CGPoint(0, grid.baseline(origins.length)));
            size.height += grid.advance;
        }
        this.bounds = bounds;
        this.cuts = cuts;
        this.rightToLeft = key.editing ? LoomTextDirection.lines(string, bounds.map(b => b.lowerBound)) : key.natural ? flowed.map(l => l.flowsRightToLeft) : [];
        this.fillsWidth = key.editing;
        this.runsRightToLeft = flowed.some(l => l.flowsRightToLeft);
        this.size = size;
        this.lineMetrics = flowed.map(l => l.metrics);
        this.baselines = origins.map(o => o.y);
        this.insets = origins.map(o => o.x);
        const middle = key.quotes.length === 0 ? grid.baseline(0) - grid.advance / 2 : (ascent - descent) / 2;
        this.middles = origins.map(o => o.y - middle);
    }
}

export class TextBlock {
    constructor(key, titles = [], layout, shaper) {
        this.layout = layout;
        this.key = key;
        this.freed = false;
        this.owner = null;
        this.cacheKey = null;
        this._stamp = 0;
        this.strikes = [];
        this.quotes = layout.boxes.map(box => new QuoteBox(box.frame, key.quotes[box.quote].quote, titles[box.quote]));
        const id = TextBlock.host(key, layout);
        this._id = id;
        this.mirrored = layout.bounds.map((_, i) => boolResult(H.loom_text_right_to_left(u32(id), u32(i))));
        this.widths = layout.bounds.map((_, i) => f32Result(H.loom_text_line_width(u32(id), u32(i))));
        if (!key.spans.some(s => s.legacyStrike)) return;
        let offset = 0;
        for (const span of key.spans) {
            const from = offset;
            offset += utf8Count(span.text);
            if (!(span.legacyStrike && (span.flags & 4) !== 0)) continue;
            const cap = shaper.metrics(span.face).font.capHeight;
            for (let line = 0; line < layout.bounds.length; line++) {
                const bytes = layout.bounds[line], cut = layout.cuts[line];
                const a = Math.max(from, bytes.lowerBound), b = Math.min(offset, bytes.upperBound);
                if (!(a < b)) continue;
                if (cut !== null) {
                    this.addStrike(line, a, Math.min(b, cut.lowerBound), cap, span.ink);
                    this.addStrike(line, Math.max(a, cut.upperBound), b, cap, span.ink);
                } else {
                    this.addStrike(line, a, b, cap, span.ink);
                }
            }
        }
    }

    static host(key, layout) {
        H.loom_text_begin();
        for (const span of key.spans) {
            if (span.attachment !== null) {
                H.loom_text_attachment(HostTextShaper.plain(span.text), f32(span.face.size), f32(span.attachment), f32(span.gap));
            } else {
                const flags = span.legacyStrike ? (span.flags & ~4) >>> 0 : span.flags;
                H.loom_text_span(HostTextShaper.plain(span.text), span.face.family, f32(span.face.size), f32(span.face.weight), u32((flags | span.face.flags) >>> 0),
                    u32(span.ink.packed), f32(span.gap), f32(span.kern));
            }
        }
        let ink = key.spans[0]?.ink ?? new Ink(0, 0, 0);
        if (layout.ellipsisAt !== null) {
            let end = 0;
            for (const span of key.spans) {
                end += span.text.length;
                if (layout.ellipsisAt < end) {
                    ink = span.ink;
                    break;
                }
            }
        }
        const face = layout.face;
        H.loom_text_base(face.family, f32(face.size), f32(face.weight), u32(face.flags), u32(ink.packed));
        for (let i = 0; i < layout.bounds.length; i++) {
            const bytes = layout.bounds[i], cut = layout.cuts[i];
            H.loom_text_line(u32(bytes.lowerBound), u32(bytes.upperBound), bool(cut !== null), u32(cut?.lowerBound ?? 0), u32(cut?.upperBound ?? 0));
        }
        return u32Result(H.loom_text_end());
    }

    get stamp() { return this._stamp; }
    set stamp(value) {
        this._stamp = value;
        this.layout.stamp = value;
    }

    get lines() { return this.bounds.length; }
    get size() { return this.layout.size; }
    get truncated() { return this.layout.truncated; }
    get baselines() { return this.layout.baselines; }
    get height() { return this.layout.height; }
    get ascent() { return this.layout.ascent; }
    get descent() { return this.layout.descent; }
    get lineMetrics() { return this.layout.lineMetrics; }
    get runsRightToLeft() { return this.layout.runsRightToLeft; }
    get cut() { return this.layout.cuts.length === 0 ? null : this.layout.cuts[this.layout.cuts.length - 1]; }
    get insets() { return this.layout.insets; }
    get middles() { return this.layout.middles; }
    get bounds() { return this.layout.bounds; }
    get rightToLeft() { return this.layout.rightToLeft; }
    get fillsWidth() { return this.layout.fillsWidth; }

    addStrike(line, a, b, cap, ink) {
        if (!(a < b)) return;
        const span = new StrikeSpan(this.x(line, a), this.x(line, b), this.x(line, this.end(line)), () => this.widths[line]);
        if (span.start === 0 && !(this.byte(line, 0) >= a && this.byte(line, 0) < b)) return;
        let rect = span.rect(new CGPoint(0, this.baselines[line]), cap);
        if (this.truncated && line === this.lines - 1) {
            rect = rect.intersection(new CGRect(0, rect.minY, this.widths[line], 1));
        }
        if (!rect.isEmpty) this.strikes.push({ line, rect, ink });
    }

    get id() {
        if (this.freed) {
            this.freed = false;
            this._id = TextBlock.host(this.key, this.layout);
            const owner = this.owner;
            if (owner !== null && !owner.blocks.has(this.cacheKey)) {
                owner.blocks.set(this.cacheKey, this);
                this.stamp = owner.frame;
            }
        }
        return this._id;
    }

    free() {
        if (this.freed) return;
        H.loom_text_free(u32(this._id));
        this.freed = true;
    }

    x(line, byte) { return f32Result(H.loom_text_x(u32(this.id), u32(line), u32(byte))); }
    byte(line, x) { return u32Result(H.loom_text_byte(u32(this.id), u32(line), f32(x))); }

    glyph(line, byte) {
        const glyph = H.loom_text_glyph(u32(this.id), u32(line), u32(byte));
        return new GlyphEdges(f32Result(glyph.left), f32Result(glyph.right), u32Result(glyph.start), boolResult(glyph.backwards), u32Result(glyph.glyphs));
    }

    start(line) { return line >= 0 && line < this.bounds.length ? this.bounds[line].lowerBound : 0; }
    end(line) { return line >= 0 && line < this.bounds.length ? this.bounds[line].upperBound : 0; }

    line(y) {
        for (let i = Math.max(1, this.lines) - 1; i >= 1; i--) {
            if (this.middles[i - 1] + this.middles[i] <= y * 2) return i;
        }
        return 0;
    }

    lead(line, width, align) {
        if (!(line >= 0 && line < this.widths.length)) return 0;
        const start = this.insets[line];
        if (this.quotes.length !== 0) return start + this.shift(width, align);
        if (this.isRightToLeft(line)) return Math.max(start, (this.fillsWidth ? width : this.size.width) - this.widths[line]);
        switch (align) {
            case Align.center: return start + Math.max(0, rounded((width - this.size.width) / 2)) + Math.max(0, (this.size.width - start - this.widths[line]) / 2);
            case Align.end: return Math.max(start, width - this.widths[line]);
            default: return start;
        }
    }

    isRightToLeft(line) { return line >= 0 && line < this.rightToLeft.length && this.rightToLeft[line]; }

    rects(from, to, origin = () => new CGPoint(0, 0)) {
        const out = [];
        for (let line = 0; line < this.lines; line++) {
            const last = this.end(line);
            const a = Math.max(from, this.start(line)), b = Math.min(to, last);
            if (!(a < b)) continue;
            if (!this.mirrored[line]) {
                out.push(this.rect(line, new Range(a, b), last, origin(line)));
                continue;
            }
            for (const x of this.extents(line, new Range(a, b))) out.push(this.rect$_$x$at(line, x, origin(line)));
        }
        return out;
    }

    forEachImageRect(marks, origin, draw) {
        Mark.imageFragments(marks, this.lines, l => new Range(this.start(l), this.end(l)), (name, line, bytes, _, shown, height) => {
            const extent = this.extent(line, bytes), at = origin(line);
            draw(name, new CGRect(at.x + extent.left, at.y + this.baselines[line] - this.ascent, extent.right - extent.left, this.ascent + this.descent), shown, height);
        });
    }

    extent(line, bytes) {
        const extent = H.loom_text_extent(u32(this.id), u32(line), u32(bytes.lowerBound), u32(bytes.upperBound));
        return { left: f32Result(extent.left), right: f32Result(extent.right), gap: f32Result(extent.gap) };
    }

    covers(line, bytes, x) {
        if (!this.runsRightToLeft) return x >= this.x(line, bytes.lowerBound) && x < this.x(line, bytes.upperBound);
        const edges = this.extent(line, bytes);
        return x >= edges.left && x < edges.right;
    }

    rect(line, bytes, lineEnd, at) {
        const edges = this.runsRightToLeft ? this.extent(line, bytes) : null;
        const left = edges?.left ?? this.x(line, bytes.lowerBound);
        const right = Math.min(this.widths[line], edges?.right ?? (bytes.upperBound === lineEnd ? this.widths[line] : this.x(line, bytes.upperBound)));
        return this.rect$_$x$at(line, { lowerBound: Math.min(left, right), upperBound: Math.max(left, right) }, at);
    }

    rect$_$x$at(line, x, at) {
        return new CGRect(at.x + x.lowerBound, at.y + this.baselines[line] - this.ascent, x.upperBound - x.lowerBound, this.ascent + this.descent);
    }

    extents(line, bytes) {
        const id = u32(this.id), row = u32(line), from = u32(bytes.lowerBound), to = u32(bytes.upperBound);
        const count = u32Result(H.loom_text_extents(id, row, from, to)), out = [];
        for (let i = 0; i < count; i++) {
            const left = f32Result(H.loom_text_extent_edge(id, row, from, to, u32(i), bool(false)));
            out.push({ lowerBound: left, upperBound: Math.max(left, f32Result(H.loom_text_extent_edge(id, row, from, to, u32(i), bool(true)))) });
        }
        return out;
    }
}

class Truncation {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static end = new Truncation('end', 0);
    static middle = new Truncation('middle', 1);
    static start = new Truncation('start', 2);
    static balance = new Truncation('balance', 3);
    static clip = new Truncation('clip', 4);
    static allCases = [Truncation.end, Truncation.middle, Truncation.start, Truncation.balance, Truncation.clip];

    static fromRaw(n) { return Truncation.allCases[n] ?? null; }

    static init$_(value) { return Truncation.fromRaw(value) ?? Truncation.end; }

    get cut() {
        switch (this) {
            case Truncation.middle: return LoomTextTruncation.middle;
            case Truncation.start: return LoomTextTruncation.start;
            default: return LoomTextTruncation.end;
        }
    }
}

function quoteKey(q) {
    return JSON.stringify([q.id, q.color, q.secondary, q.tertiary, q.icon, q.space, q.code, q.header, q.link, q.collapsible]);
}

class Key {
    constructor(spans, quotes = [], width, limit = 0, truncation = Truncation.end, indent = 0.0, lineHeight = null, base = null, editing = false, natural = false, secret = false) {
        this.spans = spans;
        this.quotes = quotes;
        this.width = width;
        this.limit = limit;
        this.truncation = truncation;
        this.indent = indent;
        this.lineHeight = lineHeight;
        this.base = base;
        this.editing = editing;
        this.natural = natural;
        this.secret = secret;
    }

    clone() {
        return new Key(this.spans.slice(), this.quotes.slice(), this.width, this.limit, this.truncation, this.indent, this.lineHeight, this.base, this.editing, this.natural, this.secret);
    }

    equals(o) { return o != null && this.key === o.key; }

    get unpainted() {
        const key = this.clone();
        key.spans = [];
        for (const original of this.spans) {
            const span = original.clone();
            span.ink = new Ink(0, 0, 0);
            span.flags = (span.flags & 1) >>> 0;
            span.legacyStrike = false;
            const last = key.spans.length > 0 ? key.spans[key.spans.length - 1] : null;
            if (last !== null && last.shapes(span)) last.text += span.text;
            else key.spans.push(span);
        }
        return key;
    }

    get key() {
        const quotes = this.quotes.map(q => `${q.range.location},${q.range.length},${quoteKey(q.quote)},${q.title?.key ?? ''}`).join('\u0005');
        return `${this.spans.map(s => s.key).join('\u0003')}\u0004${quotes}\u0004${this.width}\u0004${this.limit}\u0004${this.truncation.rawValue}\u0004${this.indent}`
            + `\u0004${this.lineHeight}\u0004${this.base?.key ?? ''}\u0004${this.editing ? 1 : 0}${this.natural ? 1 : 0}${this.secret ? 1 : 0}`;
    }
}

class Content {
    constructor(spans, marks, backgrounds = [], quotes = [], pictures = [], tint = null, lineHeight = null, base = null, secret = false) {
        this.spans = spans;
        this.marks = marks;
        this.backgrounds = backgrounds;
        this.quotes = quotes;
        this.pictures = pictures;
        this.tint = tint;
        this.lineHeight = lineHeight;
        this.base = base;
        this.secret = secret;
    }

    clone() {
        return new Content(this.spans.slice(), this.marks.slice(), this.backgrounds.slice(), this.quotes.slice(), this.pictures.slice(), this.tint, this.lineHeight, this.base, this.secret);
    }

    get splits() {
        return this.backgrounds.length === 0 && this.quotes.length === 0 && !this.marks.some(m => m.spoiler || m.image !== null) && !this.spans.some(s => s.attachment !== null);
    }
}

function pieceKey(id, from, to) { return `${id},${from},${to}`; }

export class Typesetter {
    static Truncation = Truncation;
    static Key = Key;
    static Content = Content;
    static get Placed() { return Placed; }

    constructor(palette, images) {
        this._palette = palette;
        this.generation = 0;
        this.images = images;
        this.shaper = new HostTextShaper();
        this.spoilers = new Spoilers();
        this.measureChild = null;
        this.rects = (block, mark, origin) => block.rects(mark.start, mark.end, origin);
        this.edges = (block, bytes) => {
            if (!(block.lines === 1 && !block.truncated && !block.runsRightToLeft)) return null;
            const end = block.end(0);
            return bytes.map(b => b === end ? block.widths[0] : block.x(0, b));
        };
        this.grown = [];
        this.blocks = new Map();
        this.pieces = new Map();
        this.layouts = new Map();
        this.secrets = new Map();
        this.frame = 0;
        this.waiting = new Map();
    }

    get palette() { return this._palette; }
    set palette(value) {
        this._palette = value;
        this.generation += 1;
    }

    sweep() {
        if (this.pieces.size !== 0) {
            for (const [key, entry] of this.pieces) {
                if (!(entry.stamp + 2 < this.frame)) continue;
                H.loom_text_free(u32(entry.piece.id));
                this.pieces.delete(key);
            }
        }
        for (const [key, entry] of this.waiting) {
            if ([...entry.images].every(name => this.images.loading(name))) continue;
            entry.element.invalidateLayout();
            this.waiting.delete(key);
        }
        this.frame += 1;
        if (this.frame % 8 !== 0) return;
        const stale = [];
        for (const [key, block] of this.blocks) if (!(block.stamp + (block.lines > 24 ? 8 : 128) > this.frame)) stale.push(key);
        for (const key of stale) {
            const block = this.blocks.get(key);
            this.blocks.delete(key);
            block.free();
        }
        for (const [key, layout] of this.layouts) if (layout.stamp + (layout.bounds.length > 24 ? 8 : 32) <= this.frame) this.layouts.delete(key);
    }

    setSecret(text, name) {
        if ((this.secrets.get(name) ?? null) === text) return false;
        if (text === null) this.secrets.delete(name);
        else this.secrets.set(name, text);
        this.generation += 1;
        return true;
    }

    secret(s) {
        const text = this.secrets.get(s.secretText);
        if (text === undefined) return '';
        const format = s.secretFormat;
        const at = format.indexOf('%@');
        return at >= 0 ? format.slice(0, at) + text + format.slice(at + 2) : text;
    }

    block$_(key) {
        if (key.secret) {
            return this.shaper.withoutRemembering(() => new TextBlock(key, [], new TextLayout(key.unpainted, [], this.shaper), this.shaper));
        }
        const k = key.key;
        const known = this.blocks.get(k);
        if (known !== undefined) {
            known.stamp = this.frame;
            return known;
        }
        const titles = key.quotes.map(q => q.title === null ? null : this.block$_(new Key([q.title], [], Infinity, 1)));
        const made = new TextBlock(key, titles, this.layout(key.unpainted, titles.map(t => t?.size.width ?? null)), this.shaper);
        made.stamp = this.frame;
        made.owner = this;
        made.cacheKey = k;
        this.blocks.set(k, made);
        return made;
    }

    layout(key, headerWidths) {
        const k = key.key;
        const known = this.layouts.get(k);
        if (known !== undefined) return known;
        const made = new TextLayout(key, headerWidths, this.shaper);
        this.layouts.set(k, made);
        return made;
    }

    keep(block) { block.stamp = this.frame; }

    piece(value, placed) {
        if (!(value instanceof Value)) return this.piece$_$of(value, placed);
        if (value.k !== K.list) return null;
        const bounds = value.v;
        if (bounds.length !== 2) return null;
        const from = bounds[0].asInt, to = bounds[1].asInt;
        if (from === null || to === null) return null;
        const inRange = n => n >= -1048576 && n <= 1048576;
        if (!(inRange(from) && inRange(to) && placed.content.splits)) return null;
        if (!(from < to)) return { id: 0, count: 0 };
        return this.piece$of$from$to$token$bytes(placed.block, from, to, from <= -1 && to > -1, () => Typesetter.bytes(placed.text, from, to));
    }

    piece$_$of(letter, block) {
        return this.piece$of$from$to$token$bytes(block, letter.units.lowerBound, letter.units.upperBound, false, () => new Range(letter.bytes.lowerBound, letter.bytes.upperBound));
    }

    piece$of$from$to$token$bytes(block, from, to, token, bytes) {
        const key = pieceKey(block.id, from, to);
        const known = this.pieces.get(key);
        if (known !== undefined) {
            known.stamp = this.frame;
            return known.piece;
        }
        const range = bytes();
        const made = H.loom_text_piece(u32(block.id), u32(range.lowerBound), u32(range.upperBound), bool(token));
        const piece = { id: u32Result(made.id), count: u32Result(made.count) };
        if (piece.id !== 0) this.pieces.set(key, { piece, stamp: this.frame });
        return piece;
    }

    letters(placed, styles) {
        const block = placed.block, string = placed.string;
        if (!(placed.content.splits && !placed.content.secret && !block.truncated && block.strikes.length === 0 && utf8Count(string) <= LoomTextMorph.maxLetters * 8)) return null;
        const letters = LoomTextMorph.letters(string);
        if (!(letters.length <= LoomTextMorph.maxLetters)) return null;
        let ends = 0;
        const spans = placed.content.spans.map(span => {
            ends += utf8Count(span.text);
            const style = span.clone();
            style.text = '';
            const known = styles.findIndex(s => s.equals(style));
            if (known >= 0) return { end: ends, style: known };
            styles.push(style);
            return { end: ends, style: styles.length - 1 };
        });
        const text = new LoomTextMorph.Text(string);
        let line = 0, span = 0;
        for (const letter of letters) {
            while (line + 1 < block.lines && block.start(line + 1) <= letter.bytes.lowerBound) line += 1;
            while (span + 1 < spans.length && spans[span].end <= letter.bytes.lowerBound) span += 1;
            if (!(letter.bytes.upperBound <= block.end(line) && this.piece$_$of(letter, block).count > 0)) continue;
            const extent = block.extent(line, letter.bytes), baseline = placed.origin.y + block.baselines[line];
            const left = placed.origin.x + block.lead(line, placed.width, placed.align) + extent.left;
            const frame = new CGRect(left, baseline - block.ascent, extent.right - extent.left, block.ascent + block.descent);
            text.add(letter, line, frame, baseline, spans[span].style);
        }
        return text;
    }

    static bytes(text, from, to) {
        const count = utf8Count(text);
        if (count === text.length) {
            const low = Math.max(0, Math.min(from, count));
            const high = Math.max(low, Math.min(to, count));
            return new Range(low, high);
        }
        let cursor = 0, units = 0, bytes = 0;
        const byte = bound => {
            while (units < bound && cursor < text.length) {
                const scalar = text.codePointAt(cursor);
                const wide = scalar > 0xffff;
                units += wide ? 2 : 1;
                cursor += wide ? 2 : 1;
                bytes += scalar < 0x80 ? 1 : scalar < 0x800 ? 2 : wide ? 4 : 3;
            }
            return Math.min(bytes, 0xffffffff);
        };
        const lower = byte(from);
        return new Range(lower, byte(to));
    }

    line(text, face, ink, width = Infinity) {
        return this.block$_(new Key([new Span(text.length === 0 ? '\u200b' : text, face, 0, ink)], [], width, 1));
    }

    content$_$drawing$ink(e, drawing = false, ink = null) { return this.text(e, drawing, ink).content; }

    text(e, drawing = false, ink = null) {
        if (ink === null) {
            const known = e.textLayout;
            if (known instanceof ElementText && known.serves(e, this.generation) && known.content.pictures.every(p => this.holds(p))) {
                if (drawing) this.spoilers.forget(e);
                return known;
            }
        }
        const made = new ElementText(e, this.build(e, drawing, ink), this.generation), content = made.content;
        if (ink === null && e.kind === NodeKind.text && !content.secret && !content.marks.some(m => m.spoiler) && content.pictures.every(p => this.holds(p))) e.textLayout = made;
        return made;
    }

    holds(picture) {
        const size = this.images.size(picture.name);
        return sameSize(size, picture.size) && (picture.size !== null || !this.images.loading(picture.name));
    }

    build(e, drawing, ink) {
        const s = e.style;
        const spec = e.effectiveFont.clone();
        if (s.counter.length !== 0 && spec.monospaced !== true) spec.digits = true;
        const base = ink ?? this.palette.ink$_$_(e.effectiveForeground, 'text');
        let flags = 0;
        if (s.underline) flags |= 2;
        if (s.strikethrough) flags |= 4;
        const face = this.palette.face(spec);
        const lineHeight = spec.lineHeight(face.size) ?? null;
        const parsed = s.markdown.length === 0 && s.spans.isNull ? null : e.textRuns;
        const shown = drawing || parsed?.hasSpoiler === true ? this.spoilers.shown(e, parsed, drawing) : 0;
        if (parsed !== null && !parsed.isPlain && parsed.string.length !== 0) {
            const rich = this.content$_$_$_$_$kern$link$shown$for(parsed.rich, spec, base, flags, s.kerning, s.markdownLinkInk, shown, e);
            rich.lineHeight = lineHeight;
            rich.base = face;
            return rich;
        }
        const secret = s.secretText.length !== 0;
        const text = secret ? this.secret(s) : parsed?.string ?? s.rawText;
        const span = new Span(text.length === 0 ? '\u200b' : text, face, flags, new Ink(0, 0, 0), 0, s.kerning, null, s.legacyStrike);
        return new Content([span], [], [], [], [], base, lineHeight, null, secret);
    }

    laid(source, s, maxWidth, lineLimit) {
        const spans = source.k === K.string ? Value.spans(LoomParsedSpans.init$plain(source.v)) : source;
        const rich = s.markdown.length === 0 ? LoomSpans.parse$_(spans) : LoomSpans.parse$_$markdown$boldInk$linkWeight(spans, s.markdown, s.markdownInk, s.markdownLink);
        if (rich.string.length === 0) return null;
        const content = this.content$_$_$_$_$kern$link$shown$for(rich, s.font, new Ink(0, 0, 0), 0, s.kerning, null, 1);
        if (content.spans.length === 0) return null;
        const made = this.block$_(new Key(content.spans, content.quotes, maxWidth < Number.MAX_VALUE ? maxWidth : Infinity, lineLimit ?? 0,
            Truncation.init$_(s.truncation), 0.0, null, this.palette.face(s.font), false, s.naturalTextAlignment));
        return new LaidText(made, content.spans, this.palette.face(s.font));
    }

    loomSpanTextSize(spans, s, maxWidth, lineLimit) {
        const laid = this.laid(spans, s, maxWidth, lineLimit);
        if (laid === null) return { size: new CGSize(0, 0), lines: 0 };
        return { size: laid.block.size, lines: laid.block.lines };
    }

    richPlaced(spans, style = new FontSpec(), ink, width, lines) {
        const rich = LoomSpans.parse$_(spans), face = this.palette.face(style);
        const content = rich.runs.length === 0
            ? new Content([new Span(rich.string.length === 0 ? '\u200b' : rich.string, face, 0, ink)], [])
            : this.content$_$_$_$_$kern$link$shown$for(rich, style, ink, 0, 0, null, 1);
        const block = this.block$_(new Key(content.spans, [], width, lines, Truncation.end, 0.0, null, face));
        return new Placed(content, block, Align.start, block.size.width, new CGPoint(0, 0));
    }

    badge(value) {
        const rich = LoomSpans.parse$_(value.asString === null ? value : Value.list([Value.record(new Map([['text', value]]))]));
        if (rich.string.length === 0) return null;
        const font = new Style().font;
        const content = this.content$_$_$_$_$kern$link$shown$for(rich, font, this.palette.ink$_$_(null, 'text'), 0, 0, null, 1);
        const block = this.block$_(new Key(content.spans, [], Infinity, 1, Truncation.end, 0.0, null, this.palette.face(new Style().font)));
        return new Placed(content, block, Align.start, block.size.width, new CGPoint(0, 0));
    }

    content$_$_$_$_$kern$link$shown$for(rich, spec, base, flags, kern, link, shown, element = null) {
        const string = rich.string;
        const length = string.length;
        const spans = [], marks = [], backgrounds = [], pictures = [];
        let offset = 0;
        for (const run of rich.runs) {
            if (!(run.location >= 0 && run.length >= 0 && run.location + run.length <= length)) continue;
            const piece = run.location === 0 && run.length === length ? string : decodeUTF16(string.substr(run.location, run.length));
            const pieceBytes = utf8Count(piece);
            const font = spec.clone();
            if (run.style != null && this.palette.fonts.has(run.style)) {
                font.style = run.style;
                font.size = null;
                font.weight = null;
            }
            if (run.size != null) font.size = run.size;
            if (run.weight != null) font.weight = run.weight;
            if (run.mono || run.code) font.monospaced = true;
            if (run.code && run.size == null) font.size = Math.max(1, this.palette.face(font).size - 1);
            const face = this.palette.face(font);
            if (run.rounded) face.family = Palette.rounded;
            const span = new Span(piece, face, flags, base, 0.0, run.kern ?? kern, null, element?.style.legacyStrike === true);
            if (run.italic) span.flags |= 1;
            if (run.underline) span.flags |= 2;
            if (run.strike) span.flags |= 4;
            span.flags >>>= 0;
            if (run.color != null) span.ink = this.palette.ink$_$_(run.color, 'text');
            else if (run.link != null) span.ink = this.palette.ink$_$_(link ?? ColorRef.token('link'), 'accent');
            const mark = new Mark(offset, offset + pieceBytes, run.link ?? null, null, null, run.spoiler, run.spoiler ? shown * shown * (3 - 2 * shown) : 1);
            const image = run.image ?? run.emoji ?? null;
            if (image !== null) {
                mark.image = image;
                const own = run.image != null ? this.size(run.image, element) : null;
                if (run.image != null) pictures.push({ name: run.image, size: own });
                mark.height = own === null ? null : own.height;
                span.attachment = own !== null ? own.width : Math.ceil(face.size * 1.25);
            }
            if (run.spoiler) span.ink = span.ink.faded(mark.shown);
            const ink = run.background != null ? this.palette.ink$_$_(run.background, 'surface') : null;
            if (ink !== null && ink.a > 0) {
                const metrics = this.shaper.metrics(face), range = new NSRange(offset, pieceBytes);
                const background = LoomSpanBackground.init$_$range$color$ascent$descent(run, range, ink.faded(mark.shown), metrics.ascent, metrics.descent);
                if (spans.length !== 0) spans[spans.length - 1].gap += background.textGap;
                span.gap = background.textGap;
                backgrounds.push(background);
            }
            if (mark.link !== null || mark.image !== null || mark.spoiler) marks.push(mark);
            offset += pieceBytes;
            spans.push(span);
        }
        return new Content(spans, marks, backgrounds, this.quoted(rich, spec), pictures);
    }

    block$_$content$width(e, content, width) {
        const s = e.style;
        return this.block$_(new Key(content.spans, content.quotes, Number.isFinite(width) ? width : Infinity, s.lineLimit, Truncation.init$_(s.truncation),
            s.firstLineIndent, content.lineHeight, content.base, false, s.naturalTextAlignment, content.secret));
    }

    marks(e, local, slop = 0) {
        const content = this.content$_$drawing$ink(e);
        if (content.marks.length === 0 && content.quotes.length === 0) return [];
        const placed = this.placed$_$content(e, content), block = placed.block;
        const point = new CGPoint(local.x - placed.origin.x, local.y - placed.origin.y);
        const headers = placed.headers.filter(h => h.frame.contains(local)).map(h => new Mark(0, 0, h.target));
        return headers.concat(content.marks.filter(mark =>
            this.rects(block, mark, l => new CGPoint(block.lead(l, placed.width, placed.align), 0)).some(r => r.insetBy(0, -slop).contains(point))));
    }

    block$_$width(e, width) { return this.block$_$_$width(e, this.text(e), width); }

    block$_$_$width(e, text, width) {
        const made = text.block(width, () => this.block$_$content$width(e, text.content, width));
        this.keep(made);
        return made;
    }

    links(e) {
        const content = this.content$_$drawing$ink(e);
        if (!content.hasLinks) return [];
        const links = [];
        for (const mark of content.marks) {
            const target = mark.link;
            if (target === null) continue;
            const last = links.length > 0 ? links[links.length - 1] : null;
            if (last !== null && last.range.upperBound === mark.start && last.target === target) {
                last.range = new Range(last.range.lowerBound, mark.end);
            } else {
                links.push({ target, range: new Range(mark.start, mark.end) });
            }
        }
        const layout = this.placed$_$content(e, content);
        const bytes = new TextEncoder().encode(layout.text);
        const out = layout.headers.slice();
        for (const { target, range } of links) {
            if (!(range.upperBound <= bytes.length)) continue;
            const frame = layout.rects(range).reduce((a, r) => a.union(r), CGRect.null);
            if (frame.isNull) continue;
            out.push({ text: new TextDecoder().decode(bytes.subarray(range.lowerBound, range.upperBound)), target, frame });
        }
        return out;
    }

    measureText(element, maxWidth) {
        const text = this.text(element), made = this.block$_$_$width(element, text, maxWidth);
        if (element.textLayout === text) text.measured = made;
        else element.textLayout = made;
        return made.size;
    }

    textBrokeLines(element) {
        const measured = ElementText.measured(element);
        if (measured === null) return null;
        return measured.lines > 0 ? measured.truncated || measured.lines > 1 : null;
    }

    firstBaseline(element) {
        const measured = ElementText.measured(element);
        return measured !== null && measured.baselines.length > 0 ? measured.baselines[0] : null;
    }

    fieldBaseline(element, height) {
        const sample = this.line('Hg', this.palette.face(element.effectiveFont), new Ink(0, 0, 0));
        return (height - sample.size.height) / 2 + (sample.baselines.length > 0 ? sample.baselines[0] : 0);
    }

    imagePlaced(_element) {}

    size(image, element) {
        const size = this.images.size(image);
        if (size !== null) return size;
        if (element != null && this.images.loading(image)) {
            let entry = this.waiting.get(element);
            if (entry === undefined) {
                entry = { element, images: new Set() };
                this.waiting.set(element, entry);
            }
            entry.images.add(image);
        }
        return null;
    }

    imageSize(element) {
        const s = element.style;
        if (s.width == null && s.height == null && s.image.length !== 0) {
            const box = this.images.symbolSize(s.image, s.symbol) ?? this.size(s.image, element);
            if (box !== null) {
                const mark = s.checkmark.length === 0 ? null : this.size(s.checkmark, element);
                if (mark === null) return box;
                return new CGSize(Math.max(box.width, mark.width), Math.max(box.height, mark.height));
            }
        }
        const side = this.palette.face(element.effectiveFont).size;
        const w = s.width != null && Number.isFinite(s.width) ? s.width : null, h = s.height != null && Number.isFinite(s.height) ? s.height : null;
        return new CGSize(w ?? h ?? side + 4, h ?? w ?? side + 4);
    }

    segmentWidths(options, element) {
        const face = this.palette.face(element.effectiveFont);
        return options.map(o => this.line(o.title, face, new Ink(0, 0, 0)).size.width + o.iconsWidth + 32);
    }

    mediaSize(element, offered) { return this.measureChild?.(element, offered) ?? null; }

    measureControl(element, maxWidth) {
        const s = element.style;
        switch (element.kind) {
            case NodeKind.segments: {
                const titles = LoomSegmentOption.read(s.steps);
                const size = GlassSetting.active === GlassBackend.gpui && !s.disabled && titles.length !== 0 ? MetalGlassSegmentSize.init$name(s.glassSize) : null;
                if (size !== null) {
                    const face = new Face(Palette.system, MetalGlassSegmentedLayout.fontSize, 400);
                    const layout = new MetalGlassSegmentedLayout(titles.map(t => t.title), titles.map(t => this.line(t.title, face, new Ink(0, 0, 0)).size.width), size);
                    return Number.isFinite(maxWidth) ? new CGSize(Math.min(layout.controlSize.width, maxWidth), layout.controlSize.height) : layout.controlSize;
                }
                return SegmentsLayout.measure(element, this, maxWidth);
            }
            case NodeKind.tokenField: {
                const width = Number.isFinite(maxWidth) ? maxWidth : 200;
                return new CGSize(width, Math.min(this.tokens$_$width(element, width).height, TokenList.tallest));
            }
            case NodeKind.textField: {
                if (!(s.lineLimit > 1 || Field.wrapsPlaceholder(element))) return null;
                const width = Number.isFinite(maxWidth) ? maxWidth : 200, inner = width - Field.inset(element) - 8;
                const field = Field.block(element, this, inner);
                let lines = Math.min(field.lines, Math.max(1, s.lineLimit));
                if (Field.wrapsPlaceholder(element)) lines = Math.max(lines, Field.block(element, this, inner, '').lines);
                return new CGSize(width, Math.max(28, lines * field.height + Field.margin * 2));
            }
            case NodeKind.chart: case NodeKind.chartLegend: return this.measureChart(element, maxWidth);
            default:
                return null;
        }
    }
}

export function install() {
    Object.defineProperty(LoomSegmentOption.prototype, 'iconsWidth', {
        configurable: true,
        get() { return this.icons.length === 0 ? 0 : this.icons.length * 19 + 1; },
    });
}
