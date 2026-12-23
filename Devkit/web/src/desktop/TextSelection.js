import { CGPoint } from '../core/geometry.js';
import { Range, characters, rounded, utf8Count } from '../core/swift.js';
import { NSRange } from '../core/Markdown.js';
import { LoomSpanBackground } from '../core/SpanBackground.js';
import { LoomTextEdit } from '../core/LoomTextEdit.js';
import { Typesetter } from './Typesetter.js';

class Unit {
    constructor(name) {
        this.name = name;
        Object.freeze(this);
    }
    static character = new Unit('character');
    static word = new Unit('word');
    static paragraph = new Unit('paragraph');
    static whole = new Unit('whole');
}

function isNewline(ch) { return /^(\r\n|[\n\r\u000b\u000c\u0085\u2028\u2029])/u.test(ch); }

function boundaries(text) {
    const chars = characters(text);
    const starts = [0];
    let bytes = 0;
    for (const ch of chars) {
        bytes += utf8Count(ch);
        starts.push(bytes);
    }
    return { chars, starts };
}

export class TextSelection {
    static Unit = Unit;

    constructor() {
        this.element = null;
        this.text = '';
        this.unit = Unit.character;
        this.anchor = new Range(0, 0);
        this.range = new Range(0, 0);
    }

    static init$_$_$at$by(element, text, offset, unit) {
        const s = new TextSelection();
        s.element = element;
        s.text = text;
        s.unit = unit;
        s.anchor = TextSelection.span(text, offset, unit);
        s.range = s.anchor;
        return s;
    }

    static init$_$_$_$by(element, text, range, unit = Unit.character) {
        const s = new TextSelection();
        s.element = element;
        s.text = text;
        s.unit = unit;
        s.anchor = range;
        s.range = range;
        return s;
    }

    clone() {
        const s = new TextSelection();
        Object.assign(s, this);
        return s;
    }

    extend(offset) {
        const reached = TextSelection.span(this.text, offset, this.unit);
        this.range = new Range(Math.min(this.anchor.lowerBound, reached.lowerBound), Math.max(this.anchor.upperBound, reached.upperBound));
    }

    grow(offset) {
        const at = TextSelection.span(this.text, offset, Unit.character).lowerBound;
        this.range = new Range(Math.min(this.range.lowerBound, at), Math.max(this.range.upperBound, at));
    }

    get selected() { return TextSelection.part(this.text, this.range); }

    static part(text, range) { return new TextDecoder().decode(new TextEncoder().encode(text).subarray(range.lowerBound, range.upperBound)); }

    static span(text, offset, unit) {
        const limit = utf8Count(text);
        const at = Math.max(0, Math.min(limit, offset));
        if (unit === Unit.whole) return new Range(0, limit);
        const { chars, starts } = boundaries(text);
        const end = chars.length;
        let index = 0;
        while (index < end && starts[index + 1] <= at) index += 1;
        const place = i => starts[i];
        if (unit === Unit.character) return new Range(place(index), place(index));
        if (index === end && index > 0) index -= 1;
        if (!(index < end)) return new Range(0, 0);
        const matches = unit === Unit.paragraph ? i => !isNewline(chars[i]) : i => LoomTextEdit.isWord(chars, i);
        if (!matches(index)) return new Range(place(index), place(index + 1));
        let low = index, high = index + 1;
        while (low > 0 && matches(low - 1)) low -= 1;
        while (high < end && matches(high)) high += 1;
        return new Range(place(low), place(high));
    }
}

export class Placed {
    constructor(content, block, align, width, origin) {
        this.content = content;
        this.block = block;
        this.align = align;
        this.width = width;
        this.origin = origin;
    }

    get text() { return this.content.spans.map(s => s.text).join(''); }

    covers(p) {
        const block = this.block, origin = this.origin;
        if (!(block.lines > 0 && p.y >= origin.y && p.y <= origin.y + block.size.height && !this.isHeader(p))) return false;
        const line = this.line(p), lead = origin.x + block.lead(line, this.width, this.align);
        return p.x >= lead && p.x <= lead + block.widths[line];
    }

    span(link) {
        const parts = link.start < link.end ? this.content.marks.filter(m => m.link === link.link) : [];
        const end = parts.reduce((e, m) => m.start === e ? m.end : e, link.end);
        const start = parts.slice().reverse().reduce((s, m) => m.end === s ? m.start : s, link.start);
        return new Range(start, end);
    }

    line(p) { return this.block.line(p.y - this.origin.y); }

    offset(p, under = false) {
        const block = this.block;
        if (!(block.lines > 0)) return 0;
        const line = this.line(p), x = p.x - this.origin.x - block.lead(line, this.width, this.align);
        const nearest = Math.max(block.start(line), Math.min(block.end(line), block.byte(line, x)));
        if (!(under && nearest > block.start(line))) return nearest;
        const { starts } = boundaries(this.text);
        let k = 0;
        while (k + 1 < starts.length && starts[k + 1] <= nearest) k += 1;
        const before = starts[Math.max(0, k - 1)];
        return nearest === block.end(line) || block.covers(line, new Range(before, nearest), x) ? before : nearest;
    }

    get backgrounds() {
        const content = this.content, block = this.block;
        if (content.backgrounds.length === 0) return [];
        const lines = [];
        for (let line = 0; line < block.lines; line++) {
            lines.push({
                range: new NSRange(block.start(line), block.end(line) - block.start(line)),
                origin: new CGPoint(block.lead(line, this.width, this.align), block.baselines[line]),
            });
        }
        const lineHeight = content.lineHeight ?? Math.floor(block.ascent + block.descent);
        return LoomSpanBackground.figures(content.backgrounds, lines, lineHeight, null, l => block.lineMetrics[l], (line, range, _) => {
            const extent = block.extent(line, new Range(range.location, range.location + range.length));
            return { left: extent.left, right: extent.right, gap: extent.gap };
        });
    }

    rects(range) {
        const block = this.block;
        return block.rects(range.lowerBound, range.upperBound, l => new CGPoint(this.origin.x + block.lead(l, this.width, this.align), this.origin.y));
    }
}

export function install() {
    Object.assign(Typesetter.prototype, {
        placed$_(e) { return this.placed$_$content(e, this.content$_$drawing$ink(e)); },

        placed$_$content(e, content) {
            const s = e.style;
            const width = e.frame.width - s.padding.horizontal, height = e.frame.height - s.padding.top - s.padding.bottom;
            const block = this.block$_$content$width(e, content, width);
            return new Placed(content, block, s.textAlign, width,
                new CGPoint(s.padding.leading, s.padding.top + Math.max(0, rounded((height - block.size.height) / 2))));
        },
    });
}
