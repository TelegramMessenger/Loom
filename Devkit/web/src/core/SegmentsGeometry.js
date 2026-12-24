import { CGSize, CGRect } from './geometry.js';
import { Value, K } from './Value.js';
import { rounded } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSegmentsGeometry {
    static height = 40;
    static compactHeight = 30;
    static lensInset = 3;
    static itemInset = 16;
    static overlappingItemInset = 12;
    static itemOverlap = 8;
    static iconSize = 18;
    static iconTitleSpacing = 2;
    static iconSpacing = 1;

    static iconsExtent(count) {
        if (!(count > 0)) return 0;
        return LoomSegmentsGeometry.iconTitleSpacing + count * LoomSegmentsGeometry.iconSize + (count - 1) * LoomSegmentsGeometry.iconSpacing;
    }

    static iconX(textWidth, index) {
        return textWidth + LoomSegmentsGeometry.iconTitleSpacing + index * (LoomSegmentsGeometry.iconSize + LoomSegmentsGeometry.iconSpacing);
    }

    static itemSize(text, iconCount) {
        if (!(iconCount > 0)) return text.clone();
        return new CGSize(text.width + LoomSegmentsGeometry.iconsExtent(iconCount), smax(text.height, LoomSegmentsGeometry.iconSize));
    }

    static contentSize(labelWidths, fits, compact, maxWidth) {
        const G = LoomSegmentsGeometry;
        const needed = labelWidths.reduce((sum, w) => sum + Math.ceil(w) + G.itemInset * 2, G.lensInset * 2);
        const standard = smax(1, labelWidths.length) * 68 + 6;
        if (!(needed > standard || fits)) return null;
        return new CGSize(Number.isFinite(maxWidth) ? smin(needed, fits ? maxWidth : smax(standard, maxWidth)) : needed,
            compact ? G.compactHeight : G.height);
    }

    static overlappingFrames(labelWidths, height) {
        let x = 0;
        return labelWidths.map(labelWidth => {
            const frame = new CGRect(x, 0, labelWidth + LoomSegmentsGeometry.overlappingItemInset * 2, height);
            x = frame.maxX - LoomSegmentsGeometry.itemOverlap;
            return frame;
        });
    }

    static nearestSlot(x, frames) {
        if (frames.length === 0) return null;
        let best = 0;
        for (let i = 1; i < frames.length; i++) {
            if (Math.abs(frames[i].midX - x) < Math.abs(frames[best].midX - x)) best = i;
        }
        return best;
    }

    static slotWidths(itemWidths, availableWidth, paddingAllowance) {
        if (itemWidths.length === 0) return [];
        const totalWidth = itemWidths.reduce((a, b) => a + b, 0);
        if (totalWidth > availableWidth + paddingAllowance) return null;
        let exactWidths;
        if (totalWidth > availableWidth) {
            const paddingReduction = (totalWidth - availableWidth) / itemWidths.length;
            exactWidths = itemWidths.map(w => w - paddingReduction);
        } else {
            let remainingWidth = availableWidth;
            let remainingCount = itemWidths.length;
            let commonWidth = availableWidth;
            const sorted = itemWidths.slice().sort((a, b) => (a > b ? -1 : b > a ? 1 : 0));
            for (const itemWidth of sorted) {
                commonWidth = remainingWidth / remainingCount;
                if (itemWidth <= commonWidth) break;
                remainingWidth -= itemWidth;
                remainingCount -= 1;
            }
            exactWidths = itemWidths.map(w => smax(w, commonWidth));
        }
        const slotWidths = [];
        let exactEdge = 0;
        let edge = 0;
        exactWidths.forEach((exactWidth, index) => {
            exactEdge += exactWidth;
            const nextEdge = index === exactWidths.length - 1 ? availableWidth : rounded(exactEdge);
            slotWidths.push(nextEdge - edge);
            edge = nextEdge;
        });
        return slotWidths;
    }

    static recordField(v, key) {
        if (v.k === K.record) return v.v.get(key);
        return null;
    }

    static isTinted(backdrop) {
        const tint = LoomSegmentsGeometry.recordField(backdrop, 'tint');
        if (tint === null) return false;
        return !tint.isNull;
    }

    static isDark(backdrop) { return LoomSegmentsGeometry.recordField(backdrop, 'appearance')?.text === 'dark'; }

    static glass(v) {
        let fields = new Map();
        if (v.k === K.record) fields = v.v.dictionary;
        fields.set('material', Value.string('glass'));
        if (!fields.has('radius') && !fields.has('cornerRadius')) fields.set('radius', Value.int(999));
        return Value.record(fields);
    }

    static selectionFrame(position, slots) {
        const clamped = smin(smax(position, 0), slots.length - 1);
        const lower = Math.floor(clamped);
        const upper = smin(lower + 1, slots.length - 1);
        const progress = clamped - lower;
        const minX = slots[lower].minX + (slots[upper].minX - slots[lower].minX) * progress;
        const width = slots[lower].width + (slots[upper].width - slots[lower].width) * progress;
        return new CGRect(minX, slots[lower].minY, width, slots[lower].height);
    }

    static position(x, slots) {
        const first = slots.length > 0 ? slots[0].midX : 0;
        const last = slots.length > 0 ? slots[slots.length - 1].midX : 0;
        const direction = first > last ? -1 : 1;
        const centers = slots.map(s => s.midX * direction);
        const position = x * direction;
        for (let index = 0; index < smax(centers.length - 1, 0); index++) {
            if (position < centers[index + 1]) {
                return index + smax(0, position - centers[index]) / (centers[index + 1] - centers[index]);
            }
        }
        return smax(centers.length - 1, 0);
    }
}
