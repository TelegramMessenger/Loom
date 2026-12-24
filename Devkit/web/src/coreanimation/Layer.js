function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomAnimationProperty {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static positionX = new LoomAnimationProperty('positionX', 0);
    static positionY = new LoomAnimationProperty('positionY', 1);
    static opacity = new LoomAnimationProperty('opacity', 2);
    hash() { return this.rawValue; }
    toString() { return this.name; }

    constrained(value) {
        return this === LoomAnimationProperty.opacity ? smin(1, smax(0, value)) : value;
    }
}

export class LoomLayerState {
    constructor(positionX = 0, positionY = 0, opacity = 1) {
        this.positionX = positionX;
        this.positionY = positionY;
        this.opacity = opacity;
    }
    clone() { return new LoomLayerState(this.positionX, this.positionY, this.opacity); }
    equals(o) { return o instanceof LoomLayerState && this.positionX === o.positionX && this.positionY === o.positionY && this.opacity === o.opacity; }

    get(property) {
        switch (property) {
            case LoomAnimationProperty.positionX: return this.positionX;
            case LoomAnimationProperty.positionY: return this.positionY;
            case LoomAnimationProperty.opacity: return this.opacity;
        }
        throw new Error(`LoomLayerState: unknown property ${property}`);
    }
    set(property, newValue) {
        switch (property) {
            case LoomAnimationProperty.positionX: this.positionX = newValue; return;
            case LoomAnimationProperty.positionY: this.positionY = newValue; return;
            case LoomAnimationProperty.opacity: this.opacity = newValue; return;
        }
        throw new Error(`LoomLayerState: unknown property ${property}`);
    }
}

export class LoomAnimationLayer {
    constructor(state, timeline) {
        const initial = state.clone();
        if (!Number.isFinite(initial.positionX)) initial.positionX = 0;
        if (!Number.isFinite(initial.positionY)) initial.positionY = 0;
        initial.opacity = Number.isFinite(state.opacity) ? LoomAnimationProperty.opacity.constrained(state.opacity) : 1;
        this.timeline = timeline;
        this.model = initial;
        this.presentation = initial.clone();
    }

    get isAttached() { return this.timeline !== null; }

    synchronizeRenderer(body) {
        this.timeline?.performDelivery(body);
    }
}

export class LoomAnimationUpdate {
    constructor(layer, property, value) {
        this.layer = layer;
        this.property = property;
        this.value = value;
    }
}

export class LoomBasicAnimation {
    constructor(from, to, duration) {
        this.from = from;
        this.to = to;
        this.duration = duration;
    }

    static init$from$to$duration$animated(from, to, duration, animated = true) {
        if (!(animated && Number.isFinite(duration) && duration > 0 && Number.isFinite(from) && Number.isFinite(to) && from !== to)) return null;
        return new LoomBasicAnimation(from, to, duration);
    }
}

export class LoomAnimationKeyframe {
    constructor(time, value) {
        this.time = time;
        this.value = value;
    }
}
