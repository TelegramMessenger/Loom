import { Value } from './Value.js';
import { LoomRecord } from './Record.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSwipeSamples {
    static window = 0.1;

    constructor() {
        this.samples = [];
    }
    clone() { const s = new LoomSwipeSamples(); s.samples = this.samples.slice(); return s; }

    get translation() { return this.samples.length > 0 ? this.samples[this.samples.length - 1].translation : 0; }

    get lastInterval() {
        const n = this.samples.length;
        return n >= 2 ? this.samples[n - 1].time - this.samples[n - 2].time : null;
    }

    add(translation, time) {
        this.samples.push({ time, translation });
        this.samples = this.samples.filter(s => !(time - s.time > LoomSwipeSamples.window));
    }

    velocity(time) {
        if (this.samples.length === 0) return 0;
        const first = this.samples[0], last = this.samples[this.samples.length - 1];
        if (!(time - last.time <= LoomSwipeSamples.window)) return 0;
        const elapsed = last.time - first.time;
        if (!(elapsed > 0.008)) return 0;
        return (last.translation - first.translation) / elapsed;
    }

    static report(phase, translation, velocity, width, rightToLeft) {
        const sign = rightToLeft ? -1 : 1;
        const progress = width > 0 ? smin(1, smax(-1, translation * sign / width)) : 0;
        return Value.record(new LoomRecord({
            phase: Value.string(phase),
            progress: Value.double(progress),
            translation: Value.double(translation * sign),
            velocity: Value.double(velocity * sign),
        }));
    }
}
