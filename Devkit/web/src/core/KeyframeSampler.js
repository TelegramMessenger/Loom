import { LoomCurve, LoomTimingCurve } from './Motion.js';
import { LoomSegmentCurves } from './SegmentCurves.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomKeyframeSegments {
    constructor(count, k, name = null) {
        const times = k.times;
        if (times != null && times.length === count) {
            this.keys = times;
        } else {
            const n = smax(0, count), d = smax(1, count - 1);
            this.keys = [];
            for (let i = 0; i < n; i++) this.keys.push(i / d);
        }
        this.curves = new LoomSegmentCurves(k).selected(name).map(t => LoomKeyframeCurve.init$_(t));
    }

    sample$at(progress) {
        return this.sample$at$shown$key(progress, progress, x => x);
    }

    sample$at$shown$key(progress, shown, key) {
        const keys = this.keys;
        if (keys.length === 0) return null;
        const first = keys[0], last = keys[keys.length - 1];
        if (!(progress >= first)) return { from: 0, to: 0, fraction: 0 };
        if (!(progress < last)) return { from: keys.length - 1, to: keys.length - 1, fraction: 0 };
        let index = 0;
        while (index < keys.length - 2 && progress >= keys[index + 1]) index += 1;
        const start = key(keys[index]), end = key(keys[index + 1]);
        let fraction = end > start ? (shown - start) / (end - start) : 1;
        const curve = this.curves[smin(index, this.curves.length - 1)] ?? null;
        if (curve !== null) fraction = curve.value(fraction);
        return { from: index, to: index + 1, fraction };
    }
}

export class LoomKeyframeTrack {
    constructor(values, segments) {
        this.values = values;
        this.segments = segments;
    }

    static init$_$in$named(values, k, name = null) {
        return new LoomKeyframeTrack(values, new LoomKeyframeSegments(values.length, k, name));
    }

    static init$_$alongside(values, track) {
        return new LoomKeyframeTrack(values, track.segments);
    }

    get keys() { return this.segments.keys; }

    value$at(x) {
        if (typeof x === 'number') return this.value$_(this.segments.sample$at(x));
        return this.value$_(this.segments.sample$at$shown$key(x.progress, x.shown, key => x.map(key)));
    }
    value$at$Double(progress) { return this.value$at(progress); }
    value$at$LoomKeyframeWarp(warp) { return this.value$at(warp); }

    value$_(segment) {
        const values = this.values;
        if (segment === null || !(segment.to >= 0 && segment.to < values.length)) return values.length > 0 ? values[values.length - 1] : 0;
        const start = values[segment.from];
        return segment.from === segment.to ? start : start + (values[segment.to] - start) * segment.fraction;
    }
}

export class LoomKeyframeClock {
    constructor(k, start) {
        this.start = start;
        this.duration = smax(0.001, k.duration);
        this.offset = k.offset;
        this.cycle = this.duration * (k.autoreverse ? 2 : 1);
        this.total = k.repeatCount === Infinity ? Infinity : this.cycle * smax(1, k.repeatCount);
    }

    elapsed(now) { return now - this.start + this.offset; }

    progress(now) {
        const elapsed = this.elapsed(now);
        if (elapsed >= this.total) return null;
        if (elapsed <= 0) return 0;
        const phase = (elapsed % this.cycle) / this.duration;
        return phase > 1 ? 2 - phase : phase;
    }
}

export class LoomKeyframeWarp {
    constructor(progress, shown, timeline, duration) {
        this.progress = progress;
        this.shown = shown;
        this.timeline = timeline;
        this.duration = duration;
    }

    static init$_$since$duration$at(timeline, since, duration, now) {
        const shown = (now - since) / timeline.duration;
        if (shown >= 1) return null;
        const progress = shown < 0 ? -Infinity
            : (timeline.from + (timeline.to - timeline.from) * LoomKeyframeWarp.forward(timeline.curve, shown)) / duration;
        return new LoomKeyframeWarp(progress, smax(0, shown), timeline, duration);
    }

    map(key) {
        const timeline = this.timeline;
        const span = timeline.to - timeline.from;
        return LoomKeyframeWarp.inverse(timeline.curve, smin(1, smax(0, (key * this.duration - timeline.from) / span)));
    }

    static controls(timing) {
        switch (timing.$) {
            case 'bezier': return [timing._0, timing._1, timing._2, timing._3];
            default: {
                const c = LoomKeyframeCurve.init$_(timing);
                return c === null ? null : [c.x1, c.y1, c.x2, c.y2];
            }
        }
    }

    static smoothstep(p) {
        return Math.abs(p[0] - 1.0 / 3) < 1e-5 && Math.abs(p[1]) < 1e-9 && Math.abs(p[2] - 2.0 / 3) < 1e-5 && Math.abs(p[3] - 1) < 1e-9;
    }

    static cubic(a, b, s) {
        return 3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s;
    }

    static solve(target, a, b) {
        let lo = 0.0, hi = 1.0;
        for (let i = 0; i < 52; i++) {
            const mid = (lo + hi) / 2;
            if (LoomKeyframeWarp.cubic(a, b, mid) < target) lo = mid; else hi = mid;
        }
        return (lo + hi) / 2;
    }

    static forward(timing, x0) {
        const x = smin(1, smax(0, x0));
        const p = LoomKeyframeWarp.controls(timing);
        if (p === null) return x;
        if (LoomKeyframeWarp.smoothstep(p)) return x * x * (3 - 2 * x);
        return LoomKeyframeWarp.cubic(p[1], p[3], LoomKeyframeWarp.solve(x, p[0], p[2]));
    }

    static inverse(timing, y) {
        if (y <= 0) return 0;
        if (y >= 1) return 1;
        const p = LoomKeyframeWarp.controls(timing);
        if (p === null) return y;
        if (LoomKeyframeWarp.smoothstep(p)) {
            const k = 1 - 2 * y;
            return 0.5 - Math.sin(Math.atan2(k, Math.sqrt(smax(0, 1 - k * k))) / 3);
        }
        return LoomKeyframeWarp.cubic(p[0], p[2], LoomKeyframeWarp.solve(y, p[1], p[3]));
    }
}

export class LoomKeyframeCurve {
    constructor(x1, y1, x2, y2) {
        this.x1 = x1;
        this.y1 = y1;
        this.x2 = x2;
        this.y2 = y2;
    }

    static init$_(timing) {
        const c = new LoomTimingCurve(timing);
        const x1 = Math.fround(c.x1), y1 = Math.fround(c.y1), x2 = Math.fround(c.x2), y2 = Math.fround(c.y2);
        if (x1 === 0 && y1 === 0 && x2 === 1 && y2 === 1) return null;
        return new LoomKeyframeCurve(x1, y1, x2, y2);
    }

    value(x) { return LoomCurve.bezier(this.x1, this.y1, this.x2, this.y2, x); }
}
