import { eq, hashString, hashCombine } from '../core/swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const PayloadProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) if (!eq(this[key], o[key])) return false;
        return true;
    },
    hash() {
        let h = hashString(this.$);
        for (const key of Object.keys(this)) {
            if (key === '$') continue;
            const x = this[key];
            h = typeof x === 'string' ? hashString(x, h) : hashCombine(h, hashString(String(x)));
        }
        return h;
    },
};
function payload(fields) { return Object.assign(Object.create(PayloadProto), fields); }

export const LoomAnimationTimingKind = Object.freeze({
    timing(name) { return payload({ $: 'timing', _0: name }); },
    spring(mass, stiffness, damping, springDuration = 0) { return payload({ $: 'spring', mass, stiffness, damping, springDuration }); },
    bezier(a, b, c, d) { return payload({ $: 'bezier', _0: a, _1: b, _2: c, _3: d }); },
});

export class LoomAnimationTimingPreset {
    constructor(rawValue, controlPoints) {
        this.rawValue = rawValue;
        this.controlPoints = controlPoints;
        Object.freeze(this);
    }
    static linear = new LoomAnimationTimingPreset('linear', Object.freeze([0, 0, 1, 1]));
    static easeIn = new LoomAnimationTimingPreset('easeIn', Object.freeze([0.42, 0, 1, 1]));
    static easeOut = new LoomAnimationTimingPreset('easeOut', Object.freeze([0, 0, 0.58, 1]));
    static easeInOut = new LoomAnimationTimingPreset('easeInOut', Object.freeze([0.42, 0, 0.58, 1]));
    static default = new LoomAnimationTimingPreset('default', Object.freeze([0.25, 0.1, 0.25, 1]));
    static allCases = Object.freeze([
        LoomAnimationTimingPreset.linear, LoomAnimationTimingPreset.easeIn, LoomAnimationTimingPreset.easeOut,
        LoomAnimationTimingPreset.easeInOut, LoomAnimationTimingPreset.default,
    ]);

    static fromRaw(name) {
        switch (name) {
            case 'linear': return LoomAnimationTimingPreset.linear;
            case 'easeIn': return LoomAnimationTimingPreset.easeIn;
            case 'easeOut': return LoomAnimationTimingPreset.easeOut;
            case 'easeInOut': return LoomAnimationTimingPreset.easeInOut;
            case 'default': return LoomAnimationTimingPreset.default;
            default: return null;
        }
    }
}

export class LoomAnimationTiming {
    constructor(kind, duration, delay) {
        this.kind = kind;
        this.duration = duration;
        this.delay = delay;
        this.hasFiniteParameters = true;
    }

    static Kind = LoomAnimationTimingKind;
    static Preset = LoomAnimationTimingPreset;

    static maximumResponse = 3600.0;
    static maximumMass = 10_000.0;

    clone() {
        const c = new LoomAnimationTiming(this.kind, this.duration, this.delay);
        c.hasFiniteParameters = this.hasFiniteParameters;
        return c;
    }

    equals(o) {
        return o instanceof LoomAnimationTiming && eq(this.kind, o.kind) && this.duration === o.duration && this.delay === o.delay &&
            this.hasFiniteParameters === o.hasFiniteParameters;
    }

    hash() {
        return hashCombine(hashCombine(this.kind.hash(), hashString(String(this.duration))), hashString(String(this.delay)));
    }

    static spring(response, bounce, delay = 0) {
        const r = smin(LoomAnimationTiming.maximumResponse, smax(0.05, response));
        const w = 2 * Math.PI / r;
        const stiffness = w * w;
        const ratio = 1 - smin(0.95, smax(-1, bounce));
        const damping = 2 * ratio * Math.sqrt(stiffness);
        const duration = LoomAnimationTiming.settling(1, stiffness, damping);
        const timing = new LoomAnimationTiming(LoomAnimationTimingKind.spring(1, stiffness, damping), duration, smax(0, delay));
        timing.hasFiniteParameters = Number.isFinite(response) && Number.isFinite(bounce) && Number.isFinite(delay);
        return timing;
    }

    static settling(mass, stiffness, damping) {
        const omega = Math.sqrt(stiffness / mass);
        const zeta = damping / (2 * Math.sqrt(stiffness * mass));
        const decay = zeta < 1 ? zeta * omega : omega / (zeta + Math.sqrt(smax(0, zeta * zeta - 1)));
        if (!(decay > 0)) return 2;
        return smin(4, smax(0.1, Math.log(1000) / decay));
    }

    progress(elapsed) {
        const t = elapsed - this.delay;
        if (!(t > 0)) return 0;
        if (!(this.duration > 0 && t < this.duration)) return 1;
        const x = t / this.duration;
        const kind = this.kind;
        switch (kind.$) {
            case 'timing': {
                const preset = LoomAnimationTimingPreset.fromRaw(kind._0) ?? LoomAnimationTimingPreset.default;
                if (preset === LoomAnimationTimingPreset.linear) return x;
                const [a, b, c, d] = preset.controlPoints;
                return LoomAnimationTiming.bezier(a, b, c, d, x);
            }
            case 'bezier':
                return LoomAnimationTiming.bezier(kind._0, kind._1, kind._2, kind._3, x);
            case 'spring': {
                const { mass, stiffness, damping, springDuration } = kind;
                const time = springDuration > 0 ? x * springDuration : t;
                const m = smax(0.001, mass);
                const w0 = Math.sqrt(smax(0, stiffness) / m);
                const zeta = damping / (2 * Math.sqrt(smax(0.0001, stiffness * m)));
                if (zeta < 1) {
                    const wd = w0 * Math.sqrt(1 - zeta * zeta);
                    return 1 - Math.exp(-zeta * w0 * time) * (Math.cos(wd * time) + zeta * w0 / wd * Math.sin(wd * time));
                }
                return 1 - Math.exp(-w0 * time) * (1 + w0 * time);
            }
        }
        throw new Error(`LoomAnimationTiming: unknown kind ${kind.$}`);
    }

    static bezier(x1, y1, x2, y2, x) {
        const coord = (t, a, b) => {
            const u = 1 - t;
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
        };
        let lo = 0, hi = 1, t = x;
        for (let i = 0; i < 24; i++) {
            const error = coord(t, x1, x2) - x;
            if (error === 0) break;
            if (error < 0) { lo = t; } else { hi = t; }
            const u = 1 - t;
            const slope = 3 * u * u * x1 + 6 * u * t * (x2 - x1) + 3 * t * t * (1 - x2);
            const next = t - error / slope;
            if (next > lo && next < hi) {
                const step = Math.abs(next - t);
                t = next;
                if (step < 1e-8) break;
            } else {
                t = (lo + hi) / 2;
            }
        }
        return coord(t, y1, y2);
    }

    get isLinear() { return this.kind.$ === 'timing' && this.kind._0 === 'linear'; }
}
