import { CGPoint, CGRect } from './geometry.js';
import { NSRange } from './Markdown.js';
import { LoomTextBaseline } from './TextBaseline.js';
import { LoomParagraphShape } from './Paragraph.js';
import { orderedFirstIndex } from './ParagraphBlocks.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function maxRange(r) { return r.location + r.length; }
function intersection(a, b) {
    const loc = smax(a.location, b.location), end = smin(maxRange(a), maxRange(b));
    return end > loc ? new NSRange(loc, end - loc) : new NSRange(0, 0);
}
function locationInRange(location, range) { return location >= range.location && location - range.location < range.length; }

export class LoomParagraphDecorations {
    constructor() {
        this.embedded = [];
        this.items = [];
    }

    clone() { const c = new LoomParagraphDecorations(); c.embedded = this.embedded.slice(); c.items = this.items.slice(); return c; }

    append(line, index, start, isTruncated, paragraph, font) {
        if (isTruncated && LoomParagraphDecorations.takesColorFromContext(line.line, start)) return;
        paragraph.label.forEachDecorationRun(line.range, (range, run) => {
            const isEmbedded = this.appendEmbeddedItems(paragraph.embeddedRanges, range, line.line, index);
            const isDecorated = line.isLastAllowedLine || !LoomParagraphDecorations.contains(range.location, paragraph.undecoratedRanges);
            if (!isDecorated) return;
            if (!isEmbedded && run.strikethrough) {
                const capHeight = LoomTextBaseline.capHeight(run.font ?? font);
                this.appendRule(LoomParagraphShape.Decoration.Kind.strikethrough, range, capHeight, run.color, line, index);
            }
            if (run.underline || LoomParagraphDecorations.contains(range.location, paragraph.underlineRanges)) {
                this.appendRule(LoomParagraphShape.Decoration.Kind.underline, range, line.frame.height, run.color, line, index);
            }
        });
    }

    placedEmbeddedItems(shape) {
        return this.embedded.map(item => {
            const line = shape.lines[item.line];
            const pen = Math.floor(line.line.pen(line.flush, shape.size.width));
            const rect = item.rect.offsetBy(line.frame.minX, line.frame.minY).offsetBy(pen, 0);
            return new LoomParagraphShape.EmbeddedItem(item.index, item.line, item.range,
                LoomParagraphDecorations.floored(rect, shape.options.embeddedPixelScale));
        });
    }

    appendRule(kind, range, height, color, line, index) {
        const lower = Math.floor(line.line.caret(range.location).primary);
        let upper = Math.ceil(line.line.caret(maxRange(range)).primary);
        if (line.isLastAllowedLine) {
            if (lower > 0 && upper === 0 && !LoomParagraphDecorations.runsLeft(range, lower, line.line)) upper = line.frame.width;
            const visibleIndex = line.line.character(new CGPoint(lower, line.frame.minY));
            if (lower === 0 && !locationInRange(visibleIndex, range)) return;
        }
        const frame = new CGRect(lower < upper ? lower : upper, 0, Math.abs(upper - lower), height);
        this.items.push(new LoomParagraphShape.Decoration(kind, index, range, color, frame));
    }

    appendEmbeddedItems(ranges, range, line, lineIndex) {
        let index = orderedFirstIndex(ranges, r => maxRange(r) > range.location);
        let found = false;
        while (index < ranges.length && ranges[index].location < maxRange(range)) {
            const part = intersection(ranges[index], range);
            const rect = LoomParagraphDecorations.embeddedRect(part, line);
            if (rect !== null) {
                this.embedded.push(new LoomParagraphShape.EmbeddedItem(index, lineIndex, part, rect));
            }
            found = true;
            index += 1;
        }
        return found;
    }

    static embeddedRect(range, line) {
        const lineRange = line.characterRange;
        const start = line.caret(range.location);
        if (!(range.location >= lineRange.location && maxRange(range) <= maxRange(lineRange)
            && (lineRange.location === range.location || start.primary !== 0))) return null;

        const extent = line.glyphExtent(range);
        const left = Math.floor(extent?.minX ?? start.secondary);
        const right = Math.ceil(extent?.maxX ?? line.caret(maxRange(range)).secondary);
        if (!(Math.abs(right - left) < 200)) return null;
        let width = Math.floor(Math.abs(right - left));
        if (Math.trunc(width) % 2 !== 0) width += 1;
        const metrics = line.metrics;
        const height = metrics.ascent + metrics.descent;
        const rect = new CGRect(smin(left, right) + 1, Math.floor(metrics.descent - height), width, Math.ceil(height));
        return rect.insetBy(-2, -2);
    }

    static runsLeft(range, start, line) {
        const extent = line.glyphExtent(range);
        return extent != null ? extent.minX + extent.maxX < start * 2 : false;
    }

    static takesColorFromContext(line, start) {
        const s = line.contextColorStart;
        return s != null ? s <= start : false;
    }

    static floored(rect, scale) {
        if (scale == null) return rect;
        return new CGRect(Math.floor(rect.minX * scale) / scale, Math.floor(rect.minY * scale) / scale,
            Math.floor(rect.width * scale) / scale, Math.floor(rect.height * scale) / scale);
    }

    static contains(location, ranges) {
        const index = orderedFirstIndex(ranges, r => maxRange(r) > location);
        return index < ranges.length && locationInRange(location, ranges[index]);
    }
}
