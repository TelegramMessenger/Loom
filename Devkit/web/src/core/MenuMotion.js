import { CGPoint, CGRect } from './geometry.js';
import { eq } from './swift.js';
import { LoomTimingCurve, LoomTiming } from './Motion.js';
import { K } from './Value.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomMenuMotion {
    constructor(show, hide, reveal = null) {
        this.show = show === null ? null : smax(0, show);
        this.hide = hide === null ? null : smax(0, hide);
        this.reveal = new LoomMenuReveal(reveal);
    }

    clone() { return Object.assign(Object.create(LoomMenuMotion.prototype), this); }
    equals(o) { return o instanceof LoomMenuMotion && this.show === o.show && this.hide === o.hide && this.reveal.equals(o.reveal); }
}

export class LoomMenuBubbleSpring {
    constructor(omega, damping) {
        this.omega = omega;
        this.damping = damping;
    }

    static #open = null;
    static get open() { return LoomMenuBubbleSpring.#open ??= new LoomMenuBubbleSpring(24.5, 0.84); }

    remaining(time) {
        const omega = this.omega, damping = this.damping;
        if (damping < 1) {
            const dampedOmega = omega * Math.sqrt(1 - damping * damping);
            return Math.exp(-damping * omega * time) * (Math.cos(dampedOmega * time) + damping * omega / dampedOmega * Math.sin(dampedOmega * time));
        }
        return (1 + omega * time) * Math.exp(-omega * time);
    }

    get settlingTime() {
        const step = 1.0 / 120.0;
        const maximum = 0.7;
        let time = maximum;
        while (time > 0 && Math.abs(this.remaining(time)) <= 0.002) {
            time -= step;
        }
        return smin(maximum, smax(0.2, time + step));
    }
}

class Frame {
    constructor(fraction, scale, opacity, radius) {
        this.fraction = fraction;
        this.scale = scale;
        this.opacity = opacity;
        this.radius = radius;
    }
    clone() { return new Frame(this.fraction, this.scale, this.opacity, this.radius); }
    equals(o) { return o instanceof Frame && this.fraction === o.fraction && this.scale === o.scale && this.opacity === o.opacity && this.radius === o.radius; }
}

export class LoomMenuBubble {
    static Frame = Frame;

    static appearScale = 0.42;
    static fadeDuration = 0.2;

    static #fade = null;
    static get fade() { return LoomMenuBubble.#fade ??= new LoomTimingCurve(LoomTiming.named('default')); }

    constructor(fromScale, restingRadius, size) {
        const pillRadius = LoomMenuBubble.pillRadius(restingRadius, size);
        const openness = LoomMenuBubble.openness;
        this.morphsCorner = pillRadius > restingRadius;
        this.frames = openness.map((open, index) =>
            LoomMenuBubble.frame$_$fraction$fromScale$pillRadius$restingRadius(open, index / (openness.length - 1), fromScale, pillRadius, restingRadius));
    }

    static pillRadius(restingRadius, size) {
        return smax(restingRadius, Math.floor(smin(size.width, size.height) / 2));
    }

    static frame$_$fraction$fromScale$pillRadius$restingRadius(open, fraction, fromScale, pillRadius, restingRadius) {
        return new Frame(fraction, fromScale + (1 - fromScale) * open,
            LoomMenuBubble.opacity(open), pillRadius + (restingRadius - pillRadius) * open);
    }

    static frame$at$fromScale$restingRadius$size(time, fromScale = LoomMenuBubble.appearScale, restingRadius, size) {
        const duration = LoomMenuBubble.duration;
        const openness = LoomMenuBubble.openness;
        if (!(time < duration)) return null;
        const fraction = smax(0, time / duration), place = fraction * (openness.length - 1), index = smin(Math.trunc(place), openness.length - 2);
        const open = openness[index] + (openness[index + 1] - openness[index]) * (place - index);
        return LoomMenuBubble.frame$_$fraction$fromScale$pillRadius$restingRadius(open, fraction, fromScale, LoomMenuBubble.pillRadius(restingRadius, size), restingRadius);
    }

    static fadeOpacity(time) {
        return time < LoomMenuBubble.fadeDuration ? 1 - LoomMenuBubble.fade.value(time / LoomMenuBubble.fadeDuration) : null;
    }

    static #duration = null;
    static get duration() { return LoomMenuBubble.#duration ??= LoomMenuBubbleSpring.open.settlingTime; }

    static #openness = null;
    static get openness() {
        if (LoomMenuBubble.#openness === null) {
            const spring = LoomMenuBubbleSpring.open;
            const duration = LoomMenuBubble.duration;
            const count = Math.max(2, Math.trunc(Math.ceil(duration * 120)) + 1);
            const out = [];
            for (let index = 0; index < count; index++) {
                out.push(index === count - 1 ? 1 : 1 - spring.remaining(index / (count - 1) * duration));
            }
            LoomMenuBubble.#openness = out;
        }
        return LoomMenuBubble.#openness;
    }

    static opacity(openness) {
        const t = smax(0, smin(1, openness / 0.35));
        return t * t * (3 - 2 * t);
    }
}

class Plan {
    constructor(fractions, rects, opacities, fade) {
        this.fractions = fractions;
        this.rects = rects;
        this.opacities = opacities;
        this.fade = fade;
    }
}

export class LoomMenuReveal {
    static Plan = Plan;

    constructor(reveal) {
        this.samples = [];
        this.band = 0;
        const plan = reveal != null && reveal.k === K.record ? reveal.v : null;
        if (plan === null) return;
        const framesValue = plan.get('frames');
        const frames = framesValue !== null && framesValue.k === K.list ? framesValue.v : null;
        if (frames === null || !(frames.length >= 2 && frames.length <= 120)) return;
        const bandValue = plan.get('band');
        const height = bandValue === null ? null : bandValue.asFiniteDouble;
        if (height === null || !(height >= 0 && height <= 1)) return;
        const values = [];
        for (const frame of frames) {
            if (frame.k !== K.list || frame.v.length !== 4) continue;
            const numbers = [];
            for (const v of frame.v) { const d = v.asFiniteDouble; if (d !== null) numbers.push(d); }
            if (!(numbers.length === 4 && numbers.every(x => x >= 0 && x <= 1))) continue;
            values.push(numbers);
        }
        if (values.length === frames.length && eq(values[values.length - 1], [1, 1, 1, 1])) {
            this.samples = values;
            this.band = height;
        }
    }

    clone() { return Object.assign(Object.create(LoomMenuReveal.prototype), this); }
    equals(o) { return o instanceof LoomMenuReveal && this.band === o.band && eq(this.samples, o.samples); }

    plan(anchor, shape, duration) {
        if (!(duration > 0 && shape.width > 0 && shape.height > 0)) return null;
        const leading = anchor.x <= shape.midX;
        const upper = anchor.y <= shape.midY;
        const count = this.frameCount(duration);
        const frames = [];
        for (let i = 0; i < count; i++) frames.push(this.frame(i, count, shape, leading, upper));
        const fades = [];
        if (this.band > 0) for (let i = 0; i < count; i++) fades.push(this.fade(i, upper));
        return new Plan(frames.map(f => f.fraction), frames.map(f => f.rect), frames.map(f => f.opacity),
            fades.length === 0 ? null : { starts: fades.map(f => f.start), ends: fades.map(f => f.end) });
    }

    frameCount(duration) {
        return this.samples.length === 0 ? Math.max(2, Math.trunc(Math.ceil(duration * 120)) + 1) : this.samples.length;
    }

    frame(index, count, shape, leading, upper) {
        const fraction = index / (count - 1);
        const sample = this.samples.length === 0 ? null : this.samples[index];
        const width = shape.width * (sample?.[0] ?? (0.5 + 0.5 * LoomMenuReveal.unfold(fraction, 0.6)));
        const height = shape.height * (sample?.[1] ?? (0.3 + 0.7 * LoomMenuReveal.unfold(fraction, 0.9)));
        const rect = new CGRect(leading ? shape.minX : shape.maxX - width, upper ? shape.minY : shape.maxY - height, width, height);
        return { fraction, rect, opacity: sample?.[2] ?? LoomMenuReveal.unfold(fraction, 0.3) };
    }

    fade(index, upper) {
        const position = this.samples[index][3];
        const start = upper ? position : 1 - position;
        return { start: new CGPoint(0.5, start), end: new CGPoint(0.5, upper ? start + this.band : start - this.band) };
    }

    static unfold(fraction, share) {
        if (!(fraction < share)) return 1;
        const t = fraction / share - 1;
        return Math.sqrt(1 - t * t);
    }
}
