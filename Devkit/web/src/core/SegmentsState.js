import { CGRect } from './geometry.js';
import { eq, intExactly, rounded } from './swift.js';
import { LoomSegmentsGeometry } from './SegmentsGeometry.js';
import { LoomSegmentSelection } from './SegmentSelection.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function exactRounded(x) {
    const i = intExactly(rounded(x));
    return i === null ? null : i + 0;
}

function transitionEquals(a, b) { return a.$ === b.$ && a._0 === b._0; }

export const LoomSegmentsTransition = Object.freeze({
    immediate: Object.freeze({ $: 'immediate' }),
    easeOut(_0) { return { $: 'easeOut', _0 }; },
    spring(_0) { return { $: 'spring', _0 }; },
    equals: transitionEquals,
});

export class LoomCompactSegmentStyle {
    constructor(height, fontSize, minimumSlotWidth, titleInset, selectionInset, springDuration, track, selection, inactiveText, rightToLeft = false) {
        this.height = height;
        this.fontSize = fontSize;
        this.minimumSlotWidth = minimumSlotWidth;
        this.titleInset = titleInset;
        this.selectionInset = selectionInset;
        this.springDuration = springDuration;
        this.track = track;
        this.selection = selection;
        this.inactiveText = inactiveText;
        this.rightToLeft = rightToLeft;
    }

    equals(o) {
        return o instanceof LoomCompactSegmentStyle && this.height === o.height && this.fontSize === o.fontSize &&
            this.minimumSlotWidth === o.minimumSlotWidth && this.titleInset === o.titleInset && this.selectionInset === o.selectionInset &&
            this.springDuration === o.springDuration && eq(this.track, o.track) && eq(this.selection, o.selection) &&
            eq(this.inactiveText, o.inactiveText) && this.rightToLeft === o.rightToLeft;
    }

    slotWidths(labelSizes) {
        return labelSizes.map(s => smax(this.minimumSlotWidth, Math.ceil(s.width) + this.titleInset * 2));
    }
}

export class LoomSegmentsLayout {
    constructor() {
        this.bounds = CGRect.zero;
        this.labelSizes = [];
        this.compact = false;
        this.compactStyle = null;
        this.overlapping = false;
        this.elementRightToLeft = false;
        this.fillsHeight = false;
    }

    clone() {
        const l = new LoomSegmentsLayout();
        l.bounds = this.bounds.clone();
        l.labelSizes = this.labelSizes.map(s => s.clone());
        l.compact = this.compact;
        l.compactStyle = this.compactStyle;
        l.overlapping = this.overlapping;
        l.elementRightToLeft = this.elementRightToLeft;
        l.fillsHeight = this.fillsHeight;
        return l;
    }

    get controlHeight() {
        if (this.fillsHeight) return this.bounds.height;
        const natural = this.compactStyle?.height ?? (this.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height);
        return this.bounds.height > 0 ? smin(natural, this.bounds.height) : natural;
    }
    get selectionInset() { return this.compactStyle?.selectionInset ?? LoomSegmentsGeometry.lensInset; }
    get slotInset() { return this.compactStyle === null ? LoomSegmentsGeometry.lensInset : 0; }
    get availableWidth() { return smax(0, this.bounds.width - this.slotInset * 2); }
    get springDuration() { return this.compactStyle?.springDuration ?? 0.4; }
    get rightToLeft() { return this.elementRightToLeft || this.compactStyle?.rightToLeft === true; }

    get slotWidths() {
        if (this.compactStyle !== null) return this.compactStyle.slotWidths(this.labelSizes);
        const itemWidths = this.labelSizes.map(s => s.width + LoomSegmentsGeometry.itemInset * 2);
        return LoomSegmentsGeometry.slotWidths(itemWidths, this.availableWidth, LoomSegmentsGeometry.lensInset * 2) ?? itemWidths;
    }

    get maximumScrollOffset() {
        return this.overlapping ? 0 : smax(0, this.slotWidths.reduce((a, b) => a + b, 0) - this.availableWidth);
    }

    slots(scrollOffset) {
        if (this.overlapping) {
            const frames = LoomSegmentsGeometry.overlappingFrames(this.labelSizes.map(s => s.width), this.controlHeight);
            return this.rightToLeft ? frames.map(f => new CGRect(this.bounds.width - f.maxX, f.minY, f.width, f.height)) : frames;
        }
        let x = this.slotInset - scrollOffset;
        const controlHeight = this.controlHeight, slotInset = this.slotInset, rightToLeft = this.rightToLeft;
        return this.slotWidths.map(width => {
            const leading = rightToLeft ? this.bounds.width - x - width : x;
            const slot = new CGRect(leading, slotInset, width, controlHeight - slotInset * 2);
            x += width;
            return slot;
        });
    }

    pillFrame(position, slots) {
        const frame = LoomSegmentsGeometry.selectionFrame(position, slots);
        return this.overlapping || this.compactStyle !== null ? frame.insetBy(this.selectionInset, this.selectionInset) : frame;
    }

    labelFrame(size, slot, scaleIn) {
        const scale = this.compactStyle === null ? scaleIn : 1;
        return new CGRect(slot.minX + LoomSegmentsLayout.floor((slot.width - size.width) / 2, scale),
            LoomSegmentsLayout.floor((this.bounds.height - size.height) / 2, scale), size.width, size.height);
    }

    textFrame(size, label, scale) {
        return new CGRect(this.rightToLeft ? label.width - size.width : 0, LoomSegmentsLayout.floor((label.height - size.height) / 2, scale),
            size.width, size.height);
    }

    iconFrame(index, textWidth, label, scale) {
        const side = LoomSegmentsGeometry.iconSize;
        const x = LoomSegmentsGeometry.iconX(textWidth, index);
        return new CGRect(this.rightToLeft ? label.width - x - side : x, LoomSegmentsLayout.floor((label.height - side) / 2, scale), side, side);
    }

    pressedSlot(p, slots) {
        if (slots.length === 0) return null;
        if (this.compactStyle !== null) {
            const i = slots.findIndex(s => p.x >= s.minX && p.x < s.maxX);
            return i < 0 ? null : i;
        }
        if (this.overlapping) {
            const nearest = LoomSegmentsGeometry.nearestSlot(p.x, slots);
            if (nearest !== null) return nearest;
        }
        const mirrored = this.rightToLeft;
        const i = slots.findIndex(s => (mirrored ? p.x >= s.minX : p.x < s.maxX));
        return i < 0 ? slots.length - 1 : i;
    }

    static floor(value, scale) {
        const s = smax(1, scale);
        return Math.floor(value * s) / s;
    }
}

const Change = Object.freeze({
    none: Object.freeze({ $: 'none' }),
    layout(_0) { return { $: 'layout', _0 }; },
    selection(_0, animated) { return { $: 'selection', _0, animated }; },
});

class Pick {
    constructor(index, changed) { this.index = index; this.changed = changed; }
    equals(o) { return o instanceof Pick && this.index === o.index && this.changed === o.changed; }
}

class Movement {
    constructor(transition, fadesLabels) { this.transition = transition; this.fadesLabels = fadesLabels; }
    equals(o) { return o instanceof Movement && transitionEquals(this.transition, o.transition) && this.fadesLabels === o.fadesLabels; }
}

class Tracking {
    constructor(start, pressedIndex, startOffset, canScroll, slots, position, moved = false) {
        this.start = start;
        this.pressedIndex = pressedIndex;
        this.startOffset = startOffset;
        this.canScroll = canScroll;
        this.slots = slots;
        this.position = position;
        this.moved = moved;
    }
    clone() { return new Tracking(this.start, this.pressedIndex, this.startOffset, this.canScroll, this.slots, this.position, this.moved); }
}

export class LoomSegmentsState {
    static Change = Change;
    static Pick = Pick;
    static Movement = Movement;
    static dragThreshold = 2;
    static compactReach = 24;

    constructor() {
        this.layout = new LoomSegmentsLayout();
        this.choice = new LoomSegmentSelection();
        this.lifted = false;
        this.scrollOffset = 0;
        this.position = null;
        this.highlighted = null;
        this.settlesAt = 0;
        this.viewportWidth = -1;
        this.tracking = null;
    }

    static init$layout$highlighted(layout, highlighted) {
        const s = new LoomSegmentsState();
        s.layout = layout;
        s.highlighted = highlighted;
        return s;
    }

    clone() {
        const s = new LoomSegmentsState();
        s.layout = this.layout.clone();
        s.choice = this.choice.clone();
        s.lifted = this.lifted;
        s.scrollOffset = this.scrollOffset;
        s.position = this.position;
        s.highlighted = this.highlighted;
        s.settlesAt = this.settlesAt;
        s.viewportWidth = this.viewportWidth;
        s.tracking = this.tracking === null ? null : this.tracking.clone();
        return s;
    }

    get selectedIndex() { return this.choice.index; }
    set selectedIndex(v) { this.choice.index = v; }
    get isTracking() { return this.tracking !== null; }
    get slots() { return this.layout.slots(this.scrollOffset); }

    reset() {
        Object.assign(this, LoomSegmentsState.init$layout$highlighted(this.layout, this.highlighted));
    }

    request(id) { this.choice.requestedID = id; }

    isSelected(id, index) { return this.choice.isSelected(id, index); }

    dropTracking() { this.tracking = null; }

    forgetAppliedPosition() { this.choice.followedPosition = null; }

    static documentReplacesPress(overlapping, tracking, selected, next) {
        return overlapping && tracking && selected !== next;
    }

    apply(index, next, count, resets, clears = false) {
        if (LoomSegmentsState.documentReplacesPress(this.layout.overlapping, this.isTracking, this.selectedIndex, index)) {
            this.cancel();
        }
        if (this.tracking !== null) return Change.layout(LoomSegmentsTransition.immediate);
        const change = this.choice.update(index, next, this.position, count, this.layout.overlapping || clears, resets);
        switch (change.$) {
            case 'keep':
                return Change.layout(LoomSegmentsTransition.immediate);
            case 'clear':
                this.position = null;
                return Change.layout(LoomSegmentsTransition.immediate);
            case 'move':
                this.reveal(change.to);
                return Change.selection(change.to, change.animated);
        }
        return Change.none;
    }

    reveal(position) {
        if (this.layout.overlapping) return;
        const slots = this.slots;
        if (slots.length === 0) return;
        const slot = LoomSegmentsGeometry.selectionFrame(position, slots);
        const width = this.layout.bounds.width, inset = this.layout.slotInset;
        const leading = this.layout.rightToLeft ? width - slot.maxX : slot.minX;
        if (leading < inset || slot.width > this.layout.availableWidth) {
            this.scrollOffset += leading - inset;
        } else if (leading + slot.width > width - inset) {
            this.scrollOffset += leading + slot.width - width + inset;
        }
    }

    scroll(offsetIn) {
        const offset = smin(smax(0, offsetIn), this.layout.maximumScrollOffset);
        if (this.scrollOffset === offset) return Change.none;
        this.scrollOffset = offset;
        return Change.layout(LoomSegmentsTransition.immediate);
    }

    wheel(deltaX, deltaY, shift) {
        const delta = shift && deltaX === 0 ? deltaY : deltaX;
        if (!(this.layout.maximumScrollOffset > 0 && delta !== 0 && Math.abs(delta) >= Math.abs(deltaY))) return null;
        return this.scroll(this.scrollOffset - delta * (this.layout.rightToLeft ? -1 : 1));
    }

    fitViewport() {
        const selectedIndex = this.selectedIndex;
        if (this.viewportWidth !== this.layout.bounds.width && selectedIndex !== null &&
            selectedIndex >= 0 && selectedIndex < this.layout.labelSizes.length) {
            this.reveal(selectedIndex);
        }
        this.viewportWidth = this.layout.bounds.width;
        const maximum = this.layout.maximumScrollOffset;
        this.scrollOffset = smin(smax(0, this.scrollOffset), maximum);
        return maximum;
    }

    select(position, animated, now, reduceMotion) {
        const compact = this.layout.compactStyle !== null;
        const springs = animated && ((!this.layout.overlapping && !compact) || !reduceMotion());
        let transition;
        if (springs) {
            this.settlesAt = now + this.layout.springDuration;
            transition = LoomSegmentsTransition.spring(this.layout.springDuration);
        } else if (compact && this.tracking?.moved === true && this.settlesAt > now && !reduceMotion()) {
            transition = LoomSegmentsTransition.easeOut(0.1);
        } else {
            transition = LoomSegmentsTransition.immediate;
        }
        this.position = position;
        return new Movement(transition, springs || this.tracking?.moved === true);
    }

    keepsSettling(now) {
        return this.layout.compactStyle !== null && this.settlesAt > now;
    }

    highlight() {
        if (this.layout.compactStyle === null) return null;
        const index = this.position !== null ? exactRounded(this.position) : null;
        if (this.highlighted === index) return null;
        const previous = this.highlighted;
        this.highlighted = index;
        return { previous, current: index };
    }

    press(p) {
        const slots = this.slots;
        const index = this.layout.pressedSlot(p, slots);
        if (index === null) return false;
        this.tracking = new Tracking(p, index, this.scrollOffset, this.layout.maximumScrollOffset > 0, slots, index);
        return true;
    }

    lift(permitted) {
        const tracking = this.tracking;
        if (tracking === null) return Change.none;
        this.lifted = !tracking.canScroll && permitted;
        if (!(!tracking.canScroll && (tracking.pressedIndex !== this.selectedIndex || this.lifted))) return Change.none;
        return Change.selection(tracking.pressedIndex, true);
    }

    drag(p) {
        if (this.tracking === null) return Change.none;
        const t = this.tracking.clone();
        try {
            const outside = this.layout.compactStyle !== null && !this.reaches(p);
            t.moved = t.moved || Math.abs(p.x - t.start.x) > LoomSegmentsState.dragThreshold || outside;
            if (outside && !t.canScroll) {
                const previous = t.position;
                const selectedIndex = this.selectedIndex;
                if (selectedIndex !== null) t.position = selectedIndex;
                return t.position === previous ? Change.none : Change.selection(t.position, true);
            }
            if (!t.moved) return Change.none;
            if (t.canScroll) {
                return this.scroll(t.startOffset + (t.start.x - p.x) * (this.layout.rightToLeft ? -1 : 1));
            }
            t.position = LoomSegmentsGeometry.position(t.slots[t.pressedIndex].midX + p.x - t.start.x, t.slots);
            return Change.selection(t.position, false);
        } finally {
            this.tracking = t;
        }
    }

    release(p) {
        const t = this.tracking;
        if (t === null) return { pick: null, change: Change.none };
        this.tracking = null;
        if (t.canScroll && t.moved) return { pick: null, change: Change.none };
        this.lifted = false;
        const index = exactRounded(t.position);
        if (index === null || !(index >= 0 && index < t.slots.length)) return { pick: null, change: Change.none };
        const accepts = this.layout.compactStyle !== null ? this.reaches(p) : this.layout.overlapping || t.moved || this.layout.bounds.contains(p);
        if (!accepts) return { pick: null, change: this.restore() };
        const changed = index !== this.selectedIndex;
        if (!this.layout.overlapping) this.selectedIndex = index;
        if (index >= 0 && index < this.layout.labelSizes.length) this.reveal(index);
        const pick = this.layout.overlapping && t.moved && !changed ? null : new Pick(index, changed);
        return { pick, change: Change.selection(index, true) };
    }

    cancel() {
        if (this.tracking === null) return Change.none;
        this.tracking = null;
        this.lifted = false;
        return this.restore();
    }

    restore() {
        const selectedIndex = this.selectedIndex;
        if (selectedIndex !== null) return Change.selection(selectedIndex, true);
        this.position = null;
        return Change.layout(LoomSegmentsTransition.immediate);
    }

    reaches(p) {
        return this.layout.bounds.insetBy(-LoomSegmentsState.compactReach, -LoomSegmentsState.compactReach).contains(p);
    }
}
