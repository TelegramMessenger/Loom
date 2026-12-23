import { clock } from './swift.js';

const ready = [];
const timers = [];
let sequence = 0;

export function now() { return clock.monotonic ? clock.monotonic() : performance.now() / 1000; }

export class DispatchWorkItem {
    constructor(block) { this.block = block; this.isCancelled = false; }
    cancel() { this.isCancelled = true; }
    perform() { if (!this.isCancelled) this.block(); }
}

export const DispatchTime = { now, distantFuture: Infinity };

class Queue {
    constructor(label) { this.label = label; }
    async(work) { ready.push(work instanceof DispatchWorkItem ? () => work.perform() : work); }
    asyncAfter(deadline, work) {
        timers.push({ at: deadline, seq: sequence++, run: work instanceof DispatchWorkItem ? () => work.perform() : work });
        timers.sort((a, b) => a.at - b.at || a.seq - b.seq);
    }
    sync(work) { return work(); }
}

export const DispatchQueue = { main: new Queue('main'), global: () => new Queue('global'), make: label => new Queue(label) };

export function drain(limit = 10000) {
    for (let n = 0; n < limit; n++) {
        const t = now();
        while (timers.length > 0 && timers[0].at <= t) ready.push(timers.shift().run);
        const job = ready.shift();
        if (!job) break;
        job();
    }
    if (ready.length > 0) return 0;
    return timers.length > 0 ? Math.max(0, timers[0].at - now()) : -1;
}
