import { ClosedRange } from './swift.js';

export class ChartPreviewInteractionDrag {
    static lowerHandle(offset) { return { $: 'lowerHandle', offset }; }
    static upperHandle(offset) { return { $: 'upperHandle', offset }; }
    static pan(initialRange, anchorFraction) { return { $: 'pan', initialRange, anchorFraction }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ === 'pan') return a.initialRange.equals(b.initialRange) && a.anchorFraction === b.anchorFraction;
        return a.offset === b.offset;
    }
}

export class ChartPreviewInteractionHit {
    constructor(name) { this.name = name; Object.freeze(this); }
    static lowerHandle = new ChartPreviewInteractionHit('lowerHandle');
    static upperHandle = new ChartPreviewInteractionHit('upperHandle');
    static pan = new ChartPreviewInteractionHit('pan');
    static recenter = new ChartPreviewInteractionHit('recenter');
    toString() { return this.name; }

    get cursor() {
        switch (this) {
            case ChartPreviewInteractionHit.lowerHandle: case ChartPreviewInteractionHit.upperHandle: return 'resizeLeftRight';
            case ChartPreviewInteractionHit.pan: return 'openHand';
            default: return 'pointingHand';
        }
    }
}

export class ChartPreviewInteractionStart {
    constructor(drag, range) {
        this.drag = drag ?? null;
        this.range = range ?? null;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartPreviewInteractionStart
            && (this.drag === null ? o.drag === null : o.drag !== null && ChartPreviewInteractionDrag.equals(this.drag, o.drag))
            && (this.range === null ? o.range === null : o.range !== null && this.range.equals(o.range));
    }
}

const Hit = ChartPreviewInteractionHit;
const Drag = ChartPreviewInteractionDrag;
const Start = ChartPreviewInteractionStart;

function moved(range, start) {
    const span = range.upperBound - range.lowerBound;
    const lower = Math.max(0, Math.min(1 - span, start));
    return new ClosedRange(lower, lower + span);
}

function snap(range, pageCount) {
    if (pageCount == null) return range;
    return ChartPreviewInteraction.pagedRange(
        ChartPreviewInteraction.pagedIndex((range.lowerBound + range.upperBound) / 2, pageCount), pageCount);
}

export class ChartPreviewInteraction {
    static Drag = ChartPreviewInteractionDrag;
    static Hit = ChartPreviewInteractionHit;
    static Start = ChartPreviewInteractionStart;

    static hit(x, area, range, paged) {
        const lower = area.minX + range.lowerBound * area.width;
        const upper = area.minX + range.upperBound * area.width;
        const radius = 25;
        const inside = Math.min(radius / 2, (upper - lower) / 4);
        if (!paged) {
            if (upper - x > -radius * 1.5 && upper - x < inside) return Hit.upperHandle;
            if (x - lower > -radius * 1.5 && x - lower < inside) return Hit.lowerHandle;
        }
        return x >= lower && x <= upper ? Hit.pan : Hit.recenter;
    }

    static begin(x, area, range, clicks, paged, pageCount) {
        if (!(area.width > 1) || !Number.isFinite(x)) return null;
        if (clicks >= 2 && !paged) return new Start(null, new ClosedRange(0, 1));
        const fraction = (x - area.minX) / area.width;
        switch (ChartPreviewInteraction.hit(x, area, range, paged)) {
            case Hit.upperHandle:
                return new Start(Drag.upperHandle(fraction - range.upperBound), null);
            case Hit.lowerHandle:
                return new Start(Drag.lowerHandle(fraction - range.lowerBound), null);
            case Hit.pan:
                return new Start(Drag.pan(range, fraction), null);
            default: {
                const next = snap(moved(range, fraction - (range.upperBound - range.lowerBound) / 2), pageCount);
                return new Start(Drag.pan(next, fraction), next);
            }
        }
    }

    static continueDrag(drag, x, area, range, minRange, pageCount) {
        if (!(area.width > 1) || !Number.isFinite(x)) return null;
        const fraction = (x - area.minX) / area.width;
        const minimum = Math.min(1, Math.max(0.01, minRange));
        let next;
        switch (drag.$) {
            case 'lowerHandle': {
                const lower = Math.max(0, Math.min(range.upperBound - minimum, fraction - drag.offset));
                next = new ClosedRange(lower, range.upperBound);
                break;
            }
            case 'upperHandle': {
                const upper = Math.min(1, Math.max(range.lowerBound + minimum, fraction - drag.offset));
                next = new ClosedRange(range.lowerBound, upper);
                break;
            }
            default: {
                const initial = drag.initialRange;
                next = moved(initial, initial.lowerBound + fraction - drag.anchorFraction);
            }
        }
        const snapped = snap(next, pageCount);
        return Math.abs(snapped.lowerBound - range.lowerBound) > 1e-5 || Math.abs(snapped.upperBound - range.upperBound) > 1e-5 ? snapped : null;
    }

    static adjacentPage(range, offset, count) {
        const index = ChartPreviewInteraction.pagedIndex((range.lowerBound + range.upperBound) / 2, count);
        const next = ChartPreviewInteraction.pagedRange(index + offset, count);
        return next.equals(range) ? null : next;
    }

    static pagedRange(index, count) {
        if (!(count > 0)) return new ClosedRange(0, 1);
        const i = Math.max(0, Math.min(count - 1, index));
        return new ClosedRange(i / count, (i + 1) / count);
    }

    static pagedIndex(center, count) {
        if (!(count > 0) || !Number.isFinite(center)) return 0;
        return Math.min(count - 1, Math.trunc(Math.max(0, Math.min(1, center)) * count));
    }
}
