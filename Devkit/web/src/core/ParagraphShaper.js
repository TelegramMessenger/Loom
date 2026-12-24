import { CGRect } from './geometry.js';
import { NSRange } from './Markdown.js';
import { LoomColor } from './Graphics.js';
import { LoomTextBaseline } from './TextBaseline.js';
import { LoomParagraphShape, LoomParagraphOptions } from './Paragraph.js';
import { LoomParagraphDecorations } from './ParagraphDecorations.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function maxRange(r) { return r.location + r.length; }
function intersection(a, b) {
    const loc = smax(a.location, b.location), end = smin(maxRange(a), maxRange(b));
    return end > loc ? new NSRange(loc, end - loc) : new NSRange(0, 0);
}

class Slot {
    constructor(baseline, leading, breakWidth, extraWidth, minimumWidth) {
        this.baseline = baseline;
        this.leading = leading;
        this.breakWidth = breakWidth;
        this.extraWidth = extraWidth;
        this.minimumWidth = minimumWidth;
    }
}

export class LoomParagraphShaper {
    constructor(paragraph, width, font, options) {
        this.paragraph = paragraph;
        this.breaker = paragraph.shaped.lineBreaker(100);
        this.options = options;
        this.width = width;
        this.font = font;
        this.height = LoomTextBaseline.lineHeight(font);
        this.spacing = options.lineSpacing ?? Math.floor(this.height * 0.12);
        const reference = options.baselineReferenceFont;
        if (reference != null) {
            this.lift = LoomTextBaseline.lift$_$lineHeight$spacing$matching(font, this.height, this.spacing, reference);
        } else {
            this.lift = LoomTextBaseline.lift$_$lineHeight$spacing(font, this.height, this.spacing);
        }
        this.matchesTextView = options.rules === LoomParagraphOptions.Rules.textView;
        this.cursor = 0;
        this.breakInset = 0;
        this.openBlockID = null;
        this.lineBlocks = [];
        this.decorations = new LoomParagraphDecorations();
        this.result = new LoomParagraphShape(options);
        this.result.lineHeight = this.height;
    }

    shape() {
        const result = this.result;
        while (this.cursor < this.paragraph.label.length && this.appendLine()) {  }
        if (this.matchesTextView && this.cursor === this.paragraph.label.length) this.openBlock(this.paragraph.blocks.block(this.cursor - 1));
        const endsAtLimit = result.lines.length === 0 ? false : result.lines[result.lines.length - 1].isLastAllowedLine;
        if (result.lines.length !== 0 && !(this.matchesTextView && endsAtLimit)) result.size.height += this.spacing;
        result.blocks = this.mergedBlocks();
        result.embeddedItems = this.decorations.placedEmbeddedItems(result);
        result.decorations = this.decorations.items;
        if (this.options.fillsWidth) result.size.width = smax(result.size.width, this.width);
        return result;
    }

    appendLine() {
        const { paragraph, options, result, breaker, height, spacing } = this;
        const block = paragraph.blocks.block(this.cursor);
        const startsBlock = this.openBlock(block);
        const slot = this.makeSlot(block);
        const isLast = result.lines.length + 1 === options.lineLimit;
        const count = isLast && slot.breakWidth > 0 ? 1 : breaker.suggestedCount(this.cursor, slot.breakWidth);
        if (!(count > 0)) return false;

        const line = isLast ? this.lastLine(slot) : breaker.line(this.cursor, count, null);
        const range = isLast ? this.sourceRange(line) : new NSRange(this.cursor, count);
        const isRightToLeft = isLast ? line.containsRightToLeft : line.startsRightToLeft;
        const frame = new CGRect(slot.leading, slot.baseline, Math.ceil(line.metrics.inkWidth), height);
        const shaped = new LoomParagraphShape.Line(line, range, frame, this.flush(isRightToLeft), isLast, isRightToLeft, block !== null);
        if (result.lines.length !== 0) result.size.height += spacing;
        result.size.width = smax(smax(result.size.width, frame.width + (isLast && isRightToLeft ? 0 : slot.extraWidth)), slot.minimumWidth);
        result.size.height += isLast && this.matchesTextView ? height + spacing : height;
        if (paragraph.hasDecorations) {
            this.decorations.append(shaped, result.lines.length, this.cursor, result.truncated, paragraph, this.font);
        }
        result.lines.push(shaped);
        if (isLast) return false;

        this.appendBlock(shaped, slot, startsBlock);
        this.cursor += count;
        if (block !== null && (paragraph.blocks.block(this.cursor)?.id ?? null) !== block.id) result.size.height += block.padding * 1.5;
        return true;
    }

    openBlock(block) {
        const opened = (() => {
            if (block === null || block.id === this.openBlockID) return false;
            if (this.matchesTextView) {
                this.result.size.height += block.padding + this.spacing;
                this.result.size.height += block.headerSize.height;
            } else {
                this.result.size.height += block.padding + this.spacing + block.headerSize.height;
            }
            return true;
        })();
        this.openBlockID = block?.id ?? null;
        return opened;
    }

    makeSlot(block) {
        const { options, result, height, spacing, width } = this;
        const inset = (block?.padding ?? 0) * 2;
        let extraWidth = 0;
        let minimumWidth = 0;
        if (block !== null) {
            this.breakInset = inset + block.trailingInset;
            extraWidth = this.breakInset;
            minimumWidth = block.headerSize.width + this.breakInset;
        }
        let baseline = options.baselineOffset + Math.floor(result.size.height + height - spacing * 2) + this.lift;
        if (result.lines.length !== 0) baseline += spacing;
        const slot = new Slot(baseline, inset, width - this.breakInset, extraWidth, minimumWidth);
        const cutout = options.cutouts.topLeading ?? options.cutouts.topTrailing;
        if (cutout != null && baseline < cutout.height + spacing && baseline + height > -spacing) {
            slot.leading = options.cutouts.topLeading?.width ?? 0;
            slot.breakWidth = smax(1, width - cutout.width) - this.breakInset;
            slot.extraWidth = cutout.width;
        }
        return slot;
    }

    lastLine(slot) {
        const { breaker, options, paragraph } = this;
        const tail = breaker.rest(this.cursor, 0);
        const fitted = breaker.truncated(tail, this.width, options.cutouts.bottomTrailing?.width ?? 0, options.truncation,
            () => paragraph.label.ellipsis(this.font, options.truncationColor ?? this.visibleColor(this.truncationIndex(slot))));
        if (fitted.truncated) this.result.truncated = true;
        return fitted.line;
    }

    sourceRange(line) {
        return intersection(line.characterRange, new NSRange(0, this.paragraph.label.length));
    }

    truncationIndex(slot) {
        if (!(slot.breakWidth > 0)) return this.cursor;
        return this.breaker.clusterEnd(this.cursor, slot.breakWidth);
    }

    visibleColor(index) {
        const text = this.paragraph.label;
        const visibleColor = (location, range) => {
            const value = text.foregroundColor(location, range) ?? LoomColor.fallbackInk;
            return value.alpha > 0 ? value : null;
        };
        const start = smin(smax(index, 0), text.length - 1);
        let location = start;
        while (location >= 0) {
            const range = new NSRange(0, 0);
            const color = visibleColor(location, range);
            if (color !== null) return color;
            location = range.location - 1;
        }
        location = start + 1;
        while (location < text.length) {
            const range = new NSRange(0, 0);
            const color = visibleColor(location, range);
            if (color !== null) return color;
            location = maxRange(range);
        }
        return LoomColor.fallbackInk;
    }

    flush(isRightToLeft) {
        const penFlush = this.options.penFlush;
        if (!isRightToLeft) return penFlush;
        if (penFlush === 0) return 1;
        return penFlush === 1 ? 0 : penFlush;
    }

    appendBlock(line, slot, startsBlock) {
        const index = this.paragraph.blocks.lastIndex(line.range);
        if (index === null) return;
        const block = this.paragraph.blocks.get(index);
        const padding = block.padding * 2;
        const header = startsBlock ? block.headerSize.height : 0;
        const frame = new CGRect(0, line.frame.minY - this.height - header,
            smax(line.frame.width + smax(padding + block.trailingInset, slot.extraWidth), slot.minimumWidth),
            this.height + padding + header);
        this.lineBlocks.push(new LoomParagraphShape.Block(index, line.range, frame));
    }

    mergedBlocks() {
        if (this.lineBlocks.length === 0) return [];
        let width = this.lineBlocks[0].frame.width;
        for (const b of this.lineBlocks) if (width < b.frame.width) width = b.frame.width;
        const blocks = this.paragraph.blocks;
        const merged = [];
        for (const entry of this.lineBlocks) {
            const previous = merged.length === 0 ? null : merged[merged.length - 1];
            if (previous !== null && blocks.get(previous.index).id === blocks.get(entry.index).id && previous.frame.intersects(entry.frame)) {
                merged[merged.length - 1].frame = previous.frame.union(entry.frame);
            } else {
                merged.push(entry.clone());
            }
        }
        for (const m of merged) m.frame.size.width = width;
        return merged;
    }
}
