import { LoomFramePacer } from './FramePacing.js';

const f = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function seqMin(values) {
    if (values.length === 0) return null;
    let result = values[0];
    for (let i = 1; i < values.length; i++) if (values[i] < result) result = values[i];
    return result;
}

export class LoomFrameRatePreference {
    constructor(minimum, maximum, preferred) {
        this.minimum = f(minimum);
        this.maximum = f(maximum);
        this.preferred = f(preferred);
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomFrameRatePreference && this.minimum === o.minimum && this.maximum === o.maximum && this.preferred === o.preferred; }

    static steady(rate) {
        return new LoomFrameRatePreference(rate, rate, rate);
    }

    static fast(screenRate, lowPower) {
        if (!(!lowPower && screenRate >= 80)) return null;
        const top = smin(120, f(screenRate));
        return new LoomFrameRatePreference(80, top, top);
    }

    static resolve(wantsFast, pacedRate, maxRate, screenRate, lowPower) {
        if (wantsFast) {
            if (pacedRate !== null) return LoomFrameRatePreference.steady(pacedRate);
            return LoomFrameRatePreference.fast(screenRate, lowPower);
        }
        const rate = pacedRate ?? maxRate;
        return rate > 0 ? new LoomFrameRatePreference(smin(rate, 10), rate, rate) : null;
    }
}

export class LoomFrameClockPolicy {
    static untrustedFrameRate = 30;
    static minFramePeriod = 1.0 / 480;
    static maxFramePeriod = 0.1;

    static clampedFramePeriod(delta) {
        return smin(smax(delta, LoomFrameClockPolicy.minFramePeriod), LoomFrameClockPolicy.maxFramePeriod);
    }

    static clampedRequestedFps(maxFps, untrusted) {
        let fps = Number.isFinite(maxFps) ? smax(0, maxFps) : 0;
        if (untrusted) fps = fps > 0 ? smin(fps, LoomFrameClockPolicy.untrustedFrameRate) : LoomFrameClockPolicy.untrustedFrameRate;
        return fps;
    }

    static clampedBenchRate(rate) {
        return smin(smax(rate, 1), 240);
    }

    static topRate(cap, screenRate) {
        return smin(f(cap), f(screenRate));
    }

    static divisor(screenRate, pacedScreenRate, fixedDivisor, systemCapped, pacerDivisor) {
        if (!(screenRate >= pacedScreenRate)) return 1;
        if (fixedDivisor !== null) return fixedDivisor;
        return smax(systemCapped ? 2 : 1, pacerDivisor);
    }

    static pacedRate(divisor, topRate, requestedRate) {
        if (!(divisor > 1)) return null;
        const rate = f(f(topRate) / f(divisor));
        return requestedRate > rate ? rate : null;
    }

    static shouldPace(isAutoMode, screenRate, pacedScreenRate, requestedRate, topRate) {
        return isAutoMode && screenRate >= pacedScreenRate && requestedRate > f(f(topRate) / f(LoomFramePacer.lowest));
    }

    static desiredTimerRate(wantsFast, screenRate, maxRate, pacedRate) {
        const rate = wantsFast ? smax(60, f(screenRate)) : maxRate > 0 ? f(maxRate) : 60;
        return pacedRate !== null ? smin(rate, f(pacedRate)) : rate;
    }
}

export class LoomFrameClockRegistrySubscriber {
    constructor(maxFps, fast, tick) {
        this.interval = maxFps > 0 ? 1 / maxFps : 0;
        this.fast = fast;
        this.tick = tick;
        this._last = null;
        this.paused = 0;
    }

    get last() { return this._last; }
    set last(value) {
        this._last = value;
        this.paused = 0;
    }

    wait(now) {
        if (this._last === null || !(this.interval > 0)) return 0;
        return this.interval * 0.9 - (now - this._last);
    }
}

export class LoomFrameClockRegistry {
    static Subscriber = LoomFrameClockRegistrySubscriber;

    constructor() {
        this.subscribers = new Map();
        this.nextId = 0;
    }

    get count() { return this.subscribers.size; }
    get isEmpty() { return this.subscribers.size === 0; }

    get maxRate() {
        const intervals = [...this.subscribers.values()].map(s => s.interval);
        if (intervals.includes(0)) return 0;
        return f(1 / (seqMin(intervals) ?? 1 / 60));
    }

    get wantsFast() {
        for (const s of this.subscribers.values()) if (s.fast) return true;
        return false;
    }

    requestedRate(screenRate) {
        if (this.wantsFast) return screenRate;
        const rate = this.maxRate;
        return rate > 0 ? rate : screenRate;
    }

    nextTick(now) {
        return seqMin([...this.subscribers.values()].map(s => now + s.wait(now)));
    }

    add(maxFps, fast = false, initialTimestamp = null, tick) {
        const id = this.nextId;
        this.nextId += 1;
        const subscriber = new LoomFrameClockRegistrySubscriber(maxFps, fast, tick);
        subscriber.last = initialTimestamp;
        this.subscribers.set(id, subscriber);
        return id;
    }

    remove(id) {
        this.subscribers.delete(id);
    }

    resetLastTimestamps(timestamp) {
        for (const subscriber of this.subscribers.values()) subscriber.last = timestamp;
    }

    pause(seconds) {
        for (const subscriber of this.subscribers.values()) subscriber.paused += seconds;
    }

    deliver(now, ordered, bracket = null, onSubscriberTick = null, afterTicks = null) {
        const snapshot = new Map(this.subscribers);
        const shared = snapshot.size > 1;
        const notify = (id, subscriber) => {
            if (!(subscriber.wait(now) <= 0)) return;
            const dt = subscriber.last === null ? 0 : now - subscriber.last - subscriber.paused;
            subscriber.last = now;
            const invoke = () => subscriber.tick(dt);
            if (onSubscriberTick !== null) {
                onSubscriberTick(id, subscriber.fast, invoke);
            } else {
                invoke();
            }
        };
        const body = () => {
            for (const id of [...snapshot.keys()].sort((a, b) => a - b)) notify(id, snapshot.get(id));
            afterTicks?.();
        };
        if (bracket !== null) {
            bracket(shared, body);
        } else {
            body();
        }
    }
}
