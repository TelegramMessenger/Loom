import { CGSize } from './geometry.js';
import { K } from './Value.js';
import { LoomTabGroupGesture } from './TabGroupLayout.js';

class Settings {
    constructor(value) {
        const fields = value != null && value.k === K.record ? value.v : null;
        this.selected = fields?.get('selected')?.asInt ?? 0;
        this.reorder = fields?.get('reorder')?.isTruthy ?? false;
        this.hidden = fields?.get('hidden')?.isTruthy ?? false;
    }
    equals(o) { return o instanceof Settings && this.selected === o.selected && this.reorder === o.reorder && this.hidden === o.hidden; }
}

const sameArray = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);

class Contents {
    constructor(size = CGSize.zero, keys = [], ids = []) {
        this.size = size;
        this.keys = keys;
        this.ids = ids;
    }
    clone() { return new Contents(this.size.clone(), this.keys.slice(), this.ids.slice()); }
    equals(o) { return o instanceof Contents && this.size.equals(o.size) && sameArray(this.keys, o.keys) && sameArray(this.ids, o.ids); }
}

class Change {
    constructor(selects, rebuilds, cancels) {
        this.selects = selects;
        this.rebuilds = rebuilds;
        this.cancels = cancels;
    }
    equals(o) { return o instanceof Change && this.selects === o.selects && this.rebuilds === o.rebuilds && this.cancels === o.cancels; }
}

const Drag = Object.freeze({
    none: Object.freeze({ $: 'none' }),
    still: Object.freeze({ $: 'still' }),
    selects(moved) { return { $: 'selects', moved }; },
    reorders(started) { return { $: 'reorders', started }; },
});

const Choice = Object.freeze({
    selected(_0) { return { $: 'selected', _0 }; },
    repeated(_0) { return { $: 'repeated', _0 }; },
});

const sameSet = (a, b) => {
    const x = new Set(a), y = new Set(b);
    return x.size === y.size && [...x].every(k => y.has(k));
};

export class LoomTabGroupState {
    static Settings = Settings;
    static Contents = Contents;
    static Change = Change;
    static Drag = Drag;
    static Choice = Choice;
    static previewScale = 1.15;

    constructor(elastic) {
        this.elastic = elastic;
        this.contents = new Contents();
        this.selectedIndex = 0;
        this.allowsReordering = false;
        this.gesture = null;
        this.previewIndex = null;
        this.stretchesUntilReorder = false;
    }

    clone() {
        const s = Object.assign(Object.create(LoomTabGroupState.prototype), this);
        s.contents = this.contents.clone();
        s.gesture = this.gesture?.clone() ?? null;
        return s;
    }

    get count() { return this.contents.keys.length; }
    get stretches() { return this.elastic && (!this.allowsReordering || this.stretchesUntilReorder && this.reorderGesture === null); }

    get reorderGesture() {
        const g = this.gesture;
        return g !== null && g.reordersTabs && g.isDragging ? g : null;
    }

    get selectionGesture() {
        const g = this.gesture;
        return g === null || g.reordersTabs ? null : g;
    }

    get shownPosition() { return this.selectionGesture?.position ?? this.selectedIndex; }

    change(settings, next, groupChanged) {
        const selects = LoomTabGroupState.clamped(settings.selected, next.keys.length) !== this.selectedIndex;
        const rebuilds = !next.size.equals(this.contents.size) || !sameSet(next.keys, this.contents.keys);
        const interrupts = this.stretches && !this.allowsReordering && (selects || !sameArray(next.keys, this.contents.keys) || !sameArray(next.ids, this.contents.ids));
        return new Change(selects, rebuilds, settings.hidden || rebuilds || groupChanged || interrupts || settings.reorder !== this.allowsReordering);
    }

    apply(settings, next) {
        this.allowsReordering = settings.reorder;
        this.contents = next;
        this.selectedIndex = LoomTabGroupState.clamped(settings.selected, this.count);
    }

    removeItems() {
        this.contents = this.contents.clone();
        this.contents.keys = [];
        this.contents.ids = [];
    }

    press(index, point, center, resting, timestamp, layout) {
        this.gesture = new LoomTabGroupGesture(point, center, index, timestamp, center === resting ? null : layout.position(center));
    }

    drag(point, timestamp, layout) {
        if (this.gesture === null) return Drag.none;
        const gesture = this.gesture.clone();
        const drag = gesture.drag(point, timestamp, layout, this.allowsReordering && this.count > 1);
        if (drag === null) return Drag.still;
        this.gesture = gesture;
        return gesture.reordersTabs ? Drag.reorders(drag.started) : Drag.selects(drag.changed);
    }

    endGesture() {
        const g = this.gesture;
        this.gesture = null;
        return g;
    }

    choose(gesture) {
        const index = gesture.nearestIndex(this.count);
        if (index === this.selectedIndex) return Choice.repeated(index);
        this.selectedIndex = index;
        return Choice.selected(index);
    }

    reorder(gesture) {
        this.selectedIndex = gesture.indexAfterReorder(this.selectedIndex, this.count);
    }

    updatePreview() {
        const g = this.selectionGesture;
        const preview = g === null ? null : g.nearestIndex(this.count);
        if (preview === this.previewIndex) return null;
        this.previewIndex = preview;
        return preview ?? -1;
    }

    itemScale(index, nativeLens, reduceMotion) {
        const g = this.selectionGesture;
        if (nativeLens || reduceMotion || g === null) return 1;
        return index === g.nearestIndex(this.count) ? LoomTabGroupState.previewScale : 1;
    }

    itemCenter(index, width, layout) {
        const position = this.gesture?.followedPosition(index) ?? null;
        if (position !== null) return layout.selectionFrame$at$lifted$nativeLens(position, false, false).midX;
        return layout.restingCenter(this.gesture?.slot(index) ?? index, width);
    }

    static clamped(index, count) { return Math.max(0, Math.min(count - 1, index)); }
}
