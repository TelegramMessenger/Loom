import { eq } from './swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export const LoomGlideFollow = Object.freeze({
    keyframes(pathTimes, pathOffsets, origin = 0, kinks, base, position) {
        const count = smin(pathTimes.length, pathOffsets.length);
        if (!(count > 0)) return { times: [], values: [] };
        const times = [];
        const values = [];
        let last = base;
        const crossings = [];
        for (let index = 0; index < count; index++) {
            const time = pathTimes[index];
            const track = origin + pathOffsets[index];
            if (index > 0) {
                const previous = origin + pathOffsets[index - 1];
                const previousTime = pathTimes[index - 1];
                crossings.length = 0;
                for (const kink of kinks) {
                    if ((previous - kink) * (track - kink) < 0) crossings.push((kink - previous) / (track - previous));
                }
                if (crossings.length > 1) crossings.sort((a, b) => (a < b ? -1 : b < a ? 1 : 0));
                for (const progress of crossings) {
                    last = position(previous + (track - previous) * progress) ?? last;
                    times.push(previousTime + (time - previousTime) * progress);
                    values.push(last - base);
                }
            }
            last = position(track) ?? last;
            times.push(time);
            values.push(last - base);
        }
        return { times, values };
    },
});

class LoomGlideTrailStep {
    static stop = Object.freeze(Object.assign(new LoomGlideTrailStep(), { $: 'stop' }));
    static keep = Object.freeze(Object.assign(new LoomGlideTrailStep(), { $: 'keep' }));
    static shift(_0, _1) { return Object.freeze(Object.assign(new LoomGlideTrailStep(), { $: 'shift', _0, _1 })); }
    static install(_0) { return Object.freeze(Object.assign(new LoomGlideTrailStep(), { $: 'install', _0 })); }

    equals(o) {
        if (!(o instanceof LoomGlideTrailStep) || o.$ !== this.$) return false;
        switch (this.$) {
            case 'shift': return this._0 === o._0 && this._1.equals(o._1);
            case 'install': return this._0.equals(o._0);
            default: return true;
        }
    }
}

export class LoomGlideTrail {
    constructor(times, positions, base, begin, span) {
        this.times = times;
        this.positions = positions;
        this.base = base;
        this.begin = begin;
        this.span = span;
    }

    static get Step() { return LoomGlideTrailStep; }

    clone() { return new LoomGlideTrail(this.times.slice(), this.positions.slice(), this.base, this.begin, this.span); }
    equals(o) {
        return o instanceof LoomGlideTrail && eq(this.times, o.times) && eq(this.positions, o.positions) && this.base === o.base
            && this.begin === o.begin && this.span === o.span;
    }

    get keyTimes() { return this.times.map(t => (t - this.times[0]) / this.span); }

    matches(times, values, base) {
        if (times.length !== this.times.length || values.length !== this.positions.length) return false;
        for (let index = 0; index < times.length; index++) {
            if (Math.abs(times[index] - this.times[index]) > 0.000001 || Math.abs(values[index] + base - this.positions[index]) > 0.001) return false;
        }
        return true;
    }

    static step(current, times, values, base, begin) {
        if (times.length === 0 || !values.some(v => Math.abs(v) > 0.01)) return LoomGlideTrailStep.stop;
        const first = times[0], last = times[times.length - 1];
        if (current != null && current.matches(times, values, base)) {
            const shift = current.base - base;
            return shift === 0 ? LoomGlideTrailStep.keep : LoomGlideTrailStep.shift(shift, current);
        }
        return LoomGlideTrailStep.install(new LoomGlideTrail(times, values.map(v => v + base), base, begin(first), smax(last - first, 1.0 / 240)));
    }
}
