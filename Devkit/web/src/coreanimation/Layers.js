import { LoomPoint, LoomRect } from '../geometry/LoomGeometry.js';
import { eq } from '../core/swift.js';

function toLoomPoint(p) { return p instanceof LoomPoint ? p : new LoomPoint(p.x, p.y); }
function toLoomRect(r) {
    return r instanceof LoomRect ? r : LoomRect.init$x$y$width$height(r.origin.x, r.origin.y, r.size.width, r.size.height);
}

export class LoomLinearGradient {
    constructor(start, end, colors) {
        this.start = toLoomPoint(start);
        this.end = toLoomPoint(end);
        this.colors = colors;
    }
    clone() { return new LoomLinearGradient(this.start.clone(), this.end.clone(), this.colors); }
    equals(o) { return o instanceof LoomLinearGradient && this.start.equals(o.start) && this.end.equals(o.end) && eq(this.colors, o.colors); }
}

export class LoomEllipseStroke {
    constructor(rect, width) {
        this.rect = toLoomRect(rect);
        this.width = width;
    }
    clone() { return new LoomEllipseStroke(this.rect.clone(), this.width); }
    equals(o) { return o instanceof LoomEllipseStroke && this.rect.equals(o.rect) && this.width === o.width; }
}

export class LoomReplication {
    constructor(count, rotation, step, delay) {
        this.count = count;
        this.rotation = rotation;
        this.step = step;
        this.delay = delay;
    }
    clone() { return new LoomReplication(this.count, this.rotation, this.step, this.delay); }
    equals(o) {
        return o instanceof LoomReplication && this.count === o.count && this.rotation === o.rotation && this.step === o.step && this.delay === o.delay;
    }
}

export class LoomScalarTrackProperty {
    constructor(name) { this.name = name; Object.freeze(this); }
    static opacity = new LoomScalarTrackProperty('opacity');
    static rotation = new LoomScalarTrackProperty('rotation');
    static strokeStart = new LoomScalarTrackProperty('strokeStart');
    static strokeEnd = new LoomScalarTrackProperty('strokeEnd');
    toString() { return this.name; }
}

export class LoomScalarTrackCurve {
    constructor(name) { this.name = name; Object.freeze(this); }
    static linear = new LoomScalarTrackCurve('linear');
    static easeOut = new LoomScalarTrackCurve('easeOut');
    static easeInOut = new LoomScalarTrackCurve('easeInOut');
    toString() { return this.name; }
}

export class LoomScalarTrackKey {
    constructor(at, value) {
        this.at = at;
        this.value = value;
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomScalarTrackKey && this.at === o.at && this.value === o.value; }
}

const ValuesProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        return this.$ === 'tween' ? this._0 === o._0 && this._1 === o._1 : eq(this._0, o._0);
    },
};

export const LoomScalarTrackValues = Object.freeze({
    tween(from, to) { return Object.assign(Object.create(ValuesProto), { $: 'tween', _0: from, _1: to }); },
    keyframes(keys) { return Object.assign(Object.create(ValuesProto), { $: 'keyframes', _0: keys }); },
});

export class LoomScalarTrack {
    static Property = LoomScalarTrackProperty;
    static Curve = LoomScalarTrackCurve;
    static Values = LoomScalarTrackValues;
    static Key = LoomScalarTrackKey;

    constructor(property, values, duration, curve = LoomScalarTrackCurve.linear, repeats = false) {
        this.property = property;
        this.values = values;
        this.duration = duration;
        this.curve = curve;
        this.repeats = repeats;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof LoomScalarTrack && this.property === o.property && this.values.equals(o.values) &&
            this.duration === o.duration && this.curve === o.curve && this.repeats === o.repeats;
    }
}

export class LoomStrokeLayer {
    constructor(bounds, stroke, end, replicas = null) {
        this.bounds = toLoomRect(bounds);
        this.stroke = stroke;
        this.end = end;
        this.replicas = replicas;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof LoomStrokeLayer && this.bounds.equals(o.bounds) && this.stroke.equals(o.stroke) && this.end === o.end &&
            (this.replicas === null ? o.replicas === null : o.replicas !== null && this.replicas.equals(o.replicas));
    }
}

export class LoomAnimationTransaction {
    constructor(targetTime = null) {
        this.targetTime = targetTime;
    }

    elapsed(start, replica = 0, delay = 0) {
        return this.targetTime === null ? null : this.targetTime - start - replica * delay;
    }
}
