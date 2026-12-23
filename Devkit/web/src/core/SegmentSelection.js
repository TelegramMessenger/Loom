import { intExactly, intTrunc } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const Change = Object.freeze({
    keep: Object.freeze({ $: 'keep' }),
    clear: Object.freeze({ $: 'clear' }),
    move(to, animated) { return { $: 'move', to, animated }; },
});

export class LoomSegmentSelection {
    static Change = Change;

    constructor() {
        this.index = null;
        this.requestedID = null;
        this.followedPosition = null;
    }

    clone() {
        const s = new LoomSegmentSelection();
        s.index = this.index;
        s.requestedID = this.requestedID;
        s.followedPosition = this.followedPosition;
        return s;
    }

    equals(o) {
        return o instanceof LoomSegmentSelection && this.index === o.index && this.requestedID === o.requestedID &&
            this.followedPosition === o.followedPosition;
    }

    static exactIndex(value, count) {
        const i = intExactly(Math.trunc(value));
        if (i === null) return null;
        return i >= 0 && i < count ? i + 0 : null;
    }

    static nearestIndex(value, count) {
        if (Number.isNaN(value) || !(count > 0)) return null;
        const last = count - 1;
        return value >= last ? last : intTrunc(smax(0, value));
    }

    isSelected(id, index) {
        if (this.requestedID !== null) return id === this.requestedID;
        return index === this.index;
    }

    update(next, position, shown, count, overlapping, contentChanged) {
        if ((next !== this.index || (overlapping && contentChanged)) && (overlapping || next !== null)) {
            const wasSelected = this.index !== null;
            const moved = position !== null && position !== this.followedPosition ? LoomSegmentSelection.clamped(position, count) : null;
            this.index = next;
            this.requestedID = null;
            this.followedPosition = position;
            if (next === null) return Change.clear;
            const target = moved ?? next;
            return Change.move(target, wasSelected && target === next);
        }
        if (next === null || position === null || position === this.followedPosition) return Change.keep;
        this.followedPosition = position;
        const target = LoomSegmentSelection.clamped(position, count);
        return target === shown ? Change.keep : Change.move(target, target === next);
    }

    static clamped(position, count) {
        return smin(smax(position, 0), smax(0, count - 1));
    }
}
