import { CGPoint, CGSize } from './geometry.js';
import { U64 } from './u64.js';
import { LoomAnimationTiming } from '../coreanimation/Timing.js';
import { Value } from './Value.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const MULTIPLIER = new U64(0x2545F491, 0x4F6CDD1D);

export class LoomVoiceBlobRandom {
    constructor(seed = null) {
        let s;
        if (seed === null) {
            s = new U64(Math.floor(Math.random() * 0x100000000), Math.floor(Math.random() * 0x100000000));
            if (s.isZero()) s = new U64(0, 1);
        } else {
            s = seed instanceof U64 ? seed.clone() : U64.ofInt(seed);
        }
        s.lo = (s.lo | 1) >>> 0;
        this.state = s;
    }

    clone() {
        const r = Object.create(LoomVoiceBlobRandom.prototype);
        r.state = this.state.clone();
        return r;
    }

    next(n) {
        const state = this.state;
        state.xor(state.clone().shr(12));
        state.xor(state.clone().shl(25));
        state.xor(state.clone().shr(27));
        return state.clone().mul(MULTIPLIER).hi % n;
    }
}

export class LoomVoiceBlobConfig {
    constructor(minScale, maxScale, minSpeed, maxSpeed, minRandomness, maxRandomness, isCircle, opacity) {
        this.minScale = minScale;
        this.maxScale = maxScale;
        this.minSpeed = minSpeed;
        this.maxSpeed = maxSpeed;
        this.minRandomness = minRandomness;
        this.maxRandomness = maxRandomness;
        this.isCircle = isCircle;
        this.opacity = opacity;
    }

    clone() { return this; }

    equals(o) {
        return o instanceof LoomVoiceBlobConfig && this.minScale === o.minScale && this.maxScale === o.maxScale
            && this.minSpeed === o.minSpeed && this.maxSpeed === o.maxSpeed && this.minRandomness === o.minRandomness
            && this.maxRandomness === o.maxRandomness && this.isCircle === o.isCircle && this.opacity === o.opacity;
    }

    static circle(range) {
        return new LoomVoiceBlobConfig(range[0], range[1], 0.2, 0.6, 0.1, 0.5, true, 1);
    }

    static wave(range, opacity) {
        return new LoomVoiceBlobConfig(range[0], range[1], 1.5, 7, 1, 1, false, opacity);
    }

    static backToFront(blobs) {
        let ranges = [[0, 0], [0.7, 0.8], [0.8, 0.9]];
        const list = blobs.asList;
        if (list !== null && list.length === 3) {
            ranges = ranges.map((fallback, i) => {
                const pair = list[i].asList ?? [];
                const low = pair.length > 0 ? pair[0].asDouble : null;
                const high = pair.length > 1 ? pair[1].asDouble : null;
                return [low ?? fallback[0], high ?? low ?? fallback[1]];
            });
        }
        return [LoomVoiceBlobConfig.wave(ranges[2], 0.15), LoomVoiceBlobConfig.wave(ranges[1], 0.3), LoomVoiceBlobConfig.circle(ranges[0])];
    }

    get isVisible() { return this.maxScale > 0 || this.minScale > 0; }

    scale(level) { return this.minScale + (this.maxScale - this.minScale) * level; }
}

class Curve {
    constructor(control1, control2, end) {
        this.control1 = control1;
        this.control2 = control2;
        this.end = end;
    }
    equals(o) { return o instanceof Curve && this.control1.equals(o.control1) && this.control2.equals(o.control2) && this.end.equals(o.end); }
}

export class LoomVoiceBlobOutline {
    static Curve = Curve;

    constructor(start, curves) {
        this.start = start;
        this.curves = curves;
    }

    equals(o) {
        return o instanceof LoomVoiceBlobOutline && this.start.equals(o.start) && this.curves.length === o.curves.length
            && this.curves.every((c, i) => c.equals(o.curves[i]));
    }
}

const pointsCount = 8;
const smoothness = (() => {
    const angle = (Math.PI * 2) / pointsCount;
    return ((4 / 3) * Math.tan(angle / 4)) / Math.sin(angle / 2) / 2;
})();

export class LoomVoiceBlobGeometry {
    static pointsCount = pointsCount;
    static smoothness = smoothness;

    static points(randomness, size, random) {
        const angle = (Math.PI * 2) / pointsCount;
        const rangeStart = 1 / (1 + randomness / 10);
        const startAngle = angle * random.next(100) / 100;
        const out = [];
        for (let i = 0; i < pointsCount; i++) {
            const offset = (rangeStart + random.next(1000) / 1000 * (1 - rangeStart)) / 2;
            const angleRandomness = angle * 0.1;
            const randAngle = angle + angle * ((angleRandomness * random.next(100) / 100) - angleRandomness * 0.5);
            const x = Math.sin(startAngle + i * randAngle);
            const y = Math.cos(startAngle + i * randAngle);
            out.push(new CGPoint(x * offset * size.width, y * offset * size.height));
        }
        return out;
    }

    static lerp(a, b, t) {
        const out = [];
        for (let i = 0; i < smin(a.length, b.length); i++) {
            const p = a[i], q = b[i];
            out.push(new CGPoint(p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t));
        }
        return out;
    }

    static outline(points) {
        if (points.length === 0) return new LoomVoiceBlobOutline(CGPoint.zero, []);
        const first = points[0], last = points[points.length - 1];
        const distance = (a, b) => Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
        const controls = (prev, curr, next, inLength, outLength) => {
            const raw = Math.atan2(-next.y + prev.y, next.x - prev.x);
            const angle = raw < 0 ? Math.abs(raw) : 2 * Math.PI - raw;
            const inAngle = angle + Math.PI;
            return {
                inC: new CGPoint(curr.x + inLength * Math.cos(inAngle), curr.y + inLength * Math.sin(inAngle)),
                outC: new CGPoint(curr.x + outLength * Math.cos(angle), curr.y + outLength * Math.sin(angle)),
            };
        };
        const closing = smoothness * distance(last, first);
        let length = points.length > 1 ? smoothness * distance(first, points[1]) : closing;
        const start = controls(last, first, points.length > 1 ? points[1] : first, closing, length);
        let outgoing = start.outC;
        const curves = [];
        for (let i = 1; i < points.length; i++) {
            const next = i + 1 < points.length ? points[i + 1] : first;
            const nextLength = i + 1 < points.length ? smoothness * distance(points[i], next) : closing;
            const pair = controls(points[i - 1], points[i], next, length, nextLength);
            curves.push(new Curve(outgoing, pair.inC, points[i]));
            outgoing = pair.outC;
            length = nextLength;
        }
        curves.push(new Curve(outgoing, start.inC, first));
        return new LoomVoiceBlobOutline(first, curves);
    }

    static easeOut(x) {
        const p1x = 0.0, p2x = 0.58;
        const cx = 3 * p1x, bx = 3 * (p2x - p1x) - cx, ax = 1 - cx - bx;
        const cy = 0.0, by = 3.0 - cy, ay = 1 - cy - by;
        const sx = (t) => ((ax * t + bx) * t + cx) * t;
        const dx = (t) => (3 * ax * t + 2 * bx) * t + cx;
        let t = x;
        for (let i = 0; i < 8; i++) {
            const e = sx(t) - x;
            if (Math.abs(e) < 1e-7) break;
            const d = dx(t);
            if (Math.abs(d) < 1e-6) break;
            t -= e / d;
        }
        if (Math.abs(sx(t) - x) > 1e-5) {
            let lo = 0.0, hi = 1.0;
            t = x;
            for (let i = 0; i < 40; i++) {
                const v = sx(t);
                if (Math.abs(v - x) < 1e-7) break;
                if (v < x) lo = t; else hi = t;
                t = (lo + hi) / 2;
            }
        }
        return ((ay * t + by) * t + cy) * t;
    }
}

export class LoomVoiceBlobMorph {
    constructor(config) {
        this.config = config;
        this.size = CGSize.zero;
        this.from = null;
        this.to = null;
        this.cycle = null;
        this.speedLevel = 0;
    }

    clone() {
        const m = new LoomVoiceBlobMorph(this.config);
        m.size = this.size.clone();
        m.from = this.from;
        m.to = this.to;
        m.cycle = this.cycle;
        m.speedLevel = this.speedLevel;
        return m;
    }

    hear(level) { this.speedLevel = smax(this.speedLevel, level); }

    points(now) {
        const from = this.from;
        if (from === null) return null;
        const to = this.to, cycle = this.cycle;
        if (to === null || cycle === null) return from;
        const t = smax(0, smin(1, (now - cycle.begin) / cycle.duration));
        return LoomVoiceBlobGeometry.lerp(from, to, LoomVoiceBlobGeometry.easeOut(t));
    }

    start(now, random) {
        if (!(!this.config.isCircle && this.config.isVisible && !this.size.equals(CGSize.zero))) return false;
        if (this.cycle !== null) this.from = this.points(now);
        this.next(now, random);
        return true;
    }

    stop(now) {
        this.from = this.points(now);
        this.to = null;
        this.cycle = null;
    }

    finishCycle(now = null, random) {
        const cycle = this.cycle;
        if (cycle === null) return false;
        this.from = this.to;
        this.next(now ?? cycle.begin + cycle.duration, random);
        return true;
    }

    next(begin, random) {
        const config = this.config;
        const randomness = config.minRandomness + (config.maxRandomness - config.minRandomness) * this.speedLevel;
        if (this.from === null) this.from = LoomVoiceBlobGeometry.points(randomness, this.size, random);
        this.to = LoomVoiceBlobGeometry.points(randomness, this.size, random);
        this.cycle = { begin, duration: 1 / (config.minSpeed + (config.maxSpeed - config.minSpeed) * this.speedLevel) };
        this.speedLevel = 0;
    }
}

export class LoomVoiceBlobLevel {
    static decay = 0.9;

    constructor(value = 0, target = 0, since = 0) {
        this.value = value;
        this.target = target;
        this.since = since;
    }

    clone() { return new LoomVoiceBlobLevel(this.value, this.target, this.since); }

    static normalized(level, limit) {
        return smin(1, smax(level / (limit > 0 ? limit : 1), 0));
    }

    current(now) {
        const k = Math.pow(LoomVoiceBlobLevel.decay, smax(0, now - this.since) * 60);
        return this.value * k + this.target * (1 - k);
    }

    get settling() {
        const delta = Math.abs(this.target - this.value);
        return delta > 0.0005 ? Math.log(0.001 / delta) / (60 * Math.log(LoomVoiceBlobLevel.decay)) : null;
    }
}

export class LoomVoiceBlobSpring {
    constructor(mass, stiffness, damping, duration, from, to) {
        this.mass = mass;
        this.stiffness = stiffness;
        this.damping = damping;
        this.duration = duration;
        this.from = from;
        this.to = to;
    }

    static appear = new LoomVoiceBlobSpring(5, 900, 88, null, 0.1, 1);
    static disappear = new LoomVoiceBlobSpring(3, 1000, 500, 0.5, 1, 0.1);
    static playback = 0.6;

    scale(elapsed) {
        const { mass, stiffness, damping } = this;
        const timing = new LoomAnimationTiming(
            LoomAnimationTiming.Kind.spring(mass, stiffness, damping, this.duration ?? LoomAnimationTiming.settling(mass, stiffness, damping)),
            LoomVoiceBlobSpring.playback, 0);
        return this.from + (this.to - this.from) * timing.progress(elapsed);
    }
}

class Shape {
    constructor(outline, scale, opacity) {
        this.outline = outline;
        this.scale = scale;
        this.opacity = opacity;
    }
}

export class LoomVoiceBlobModel {
    static Shape = Shape;

    constructor(random = null) {
        this.blobs = [];
        this.ranges = Value.null;
        this.size = CGSize.zero;
        this.active = false;
        this.still = false;
        this.audioLevel = 0;
        this.level = new LoomVoiceBlobLevel();
        this.spring = null;
        this.random = random !== null ? random.clone() : new LoomVoiceBlobRandom();
    }

    update(raw, limit, animated, ranges, size, reduceMotion, now) {
        if (this.blobs.length === 0 || !ranges.equals(this.ranges)) {
            const random = this.random;
            Object.assign(this, new LoomVoiceBlobModel(random));
            this.random = random;
            this.ranges = ranges;
            this.blobs = LoomVoiceBlobConfig.backToFront(ranges).map(c => new LoomVoiceBlobMorph(c));
        }
        const resized = !size.equals(this.size);
        this.size = size.clone();
        for (const blob of this.blobs) blob.size = size.clone();
        const normalized = LoomVoiceBlobLevel.normalized(raw, limit);
        if (normalized !== this.audioLevel) {
            this.audioLevel = normalized;
            for (const blob of this.blobs) blob.hear(this.audioLevel);
            if (this.active) this.level = new LoomVoiceBlobLevel(this.level.current(now), this.audioLevel, now);
        }
        this.still = reduceMotion;
        const moves = animated && !reduceMotion;
        if (moves !== this.active) {
            if (moves) this.start(now); else this.stop(now);
        } else if (this.active && resized) {
            this.startMorphs(now);
        }
        if (this.still) this.rest(animated, resized, now);
        for (const blob of this.blobs) {
            for (let cycle = blob.cycle; cycle !== null && now >= cycle.begin + cycle.duration; cycle = blob.cycle) {
                const late = now - cycle.begin - cycle.duration > cycle.duration;
                blob.finishCycle(late ? now : null, this.random);
            }
        }
    }

    isSettling(now) {
        if (!this.active) return false;
        const duration = this.level.settling;
        if (duration === null) return false;
        return now < this.level.since + duration;
    }

    shapes(now) {
        const loudness = this.still ? 0 : this.level.current(now);
        const spread = this.spring !== null ? this.spring.curve.scale(now - this.spring.begin) : 1;
        const out = [];
        for (const blob of this.blobs) {
            if (!blob.config.isVisible) continue;
            const scale = blob.config.scale(loudness);
            if (blob.config.isCircle) {
                out.push(new Shape(null, scale, blob.config.opacity));
                continue;
            }
            if (!(scale > 0 && (this.still || blob.config.scale(this.level.target) > 0 || this.isSettling(now)))) continue;
            const points = blob.points(now);
            if (points === null) continue;
            out.push(new Shape(LoomVoiceBlobGeometry.outline(points), scale * spread, blob.config.opacity));
        }
        return out;
    }

    isMoving(now) {
        if (this.still) return false;
        const bouncing = this.spring !== null ? now < this.spring.begin + LoomVoiceBlobSpring.playback : false;
        for (const blob of this.blobs) {
            const config = blob.config;
            if ((blob.cycle !== null || (bouncing && blob.from !== null)) && config.scale(this.level.target) > 0) return true;
            if (config.minScale !== config.maxScale && config.isVisible && this.isSettling(now)) return true;
        }
        return false;
    }

    startMorphs(now) {
        for (const blob of this.blobs) blob.start(now, this.random);
    }

    start(now) {
        this.active = true;
        this.spring = { curve: LoomVoiceBlobSpring.appear, begin: now };
        this.level = new LoomVoiceBlobLevel(this.level.value, this.audioLevel, now);
        this.startMorphs(now);
    }

    stop(now) {
        this.active = false;
        this.spring = { curve: LoomVoiceBlobSpring.disappear, begin: now };
        this.level = new LoomVoiceBlobLevel(this.level.current(now), this.level.current(now), now);
        for (const blob of this.blobs) blob.stop(now);
    }

    rest(shown, resized, now) {
        this.spring = shown ? null : { curve: LoomVoiceBlobSpring.disappear, begin: -Infinity };
        for (let i = 0; i < this.blobs.length; i++) {
            if (!(shown && (resized || this.blobs[i].from === null))) continue;
            this.blobs[i] = new LoomVoiceBlobMorph(this.blobs[i].config);
            this.blobs[i].size = this.size.clone();
            if (this.blobs[i].start(now, this.random)) this.blobs[i].stop(Infinity);
        }
    }
}
