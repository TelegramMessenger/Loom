import { now } from './dispatch.js';

let originNanoseconds = null;

export class LoomTraceClock {
    static get originNanoseconds() {
        if (originNanoseconds === null) originNanoseconds = LoomTraceClock.uptimeNanoseconds();
        return originNanoseconds;
    }

    static get origin() { return LoomTraceClock.originNanoseconds / 1_000_000_000; }

    static glideActive = false;

    static uptime() { return LoomTraceClock.uptimeNanoseconds() / 1_000_000_000; }

    static uptimeNanoseconds() {
        return Math.round(now() * 1_000_000_000);
    }
}
