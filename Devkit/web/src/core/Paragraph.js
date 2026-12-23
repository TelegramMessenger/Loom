import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { NSRange } from './Markdown.js';
import { LoomLineTruncation } from './ClusterLine.js';
import { LoomParagraphBlocks } from './ParagraphBlocks.js';
import { LoomParagraphShaper } from './ParagraphShaper.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function maxRange(r) { return r.location + r.length; }
function intersection(a, b) {
    const loc = smax(a.location, b.location), end = smin(maxRange(a), maxRange(b));
    return end > loc ? new NSRange(loc, end - loc) : new NSRange(0, 0);
}

class Rules {
    constructor(name) { this.name = name; Object.freeze(this); }
    static paragraph = new Rules('paragraph');
    static textView = new Rules('textView');
}

class Cutouts {
    constructor(topLeading = null, topTrailing = null, bottomTrailing = null) {
        this.topLeading = topLeading;
        this.topTrailing = topTrailing;
        this.bottomTrailing = bottomTrailing;
    }
    clone() { return new Cutouts(this.topLeading?.clone() ?? null, this.topTrailing?.clone() ?? null, this.bottomTrailing?.clone() ?? null); }
}

export class LoomParagraphOptions {
    static Rules = Rules;
    static Cutouts = Cutouts;

    constructor() {
        this.rules = Rules.paragraph;
        this.lineLimit = null;
        this.lineSpacing = null;
        this.defaultFont = null;
        this.baselineReferenceFont = null;
        this.cutouts = new Cutouts();
        this.truncation = LoomLineTruncation.end;
        this.truncationColor = null;
        this.penFlush = 0;
        this.baselineOffset = 0;
        this.glyphOffset = 0;
        this.rightToLeftBlockInset = 28;
        this.fillsWidth = false;
        this.embeddedPixelScale = null;
    }

    clone() {
        const c = Object.assign(Object.create(LoomParagraphOptions.prototype), this);
        c.cutouts = this.cutouts.clone();
        return c;
    }
}

export class LoomParagraphBlock {
    constructor(range, padding, trailingInset, headerSize = new CGSize(0, 0), id = 0) {
        this.id = id;
        this.range = range;
        this.padding = padding;
        this.trailingInset = trailingInset;
        this.headerSize = headerSize;
    }
    clone() { return new LoomParagraphBlock(this.range, this.padding, this.trailingInset, this.headerSize, this.id); }
}

class Line {
    constructor(line, range, frame, flush, isLastAllowedLine, isRightToLeft, startsInBlock) {
        this.line = line;
        this.range = range;
        this.frame = frame;
        this.flush = flush;
        this.isLastAllowedLine = isLastAllowedLine;
        this.isRightToLeft = isRightToLeft;
        this.startsInBlock = startsInBlock;
    }
}

class Block {
    constructor(index, firstLine, frame) {
        this.index = index;
        this.firstLine = firstLine;
        this.frame = frame;
    }
    clone() { return new Block(this.index, this.firstLine, this.frame.clone()); }
}

class EmbeddedItem {
    constructor(index, line, range, rect) {
        this.index = index;
        this.line = line;
        this.range = range;
        this.rect = rect;
    }
}

class DecorationKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    static strikethrough = new DecorationKind('strikethrough');
    static underline = new DecorationKind('underline');
}

class Decoration {
    static Kind = DecorationKind;
    constructor(kind, line, range, color, frame) {
        this.kind = kind;
        this.line = line;
        this.range = range;
        this.color = color;
        this.frame = frame;
    }
}

export class LoomParagraphShape {
    static Line = Line;
    static Block = Block;
    static EmbeddedItem = EmbeddedItem;
    static Decoration = Decoration;

    constructor(options) {
        this.lines = [];
        this.blocks = [];
        this.size = CGSize.zero;
        this.lineHeight = 0;
        this.truncated = false;
        this.embeddedItems = [];
        this.decorations = [];
        this.options = options;
    }

    clone() {
        const c = Object.assign(Object.create(LoomParagraphShape.prototype), this);
        c.lines = this.lines.slice();
        c.blocks = this.blocks.map(b => b.clone());
        c.size = this.size.clone();
        c.embeddedItems = this.embeddedItems.slice();
        c.decorations = this.decorations.slice();
        return c;
    }

    glyphOrigins(drawingSize = null) {
        const drawing = drawingSize ?? this.size;
        const top = rounded((drawing.height - this.size.height) / 2);
        return this.lines.map(line => {
            let pen = line.line.pen(line.flush, drawing.width);
            const cutout = this.options.cutouts.topTrailing;
            if (line.flush === 1 && cutout !== null && line.frame.maxY <= cutout.height) pen -= cutout.width;
            if (line.isRightToLeft && this.blocks.some(b => b.frame.contains(line.frame.origin))) pen -= this.options.rightToLeftBlockInset;
            return new CGPoint(pen + line.frame.minX, top + line.frame.minY + this.options.glyphOffset);
        });
    }

    textRects(range) {
        return this.rects(range, (line, part) => {
            const start = line.line.caret(part.location);
            const end = line.line.caret(maxRange(part));
            if (start.primary !== end.primary) return { x: smin(start.primary, end.primary), width: Math.abs(end.primary - start.primary) };
            const left = smin(smin(start.primary, start.secondary), end.secondary);
            return { x: left, width: smax(smax(start.primary, start.secondary), end.secondary) - left };
        });
    }

    coverRects(range) {
        return this.rects(range, (line, part) => {
            const start = line.line.caret(part.location).primary;
            const end = line.line.caret(maxRange(part)).primary;
            return { x: smin(start, end), width: Math.abs(end - start) };
        }, line => (line.isRightToLeft ? this.size.width - line.frame.width : 0));
    }

    rects(range, extent, shift = () => 0) {
        const result = [];
        this.lines.forEach((line, index) => {
            const part = intersection(range, line.range);
            if (!(part.length > 0)) return;
            const metrics = line.line.metrics;
            const { x, width } = extent(line, part);
            const rect = new CGRect(x + line.frame.minX + shift(line), line.frame.minY - line.frame.height + 2,
                width, line.frame.height + Math.ceil(metrics.descent - metrics.leading));
            result.push({ line: index, rect });
        });
        return result;
    }
}

export class LoomParagraph {
    constructor(label, shaped, blocks = [], embeddedRanges = [], underlineRanges = [], undecoratedRanges = [], hasDecorations = false) {
        this.label = label;
        this.shaped = shaped;
        this.blocks = new LoomParagraphBlocks(blocks);
        this.embeddedRanges = embeddedRanges;
        this.underlineRanges = underlineRanges;
        this.undecoratedRanges = undecoratedRanges;
        this.hasDecorations = hasDecorations;
    }

    shape(width, options = new LoomParagraphOptions()) {
        const font = this.label.length > 0 && (Number.isFinite(width) || options.rules === Rules.textView)
            ? (this.label.firstFont ?? options.defaultFont) : null;
        if (font == null) {
            const empty = new LoomParagraphShape(options);
            if (options.fillsWidth) empty.size.width = smax(0, width);
            return empty;
        }
        const shaper = new LoomParagraphShaper(this, width, font, options);
        return shaper.shape();
    }
}
