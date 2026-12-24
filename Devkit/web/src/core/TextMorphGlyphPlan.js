import { CGPoint } from './geometry.js';
import { Int } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class TextMorphTiming {
    static defaultDuration = 0.32;

    constructor(curve) {
        this.duration = smin(0.6, smax(0.15, curve?.duration ?? TextMorphTiming.defaultDuration));
        this.fades = smax(this.duration, TextMorphTiming.defaultDuration);
        this.fadeOut = this.fades * 0.35;
        this.fadeIn = this.fades * 0.55;
        this.lead = this.fades * 0.3;
        if (curve != null) {
            this.settle = curve.kind.$ === 'spring' ? smax(this.duration, curve.duration) : curve.duration + curve.delay;
        } else {
            this.settle = this.duration;
        }
    }

    clone() { return this; }
    equals(o) {
        return o instanceof TextMorphTiming && this.duration === o.duration && this.settle === o.settle && this.fadeOut === o.fadeOut
            && this.fadeIn === o.fadeIn && this.lead === o.lead && this.fades === o.fades;
    }

    step(lines) {
        return lines > 1 ? smin(0.025, this.fades * 0.4 / (lines - 1)) : 0;
    }
}

export class TextMorphGlyph {
    constructor(location, line, ink, frame, cell, style) {
        this.location = location;
        this.line = line;
        this.ink = ink;
        this.frame = frame;
        this.cell = cell;
        this.style = style;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof TextMorphGlyph && this.location === o.location && this.line === o.line && this.ink.equals(o.ink)
            && this.frame.equals(o.frame) && this.cell.equals(o.cell) && this.style === o.style;
    }

    looksLike(other) {
        return this.style === other.style && Math.abs(this.frame.width - other.frame.width) < 0.01 && Math.abs(this.frame.height - other.frame.height) < 0.01;
    }
}

export class TextMorphGlyphPlan {
    constructor(old, next, pairs, sameInk, shift, timing, lines, firstLine = 0) {
        const newAt = new Map();
        next.forEach((glyph, j) => { if (!newAt.has(glyph.location)) newAt.set(glyph.location, j); });
        const step = timing.step(lines);
        const taken = new Array(next.length).fill(false);
        const moves = [], removed = [], inserted = [];
        old.forEach((glyph, i) => {
            const location = pairs.get(glyph.location);
            const j = location === undefined ? undefined : newAt.get(location);
            if (j === undefined || taken[j]) {
                removed.push({ glyph: i, delay: smax(0, glyph.line - firstLine) * step });
                return;
            }
            taken[j] = true;
            const target = next[j];
            const ghost = sameInk && glyph.looksLike(target) ? null : {
                from: new CGPoint(glyph.frame.midX + shift.x, glyph.frame.midY + shift.y),
                to: new CGPoint(glyph.frame.midX + target.ink.x - glyph.ink.x, glyph.frame.midY + target.ink.y - glyph.ink.y),
            };
            moves.push({
                old: i, new: j,
                from: new CGPoint(target.frame.midX + glyph.ink.x - target.ink.x + shift.x, target.frame.midY + glyph.ink.y - target.ink.y + shift.y),
                ghost,
            });
        });
        let insertionEnd = 0.0;
        for (let j = 0; j < next.length; j++) {
            if (taken[j]) continue;
            const delay = timing.lead + smax(0, next[j].line - firstLine) * step;
            inserted.push({ glyph: j, delay });
            insertionEnd = smax(insertionEnd, delay + timing.fadeIn);
        }
        this.moves = moves;
        this.removed = removed;
        this.inserted = inserted;
        this.insertionEnd = insertionEnd;
        this.removalEnd = timing.fadeOut + smax(0, lines - 1) * step;
    }

    clone() { return this; }

    static editedLines(old, next) {
        let first = Int.max, last = 0;
        for (const glyphs of [old, next]) {
            for (const glyph of glyphs) {
                first = smin(first, glyph.line);
                last = smax(last, glyph.line);
            }
        }
        return first <= last ? { first, count: last - first + 1 } : { first: 0, count: 1 };
    }
}
