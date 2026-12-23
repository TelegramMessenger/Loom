import { U64 } from '../core/u64.js';
import { parseDouble, rounded } from '../core/swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function popcount32(x) {
    x = x - ((x >>> 1) & 0x55555555);
    x = (x & 0x33333333) + ((x >>> 2) & 0x33333333);
    x = (x + (x >>> 4)) & 0x0f0f0f0f;
    return Math.imul(x, 0x01010101) >>> 24;
}
function nonzeroBitCount(w) { return popcount32(w.hi) + popcount32(w.lo); }
function pushBit(w, bit) {
    const next = w.clone().shl(1);
    if (bit) next.lo = (next.lo | 1) >>> 0;
    return next;
}

export class LoomFramePacerReason {
    constructor(name) { this.name = name; Object.freeze(this); }
    static none = new LoomFramePacerReason('none');
    static projected = new LoomFramePacerReason('projected');
    static hot = new LoomFramePacerReason('hot');
    static late = new LoomFramePacerReason('late');
    static probe = new LoomFramePacerReason('probe');
    toString() { return this.name; }
}

export class LoomFramePacer {
    static Reason = LoomFramePacerReason;

    static lowest = 5;
    static lateWindow = 64;
    static lateFrames = 32;
    static lateShare = 8;
    static missedGap = 1.5;
    static hotLoad = 0.8;
    static hotWindow = new U64(0, 0xFFFFFFFF);
    static hotFrames = 4;
    static warmup = 0.125;
    static warmupFrames = 4;
    static levelGain = 0.3;
    static trendGain = 0.1;
    static peakDecay = 0.9;
    static outlier = 2.0;
    static jump = 0.25;
    static longestFrame = 0.25;
    static horizon = 0.15;
    static headroomMargin = 0.18;
    static projectionFloor = 0.5;
    static projectedFrames = 4;
    static dwell = 1;
    static descent = 0.25;
    static recoverySeconds = 2;
    static longestRecovery = 8;
    static relapse = 4;
    static recoveryFrames = 30;
    static recoveryLoad = 0.55;
    static recoveryWarmShare = 10;
    static probeFrames = 16;
    static staleHistory = 1;

    constructor() {
        this.divisor = 1;
        this.transitions = 0;
        this.reason = LoomFramePacerReason.none;
        this.recoveryDelay = LoomFramePacer.recoverySeconds;
        this.level = 0;
        this.trend = 0;
        this.peak = 0;
        this.late = new U64();
        this.missedBits = new U64();
        this.overrunBits = new U64();
        this.overdueBits = new U64();
        this.hot = new U64();
        this.observed = 0;
        this.projectedRun = 0;
        this.last = 0;
        this.changedAt = -Infinity;
        this.steppedUp = false;
        this.warmSince = 0;
        this.recoverySince = 0;
        this.recoveryCount = 0;
        this.recoveryWarm = 0;
        this.probe = 0;
    }

    clone() {
        const c = new LoomFramePacer();
        Object.assign(c, this);
        return c;
    }

    get halved() { return this.divisor > 1; }
    get lateFrames() { return nonzeroBitCount(this.late); }
    get missedFrames() { return nonzeroBitCount(this.missedBits); }
    get overrunFrames() { return nonzeroBitCount(this.overrunBits); }
    get overdueFrames() { return nonzeroBitCount(this.overdueBits); }
    get hotFrames() { return popcount32(this.hot.lo & LoomFramePacer.hotWindow.lo) + popcount32(this.hot.hi & LoomFramePacer.hotWindow.hi); }
    get observedFrames() { return this.observed; }
    get probing() { return this.probe > 0; }

    resume(now) {
        if (now - this.last > LoomFramePacer.staleHistory) this.forget();
        this.last = 0;
    }

    frame(timestamp, period, end, work, nativePeriod) {
        const P = LoomFramePacer;
        const gap = this.last > 0 ? timestamp - this.last : 0;
        this.last = timestamp;
        const missed = gap > period * P.missedGap;
        const isLate = missed || work > period || end > timestamp + period;
        const isHot = work > period * P.hotLoad;
        this.late = pushBit(this.late, isLate);
        this.missedBits = pushBit(this.missedBits, missed);
        this.overrunBits = pushBit(this.overrunBits, work > period);
        this.overdueBits = pushBit(this.overdueBits, !missed && work <= period && end > timestamp + period);
        this.hot = pushBit(this.hot, isHot);
        if (this.observed === 0) this.warmSince = timestamp;
        if (this.observed < P.lateWindow) this.observed += 1;
        const y = smin(work, period * P.outlier);
        const sample = smin(work, P.longestFrame);
        if (this.observed === 1 && this.level === 0) {
            this.level = y;
            this.trend = 0;
            this.peak = sample;
        } else if (Math.abs(y - this.level - this.trend) > period * P.jump) {
            this.level = y;
            this.trend = 0;
            this.peak = smax(sample, this.peak * P.peakDecay);
        } else {
            const previous = this.level;
            this.level = previous + this.trend + P.levelGain * (y - previous - this.trend);
            this.trend += P.trendGain * (this.level - previous - this.trend);
            this.peak = smax(sample, this.peak * P.peakDecay);
        }
        if (this.probe > 0) {
            this.probe -= 1;
            if (isLate || isHot) return this.step(this.divisor + 1, timestamp, LoomFramePacerReason.probe);
        }
        const floor = period * P.projectionFloor;
        const projected = this.level + smax(0, this.trend) * (P.horizon / period);
        const short = projected > period * (1 - P.headroomMargin);
        this.projectedRun = short && this.level > floor && work > floor ? this.projectedRun + 1 : 0;
        const warm = this.observed >= P.warmupFrames && timestamp - this.warmSince >= P.warmup;
        const wait = this.steppedUp ? P.dwell : P.descent;
        if (this.divisor < P.lowest && warm && timestamp - this.changedAt >= wait) {
            const lateShare = this.observed >= P.lateFrames && this.lateFrames * P.lateShare >= this.observed;
            const why = this.projectedRun >= P.projectedFrames ? LoomFramePacerReason.projected
                : this.hotFrames >= P.hotFrames ? LoomFramePacerReason.hot
                : lateShare ? LoomFramePacerReason.late : null;
            if (why !== null) return this.step(this.fitting(this.peak, nativePeriod), timestamp, why);
        }
        return this.divisor > 1 ? this.recover(timestamp, missed, work, nativePeriod) : false;
    }

    fitting(demand, nativePeriod) {
        let k = this.divisor + 1;
        while (k < LoomFramePacer.lowest && demand > k * nativePeriod * (1 - LoomFramePacer.headroomMargin)) k += 1;
        return k;
    }

    recover(timestamp, missed, work, nativePeriod) {
        const P = LoomFramePacer;
        const budget = (this.divisor - 1) * nativePeriod;
        if (missed || work > budget) {
            this.restartRecovery(timestamp);
            return false;
        }
        this.recoveryCount += 1;
        if (work > budget * P.recoveryLoad) this.recoveryWarm += 1;
        if (!(timestamp - this.recoverySince >= this.recoveryDelay && timestamp - this.changedAt >= P.dwell &&
            this.recoveryCount >= P.recoveryFrames)) return false;
        if (!(this.recoveryWarm * P.recoveryWarmShare <= this.recoveryCount)) {
            this.restartRecovery(timestamp);
            return false;
        }
        this.divisor -= 1;
        this.transitions += 1;
        this.reason = LoomFramePacerReason.none;
        this.changedAt = timestamp;
        this.steppedUp = true;
        this.forget();
        this.last = 0;
        this.probe = P.probeFrames;
        this.restartRecovery(timestamp);
        return true;
    }

    step(target, timestamp, why) {
        const P = LoomFramePacer;
        if (this.steppedUp) {
            const relapsed = timestamp - this.changedAt < P.relapse;
            this.recoveryDelay = relapsed ? smin(P.longestRecovery, this.recoveryDelay * 2) : P.recoverySeconds;
        }
        this.divisor = smin(P.lowest, smax(this.divisor + 1, target));
        this.transitions += 1;
        this.reason = why;
        this.changedAt = timestamp;
        this.steppedUp = false;
        this.probe = 0;
        this.late = new U64();
        this.missedBits = new U64();
        this.overrunBits = new U64();
        this.overdueBits = new U64();
        this.hot = new U64();
        this.observed = 0;
        this.trend = 0;
        this.projectedRun = 0;
        this.last = 0;
        this.restartRecovery(timestamp);
        return true;
    }

    forget() {
        this.late = new U64();
        this.missedBits = new U64();
        this.overrunBits = new U64();
        this.overdueBits = new U64();
        this.hot = new U64();
        this.observed = 0;
        this.level = 0;
        this.trend = 0;
        this.peak = 0;
        this.projectedRun = 0;
    }

    restartRecovery(timestamp) {
        this.recoverySince = timestamp;
        this.recoveryCount = 0;
        this.recoveryWarm = 0;
    }
}

const FrameRateModeProto = {
    equals(o) { return o != null && o.$ === this.$ && (this.$ !== 'fixed' || this._0 === o._0); },

    divisor(top) {
        switch (this.$) {
            case 'auto': return null;
            case 'native': return 1;
            case 'fixed': {
                const rate = this._0;
                if (!(Number.isFinite(rate) && rate > 0 && Number.isFinite(top) && top > 0)) return 1;
                const ratio = rounded(top / rate);
                return Math.trunc(smin(LoomFramePacer.lowest, smax(1, ratio)));
            }
        }
        throw new Error(`LoomFrameRateMode: unknown case ${this.$}`);
    },
};

export const LoomFrameRateMode = Object.freeze({
    auto: Object.freeze(Object.assign(Object.create(FrameRateModeProto), { $: 'auto' })),
    native: Object.freeze(Object.assign(Object.create(FrameRateModeProto), { $: 'native' })),
    fixed(rate) { return Object.freeze(Object.assign(Object.create(FrameRateModeProto), { $: 'fixed', _0: rate })); },

    init$setting(setting) {
        if (setting === null || setting === undefined) return null;
        const lowered = setting.toLowerCase();
        switch (lowered) {
            case 'auto': return LoomFrameRateMode.auto;
            case 'native': case 'max': return LoomFrameRateMode.native;
            default: {
                const rate = parseDouble(lowered);
                if (!(rate !== null && Number.isFinite(rate) && rate > 0)) return null;
                return rate >= 120 ? LoomFrameRateMode.native : LoomFrameRateMode.fixed(rate);
            }
        }
    },
});

export class LoomFrameSample {
    constructor(timestamp, target, start, end, nativeRate, divisor) {
        this.timestamp = timestamp;
        this.target = target;
        this.start = start;
        this.end = end;
        this.nativeRate = nativeRate;
        this.divisor = divisor;
        this.reason = 'none';
        this.missedFrames = 0;
        this.overrunFrames = 0;
        this.overdueFrames = 0;
        this.hotFrames = 0;
        this.paced = false;
        this.capped = false;
    }
    clone() { return Object.assign(new LoomFrameSample(this.timestamp, this.target, this.start, this.end, this.nativeRate, this.divisor), this); }
}
