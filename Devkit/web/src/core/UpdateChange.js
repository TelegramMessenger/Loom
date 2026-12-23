import { LoomCurve, LoomCurveKind } from './Motion.js';
import { Dirty } from './Runtime.js';

export class LoomUpdateChange {
    constructor(result, isForced, rowsChanged, fieldsChanged, holdsStill, requested, structuralDuration) {
        this.isStructural = !isForced && (result.removed.length > 0 || rowsChanged || result.changed.some(e => (e.dirty & Dirty.children) !== 0));
        this.grows = fieldsChanged && !isForced;
        this.duration = holdsStill ? 0 : requested ?? (result.animation > 0 ? result.animation : this.isStructural || this.grows ? structuralDuration : 0);
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomUpdateChange && this.isStructural === o.isStructural && this.grows === o.grows && this.duration === o.duration; }

    static curve(asked, duration) {
        return asked ?? new LoomCurve(LoomCurveKind.timing('easeOut'), duration, 0);
    }
}

export class LoomAnimatedUpdate {
    constructor(curve, onlyMoves, places, scrolls) {
        this.curve = curve;
        this.onlyMoves = onlyMoves;
        this.places = places;
        this.scrolls = scrolls;
    }
}
