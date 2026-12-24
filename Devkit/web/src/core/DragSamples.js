import { CGPoint } from './geometry.js';

export class LoomDragSamples {
    static get window() { return 0.08; }

    constructor() {
        this.samples = [];
    }

    clone() { const c = new LoomDragSamples(); c.samples = this.samples.slice(); return c; }

    get last() { return this.samples.length === 0 ? null : this.samples[this.samples.length - 1].point; }

    add(p, time) {
        this.samples = this.samples.slice();
        this.samples.push({ time, point: p });
        const first = this.samples.findIndex(s => time - s.time <= LoomDragSamples.window);
        if (first > 0) this.samples.splice(0, first - 1);
        if (this.samples.length > 32) this.samples.splice(0, this.samples.length - 32);
    }

    velocity(time) {
        const last = this.samples.length === 0 ? null : this.samples[this.samples.length - 1];
        if (last === null || !(time - last.time <= LoomDragSamples.window)) return CGPoint.zero;
        const first = this.samples.find(s => last.time - s.time <= LoomDragSamples.window * 1.5 && s.time < last.time);
        if (first === undefined) return CGPoint.zero;
        const elapsed = last.time - first.time;
        return new CGPoint((last.point.x - first.point.x) / elapsed, (last.point.y - first.point.y) / elapsed);
    }
}
