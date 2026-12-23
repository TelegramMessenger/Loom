import { LoomAnimationLayer, LoomAnimationUpdate, LoomBasicAnimation, LoomAnimationKeyframe, LoomLayerState } from './Layer.js';
import { StrokeKeyframesSegment } from './StrokeKeyframes.js';

function smax(x, y) { return y >= x ? y : x; }

const bits = new DataView(new ArrayBuffer(8));
function nextDown(x) {
    if (Number.isNaN(x) || x === -Infinity) return x;
    if (x === Infinity) return Number.MAX_VALUE;
    if (x === 0) return -Number.MIN_VALUE;
    bits.setFloat64(0, x);
    let hi = bits.getUint32(0), lo = bits.getUint32(4);
    if (x > 0) {
        if (lo === 0) { hi -= 1; lo = 0xffffffff; } else { lo -= 1; }
    } else {
        if (lo === 0xffffffff) { hi += 1; lo = 0; } else { lo += 1; }
    }
    bits.setUint32(0, hi >>> 0);
    bits.setUint32(4, lo >>> 0);
    return bits.getFloat64(0);
}

const layerIds = new WeakMap();
let nextLayerId = 0;
function objectIdentifier(layer) {
    let id = layerIds.get(layer);
    if (id === undefined) { id = nextLayerId++; layerIds.set(layer, id); }
    return id;
}

export class Slot {
    constructor(layer, property) {
        this.layer = layer;
        this.property = property;
    }
    get key() { return `${this.layer}:${this.property.rawValue}`; }
    equals(o) { return o instanceof Slot && this.layer === o.layer && this.property === o.property; }
}

export class Change {
    constructor(layer, property, destination, timing, keyframes, segments, completion) {
        this.layer = layer;
        this.property = property;
        this.destination = destination;
        this.timing = timing;
        this.keyframes = keyframes;
        this.segments = segments;
        this.completion = completion;
    }

    get slot() { return new Slot(objectIdentifier(this.layer), this.property); }

    get isValid() {
        if (!Number.isFinite(this.destination)) return false;
        const timing = this.timing;
        if (timing !== null) {
            if (!(timing.hasFiniteParameters && Number.isFinite(timing.duration) && Number.isFinite(timing.delay) && timing.delay >= 0 &&
                Number.isFinite(timing.delay + timing.duration))) return false;
            const kind = timing.kind;
            switch (kind.$) {
                case 'timing': break;
                case 'bezier': {
                    const a = kind._0, b = kind._1, c = kind._2, d = kind._3;
                    if (!(a >= 0 && a <= 1 && Number.isFinite(b) && c >= 0 && c <= 1 && Number.isFinite(d))) return false;
                    break;
                }
                case 'spring': {
                    const m = kind.mass, k = kind.stiffness, d = kind.damping, t = kind.springDuration;
                    if (!(Number.isFinite(m) && Number.isFinite(k) && Number.isFinite(d) && Number.isFinite(t) && m > 0 && k > 0 && d >= 0 && t >= 0)) return false;
                    break;
                }
            }
        }
        if (this.segments !== null && this.segments.length !== this.keyframes.length + 1) return false;
        let last = 0.0;
        for (const frame of this.keyframes) {
            if (!(frame.time > last && frame.time < 1 && Number.isFinite(frame.value))) return false;
            last = frame.time;
        }
        return true;
    }
}

export class Track {
    constructor(change, timing, start, end, from, to) {
        this.change = change;
        this.timing = timing;
        this.start = start;
        this.end = end;
        this.from = from;
        this.to = to;
    }

    value(time) {
        const value = this.interpolate(this.timing.progress(time - this.start));
        return Number.isFinite(value) ? this.change.property.constrained(value) : this.from;
    }

    interpolate(fraction) {
        const change = this.change;
        if (change.keyframes.length === 0 && change.segments === null) return this.from * (1 - fraction) + this.to * fraction;
        const frames = change.keyframes;
        let low = 0;
        let high = frames.length;
        while (high - low > 8) {
            const mid = low + Math.trunc((high - low) / 2);
            if (fraction <= frames[mid].time) {
                high = mid;
            } else {
                low = mid + 1;
            }
        }
        while (low < high && frames[low].time < fraction) low += 1;
        const a = low === 0 ? new LoomAnimationKeyframe(0, this.from) : frames[low - 1];
        const b = low === frames.length ? new LoomAnimationKeyframe(1, this.to) : frames[low];
        const segment = change.segments?.[low] ?? StrokeKeyframesSegment.linear;
        const t = segment.progress(fraction, a.time, b.time);
        return a.value * (1 - t) + b.value * t;
    }
}

export class LoomAnimationTimelineTransaction {
    constructor() {
        this.changes = [];
        this.last = new Map();
    }

    set(layer, property, value, timing = null, keyframes = [], segments = null, completion = null) {
        const change = new Change(layer, property, value, timing, keyframes, segments, completion);
        this.last.set(change.slot.key, this.changes.length);
        this.changes.push(change);
    }
}

export class LoomAnimationTimeline {
    static Transaction = LoomAnimationTimelineTransaction;

    constructor(render = () => {}) {
        this.render = render;
        this.time = 0.0;
        this.active = [];
        this.delivering = false;
        this.pending = [];
    }

    get hasAnimations() { return this.active.length > 0; }

    makeLayer(state = new LoomLayerState()) {
        return new LoomAnimationLayer(state, this);
    }

    remove(layer) {
        if (layer.timeline !== this) return;
        layer.timeline = null;
        const cancelled = [];
        this.active = this.active.filter(track => {
            if (track.change.layer !== layer) return true;
            if (track.change.completion !== null) cancelled.push(track.change.completion);
            return false;
        });
        if (cancelled.length > 0) this.submit({ $: 'cancellation', _0: cancelled });
    }

    commit(time, changes) {
        const transaction = new LoomAnimationTimelineTransaction();
        changes(transaction);
        this.submit({ $: 'transaction', _0: transaction, _1: time });
    }

    advance(time) {
        this.submit({ $: 'transaction', _0: new LoomAnimationTimelineTransaction(), _1: time });
    }

    submit(delivery) {
        if (this.delivering) {
            this.pending.push(delivery);
        } else {
            this.performDelivery(() => this.deliver(delivery));
        }
    }

    deliver(delivery) {
        switch (delivery.$) {
            case 'transaction':
                this.applyNow(delivery._0, delivery._1);
                break;
            case 'cancellation':
                for (const callback of delivery._0) callback(false);
                break;
        }
    }

    performDelivery(body) {
        if (this.delivering) {
            body();
            return;
        }
        this.delivering = true;
        body();
        while (this.pending.length > 0) {
            const batch = this.pending;
            this.pending = [];
            for (const next of batch) this.deliver(next);
        }
        this.delivering = false;
    }

    applyNow(transaction, timestamp) {
        if (!Number.isFinite(timestamp)) {
            for (const change of transaction.changes) change.completion?.(false);
            return;
        }
        this.time = smax(this.time, timestamp);
        const now = this.time;
        const updates = [];
        const callbacks = [];
        const finish = (change, success) => {
            if (change.completion !== null) callbacks.push([change.completion, success]);
        };
        const present = (change, value) => {
            if (value === change.layer.presentation.get(change.property)) return;
            change.layer.presentation.set(change.property, value);
            updates.push(new LoomAnimationUpdate(change.layer, change.property, value));
        };

        const starts = new Map();
        this.active = this.active.filter(track => {
            const change = track.change;
            const done = now > track.start && now >= track.end;
            const value = done ? track.to : track.value(now);
            if (transaction.changes.length > 0) {
                const key = change.slot.key;
                const index = transaction.last.get(key);
                if (index !== undefined && transaction.changes[index].isValid) {
                    starts.set(key, value);
                    finish(change, done);
                    return false;
                }
            }
            present(change, value);
            if (done) finish(change, true);
            return !done;
        });

        transaction.changes.forEach((change, index) => {
            const key = change.slot.key;
            if (!(change.layer.timeline === this && transaction.last.get(key) === index && change.isValid)) {
                finish(change, false);
                return;
            }
            const from = starts.get(key) ?? change.layer.presentation.get(change.property);
            const to = change.property.constrained(change.destination);
            change.layer.model.set(change.property, to);
            const timing = change.timing;
            if (timing !== null && timing.duration > 0 &&
                (change.keyframes.length > 0 || LoomBasicAnimation.init$from$to$duration$animated(from, to, timing.duration) !== null)) {
                const end = nextDown(nextDown(now + (timing.delay + timing.duration)));
                this.active.push(new Track(change, timing, now, end, from, to));
                present(change, from);
            } else {
                present(change, to);
                finish(change, true);
            }
        });

        if (updates.length > 0) this.render(updates);
        for (const [callback, success] of callbacks) callback(success);
    }
}
