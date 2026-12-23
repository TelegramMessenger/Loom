import { RadialState, RadialGlyph } from './RadialProgressModel.js';
import { eq } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const ChangeProto = {
    equals(o) { return o != null && o.$ === this.$ && o.animated === this.animated; },
};

class Change {
    static none = Object.freeze(Object.assign(Object.create(ChangeProto), { $: 'none' }));
    static repaint = Object.freeze(Object.assign(Object.create(ChangeProto), { $: 'repaint' }));
    static show(animated) { return Object.freeze(Object.assign(Object.create(ChangeProto), { $: 'show', animated })); }
}

class Key {
    constructor(names, progress, force, updateID) {
        this.names = names;
        this.progress = progress;
        this.force = force;
        this.updateID = updateID;
    }
    equals(o) {
        return o instanceof Key && eq(this.names, o.names) && this.progress === o.progress && this.force === o.force && this.updateID === o.updateID;
    }
}

export class RadialRequests {
    static Change = Change;

    constructor() {
        this.paint = null;
        this.key = null;
    }

    clone() { const r = new RadialRequests(); r.paint = this.paint; r.key = this.key; return r; }

    get isConfigured() { return this.key !== null; }

    apply(state, names, updateID = null, paint, animated) {
        const nextKey = new Key(names.slice(), state.progress, state.force, updateID ?? null);
        const shows = !eq(nextKey, this.key), repaints = !eq(paint, this.paint), moves = this.isConfigured && animated;
        this.key = nextKey;
        this.paint = paint;
        return shows ? Change.show(moves) : repaints ? Change.repaint : Change.none;
    }
}

export function install() {
    RadialState.init$_$icon$progress$force = function (kind, icon, progress, force) {
        return new RadialState(RadialGlyph.init$_$icon(kind, icon), smax(0, smin(1, progress)), force);
    };
}
