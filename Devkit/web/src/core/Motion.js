import { K, Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { LoomAnimationTiming, LoomAnimationTimingKind, LoomAnimationTimingPreset } from '../coreanimation/Timing.js';
import { utf8, fromUTF8, parseDouble, intTrunc, eq, hashString, hashCombine, sortBy } from './swift.js';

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

export class LoomTiming {
    static named(name) { return payload({ $: 'named', _0: name }); }
    static bezier(a, b, c, d) { return payload({ $: 'bezier', _0: a, _1: b, _2: c, _3: d }); }

    static parse(v) {
        if (v == null) return null;
        switch (v.k) {
            case K.string: {
                const name = v.v;
                if (LoomAnimationTiming.Preset.fromRaw(name) !== null) return LoomTiming.named(name);
                return LoomTiming.parseCubicBezier(name);
            }
            case K.list: {
                const l = v.v;
                if (l.length !== 4) return null;
                const a = l[0].asDouble, b = l[1].asDouble, c = l[2].asDouble, d = l[3].asDouble;
                if (a === null || b === null || c === null || d === null) return null;
                return LoomTiming.clampedBezier(a, b, c, d);
            }
            default:
                return null;
        }
    }

    static parseCubicBezier(name) {
        const bytes = utf8(name);
        const endIndex = bytes.length;
        if (!(endIndex >= 13 && bytes[endIndex - 1] === 0x29)) return null;
        const cursor = { index: 0 };
        for (const lower of [0x63, 0x75, 0x62, 0x69, 0x63]) {
            if (!LoomTiming.matchASCII(bytes, cursor, lower)) return null;
        }
        if (cursor.index < endIndex && bytes[cursor.index] === 0x2d) cursor.index += 1;
        for (const lower of [0x62, 0x65, 0x7a, 0x69, 0x65, 0x72]) {
            if (!LoomTiming.matchASCII(bytes, cursor, lower)) return null;
        }
        if (!(cursor.index < endIndex && bytes[cursor.index] === 0x28)) return null;
        cursor.index += 1;
        const end = endIndex - 1;
        let a = 0, b = 0, c = 0, d = 0;
        let count = 0;
        let segmentStart = cursor.index;
        while (segmentStart < end) {
            let segmentEnd = segmentStart;
            while (segmentEnd < end && bytes[segmentEnd] !== 0x2c) segmentEnd += 1;
            if (segmentStart < segmentEnd) {
                if (!(count < 4)) return null;
                const value = LoomTiming.parseTrimmedDouble(name, bytes, segmentStart, segmentEnd);
                if (value === null) return null;
                switch (count) {
                    case 0: a = value; break;
                    case 1: b = value; break;
                    case 2: c = value; break;
                    default: d = value;
                }
                count += 1;
            }
            if (segmentEnd < end) {
                segmentStart = segmentEnd + 1;
            } else {
                break;
            }
        }
        if (count !== 4) return null;
        return LoomTiming.clampedBezier(a, b, c, d);
    }

    static matchASCII(bytes, cursor, lower) {
        if (!(cursor.index < bytes.length && (bytes[cursor.index] | 0x20) === lower)) return false;
        cursor.index += 1;
        return true;
    }

    static parseTrimmedDouble(source, bytes, start, end) {
        let lo = start;
        let hi = end;
        while (lo < hi && (bytes[lo] === 0x20 || bytes[lo] === 0x09)) lo += 1;
        while (lo < hi) {
            const prev = hi - 1;
            if (bytes[prev] === 0x20 || bytes[prev] === 0x09) {
                hi = prev;
            } else {
                break;
            }
        }
        for (let cursor = lo; cursor < hi; cursor++) {
            if (bytes[cursor] >= 0x80) {
                const text = fromUTF8(bytes.subarray(lo, hi)).replace(/^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu, '');
                return parseDouble(text);
            }
        }
        return parseDouble(fromUTF8(bytes.subarray(lo, hi)));
    }

    static clampedBezier(a, b, c, d) {
        if (!(Number.isFinite(a) && Number.isFinite(b) && Number.isFinite(c) && Number.isFinite(d))) return null;
        return LoomTiming.bezier(smin(1, smax(0, a)), smin(10, smax(-10, b)), smin(1, smax(0, c)), smin(10, smax(-10, d)));
    }
}

export { LoomAnimationTiming as LoomCurve, LoomAnimationTimingKind as LoomCurveKind, LoomAnimationTimingPreset as LoomCurvePreset, LoomAnimationTiming };

const curveExtension = {

    spread(args) {
        for (const key of ['curve', 'value']) {
            const call = args.get(key);
            if (call === null || call.k !== K.record) continue;
            const rest = args.clone();
            rest.set(key, null);
            return LoomAnimationTiming.spread(call.v.merging(rest));
        }
        return args;
    },

    timed(timing, duration, delay) {
        switch (timing.$) {
            case 'named': return new LoomAnimationTiming(LoomAnimationTiming.Kind.timing(timing._0), duration, delay);
            case 'bezier': return new LoomAnimationTiming(LoomAnimationTiming.Kind.bezier(timing._0, timing._1, timing._2, timing._3), duration, delay);
        }
        return null;
    },

    parse(v) {
        switch (v.k) {
            case K.list: {
                const t = LoomTiming.parse(v);
                if (t === null) return [0, null];
                return [0.25, LoomAnimationTiming.timed(t, 0.25, 0)];
            }
            case K.string: {
                const name = v.v;
                switch (name) {
                    case 'spring': case 'smooth': { const c = LoomAnimationTiming.spring(0.5, 0); return [c.duration, c]; }
                    case 'bouncy': { const c = LoomAnimationTiming.spring(0.5, 0.3); return [c.duration, c]; }
                    case 'snappy': { const c = LoomAnimationTiming.spring(0.3, 0.15); return [c.duration, c]; }
                    case 'interactive': { const c = LoomAnimationTiming.spring(0.15, 0); return [c.duration, c]; }
                    default: {
                        if (LoomAnimationTiming.Preset.fromRaw(name) !== null) return [0.25, new LoomAnimationTiming(LoomAnimationTiming.Kind.timing(name), 0.25, 0)];
                        const t = LoomTiming.parseCubicBezier(name);
                        if (t !== null) return [0.25, LoomAnimationTiming.timed(t, 0.25, 0)];
                        return [parseDouble(name) ?? 0, null];
                    }
                }
            }
            case K.record: {
                const r = LoomAnimationTiming.spread(v.v);
                const delay = smax(0, r.get('delay')?.asDouble ?? 0);
                const response = r.get('spring')?.asDouble ?? r.get('response')?.asDouble ?? null;
                if (response !== null) {
                    const c = LoomAnimationTiming.spring(response, r.get('bounce')?.asDouble ?? 0, delay);
                    const duration = r.get('duration')?.asDouble ?? null;
                    if (duration !== null) {
                        const given = r.get('springDuration')?.asDouble ?? null;
                        if (!(Number.isFinite(duration) && duration > 0 && (given === null || (Number.isFinite(given) && given > 0)))) return [0, null];
                        if (c.kind.$ === 'spring') {
                            const { mass, stiffness, damping } = c.kind;
                            c.kind = LoomAnimationTiming.Kind.spring(mass, stiffness, damping, given !== null ? smin(10, smax(0.001, given)) : c.duration);
                        }
                        c.duration = smin(10, duration);
                    }
                    return [c.duration, c];
                }
                const stiffness = r.get('stiffness')?.asDouble ?? null;
                if (stiffness !== null) {
                    const mass = smin(LoomAnimationTiming.maximumMass, smax(0.01, r.get('mass')?.asDouble ?? 1));
                    const k = smax(0.01, stiffness);
                    const damping = smax(0, r.get('damping')?.asDouble ?? 2 * Math.sqrt(k * mass));
                    const springDuration = r.get('springDuration')?.asDouble ?? null;
                    const duration = r.get('duration')?.asDouble ?? null;
                    if (springDuration !== null && duration !== null) {
                        if (!(Number.isFinite(springDuration) && Number.isFinite(duration) && springDuration > 0 && duration > 0)) return [0, null];
                        const playback = smin(10, smax(0.001, duration));
                        const curve = new LoomAnimationTiming(LoomAnimationTiming.Kind.spring(mass, k, damping, smin(10, smax(0.001, springDuration))), playback, delay);
                        return [playback, curve];
                    }
                    const d = LoomAnimationTiming.settling(mass, k, damping);
                    return [d, new LoomAnimationTiming(LoomAnimationTiming.Kind.spring(mass, k, damping), d, delay)];
                }
                const first = r.get('value') ?? r.get('_0');
                const durationValue = r.get('duration')?.asDouble ?? first?.asDouble ?? null;
                const duration = durationValue === null ? null : smax(0, smin(10, durationValue));
                const curveValue = r.get('curve') ?? ((first?.asDouble ?? null) === null ? first : null) ?? r.get('case');
                const name = curveValue?.asString ?? null;
                if (name !== null) {
                    let preset;
                    switch (name) {
                        case 'spring': case 'smooth': preset = LoomAnimationTiming.spring(0.5, r.get('bounce')?.asDouble ?? 0, delay); break;
                        case 'bouncy': preset = LoomAnimationTiming.spring(0.5, 0.3, delay); break;
                        case 'snappy': preset = LoomAnimationTiming.spring(0.3, 0.15, delay); break;
                        case 'interactive': preset = LoomAnimationTiming.spring(0.15, 0, delay); break;
                        default: preset = null;
                    }
                    if (preset !== null) {
                        if (duration !== null) {
                            if (!(duration > 0)) return [0, null];
                            if (preset.kind.$ === 'spring') {
                                const { mass, stiffness, damping } = preset.kind;
                                preset.kind = LoomAnimationTiming.Kind.spring(mass, stiffness, damping, preset.duration);
                            }
                            preset.duration = duration;
                        }
                        return [preset.duration, preset];
                    }
                }
                const timedDuration = duration ?? 0.25;
                return [timedDuration, LoomAnimationTiming.timed(LoomTiming.parse(curveValue) ?? LoomTiming.named('default'), timedDuration, delay)];
            }
            default:
                return [v.asDouble ?? (v.isTruthy ? 0.25 : 0), null];
        }
    },
};

export class LoomKeyframeEvent {
    constructor(at, name, args = []) {
        this.at = at;
        this.name = name;
        this.arguments = args;
    }
    clone() { return new LoomKeyframeEvent(this.at, this.name, this.arguments.slice()); }
    equals(o) { return o instanceof LoomKeyframeEvent && this.at === o.at && this.name === o.name && eq(this.arguments, o.arguments); }
    hash() { let h = hashString(this.name, hashString(String(this.at))); for (const a of this.arguments) h = hashCombine(h, a.hash()); return h; }
}

export class LoomKeyframeTimeline {
    constructor(since, from, to, duration, curve) {
        this.since = since;
        this.from = from;
        this.to = to;
        this.duration = duration;
        this.curve = curve;
    }
    clone() { return new LoomKeyframeTimeline(this.since, this.from, this.to, this.duration, this.curve); }
    equals(o) {
        return o instanceof LoomKeyframeTimeline && this.since === o.since && this.from === o.from && this.to === o.to &&
            this.duration === o.duration && eq(this.curve, o.curve);
    }
    hash() { return hashCombine(hashString(`${this.since},${this.from},${this.to},${this.duration}`), this.curve.hash()); }

    static parse(v) {
        const r = v?.asRecord ?? null;
        if (r === null) return null;
        const since = r.get('since')?.asDouble ?? null;
        if (since === null || !Number.isFinite(since) || !(since > 0)) return null;
        const duration = r.get('duration')?.asDouble ?? null;
        if (duration === null || !Number.isFinite(duration) || !(duration > 0)) return null;
        const from = r.get('from')?.asDouble ?? 0, to = r.get('to')?.asDouble ?? duration;
        if (!(Number.isFinite(from) && Number.isFinite(to) && to > from)) return null;
        return new LoomKeyframeTimeline(since, from, to, smin(duration, 3600), LoomTiming.parse(r.get('curve')) ?? LoomTiming.named('linear'));
    }
}

function arrayMax(a) {
    if (a.length === 0) return null;
    let result = a[0];
    for (let i = 1; i < a.length; i++) if (result < a[i]) result = a[i];
    return result;
}

function compactDoubles(list) {
    const out = [];
    for (const x of list) {
        const d = x.asDouble;
        if (d !== null) out.push(d);
    }
    return out;
}

export class LoomKeyframeFall {
    static number(r, name, fallback) {
        const v = r.get(name)?.asDouble ?? null;
        if (v === null || !Number.isFinite(v)) return fallback;
        return v;
    }

    static grid(from, to, step, limit = LoomKeyframes.maxFrames) {
        if (!(Number.isFinite(from) && Number.isFinite(to) && Number.isFinite(step) && step > 0 && limit > 0)) return [];
        const first = Math.floor(from / step);
        const last = Math.ceil(to / step);
        const raw = last - first - 1;
        const cap = limit;
        const count = Number.isFinite(first) && Number.isFinite(last) && raw > 0 ? (raw >= cap ? limit : intTrunc(raw)) : 0;
        const out = [from];
        if (out.length < limit) {
            const interior = smin(count, limit - out.length);
            for (let i = 0; i < interior; i++) out.push((first + 1 + i) * step);
        }
        if (out.length < limit) out.push(to);
        return out;
    }

    static expand(r) {
        const f = r.get('fall')?.asRecord ?? null;
        if (f === null) return r;
        const spans = f.get('spans')?.asList ?? null;
        if (spans === null || spans.length === 0) return r;
        const number = LoomKeyframeFall.number;
        const step = smax(0.0001, number(f, 'step', 0.015));
        const start = number(f, 'start', 0), fall = smax(0.0001, number(f, 'duration', 1));
        const travel = number(f, 'travel', 0), limit = number(f, 'limit', Infinity), line = number(f, 'line', 0);
        const scale = number(f, 'scale', 1), enter = smax(0.0001, number(f, 'enter', 1)), head = number(f, 'head', 1), base = number(f, 'base', 0);
        const path = compactDoubles(f.get('path')?.asList ?? []), speed = compactDoubles(f.get('speed')?.asList ?? []);
        const c3 = path.length > 0 ? path[0] : 0, c2 = path.length > 1 ? path[1] : 0;
        const s2 = speed.length > 0 ? speed[0] : 0, s1 = speed.length > 1 ? speed[1] : 0;
        const above = number(f, 'above', 1), firstCopy = number(f, 'first', 2), per = smax(0.0001, number(f, 'per', 1)), most = number(f, 'most', 14);
        const glyphs = (f.get('glyphs')?.asList ?? []).map(x => x.asString ?? '');
        const tick = smax(0.0001, number(f, 'tick', 1)), firstTick = number(f, 'firstTick', 0), length = smax(0.0001, number(f, 'length', 1));
        const maxTimes = LoomKeyframes.maxFrames - 3;
        let times = [];
        for (const span of spans) {
            if (!(times.length < maxTimes)) break;
            const pair = span.asList;
            if (pair === null || pair.length !== 2) continue;
            const from = pair[0].asDouble;
            if (from === null || !Number.isFinite(from)) continue;
            const to = pair[1].asDouble;
            if (to === null || !Number.isFinite(to)) continue;
            times = times.concat(LoomKeyframeFall.grid(from, to, step, maxTimes - times.length));
        }
        if (times.length === 0) return r;
        const ys = [], lengths = [], counts = [], alphas = [], texts = [];
        for (const t of times) {
            const u = (t - start) / fall;
            const p = 1 + c3 * (u - 1) * (u - 1) * (u - 1) + c2 * (u - 1) * (u - 1);
            const l = smin(smax(s2 * (u - 1) * (u - 1) + s1 * (u - 1), 0) * travel / fall * scale, limit);
            const e = line > 0 ? smin(smax(travel * p / line, 0), 1) : smin(smax(u, 0) / enter, 1);
            ys.push(travel * (p - 1));
            lengths.push(l);
            counts.push(l > above ? smin(firstCopy + Math.floor(l / per), most) : 1);
            alphas.push(line > 0 ? e * e : e);
            const rawIndex = Math.floor(t / tick + 0.0001) - firstTick;
            texts.push(rawIndex >= 0 && rawIndex < glyphs.length ? glyphs[intTrunc(rawIndex)] : '');
        }
        const moments = times.map(t => smin(1, smax(0, t / length)));
        const doubles = a => Value.list(a.map(x => Value.double(x)));
        const d = new Map();
        for (const [key, value] of r) if (key !== 'fall') d.set(key, value);
        d.set('text', Value.list([Value.string(''), ...texts.map(s => Value.string(s)), Value.string(''), Value.string('')]));
        d.set('y', doubles([ys[0] + base, ...ys.map(y => y + base), base, base]));
        d.set('opacity', doubles([0, ...alphas.map(a => a * head), 0, 0]));
        d.set('times', doubles([0, ...moments, moments[moments.length - 1], 1]));
        const c = r.get('copies')?.asRecord ?? null;
        if (c !== null) {
            const copies = new Map();
            for (const [key, value] of c) copies.set(key, value);
            copies.set('count', Value.double(smax(1, (arrayMax(counts) ?? 1) - 1)));
            copies.set('spacing', doubles([lengths[0], ...lengths, 0, 0]));
            copies.set('counts', doubles([counts[0], ...counts, 0, 0]));
            copies.set('alpha', doubles([0, ...alphas, 0, 0]));
            d.set('copies', Value.record(new LoomRecord(copies)));
        }
        return new LoomRecord(d);
    }
}

export class LoomKeyframeCopies {
    constructor(count, spacing, counts, alpha, weights, color) {
        this.count = count;
        this.spacing = spacing;
        this.counts = counts;
        this.alpha = alpha;
        this.weights = weights;
        this.color = color;
    }
    clone() {
        return new LoomKeyframeCopies(this.count, this.spacing.slice(), this.counts.slice(), this.alpha.slice(), this.weights.map(w => w.slice()), this.color);
    }
    equals(o) {
        return o instanceof LoomKeyframeCopies && this.count === o.count && eq(this.spacing, o.spacing) && eq(this.counts, o.counts) &&
            eq(this.alpha, o.alpha) && eq(this.weights, o.weights) && this.color.equals(o.color);
    }
    hash() { return hashCombine(hashString(`${this.count}:${this.spacing.join(',')}`), this.color.hash()); }

    static parse(v) {
        const r = v?.asRecord ?? null;
        if (r === null) return null;
        const count = r.get('count')?.asDouble ?? null;
        if (count === null || !Number.isFinite(count) || !(count >= 2)) return null;
        const numbers = name => {
            const list = r.get(name)?.asList ?? null;
            if (list === null) return null;
            const values = compactDoubles(list.slice(0, LoomKeyframes.maxFrames)).filter(x => Number.isFinite(x));
            return values.length === list.length ? values : null;
        };
        const spacing = numbers('spacing');
        if (spacing === null) return null;
        const counts = numbers('counts');
        if (counts === null) return null;
        const alpha = numbers('alpha');
        if (alpha === null) return null;
        if (!(spacing.length === counts.length && counts.length === alpha.length && spacing.length >= 2)) return null;
        const weights = (r.get('weights')?.asList ?? []).slice(0, 64).map(x => (x.asList ?? []).slice(0, 64).map(y => y.asDouble ?? 0));
        return new LoomKeyframeCopies(intTrunc(smin(64, count)), spacing, counts, alpha, weights, r.get('color') ?? Value.string('secondary'));
    }
}

const TRACKS = Object.freeze(['opacity', 'scale', 'rotation', 'x', 'y', 'width', 'height', 'scaleX', 'scaleY', 'shadowOpacity', 'blur', 'strokeStart', 'strokeEnd', 'lineDashPhase', 'reveal', 'lineWidth', 'startAngle', 'cornerRadius', 'maskWidth', 'maskHeight', 'maskRadius', 'maskX', 'maskY']);
const MASK_TRACKS = new Set(['maskWidth', 'maskHeight', 'maskRadius', 'maskX', 'maskY']);
const SHAPE_TRACKS = new Set(['strokeStart', 'strokeEnd', 'lineDashPhase', 'lineWidth']);
const COLOR_TRACKS = Object.freeze(['background', 'foreground']);
const LIST_TRACKS = Object.freeze(['path', 'gradientColors', 'gradientStops', 'text', 'matrix', 'maskRect']);

let KEYFRAME_OPTIONS = null;

let memo = null;

function cloneMap(m) {
    const out = new Map();
    for (const [k, v] of m) out.set(k, Array.isArray(v) ? v.slice() : v);
    return out;
}

export class LoomKeyframes {
    static get tracks() { return TRACKS; }
    static get maskTracks() { return MASK_TRACKS; }
    static get shapeTracks() { return SHAPE_TRACKS; }
    static get colorTracks() { return COLOR_TRACKS; }
    static get listTracks() { return LIST_TRACKS; }
    static get maxFrames() { return 512; }
    static get options() {
        if (KEYFRAME_OPTIONS === null) {
            const named = [...TRACKS, ...COLOR_TRACKS, ...LIST_TRACKS, 'dashPhase', 'color'];
            KEYFRAME_OPTIONS = new Set([...named, ...named.map(n => n + 'Curve'), 'maskCurve', 'params', 'events', 'fall', 'copies', 'timeline', 'times', 'duration', 'delay', 'curve', 'curves', 'repeat', 'autoreverse',
                'restart', 'since', 'phase', 'offset', 'settle', 'sampled', 'maskInvert']);
        }
        return KEYFRAME_OPTIONS;
    }

    constructor(values, times = null, duration, repeatCount = 0, autoreverse = false, delay = 0, timing = LoomTiming.named('linear'), curves = null) {
        this.values = values;
        this.colors = new Map();
        this.lists = new Map();
        this.params = new Map();
        this.events = [];
        this.restart = Value.null;
        this.since = null;
        this.globalPhase = false;
        this.offset = 0;
        this.settle = 0;
        this.times = times;
        this.duration = duration;
        this.repeatCount = repeatCount;
        this.autoreverse = autoreverse;
        this.delay = delay;
        this.timing = timing;
        this.curves = curves;
        this.trackCurves = new Map();
        this.maskContinuous = false;
        this.sampled = false;
        this.timeline = null;
        this.copies = null;
        this.maskCircular = false;
        this.maskInverted = false;
    }

    clone() {
        const k = new LoomKeyframes(cloneMap(this.values), this.times === null ? null : this.times.slice(), this.duration, this.repeatCount,
            this.autoreverse, this.delay, this.timing, this.curves === null ? null : this.curves.slice());
        k.colors = cloneMap(this.colors);
        k.lists = cloneMap(this.lists);
        k.params = cloneMap(this.params);
        k.events = this.events.map(e => e.clone());
        k.restart = this.restart;
        k.since = this.since;
        k.globalPhase = this.globalPhase;
        k.offset = this.offset;
        k.settle = this.settle;
        k.trackCurves = new Map(this.trackCurves);
        k.maskContinuous = this.maskContinuous;
        k.sampled = this.sampled;
        k.timeline = this.timeline === null ? null : this.timeline.clone();
        k.copies = this.copies === null ? null : this.copies.clone();
        k.maskCircular = this.maskCircular;
        k.maskInverted = this.maskInverted;
        return k;
    }

    equals(o) {
        return o instanceof LoomKeyframes &&
            eq(this.values, o.values) && eq(this.colors, o.colors) && eq(this.lists, o.lists) && eq(this.params, o.params) &&
            eq(this.events, o.events) && this.restart.equals(o.restart) && this.since === o.since && this.globalPhase === o.globalPhase &&
            this.offset === o.offset && this.settle === o.settle && eq(this.times, o.times) && this.duration === o.duration &&
            this.repeatCount === o.repeatCount && this.autoreverse === o.autoreverse && this.delay === o.delay &&
            eq(this.timing, o.timing) && eq(this.curves, o.curves) && eq(this.trackCurves, o.trackCurves) &&
            this.maskContinuous === o.maskContinuous && this.sampled === o.sampled && eq(this.timeline, o.timeline) &&
            eq(this.copies, o.copies) && this.maskCircular === o.maskCircular && this.maskInverted === o.maskInverted;
    }

    hash() {
        let h = hashString(`${this.duration},${this.repeatCount},${this.autoreverse},${this.delay}`);
        for (const key of [...this.values.keys()].sort()) h = hashString(key, h);
        return h;
    }

    get curve() {
        if (this.timing.$ === 'named') return this.timing._0;
        return 'bezier';
    }

    get trackCount() { return this.values.size + this.colors.size + this.lists.size + this.params.size; }

    static parse(v) {
        if (v.k !== K.record) return null;
        if (memo !== null && memo.value.equals(v)) return memo.parsed;
        const parsed = LoomKeyframes.parseRecord(v);
        memo = { value: v, parsed };
        return parsed;
    }

    static parseRecord(v) {
        const given = v.asRecord;
        if (given === null) return null;
        const r = LoomKeyframeFall.expand(given);
        const maxFrames = LoomKeyframes.maxFrames;
        const values = new Map();
        let count = 0;
        for (const track of TRACKS) {
            const list = (r.get(track) ?? (track === 'lineDashPhase' ? r.get('dashPhase') : null))?.asList ?? null;
            if (list === null) continue;
            const numbers = compactDoubles(list.slice(0, maxFrames));
            if (numbers.length >= 2) {
                values.set(track, numbers);
                if (numbers.length > count) count = numbers.length;
            }
        }
        const colors = new Map();
        for (const track of COLOR_TRACKS) {
            const list = (r.get(track) ?? (track === 'foreground' ? r.get('color') : null))?.asList ?? null;
            if (list === null) continue;
            const items = list.slice(0, maxFrames).filter(x => x.asString !== null);
            if (items.length >= 2) {
                colors.set(track, items);
                if (items.length > count) count = items.length;
            }
        }
        const lists = new Map();
        for (const track of LIST_TRACKS) {
            const list = r.get(track)?.asList ?? null;
            if (list === null) continue;
            const items = list.slice(0, maxFrames).filter(x => LoomKeyframes.isFrame(x, track));
            if (items.length >= 2) {
                lists.set(track, items);
                if (items.length > count) count = items.length;
            }
        }
        const params = new Map();
        const fields = r.get('params')?.asRecord ?? null;
        if (fields !== null) {
            for (const [name, value] of fields) {
                const numbers = compactDoubles((value.asList ?? []).slice(0, maxFrames)).filter(x => Number.isFinite(x));
                if (numbers.length >= 2) {
                    params.set(name, numbers);
                    if (numbers.length > count) count = numbers.length;
                }
            }
        }
        const events = [];
        for (const item of (r.get('events')?.asList ?? []).slice(0, maxFrames)) {
            const e = item.asRecord;
            if (e === null) continue;
            const name = e.get('name')?.asString ?? null;
            if (name === null) continue;
            events.push(new LoomKeyframeEvent(smin(1, smax(0, e.get('at')?.asDouble ?? 0)), name, e.get('args')?.asList ?? e.get('arguments')?.asList ?? []));
        }
        sortBy(events, (a, b) => a.at < b.at);
        const timeline = LoomKeyframeTimeline.parse(r.get('timeline'));
        if (!(count > 0 || events.length > 0 || timeline !== null)) return null;
        let times = null;
        const rawTimes = r.get('times')?.asList ?? null;
        if (rawTimes !== null) {
            const t = compactDoubles(rawTimes);
            if (t.length === count) times = t.map(x => smin(1, smax(0, x)));
        }
        let repeatCount = 0;
        const repeat = r.get('repeat');
        if (repeat !== null) {
            if (repeat.k === K.bool) repeatCount = repeat.v ? Infinity : 0;
            else repeatCount = Math.fround(smax(0, smin(1_000_000, repeat.asDouble ?? 0)));
        }
        let curves = null;
        const curveList = r.get('curves')?.asList ?? null;
        if (curveList !== null && curveList.length > 0) {
            curves = curveList.slice(0, LoomKeyframes.maxFrames).map(x => LoomTiming.parse(x) ?? LoomTiming.named('linear'));
        }
        const k = new LoomKeyframes(values, times, smax(0.01, smin(60, r.get('duration')?.asDouble ?? 1)), repeatCount,
            r.get('autoreverse')?.isTruthy ?? false, smax(0, r.get('delay')?.asDouble ?? 0),
            LoomTiming.parse(r.get('curve')) ?? LoomTiming.named('linear'), curves);
        k.colors = colors;
        k.lists = lists;
        k.params = params;
        k.events = events;
        const addTrackCurve = track => {
            const named = track === 'lineDashPhase' && r.get('lineDashPhaseCurve') === null ? 'dashPhaseCurve'
                : (track === 'foreground' && r.get('foregroundCurve') === null ? 'colorCurve' : track + 'Curve');
            const raw = r.get(named);
            if (raw !== null) {
                const timing = LoomTiming.parse(raw);
                if (timing !== null) k.trackCurves.set(track, timing);
            }
        };
        for (const track of values.keys()) addTrackCurve(track);
        for (const track of colors.keys()) addTrackCurve(track);
        for (const track of lists.keys()) addTrackCurve(track);
        k.restart = r.get('restart') ?? Value.null;
        k.maskContinuous = r.get('maskCurve')?.asString === 'continuous';
        k.sampled = r.get('sampled')?.isTruthy ?? false;
        k.timeline = timeline;
        k.copies = LoomKeyframeCopies.parse(r.get('copies'));
        k.maskCircular = r.get('maskCurve')?.asString === 'circular';
        k.maskInverted = r.get('maskInvert')?.isTruthy ?? false;
        const since = r.get('since')?.asDouble ?? null;
        if (since !== null && Number.isFinite(since) && since > 0) k.since = since;
        k.globalPhase = k.since === null && r.get('phase')?.asString === 'global';
        const offset = r.get('offset')?.asDouble ?? null;
        if (offset !== null && Number.isFinite(offset) && offset > 0) k.offset = smin(offset, 3600);
        const settle = r.get('settle')?.asDouble ?? null;
        if (settle !== null && Number.isFinite(settle) && settle > 0) k.settle = smin(settle, 60);
        return k;
    }

    static isFrame(v, track) {
        switch (track) {
            case 'path': case 'text': return v.asString !== null;
            case 'matrix': {
                const numbers = v.asList;
                if (numbers === null || !(numbers.length === 6 || numbers.length === 16)) return false;
                return numbers.every(x => { const d = x.asDouble; return d !== null && Number.isFinite(d); });
            }
            case 'maskRect': {
                const numbers = v.asList;
                if (numbers === null || numbers.length !== 4) return false;
                return numbers.every(x => { const d = x.asDouble; return d !== null && Number.isFinite(d); });
            }
            default: return v.asList !== null;
        }
    }
}

export class LoomTimingCurve {
    constructor(timing) {
        switch (timing.$) {
            case 'bezier': [this.x1, this.y1, this.x2, this.y2] = [timing._0, timing._1, timing._2, timing._3]; break;
            case 'named':
                [this.x1, this.y1, this.x2, this.y2] = (LoomAnimationTiming.Preset.fromRaw(timing._0) ?? LoomAnimationTiming.Preset.linear).controlPoints;
                break;
        }
    }

    clone() { const c = Object.create(LoomTimingCurve.prototype); Object.assign(c, this); return c; }

    value(progress) {
        const x = smin(1, smax(0, progress));
        if (x === 0 || x === 1 || (this.x1 === this.y1 && this.x2 === this.y2)) return x;
        return LoomAnimationTiming.bezier(this.x1, this.y1, this.x2, this.y2, x);
    }
}

export class LoomSpringCurve {
    constructor(omega, damping) {
        this.omega = Number.isFinite(omega) ? smax(0, omega) : 0;
        this.damping = Number.isFinite(damping) ? smax(0, damping) : 1;
    }

    static init$mass$stiffness$damping$settlingIn(mass, stiffness, damping, duration) {
        const ratio = damping / (2 * Math.sqrt(mass * stiffness));
        const settling = Math.log(1000 * (1 + ratio / Math.sqrt(1 - ratio * ratio))) * 2 * mass / damping;
        return new LoomSpringCurve(Math.sqrt(stiffness / mass) * settling / duration, ratio);
    }

    clone() { const c = Object.create(LoomSpringCurve.prototype); c.omega = this.omega; c.damping = this.damping; return c; }
    equals(o) { return o instanceof LoomSpringCurve && this.omega === o.omega && this.damping === o.damping; }
    hash() { return hashString(`${this.omega},${this.damping}`); }

    remaining(time) {
        if (!Number.isFinite(time)) return 0;
        const omega = this.omega, damping = this.damping;
        if (damping < 1) {
            const dampedOmega = omega * Math.sqrt(1 - damping * damping);
            if (!(dampedOmega > 0)) return 1;
            return Math.exp(-damping * omega * time) * (Math.cos(dampedOmega * time) + damping * omega / dampedOmega * Math.sin(dampedOmega * time));
        }
        return (1 + omega * time) * Math.exp(-omega * time);
    }

    impulse(time) {
        const omega = this.omega, damping = this.damping;
        if (!(damping < 1 && Number.isFinite(time))) return 0;
        const dampedOmega = omega * Math.sqrt(1 - damping * damping);
        if (!(dampedOmega > 0)) return 0;
        const peak = Math.atan(dampedOmega / (damping * omega)) / dampedOmega;
        const scale = Math.sin(dampedOmega * peak);
        if (scale === 0) return 0;
        return Math.exp(-damping * omega * (time - peak)) * Math.sin(dampedOmega * time) / scale;
    }

    settlingTime(distance, tolerance, rate = 120, limit = 2) {
        if (!(Number.isFinite(distance) && Number.isFinite(tolerance) && Number.isFinite(rate) && Number.isFinite(limit) && rate > 0 && limit > 0)) return 0;
        const d = Math.abs(distance);
        if (!(d > tolerance)) return 0;
        const step = 1 / smax(1, smin(1000, rate));
        const lim = smin(limit, 60);
        let time = lim;
        while (time > 0 && d * Math.abs(this.remaining(time)) <= tolerance) {
            time -= step;
        }
        return smin(lim, smax(0, time + step));
    }
}

export function install() {
    Object.assign(LoomAnimationTiming, curveExtension);
}
