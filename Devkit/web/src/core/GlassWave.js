import { U64, U64Constants } from './u64.js';
import { K, Value } from './Value.js';
import { CGPoint } from './geometry.js';
import { eq, intTrunc } from './swift.js';
import { LoomGlassDiscModel } from './GlassDisc.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const GOLDEN = U64Constants.GOLDEN;
const STAR = new U64(0x2545F491, 0x4F6CDD1D);

function randomUInt64() {
    for (;;) {
        let hi, lo;
        if (globalThis.crypto?.getRandomValues) {
            const words = globalThis.crypto.getRandomValues(new Uint32Array(2));
            hi = words[0]; lo = words[1];
        } else {
            hi = Math.floor(Math.random() * 0x100000000); lo = Math.floor(Math.random() * 0x100000000);
        }
        const v = new U64(hi, lo);
        if (!v.isZero()) return v;
    }
}

export class LoomGlassWaveRandom {
    constructor(seed = null) {
        const start = seed !== null ? U64.ofInt(seed).mul(GOLDEN) : randomUInt64();
        this.state = start.isZero() ? GOLDEN.clone() : start;
    }

    clone() { const r = Object.create(LoomGlassWaveRandom.prototype); r.state = this.state.clone(); return r; }

    next() {
        const state = this.state;
        state.xor(state.clone().shr(12));
        state.xor(state.clone().shl(25));
        state.xor(state.clone().shr(27));
        return state.clone().mul(STAR).unit;
    }
}

export class LoomGlassWaveSpec {
    static get shadowBlur() { return 6.0; }
    static get shadowDrop() { return 2.0; }
    static get rimWidth() { return 1.0; }

    constructor(value = Value.null) {
        this.rest = 35;
        this.maxLevel = 1.5;
        this.crests = 3;
        this.amplitude = 20;
        this.travel = 16;
        this.colors = [];
        this.flat = false;
        this.animated = true;
        this.seed = null;
        this.disc = null;
        if (value.k !== K.record) return;
        const r = value.v;
        const number = (key, fallback, lower, upper) => {
            const v = r.get(key)?.asDouble ?? null;
            if (v === null || !Number.isFinite(v)) return fallback;
            return smin(upper, smax(lower, v));
        };
        this.rest = number('rest', 35, 1, 1024);
        this.maxLevel = number('max', 1.5, 0.001, 1_000_000);
        this.crests = intTrunc(number('crests', 3, 1, 3));
        this.amplitude = number('amplitude', 20, 0.01, 1024);
        this.travel = number('travel', 16, 0, 1024);
        this.colors = r.get('colors')?.asList ?? [];
        this.flat = r.get('flat')?.isTruthy ?? false;
        const animated = r.get('animated');
        this.animated = animated !== null ? (animated.k === K.null || animated.isTruthy) : true;
        this.seed = r.get('seed')?.asInt ?? null;
        const disc = r.get('disc')?.asDouble ?? null;
        if (disc !== null && Number.isFinite(disc) && disc > 0) this.disc = smin(1024, disc);
    }

    clone() { const s = Object.create(LoomGlassWaveSpec.prototype); Object.assign(s, this); s.colors = this.colors.slice(); return s; }

    equals(o) {
        return o instanceof LoomGlassWaveSpec && this.rest === o.rest && this.maxLevel === o.maxLevel && this.crests === o.crests &&
            this.amplitude === o.amplitude && this.travel === o.travel && eq(this.colors, o.colors) && this.flat === o.flat &&
            this.animated === o.animated && this.seed === o.seed && this.disc === o.disc;
    }

    get overflow() {
        const motions = suffix(LoomGlassWaveMotion.all, this.crests);
        const randomness = arrayMax(motions.map(m => m.maxRandomness)) ?? 0, offset = arrayMax(motions.map(m => m.maxOffset)) ?? 0;
        const deepest = this.amplitude * randomness * 0.25 * 1.3 + this.travel * offset;
        return Math.ceil(deepest + (LoomGlassWaveSpec.shadowDrop + 3 * LoomGlassWaveSpec.shadowBlur + LoomGlassWaveSpec.rimWidth * 0.5));
    }

    get height() { return this.disc !== null ? LoomGlassDiscModel.side(this.disc) : this.rest + this.overflow; }

    edgeInset(width) {
        return width > 0 ? smin(smin(this.rest, width) / 2 / width, 0.25) : 0;
    }
}

function suffix(a, n) { return a.slice(Math.max(0, a.length - Math.max(0, n))); }
function arrayMax(a) {
    if (a.length === 0) return null;
    let result = a[0];
    for (let i = 1; i < a.length; i++) if (result < a[i]) result = a[i];
    return result;
}

export class LoomGlassWaveMotion {
    constructor(minRandomness, maxRandomness, minSpeed, maxSpeed, minOffset, maxOffset) {
        this.minRandomness = minRandomness;
        this.maxRandomness = maxRandomness;
        this.minSpeed = minSpeed;
        this.maxSpeed = maxSpeed;
        this.minOffset = minOffset;
        this.maxOffset = maxOffset;
    }

    static get all() { return MOTIONS; }
}

const MOTIONS = Object.freeze([
    new LoomGlassWaveMotion(1.2, 1.7, 1, 5.8, 0.1, 1),
    new LoomGlassWaveMotion(1.2, 1.5, 1, 4.4, 0.1, 0.55),
    new LoomGlassWaveMotion(1, 1.3, 0.9, 3.2, 0, 0),
]);

class Crest {
    constructor(motion) {
        this.motion = motion;
        this.from = [];
        this.to = [];
        this.elapsed = 0;
        this.duration = 1;
        this.speedLevel = 0;
    }

    clone() {
        const c = new Crest(this.motion);
        c.from = this.from;
        c.to = this.to;
        c.elapsed = this.elapsed;
        c.duration = this.duration;
        c.speedLevel = this.speedLevel;
        return c;
    }

    next(random) {
        this.to = this.points(random);
        const motion = this.motion;
        const speed = (motion.minSpeed + (motion.maxSpeed - motion.minSpeed) * this.speedLevel) * LoomGlassWaveModel.speedMultiplier;
        this.duration = 1 / smax(speed, 0.05);
        this.speedLevel = 0;
    }

    points(random) {
        const motion = this.motion;
        const randomness = motion.minRandomness + (motion.maxRandomness - motion.minRandomness) * this.speedLevel;
        const count = LoomGlassWaveModel.pointCount;
        const segment = 1 / (count - 1), rangeStart = 1 / (1 + randomness / 10);
        const out = [];
        for (let i = 0; i < count; i++) {
            if (i === 0) { out.push(new CGPoint(0, 0)); continue; }
            if (i === count - 1) { out.push(new CGPoint(1, 0)); continue; }
            const offset = (rangeStart + random.next() * (1 - rangeStart)) / 2;
            const x = segment * i + segment - segment * offset;
            const y = (randomness * random.next() - randomness * 0.5) * offset;
            out.push(new CGPoint(x, y));
        }
        return out;
    }
}

export class LoomGlassWaveModel {
    static get pointCount() { return 6; }
    static get levelSmoothing() { return 0.93; }
    static get speedMultiplier() { return 0.85; }

    constructor(crests = 3, seed = null) {
        const random = new LoomGlassWaveRandom(seed);
        this.crests = suffix(LoomGlassWaveMotion.all, crests).map(motion => {
            const crest = new Crest(motion);
            crest.from = crest.points(random);
            crest.next(random);
            return crest;
        });
        this.random = random;
        this.target = 0;
        this.level = 0;
    }

    clone() {
        const m = Object.create(LoomGlassWaveModel.prototype);
        m.crests = this.crests.map(c => c.clone());
        m.random = this.random.clone();
        m.target = this.target;
        m.level = this.level;
        return m;
    }

    setLevel(value) {
        this.target = smin(1, smax(Number.isFinite(value) ? value : 0, 0));
        for (const crest of this.crests) crest.speedLevel = smax(crest.speedLevel, this.target);
    }

    advance(seconds) {
        const smoothing = Math.pow(LoomGlassWaveModel.levelSmoothing, seconds * 60);
        this.level = this.level * smoothing + this.target * (1 - smoothing);
        for (const crest of this.crests) {
            crest.elapsed += seconds;
            while (crest.elapsed >= crest.duration) {
                crest.elapsed -= crest.duration;
                crest.from = crest.to;
                crest.next(this.random);
            }
        }
    }

    static ease(x) {
        const curve = (t, a, b) => (((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t + 3 * a) * t;
        const slope = (t, a, b) => 3 * (1 - 3 * b + 3 * a) * t * t + 2 * (3 * b - 6 * a) * t + 3 * a;
        let t = x;
        for (let i = 0; i < 4; i++) {
            const s = slope(t, 0.42, 0.58);
            if (s === 0) break;
            t -= (curve(t, 0.42, 0.58) - x) / s;
        }
        const value = curve(t, 0, 1);
        return value >= 0.997 ? 1 : value;
    }

    parameters(width, spec) {
        const f = Math.fround;
        const inset = spec.edgeInset(width), last = LoomGlassWaveModel.pointCount - 1;
        const out = [];
        for (let index = 0; index < 3; index++) {
            const crest = index - (3 - this.crests.length);
            if (spec.flat || !(crest >= 0)) {
                for (let n = 0; n < 2; n++) {
                    for (let i = 0; i <= last; i++) out.push(i === last ? 1 : f(f(i) / f(last)), 0);
                }
                out.push(0, 0);
                continue;
            }
            const c = this.crests[crest], m = c.motion;
            const lift = (m.minOffset > 0 ? (m.minOffset + (m.maxOffset - m.minOffset) * this.level) * spec.travel : 0) / spec.amplitude;
            for (const points of [c.from, c.to]) {
                points.forEach((p, i) => {
                    out.push(f(inset + p.x * (1 - inset * 2)), f(i === 0 || i === last ? p.y : p.y + lift));
                });
            }
            out.push(f(LoomGlassWaveModel.ease(smax(0, smin(1, c.elapsed / c.duration)))), 0);
        }
        out.push(f(width), f(spec.rest), f(spec.amplitude), 0.5);
        return out;
    }
}
