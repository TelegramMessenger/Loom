import { CGPoint, CGSize, CGRect } from './geometry.js';
import { K } from './Value.js';
import { LoomTiming, LoomTimingCurve } from './Motion.js';
import { hashString, hashCombine } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomShimmerSweep {
    constructor(area, origin, band, duration, isStatic, vertical) {
        this.area = area.clone();
        this.origin = origin.clone();
        this.band = band;
        this.duration = duration;
        this.isStatic = isStatic;
        this.vertical = vertical;
    }

    static init$area$origin$band$duration$isStatic$vertical(area, origin, band, duration, isStatic, vertical) {
        return new LoomShimmerSweep(area, origin, band, duration, isStatic, vertical);
    }

    static init$_$size(fields, size) {
        const vertical = fields.get('vertical')?.isTruthy ?? false;
        const isStatic = fields.get('static')?.isTruthy ?? false;
        const band = smax(1, fields.get('band')?.asDouble ?? (vertical ? 250 : 320));
        const duration = smax(0.05, fields.get('duration')?.asDouble ?? (isStatic ? 0.7 : 1.5));
        let area = size;
        const within = fields.get('within');
        if (within !== null && within.k === K.list && within.v.length === 2) {
            const width = within.v[0].asDouble, height = within.v[1].asDouble;
            if (width !== null && height !== null && width > 0 && height > 0) area = new CGSize(smin(width, 16384), smin(height, 16384));
        }
        let origin = CGPoint.zero;
        const at = fields.get('at');
        if (at !== null && at.k === K.list && at.v.length === 2) {
            origin = new CGPoint(at.v[0].asDouble ?? 0, at.v[1].asDouble ?? 0);
        }
        return new LoomShimmerSweep(area, origin, band, duration, isStatic, vertical);
    }

    clone() { return new LoomShimmerSweep(this.area, this.origin, this.band, this.duration, this.isStatic, this.vertical); }
    equals(o) {
        return o instanceof LoomShimmerSweep && this.area.equals(o.area) && this.origin.equals(o.origin) && this.band === o.band &&
            this.duration === o.duration && this.isStatic === o.isStatic && this.vertical === o.vertical;
    }

    get frame() {
        return this.vertical
            ? new CGRect(-this.origin.x, -this.origin.y - this.band, this.area.width, this.band)
            : new CGRect(-this.origin.x - this.band, -this.origin.y, this.band, this.area.height);
    }

    get motion() {
        const travel = (this.vertical ? this.area.height : this.area.width) + this.band;
        return new LoomShimmerMotion(travel, this.duration, this.isStatic, this.vertical);
    }
}

const Moment = Object.freeze({
    moving(_0) { return { $: 'moving', _0 }; },
    resting(_0) { return { $: 'resting', _0 }; },
});

let shimmerCurve = null;

export class LoomShimmerMotion {
    static staticPeriod = 2;
    static Moment = Moment;
    static get curve() { return shimmerCurve ??= new LoomTimingCurve(LoomTiming.named('easeOut')); }

    constructor(travel, duration, isStatic, vertical) {
        this.travel = travel;
        this.duration = duration;
        this.isStatic = isStatic;
        this.vertical = vertical;
    }

    clone() { return new LoomShimmerMotion(this.travel, this.duration, this.isStatic, this.vertical); }
    equals(o) {
        return o instanceof LoomShimmerMotion && this.travel === o.travel && this.duration === o.duration &&
            this.isStatic === o.isStatic && this.vertical === o.vertical;
    }
    hash() {
        let h = hashString(String(this.travel));
        h = hashCombine(h, hashString(String(this.duration)));
        return hashCombine(hashCombine(h, this.isStatic ? 1 : 0), this.vertical ? 1 : 0);
    }

    moment(time) {
        const period = this.isStatic ? smax(LoomShimmerMotion.staticPeriod, this.duration) : this.duration;
        const passed = (time - 1) % period, local = passed < 0 ? passed + period : passed;
        if (!(local < this.duration)) return Moment.resting(period - local);
        return Moment.moving(this.travel * LoomShimmerMotion.curve.value(local / this.duration));
    }
}
