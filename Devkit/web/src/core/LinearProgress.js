import { Value } from './Value.js';
import { LoomFieldSite } from './Record.js';
import { Insets } from './Style.js';
import { CGPoint, CGRect } from './geometry.js';
import { Range, intExactly, eq } from './swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Align {
    constructor(name) { this.name = name; Object.freeze(this); }
    static bottom = new Align('bottom');
    static center = new Align('center');
    static top = new Align('top');
}

class Playback {
    constructor(duration, begin, offset, speed, seek) {
        this.duration = duration;
        this.begin = begin;
        this.offset = offset;
        this.speed = speed;
        this.seek = seek;
    }
    clone() { return new Playback(this.duration, this.begin, this.offset, this.speed, this.seek); }
    equals(o) {
        return o instanceof Playback && this.duration === o.duration && this.begin === o.begin && this.offset === o.offset
            && this.speed === o.speed && this.seek === o.seek;
    }
}

let durationField = null, beginField = null, offsetField = null, speedField = null, seekField = null;

export class LoomLinearOptions {
    constructor(v) {
        this.align = Align.bottom;
        this.round = false;
        this.radius = null;
        this.minimum = false;
        this.fetching = 0;
        this.fetchingColor = Value.null;
        this.ranges = [];
        this.preview = null;
        this.previewColor = Value.null;
        this.scrubber = '';
        this.live = true;
        this.scrubUsesControlWidth = false;
        const r = v == null ? null : v.asRecord;
        if (r === null) return;
        for (const [k, value] of r) {
            switch (k) {
                case 'align':
                    switch (value.text) {
                        case 'center': this.align = Align.center; break;
                        case 'top': this.align = Align.top; break;
                        default: this.align = Align.bottom;
                    }
                    break;
                case 'round': this.round = value.isTruthy; break;
                case 'radius': this.radius = value.asDouble; break;
                case 'minimum': this.minimum = value.isTruthy; break;
                case 'fetching': this.fetching = value.asDouble ?? 0; break;
                case 'fetchingColor': this.fetchingColor = value; break;
                case 'preview': this.preview = value.asDouble; break;
                case 'previewColor': this.previewColor = value; break;
                case 'scrubber': this.scrubber = value.text; break;
                case 'live': this.live = value.isTruthy; break;
                case 'scrubUsesControlWidth': this.scrubUsesControlWidth = value.isTruthy; break;
                case 'ranges': {
                    const ranges = [];
                    for (const item of value.asList ?? []) {
                        const pair = item.asList;
                        if (pair === null || pair.length !== 2) continue;
                        const a = pair[0].asDouble, b = pair[1].asDouble;
                        if (a === null || b === null || !(a <= b)) continue;
                        ranges.push(new Range(a, b));
                    }
                    this.ranges = ranges;
                    break;
                }
                default: break;
            }
        }
    }

    static get Align() { return Align; }
    static get Playback() { return Playback; }

    clone() {
        const c = Object.assign(Object.create(LoomLinearOptions.prototype), this);
        c.ranges = this.ranges.slice();
        return c;
    }

    equals(o) {
        return o instanceof LoomLinearOptions && this.align === o.align && this.round === o.round && this.radius === o.radius
            && this.minimum === o.minimum && this.fetching === o.fetching && this.fetchingColor.equals(o.fetchingColor)
            && eq(this.ranges, o.ranges) && this.preview === o.preview && this.previewColor.equals(o.previewColor)
            && this.scrubber === o.scrubber && this.live === o.live && this.scrubUsesControlWidth === o.scrubUsesControlWidth;
    }

    static playback(v) {
        const p = v.asRecord;
        if (p === null) return null;
        durationField ??= LoomFieldSite.make('duration');
        beginField ??= LoomFieldSite.make('begin');
        offsetField ??= LoomFieldSite.make('offset');
        speedField ??= LoomFieldSite.make('speed');
        seekField ??= LoomFieldSite.make('seek');
        const duration = durationField.read(p).asDouble;
        if (duration === null) return null;
        const seek = seekField.read(p).asDouble;
        return new Playback(duration, beginField.read(p).asDouble, offsetField.read(p).asDouble ?? 0, Math.fround(speedField.read(p).asDouble ?? 1),
            seek === null ? null : intExactly(Math.trunc(seek) + 0));
    }
}

export class LoomLinearGeometry {
    constructor() {
        this.options = new LoomLinearOptions(Value.null);
        this.height = 4;
        this.insets = new Insets();
    }

    clone() {
        const c = new LoomLinearGeometry();
        c.options = this.options.clone();
        c.height = this.height;
        c.insets = this.insets.clone();
        return c;
    }

    static floor(v, scale) {
        const s = smax(1, scale);
        return Math.floor(v * s) / s;
    }

    static unit(v) { return smin(smax(Number.isNaN(v) ? 0 : v, 0), 1); }

    get radius() { return this.options.round ? this.height / 2 : 0; }
    get progressRadius() { return this.options.radius ?? this.radius; }

    container(bounds, scale) {
        const insets = this.insets, height = this.height;
        const w = bounds.width - insets.leading - insets.trailing;
        switch (this.options.align) {
            case Align.bottom: return new CGRect(insets.leading, bounds.height - height, w, height);
            case Align.top: return new CGRect(insets.leading, 0, w, height);
            default: return new CGRect(insets.leading, LoomLinearGeometry.floor((bounds.height - height) / 2, scale), w, height);
        }
    }

    fraction(x, bounds, scale) {
        const c = this.container(bounds, scale);
        if (!(c.width > 0)) return 0;
        return smin(smax(smax(x - c.minX, 0) / c.width, 0), 1);
    }

    scrubFraction(x, bounds, scale) {
        if (!this.options.scrubUsesControlWidth) return Math.fround(this.fraction(x, bounds, scale));
        if (!(bounds.width > 0)) return 0;
        return smin(smax((x - bounds.minX) / bounds.width, 0), 1);
    }

    progress(value, container, scale) {
        return new CGRect(0, 0, LoomLinearGeometry.floor(smax(container.width * value, this.options.minimum ? this.height : 0), scale), this.height);
    }

    fetching(container, scale) {
        return new CGRect(0, 0, smax(0, LoomLinearGeometry.floor(container.width * this.options.fetching, scale)), smax(0, this.height));
    }

    visibleRanges(value) {
        const ranges = this.options.ranges;
        let count = 0;
        for (const r of ranges) if (r.contains(value)) count += 1;
        return count === ranges.length ? ranges : ranges.filter(r => r.contains(value));
    }

    frame(range, container, scale) {
        return new CGRect(range.lowerBound * container.width, LoomLinearGeometry.floor((container.height - this.height) / 2, scale),
            (range.upperBound - range.lowerBound) * container.width, this.height);
    }

    preview(value, container, scale) {
        const preview = this.options.preview;
        if (preview == null) return null;
        const p = LoomLinearGeometry.unit(preview);
        return { frame: new CGRect(0, 0, LoomLinearGeometry.floor(container.width * p, scale), this.height), hidden: p <= LoomLinearGeometry.unit(value) };
    }

    scrubber(size, progressWidth, container, bounds, scale) {
        const x = smax(0, smin(container.minX + progressWidth - size.width / 2, container.maxX - size.width));
        return new CGRect(new CGPoint(x, LoomLinearGeometry.floor((bounds.height - size.height) / 2, scale)), size);
    }

    keepsPlaybackLayout(a, b) {
        for (const r of this.options.ranges) if (r.contains(a) !== r.contains(b)) return false;
        const preview = this.options.preview;
        if (preview == null) return true;
        const p = LoomLinearGeometry.unit(preview);
        return (p <= LoomLinearGeometry.unit(a)) === (p <= LoomLinearGeometry.unit(b));
    }
}

const StepProto = {
    equals(o) { return o != null && o.$ === this.$ && (this.$ !== 'start' || this._0.equals(o._0)); },
};
const Step = Object.freeze({
    keep: Object.freeze(Object.assign(Object.create(StepProto), { $: 'keep' })),
    finish: Object.freeze(Object.assign(Object.create(StepProto), { $: 'finish' })),
    start(_0) { return Object.freeze(Object.assign(Object.create(StepProto), { $: 'start', _0 })); },
});

class Applied {
    constructor(seek, duration, begin, offset, speed, width, scrubber) {
        this.seek = seek;
        this.duration = duration;
        this.begin = begin;
        this.offset = offset;
        this.speed = speed;
        this.width = width;
        this.scrubber = scrubber;
    }

    get end() { return this.begin + (this.duration - this.offset) / this.speed; }

    time(t) { return (t - this.begin) * this.speed + this.offset; }

    continues(b) {
        return this.seek === b.seek && this.speed === b.speed && this.duration === b.duration && this.width === b.width && this.scrubber.equals(b.scrubber)
            && Math.abs((this.offset - b.offset) + (b.begin - this.begin) * this.speed) < 0.2;
    }
}

export class LoomLinearPlayback {
    constructor() {
        this.applied = null;
        this.source = null;
        this.startedAt = null;
    }

    static get Step() { return Step; }

    clone() {
        const c = new LoomLinearPlayback();
        c.applied = this.applied;
        c.source = this.source;
        c.startedAt = this.startedAt;
        return c;
    }

    get isPlaying() { return this.applied !== null; }

    reposition() { this.applied = null; }

    isRunning(t) {
        const a = this.applied;
        if (a === null) return false;
        return a.speed <= 0 || t < a.end;
    }

    apply(p, t, width, scrubber, attached) {
        const same = this.source !== null && this.source.equals(p);
        if (same && attached) return Step.keep;
        const run = p.clone();
        if (p.begin == null) run.begin = same ? this.startedAt : null;
        this.source = p.clone();
        const next = new Applied(p.seek, p.duration, run.begin ?? t, run.offset, p.speed, width, scrubber.clone());
        this.startedAt = next.begin;
        const a = this.applied;
        if (a !== null && attached && a.continues(next)) return Step.keep;
        if (next.speed > 0 && t >= next.end) {
            this.applied = null;
            return Step.finish;
        }
        this.applied = next;
        return Step.start(run);
    }

    fraction(t) {
        const a = this.applied;
        if (a === null || !(a.duration > 0)) return 1;
        const fraction = a.time(t) / a.duration;
        return Number.isNaN(fraction) ? 0 : smax(0, smin(1, fraction));
    }

    wait(t, steps) {
        const a = this.applied;
        if (a === null || !(a.duration > 0) || a.speed === 0 || !(steps > 0)) return null;
        const time = a.time(t), forward = a.speed > 0;
        const left = forward ? a.duration - time : time, early = forward ? -time : time - a.duration;
        if (!(left > 0)) return null;
        const wait = (early > 0 ? early : smin(left, a.duration / steps)) / Math.abs(a.speed);
        return Number.isFinite(wait) ? wait : null;
    }
}
