import { K } from './Value.js';
import { LoomTiming, LoomTimingCurve } from './Motion.js';
import { SpoilerDustPlan } from './SpoilerDustPlan.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Curve {
    constructor(rawValue) { this.rawValue = rawValue; Object.freeze(this); }
    static linear = new Curve('linear');
    static easeOut = new Curve('easeOut');
    static easeInOut = new Curve('easeInOut');
    static allCases = [Curve.linear, Curve.easeOut, Curve.easeInOut];
    static fromRaw(s) { return Curve.allCases.find(c => c.rawValue === s) ?? null; }
}

export class LoomPendingSweep {
    static Curve = Curve;
    static band = 80;

    constructor(band = LoomPendingSweep.band, alpha = 0.3, period = 1, curve = Curve.easeOut) {
        this.band = band;
        this.alpha = alpha;
        this.period = period;
        this.curve = curve;
    }

    clone() { return new LoomPendingSweep(this.band, this.alpha, this.period, this.curve); }
    equals(o) { return o instanceof LoomPendingSweep && this.band === o.band && this.alpha === o.alpha && this.period === o.period && this.curve === o.curve; }

    static init$_$width(mask, width) {
        let sweep;
        switch (LoomMovingMask.name(mask)) {
            case 'pending': sweep = new LoomPendingSweep(); break;
            case 'thinking': sweep = new LoomPendingSweep(smax(LoomPendingSweep.band, width), 0.6, 1, Curve.easeInOut); break;
            default: return null;
        }
        if (mask.k !== K.record) return sweep;
        const fields = mask.v;
        let value = fields.get('period')?.asDouble ?? null;
        if (value !== null && Number.isFinite(value)) sweep.period = value;
        value = fields.get('alpha')?.asDouble ?? null;
        if (value !== null && Number.isFinite(value)) sweep.alpha = value;
        value = fields.get('band')?.asDouble ?? null;
        if (value !== null && Number.isFinite(value) && value > 0) sweep.band = value;
        return sweep;
    }

    get duration() { return smax(0.05, smin(60, this.period)); }
    get middle() { return smax(0, smin(1, this.alpha)); }
}

export const LoomTextShimmer = Object.freeze({
    rest: 0.35,
    duration: 1.6,
});

export class LoomMovingMask {
    constructor(center, reach, middle, rest) {
        this.center = center;
        this.reach = reach;
        this.middle = middle;
        this.rest = rest;
    }

    clone() { return new LoomMovingMask(this.center, this.reach, this.middle, this.rest); }
    equals(o) { return o instanceof LoomMovingMask && this.center === o.center && this.reach === o.reach && this.middle === o.middle && this.rest === o.rest; }

    static name(mask) {
        switch (mask.k) {
            case K.string: return mask.v;
            case K.record: { const v = mask.v.get('value'); return v == null ? null : v.text; }
            default: return null;
        }
    }

    static isShimmer(mask) { return LoomMovingMask.name(mask) === 'shimmer'; }

    static init$_$width$at(mask, width, time) {
        function way(duration, curve) {
            const passed = time % duration;
            return new LoomTimingCurve(LoomTiming.named(curve.rawValue)).value((passed < 0 ? passed + duration : passed) / duration);
        }
        if (LoomMovingMask.isShimmer(mask)) {
            const passed = way(LoomTextShimmer.duration, Curve.easeInOut);
            const from = SpoilerDustPlan.shimmerFromLocations, to = SpoilerDustPlan.shimmerToLocations;
            const stops = from.map((f, i) => width * (f + (to[i] - f) * passed));
            return new LoomMovingMask(stops[1], stops[2] - stops[1], 1, LoomTextShimmer.rest);
        }
        const sweep = LoomPendingSweep.init$_$width(mask, width);
        if (sweep === null) return null;
        const band = smax(1, sweep.band);
        const center = (width + band) * way(sweep.duration, sweep.curve) - band / 2;
        return new LoomMovingMask(center, band / 2, sweep.middle, 1);
    }

    alpha(x) {
        if (!(this.reach > 0)) return this.rest;
        return this.middle + (this.rest - this.middle) * smin(1, Math.abs(x - this.center) / this.reach);
    }
}
