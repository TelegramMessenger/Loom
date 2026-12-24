import { eq } from '../core/swift.js';

function inUnit(x) { return x >= 0 && x <= 1; }

export class StrokeKeyframesEasing {
    constructor(x1, y1, x2, y2) {
        this.x1 = x1;
        this.y1 = y1;
        this.x2 = x2;
        this.y2 = y2;
    }

    static init$x1$y1$x2$y2(x1, y1, x2, y2) {
        if (!(Number.isFinite(x1) && Number.isFinite(y1) && Number.isFinite(x2) && Number.isFinite(y2))) return null;
        if (!(inUnit(x1) && inUnit(x2))) return null;
        return new StrokeKeyframesEasing(x1, y1, x2, y2);
    }

    static easeIn = new StrokeKeyframesEasing(0.42, 0, 1, 1);
    static easeOut = new StrokeKeyframesEasing(0, 0, 0.58, 1);
    static easeInOut = new StrokeKeyframesEasing(0.42, 0, 0.58, 1);

    clone() { return this; }
    equals(o) { return o instanceof StrokeKeyframesEasing && this.x1 === o.x1 && this.y1 === o.y1 && this.x2 === o.x2 && this.y2 === o.y2; }

    value(progress) {
        if (progress <= 0) return 0;
        if (progress >= 1) return 1;
        return StrokeKeyframesEasing.bezier(this.parameter(progress), this.y1, this.y2);
    }

    parameter(x) {
        let s = x;
        for (let i = 0; i < 8; i++) {
            const error = StrokeKeyframesEasing.bezier(s, this.x1, this.x2) - x;
            if (Math.abs(error) < 1e-12) return s;
            const slope = StrokeKeyframesEasing.slope(s, this.x1, this.x2);
            if (Math.abs(slope) < 1e-9) break;
            s -= error / slope;
        }
        let low = 0.0;
        let high = 1.0;
        s = x;
        for (let i = 0; i < 64; i++) {
            const value = StrokeKeyframesEasing.bezier(s, this.x1, this.x2);
            if (Math.abs(value - x) < 1e-12) return s;
            if (value < x) low = s; else high = s;
            s = (low + high) / 2;
        }
        return s;
    }

    static bezier(s, p1, p2) {
        const inverse = 1 - s;
        return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s;
    }

    static slope(s, p1, p2) {
        const inverse = 1 - s;
        return 3 * inverse * inverse * p1 + 6 * inverse * s * (p2 - p1) + 3 * s * s * (1 - p2);
    }
}

const SegmentProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        return this.$ !== 'eased' || this._0.equals(o._0);
    },

    progress(time, start, end) {
        switch (this.$) {
            case 'hold': return time < end ? 0 : 1;
            case 'linear': return (time - start) / (end - start);
            case 'eased': return this._0.value((time - start) / (end - start));
        }
        throw new Error(`StrokeKeyframes.Segment: unknown case ${this.$}`);
    },
};

export const StrokeKeyframesSegment = Object.freeze({
    hold: Object.freeze(Object.assign(Object.create(SegmentProto), { $: 'hold' })),
    linear: Object.freeze(Object.assign(Object.create(SegmentProto), { $: 'linear' })),
    eased(easing) { return Object.freeze(Object.assign(Object.create(SegmentProto), { $: 'eased', _0: easing })); },
});

export class StrokeKeyframes {
    static Easing = StrokeKeyframesEasing;
    static Segment = StrokeKeyframesSegment;

    constructor(keyTimes, values, segments) {
        this.keyTimes = keyTimes;
        this.values = values;
        this.segments = segments;
    }

    static init$keyTimes$values$segments(keyTimes, values, segments) {
        if (!(keyTimes.length >= 2 && values.length === keyTimes.length && segments.length === keyTimes.length - 1)) return null;
        if (!(keyTimes.every(Number.isFinite) && values.every(Number.isFinite))) return null;
        if (!(keyTimes[0] === 0 && keyTimes[keyTimes.length - 1] === 1)) return null;
        for (let index = 1; index < keyTimes.length; index++) {
            if (keyTimes[index] <= keyTimes[index - 1]) return null;
        }
        return new StrokeKeyframes(keyTimes.slice(), values.slice(), segments.slice());
    }

    clone() { return this; }
    equals(o) { return o instanceof StrokeKeyframes && eq(this.keyTimes, o.keyTimes) && eq(this.values, o.values) && eq(this.segments, o.segments); }

    segmentIndex(progress) {
        if (!Number.isFinite(progress)) return null;
        if (progress >= 1) return this.segments.length - 1;
        if (progress <= 0) return 0;
        let low = 0;
        let high = this.keyTimes.length - 1;
        while (high - low > 1) {
            const middle = Math.trunc((low + high) / 2);
            if (this.keyTimes[middle] <= progress) low = middle; else high = middle;
        }
        return low;
    }

    value(progress) {
        const index = this.segmentIndex(progress);
        if (index === null) return null;
        const values = this.values;
        if (progress >= 1) return values[values.length - 1];
        if (progress <= 0) return values[0];
        const start = this.keyTimes[index];
        const end = this.keyTimes[index + 1];
        const from = values[index];
        const to = values[index + 1];
        const fraction = this.segments[index].progress(progress, start, end);
        const delta = to - from;
        if (Number.isFinite(delta)) return from + delta * fraction;
        return from * (1 - fraction) + to * fraction;
    }
}
