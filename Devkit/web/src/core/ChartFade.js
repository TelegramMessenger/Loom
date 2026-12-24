import { LoomTimingCurve, LoomTiming } from './Motion.js';

let curveCache = null;
function curve() { return curveCache ??= new LoomTimingCurve(LoomTiming.named('easeOut')); }

export class ChartFade {
    static get duration() { return 0.22; }

    constructor() {
        this.start = null;
    }

    clone() { const c = new ChartFade(); c.start = this.start; return c; }

    static runs(options, reduceMotion) {
        return options.animated && !(typeof reduceMotion === 'function' ? reduceMotion() : reduceMotion);
    }

    progress(time) {
        const start = this.start ?? time;
        this.start = start;
        return time - start < ChartFade.duration ? curve().value(Math.max(0, (time - start) / ChartFade.duration)) : null;
    }
}
