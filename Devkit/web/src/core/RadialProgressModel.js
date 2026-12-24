import { LoomPoint } from '../geometry/LoomGeometry.js';
import { RadialProgressGlyphGeometry, RadialProgressFlowPath } from '../geometry/RadialProgressGeometry.js';
import { RadialProgressRingMotion } from '../geometry/RadialProgressRingMotion.js';
import { RadialProgressTrack, RadialProgressCurve } from '../geometry/RadialProgressTrack.js';
import { rounded, eq } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const PayloadProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) if (!eq(this[key], o[key])) return false;
        return true;
    },
    hash() {
        let s = this.$;
        for (const key of Object.keys(this)) {
            if (key === '$') continue;
            const x = this[key];
            s += '|' + (x != null && typeof x.hash === 'function' ? x.hash() : String(x));
        }
        return s;
    },
};

const flowPaths = new Map();

export class RadialProgressFlowCache {
    static path(diameter, center, radius) {
        const hashable = !Number.isNaN(diameter) && !Number.isNaN(center.y) && !Number.isNaN(radius);
        const key = `${diameter},${center.y},${radius}`;
        if (hashable) {
            const hit = flowPaths.get(key);
            if (hit !== undefined) return hit;
        }
        const made = RadialProgressFlowPath.make(diameter, center, radius);
        if (flowPaths.size >= 8) flowPaths.clear();
        flowPaths.set(hashable ? key : `${key}#${flowPaths.size}`, made);
        return made;
    }
}

const GlyphProto = Object.create(PayloadProto, {
    isFetching: { get() { return this === RadialGlyph.fetching || this === RadialGlyph.impossible; } },
});
const glyph = (fields) => Object.freeze(Object.assign(Object.create(GlyphProto), fields));

export class RadialGlyph {
    static none = glyph({ $: 'none' });
    static remote = glyph({ $: 'remote' });
    static fetching = glyph({ $: 'fetching' });
    static impossible = glyph({ $: 'impossible' });
    static play = glyph({ $: 'play' });
    static success = glyph({ $: 'success' });
    static icon(_0) { return glyph({ $: 'icon', _0 }); }

    static init$_$icon(s, icon) {
        switch (s) {
            case 'remote': case 'download': return RadialGlyph.remote;
            case 'fetching': case 'loading': case 'cancel': return RadialGlyph.fetching;
            case 'impossible': case 'impossibleFetching': return RadialGlyph.impossible;
            case 'play': return RadialGlyph.play;
            case 'success': case 'done': case 'check': return RadialGlyph.success;
            case 'icon': return icon.length === 0 ? RadialGlyph.none : RadialGlyph.icon(icon);
            default: return RadialGlyph.none;
        }
    }
}

export class RadialState {
    constructor(glyph, progress, force) {
        this.glyph = glyph;
        this.progress = progress;
        this.force = force;
    }
    static init$glyph$progress$force(glyph, progress, force) { return new RadialState(glyph, progress, force); }

    clone() { return new RadialState(this.glyph, this.progress, this.force); }
    equals(o) { return o instanceof RadialState && this.glyph.equals(o.glyph) && this.progress === o.progress && this.force === o.force; }
}

export class RadialProgressModel {
    static morphDuration = 0.3;
    static swapDuration = 0.22;
    static flowDuration = 0.4;
    static rotationSpeed = Math.PI;

    constructor() {
        this.diameter = 40;
        this.lineWidth = 2;
        this.twist = true;
        this.clockwise = true;
        this.hasCancelIcon = false;
        this.finishRingFadeOnUpdate = false;
        this.scale = 2;

        this.state = new RadialState(RadialGlyph.none, 0, false);
        this.ring = new RadialProgressRingMotion();
        this.morph = 0;
        this.morphTrack = null;
        this.swapFrom = null;
        this.swapFromMorph = null;
        this.swapTrack = null;
        this.swapScales = true;
        this.flowValue = 0;
        this.flowTrack = null;
        this.flow = null;

        this.rotating = false;
        this.rotationBegin = 0;
        this.rotationFrom = 0;
        this.rotationPhase = 0;
        this.rotationStart = null;
    }

    clone() {
        const m = Object.assign(new RadialProgressModel(), this);
        m.state = this.state.clone();
        m.ring = this.ring.clone();
        return m;
    }

    get innerRadius() { return RadialProgressGlyphGeometry.ringInnerRadius(this.diameter, this.lineWidth, this.twist); }
    get ringCenter() { return new LoomPoint(this.diameter / 2, rounded(this.diameter / 2 * this.scale, 'down') / this.scale); }
    get ringRadius() { return RadialProgressGlyphGeometry.ringPathDiameter(this.diameter, this.lineWidth, this.twist) / 2; }

    flowPath() {
        const f = this.flow;
        if (f !== null && f.diameter === this.diameter && f.radius === this.ringRadius) return f;
        const made = RadialProgressFlowCache.path(this.diameter, this.ringCenter, this.ringRadius);
        this.flow = made;
        return made;
    }

    morphValue(g) {
        if (this.hasCancelIcon) return null;
        switch (g.$) {
            case 'remote': return 0;
            case 'fetching': return 1;
            default: return null;
        }
    }

    get canFlow() { return this.diameter >= 24 && !this.hasCancelIcon && this.clockwise; }
    get isFlowing() { return this.flowTrack !== null || this.flowValue > 0; }
    get isFlowingIn() { return (this.flowTrack?.to ?? 0) >= 1; }
    get isAnimating() { return this.ring.isAnimating || this.morphTrack !== null || this.swapTrack !== null || this.flowTrack !== null; }

    sameKind(a, b) { return a.equals(b); }

    set(next, requested, time, reduceMotion) {
        const Self = RadialProgressModel;
        const previous = this.state.glyph;
        this.state = next.clone();
        this.advance(time);
        const kindChanged = !this.sameKind(previous, next.glyph);
        const animated = requested && kindChanged;
        const reduce = animated && reduceMotion;
        const restingArrow = previous.equals(RadialGlyph.remote) && this.morphTrack === null && this.swapTrack === null && this.morph === 0 && this.ring.alpha === 0;
        if (animated && !reduce && this.canFlow && next.glyph.equals(RadialGlyph.fetching) && (this.isFlowing || restingArrow)) {
            const remaining = 1 - this.flowValue;
            const path = this.flowPath();
            const endSlope = Self.rotationSpeed * path.radius * Self.flowDuration / smax(1, path.entryDistance);
            const curve = this.flowValue === 0 ? RadialProgressCurve.hermite(1.2, smin(2, endSlope)) : RadialProgressCurve.easeOut;
            this.flowTrack = new RadialProgressTrack(this.flowValue, 1, time, 0, Self.flowDuration * smax(0.35, remaining), curve);
        } else if (animated && !reduce && this.isFlowing && next.glyph.equals(RadialGlyph.remote)) {
            this.flowTrack = new RadialProgressTrack(this.flowValue, 0, time, 0, Self.flowDuration * smax(0.35, this.flowValue), RadialProgressCurve.easeOut);
        } else if (kindChanged) {
            this.flowTrack = null;
            this.flowValue = 0;
        }
        const to = animated && !reduce && this.swapTrack === null && this.morphValue(previous) !== null ? this.morphValue(next.glyph) : null;
        if (to !== null) {
            this.morphTrack = new RadialProgressTrack(this.morph, to, time, 0, Self.morphDuration * smax(0.35, Math.abs(to - this.morph)), RadialProgressCurve.easeOut);
        } else if (animated) {
            this.swapFromMorph = this.morphValue(previous) !== null && this.swapTrack === null ? this.morph : null;
            this.morphTrack = null;
            this.morph = this.morphValue(next.glyph) ?? (next.glyph.isFetching ? 1 : 0);
            this.swapFrom = previous;
            this.swapScales = !reduce;
            this.swapTrack = new RadialProgressTrack(0, 1, time, 0, Self.swapDuration, RadialProgressCurve.easeOut);
        } else if (kindChanged) {
            this.morphTrack = null;
            this.swapFrom = null;
            this.swapFromMorph = null;
            this.swapTrack = null;
            this.morph = this.morphValue(next.glyph) ?? (next.glyph.isFetching ? 1 : 0);
        }
        if (next.glyph.isFetching) {
            const target = this.twist ? smax(next.progress, 0.05) : next.progress;
            if (next.glyph.equals(RadialGlyph.fetching) && this.isFlowingIn) {
                this.ring.targetProgress = target;
            } else {
                this.ring.setFetching(target, next.force, !previous.isFetching, this.clockwise, animated, !this.finishRingFadeOnUpdate, time);
                this.rotate(true, time);
            }
        } else if (this.ring.setIdle(next.glyph.equals(RadialGlyph.remote), animated, time)) {
            this.rotate(false, time);
        }
    }

    rotate(on, time, explicit = false) {
        if (on) {
            if (this.rotationStart === null) this.rotationStart = time;
        } else {
            this.rotationStart = null;
            this.rotationPhase = 0;
        }
        if (on && this.twist) {
            if (this.rotating) return;
            this.rotating = true;
            this.rotationBegin = time;
            this.rotationFrom = this.rotationPhase;
        } else if (!on) {
            this.rotating = false;
        }
    }

    completeFlow(time) {
        const path = this.flowPath();
        this.flowValue = 0;
        this.ring.completeFlow(path.handoffProgress, time);
        this.rotate(false, time);
        this.rotationPhase = path.entryAngle + Math.PI / 2;
        this.rotate(true, time);
    }

    advance(time) {
        const flow = this.flowTrack;
        if (flow !== null) {
            this.flowValue = flow.value(time);
            if (flow.isFinished(time)) {
                this.flowTrack = null;
                if (flow.to >= 1 && this.state.glyph.equals(RadialGlyph.fetching)) {
                    this.completeFlow(flow.end);
                } else {
                    this.flowValue = 0;
                }
            }
        }
        const end = this.ring.advance(time);
        if (end !== null) this.rotate(false, end);
        const morph = this.morphTrack;
        if (morph !== null) {
            this.morph = morph.value(time);
            if (morph.isFinished(time)) this.morphTrack = null;
        }
        const swap = this.swapTrack;
        if (swap !== null && swap.isFinished(time)) {
            this.swapTrack = null;
            this.swapFrom = null;
            this.swapFromMorph = null;
        }
    }

    get horizon() {
        const ends = [this.ring.progressTrack?.end, this.ring.alphaTrack?.end, this.morphTrack?.end, this.swapTrack?.end,
            this.flowTrack === null ? null : this.flowTrack.end + 0.3].filter(x => x != null);
        if (ends.length === 0) return 0;
        let result = ends[0];
        for (const e of ends.slice(1)) if (result < e) result = e;
        return result;
    }

    frame(time) {
        const model = this.clone();
        model.advance(time);
        return new RadialFrame(model, time);
    }

    frames(time) {
        const ends = [this.flowTrack?.end, this.ring.progressTrack?.end, this.ring.alphaTrack?.end, this.morphTrack?.end, this.swapTrack?.end, this.horizon]
            .filter(x => x != null && x > time);
        const model = this.clone();
        const result = [new RadialFrame(model, time)];
        for (const end of [...new Set(ends)].sort((a, b) => a - b)) {
            model.advance(end);
            result.push(new RadialFrame(model, end));
        }
        return result;
    }
}

export class RadialSpin {
    static get turn() { return 2 * Math.PI / RadialProgressModel.rotationSpeed; }

    constructor(begin, from, duration) {
        this.begin = begin;
        this.from = from;
        this.duration = duration;
    }

    static init$_(frames) {
        let last = -1;
        for (let i = frames.length - 1; i >= 0; i--) if (frames[i].rotating) { last = i; break; }
        if (last < 0) return null;
        const begin = frames[last].rotationBegin;
        return new RadialSpin(begin, frames[last].rotationFrom,
            last + 1 < frames.length ? smax(0, frames[last + 1].time - begin) : Infinity);
    }

    clone() { return new RadialSpin(this.begin, this.from, this.duration); }
    equals(o) { return o instanceof RadialSpin && this.begin === o.begin && this.from === o.from && this.duration === o.duration; }

    angle(time) {
        const elapsed = time - this.begin;
        if (!(elapsed >= 0 && elapsed < this.duration)) return 0;
        const turn = RadialSpin.turn;
        return this.from + (elapsed % turn) / turn * 2 * Math.PI;
    }
}

const change = (fields) => Object.freeze(Object.assign(Object.create(PayloadProto), fields));

class SpinChange {
    static keep = change({ $: 'keep' });
    static stop = change({ $: 'stop' });
    static turn(_0) { return change({ $: 'turn', _0 }); }
}

export class RadialSpinState {
    static Change = SpinChange;

    constructor() { this.shown = null; }

    clone() { const s = new RadialSpinState(); s.shown = this.shown; return s; }

    change(next, isTurning) {
        if (!(!eq(next, this.shown) || (next !== null && !isTurning))) return SpinChange.keep;
        this.shown = next;
        return next !== null ? SpinChange.turn(next) : SpinChange.stop;
    }
}

const picture = (fields) => Object.freeze(Object.assign(Object.create(PayloadProto), fields));

export class RadialRingPicture {
    static arc(_0, opacity) { return picture({ $: 'arc', _0, opacity }); }
    static cut(_0) { return picture({ $: 'cut', _0 }); }
    static uncut = picture({ $: 'uncut' });
    static unchanged = picture({ $: 'unchanged' });

    static init$_$cutout$masked$resting(ring, cutout, masked, resting) {
        if (!cutout) {
            const fades = ring.alpha > 0 && ring.alpha < 1;
            return fades ? RadialRingPicture.arc(new RadialRingKey(1, ring.progress), ring.alpha) : RadialRingPicture.arc(ring, 1);
        } else if (ring.alpha > 0 || (masked && !resting)) {
            return RadialRingPicture.cut(ring);
        }
        return resting ? RadialRingPicture.uncut : RadialRingPicture.unchanged;
    }
}

const content = (fields) => Object.freeze(Object.assign(Object.create(PayloadProto), fields));

class Content {
    static glyph(_0) { return content({ $: 'glyph', _0 }); }
    static morph(_0, stem) { return content({ $: 'morph', _0, stem }); }
}

export class RadialFrame {
    static Content = Content;

    constructor(m, time) {
        this.alpha = 1;
        this.scale = 1;
        this.old = null;
        this.oldAlpha = 0;
        this.oldScale = 1;
        this.flow = null;
        this.time = time;
        this.ringAlpha = m.ring.alpha;
        this.progress = m.ring.displayedProgress;
        this.rotating = m.rotating;
        this.rotationBegin = m.rotationBegin;
        this.rotationFrom = m.rotationFrom;
        const from = m.swapFrom, a = m.swapTrack;
        if (from !== null && a !== null) {
            const t = a.value(time);
            this.old = m.swapFromMorph !== null ? Content.morph(m.swapFromMorph, true) : Content.glyph(from);
            this.oldAlpha = 1 - t;
            this.oldScale = m.swapScales ? 1 - 0.4 * t : 1;
            this.content = Content.glyph(m.state.glyph);
            this.alpha = t;
            this.scale = m.swapScales ? 0.6 + 0.4 * t : 1;
        } else if (m.isFlowing) {
            this.content = Content.morph(m.morph, false);
            this.flow = m.flowValue;
        } else if (m.morphTrack !== null) {
            this.content = Content.morph(m.morph, true);
        } else {
            this.content = Content.glyph(m.state.glyph);
        }
    }

    clone() { return Object.assign(Object.create(RadialFrame.prototype), this); }

    get body() {
        const o = this.old;
        if (o !== null) {
            if (this.alpha <= 0.001) return new RadialBodyKey(o, this.oldAlpha, this.oldScale, null, 0, 1, null).resting;
            if (this.oldAlpha <= 0.001) return new RadialBodyKey(this.content, this.alpha, this.scale, null, 0, 1, null).resting;
        }
        return new RadialBodyKey(this.content, this.alpha, this.scale, this.old, this.oldAlpha, this.oldScale, this.flow);
    }

    get ring() {
        const shows = this.ringAlpha > 0.001;
        return new RadialRingKey(shows ? smin(1, this.ringAlpha) : 0, shows ? this.progress : 0);
    }
}

export class RadialBodyKey {
    constructor(content, alpha, scale, old, oldAlpha, oldScale, flow) {
        this.content = content;
        this.alpha = alpha;
        this.scale = scale;
        this.old = old;
        this.oldAlpha = oldAlpha;
        this.oldScale = oldScale;
        this.flow = flow;
    }

    clone() { return new RadialBodyKey(this.content, this.alpha, this.scale, this.old, this.oldAlpha, this.oldScale, this.flow); }
    equals(o) {
        return o instanceof RadialBodyKey && this.content.equals(o.content) && this.alpha === o.alpha && this.scale === o.scale
            && eq(this.old, o.old) && this.oldAlpha === o.oldAlpha && this.oldScale === o.oldScale && this.flow === o.flow;
    }
    hash() { return `${this.content.hash()}|${this.alpha}|${this.scale}|${this.old?.hash() ?? 'nil'}|${this.oldAlpha}|${this.oldScale}|${this.flow ?? 'nil'}`; }

    get resting() {
        if (!(this.alpha < 1 || this.scale !== 1)) return new RadialBodyKey(this.content, 1, 1, null, 0, 1, null);
        return new RadialBodyKey(Content.glyph(RadialGlyph.none), 0, 1, this.content, this.alpha, this.scale, null);
    }
}

export class RadialRingKey {
    constructor(alpha, progress) {
        this.alpha = alpha;
        this.progress = progress;
    }

    clone() { return new RadialRingKey(this.alpha, this.progress); }
    equals(o) { return o instanceof RadialRingKey && this.alpha === o.alpha && this.progress === o.progress; }
    hash() { return `${this.alpha},${this.progress}`; }
}
