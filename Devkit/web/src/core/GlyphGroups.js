import { Range, CGFloat } from './swift.js';
import { NSRange } from './Markdown.js';
import { upperBound } from './LazyGrid.js';
import { LoomLineExtent } from './TextShaping.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

let segmenter = null;
function rangeOfComposedCharacterSequence(text, at) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    const seg = segmenter.segment(text).containing(at);
    return new NSRange(seg.index, seg.segment.length);
}

export class LoomGlyphGroup {
    constructor(location, glyphs) {
        this.location = location;
        this.glyphs = glyphs;
    }

    clone() { return new LoomGlyphGroup(this.location, new Range(this.glyphs.lowerBound, this.glyphs.upperBound)); }
    equals(o) { return o instanceof LoomGlyphGroup && this.location === o.location && this.glyphs.equals(o.glyphs); }

    static ranges(groups, runEnd, text) {
        const reversed = groups.length > 1 && groups[0].location > groups[1].location;
        let ordered = true;
        for (let i = 1; i < groups.length; i++) {
            const a = groups[i - 1].location, b = groups[i].location;
            if (!(reversed ? a > b : a < b)) { ordered = false; break; }
        }
        const starts = ordered ? [] : groups.map(g => g.location).sort((a, b) => a - b);
        return groups.map((group, index) => {
            const start = group.location;
            if (!(start >= 0 && start < text.length)) return new NSRange(start, 0);
            let next;
            if (ordered) {
                const neighbor = reversed ? index - 1 : index + 1;
                next = neighbor >= 0 && neighbor < groups.length ? groups[neighbor].location : runEnd;
            } else if (starts.length <= 64) {
                next = starts.find(s => s > start) ?? runEnd;
            } else {
                const upper = upperBound(starts, start);
                next = upper < starts.length ? starts[upper] : runEnd;
            }
            const end = smax(rangeOfComposedCharacterSequence(text, start).upperBound, smin(next, runEnd));
            return new NSRange(start, smax(0, smin(end, text.length) - start));
        });
    }
}

export class LoomGlyphGroups {
    constructor(indices, text) {
        this.indices = indices;
        this.text = text;
        this.position = 0;
    }

    next() {
        const indices = this.indices, text = this.text;
        if (!(this.position < indices.length)) return null;
        const first = this.position, index = indices[first];
        const character = index >= 0 && index < text.length ? rangeOfComposedCharacterSequence(text, index) : new NSRange(index, 1);
        this.position += 1;
        while (this.position < indices.length && character.contains(indices[this.position])) this.position += 1;
        return new LoomGlyphGroup(character.location, new Range(first, this.position));
    }

    *[Symbol.iterator]() {
        for (let group = this.next(); group !== null; group = this.next()) yield group;
    }
}

function init$of(glyphs) {
    let minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude;
    for (const glyph of glyphs) {
        minX = smin(minX, glyph.x);
        maxX = smax(maxX, glyph.x + glyph.advance);
    }
    return new LoomLineExtent(minX, maxX);
}

export function install() {
    LoomLineExtent.init$of = init$of;
}
