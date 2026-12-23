import { eq } from './swift.js';
import { CGPoint, CGSize } from './geometry.js';
import { LoomKeyframes, LoomTiming } from './Motion.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { LoomTransform } from '../geometry/LoomGeometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const PayloadProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) if (!eq(this[key], o[key])) return false;
        return true;
    },
};
function payload(fields) { return Object.freeze(Object.assign(Object.create(PayloadProto), fields)); }

export const LoomHostedSurface = Object.freeze({
    plain: payload({ $: 'plain' }),
    shape: payload({ $: 'shape' }),
    gradient(stops) { return payload({ $: 'gradient', stops }); },
});

const Samples = Object.freeze({
    numbers(_0) { return payload({ $: 'numbers', _0 }); },
    points(_0) { return payload({ $: 'points', _0 }); },
    sizes(_0) { return payload({ $: 'sizes', _0 }); },
    transforms(_0) { return payload({ $: 'transforms', _0 }); },
    colors(_0) { return payload({ $: 'colors', _0 }); },
    stops(_0) { return payload({ $: 'stops', _0 }); },
});

class Channel {
    constructor(track, keyPath, samples, additive) {
        this.track = track;
        this.keyPath = keyPath;
        this.samples = samples;
        this.additive = additive;
    }
    equals(o) {
        return o instanceof Channel && this.track === o.track && this.keyPath === o.keyPath && this.samples.equals(o.samples) && this.additive === o.additive;
    }
}

class Stroke {
    constructor(path, box, lineWidth) {
        this.path = path;
        this.box = box;
        this.lineWidth = lineWidth;
    }
    equals(o) { return o instanceof Stroke && this.path === o.path && this.box === o.box && this.lineWidth === o.lineWidth; }

    scale(width) { return width / smax(1, this.box ?? width); }
}

class Fill {
    constructor(name) { this.name = name; Object.freeze(this); }
    static removed = new Fill('removed');
    static backwards = new Fill('backwards');
    static forwards = new Fill('forwards');
    static both = new Fill('both');
}

const TRACKS = Object.freeze(['x', 'y', 'width', 'height', 'cornerRadius', 'opacity', 'strokeEnd']);
const GEOMETRY = new Set(['x', 'y', 'width', 'height']);

function zip(a, b, f) {
    const n = Math.min(a.length, b.length);
    const out = new Array(n);
    for (let i = 0; i < n; i++) out[i] = f(a[i], b[i]);
    return out;
}

export class LoomHostedKeyframePlan {
    constructor(frames, channels, stroke, timeline, keeps, absolute) {
        this.frames = frames;
        this.channels = channels;
        this.stroke = stroke;
        this.timeline = timeline;
        this.keeps = keeps;
        this.absolute = absolute;
    }

    static get Samples() { return Samples; }
    static get Channel() { return Channel; }
    static get Stroke() { return Stroke; }
    static get Fill() { return Fill; }
    static get tracks() { return TRACKS; }

    static init$_$on$colored(value, surface, colored) {
        const record = value.asRecord;
        if (record === null) return null;
        const requested = record.get('duration')?.asDouble ?? null;
        if (requested === null || !(requested > 0)) return null;
        const frames = LoomKeyframes.parse(value);
        if (frames == null) return null;
        const absolute = record.get('absolute')?.isTruthy === true;
        const channels = LoomHostedKeyframePlan.placement(frames, absolute).concat(LoomHostedKeyframePlan.values(frames, absolute),
            LoomHostedKeyframePlan.paint(frames, surface, colored));
        if (channels.length === 0) return null;
        const keeps = record.get('keep')?.isTruthy === true;
        const timeline = LoomTiming.parse(record.get('timelineCurve'));
        let stroke = null;
        const spec = record.get('strokeMask')?.asRecord ?? null;
        const path = spec?.get('path')?.asString ?? null;
        if (spec !== null && path !== null) {
            stroke = new Stroke(path, spec.get('box')?.asDouble ?? null, spec.get('lineWidth')?.asDouble ?? 1);
        }
        return new LoomHostedKeyframePlan(frames, channels, stroke, timeline, keeps, absolute);
    }

    static placement(frames, absolute) {
        const channels = [];
        if (absolute) {
            const x = frames.values.get('x'), y = frames.values.get('y');
            if (x != null && y != null && x.length === y.length) {
                channels.push(new Channel('position', 'position', Samples.points(zip(x, y, (a, b) => new CGPoint(a, b))), false));
            }
            const width = frames.values.get('width'), height = frames.values.get('height');
            if (width != null && height != null && width.length === height.length) {
                const sizes = zip(width, height, (a, b) => new CGSize(smax(0, a), smax(0, b)));
                channels.push(new Channel('bounds', 'bounds', Samples.sizes(sizes), false));
            }
        }
        let transforms = null;
        const matrix = frames.lists.get('matrix');
        if (matrix != null) {
            transforms = [];
            for (const v of matrix) {
                const t = LoomTransform3D.init$loom(v);
                if (t !== null) transforms.push(t);
            }
        } else {
            const scale = frames.values.get('scale');
            if (scale != null) transforms = scale.map(s => LoomTransform3D.init$affine(new LoomTransform(s, 0, 0, s, 0, 0)));
        }
        if (transforms !== null) channels.push(new Channel('transform', 'transform', Samples.transforms(transforms), false));
        return channels;
    }

    static values(frames, absolute) {
        const out = [];
        for (const track of TRACKS) {
            if (absolute && GEOMETRY.has(track)) continue;
            const numbers = frames.values.get(track);
            if (numbers == null) continue;
            switch (track) {
                case 'x':
                    out.push(new Channel(track, 'position', Samples.points(numbers.map(n => new CGPoint(n, 0))), true));
                    break;
                case 'y':
                    out.push(new Channel(track, 'position', Samples.points(numbers.map(n => new CGPoint(0, n))), true));
                    break;
                case 'width': case 'height':
                    out.push(new Channel(track, 'bounds.size.' + track, Samples.numbers(numbers), false));
                    break;
                case 'strokeEnd':
                    out.push(new Channel(track, track, Samples.numbers(numbers.map(n => smin(1, smax(0, n)))), false));
                    break;
                default:
                    out.push(new Channel(track, track, Samples.numbers(numbers), false));
            }
        }
        return out;
    }

    static paint(frames, surface, colored) {
        const channels = [];
        const progress = frames.params.get('color');
        if (colored && progress != null) {
            channels.push(new Channel('color', surface.$ === 'shape' ? 'fillColor' : 'backgroundColor', Samples.colors(progress), false));
        }
        if (surface.$ !== 'gradient') return channels;
        const count = surface.stops;
        const x = frames.params.get('endX'), y = frames.params.get('endY');
        if (x != null && y != null && x.length === y.length) {
            channels.push(new Channel('endPoint', 'endPoint', Samples.points(zip(x, y, (a, b) => new CGPoint(a, b))), false));
        }
        const lists = frames.lists.get('gradientStops');
        if (lists != null && count != null && count > 0) {
            const stops = lists.map(l => {
                const out = [];
                for (const item of l.asList ?? []) {
                    const d = item.asDouble;
                    if (d !== null) out.push(smin(1, smax(0, d)));
                }
                return out;
            });
            if (stops.every(s => s.length === count)) {
                channels.push(new Channel('gradientStops', 'locations', Samples.stops(stops), false));
            }
        }
        return channels;
    }

    samples(track) {
        return this.channels.find(c => c.track === track)?.samples ?? null;
    }

    times(count) {
        const times = this.frames.times;
        return times != null && times.length === count ? times : null;
    }

    name(channel, key) {
        return !this.absolute && this.channels.length === 1 ? key : key + '.' + channel.track;
    }

    get startsLater() { return this.frames.delay > 0 || this.frames.since != null; }

    get fill() {
        if (this.keeps) return this.startsLater ? Fill.both : Fill.forwards;
        return this.startsLater ? Fill.backwards : Fill.removed;
    }

    get strokeMaskLifetime() {
        const strokeEnd = this.frames.values.get('strokeEnd');
        if (this.keeps && strokeEnd != null && strokeEnd.length > 0 && strokeEnd[strokeEnd.length - 1] < 1) return null;
        return this.frames.delay + this.frames.duration + 0.05;
    }
}

class Playback {
    constructor(duration, repeats, since, offset) {
        this.duration = duration;
        this.repeats = repeats;
        this.since = since;
        this.offset = offset;
    }
    equals(o) {
        return o instanceof Playback && this.duration === o.duration && this.repeats === o.repeats && this.since === o.since && this.offset === o.offset;
    }
}

export class LoomHostedPictures {
    constructor(shown, playback) {
        this.shown = shown;
        this.playback = playback;
    }

    static get Playback() { return Playback; }

    equals(o) { return o instanceof LoomHostedPictures && this.shown === o.shown && eq(this.playback, o.playback); }

    static init$_$count(spec, count) {
        if (!(count > 0)) return null;
        const shown = smin(count - 1, smax(0, spec.get('frame')?.asInt ?? 0));
        const duration = spec.get('duration')?.asDouble ?? null;
        if (!(count > 1) || duration === null || !Number.isFinite(duration) || !(duration > 0)) return new LoomHostedPictures(shown, null);
        const moment = name => {
            const d = spec.get(name)?.asDouble ?? null;
            return d !== null && Number.isFinite(d) ? d : null;
        };
        return new LoomHostedPictures(shown, new Playback(duration, spec.get('repeat')?.isTruthy === true, moment('since'), moment('offset')));
    }
}

export class LoomHostedFade {
    constructor(duration, timing) {
        this.duration = duration;
        this.timing = timing;
    }

    equals(o) { return o instanceof LoomHostedFade && this.duration === o.duration && eq(this.timing, o.timing); }

    static init$_(spec) {
        if (spec.get('transition')?.asString !== 'fade') return null;
        const duration = spec.get('duration')?.asDouble ?? null;
        if (duration === null || !(duration > 0)) return null;
        return new LoomHostedFade(smin(duration, 60), LoomTiming.parse(spec.get('curve')));
    }
}
