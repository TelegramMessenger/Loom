import { Int } from '../core/swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class TrimEndpoints {
    constructor(start, end) {
        this.start = start;
        this.end = end;
    }
    clone() { return new TrimEndpoints(this.start, this.end); }
    equals(o) { return o instanceof TrimEndpoints && this.start === o.start && this.end === o.end; }

    get isFinite() { return Number.isFinite(this.start) && Number.isFinite(this.end); }
}

export class TrimRetargetOutgoing {
    constructor(beginTime, duration, sampleStart, sampleEnd) {
        this.beginTime = beginTime;
        this.duration = duration;
        this.sampleStart = sampleStart;
        this.sampleEnd = sampleEnd;
    }

    presentationTime(timestamp) {
        if (!(Number.isFinite(timestamp) && Number.isFinite(this.beginTime) && Number.isFinite(this.duration) && this.duration >= 0)) return null;
        return smin(smax(timestamp, this.beginTime), this.beginTime + this.duration);
    }
}

export class TrimRetargetPair {
    constructor(generation, presentationTime, from, model) {
        this.generation = generation;
        this.presentationTime = presentationTime;
        this.from = from;
        this.model = model;
    }
    equals(o) {
        return o instanceof TrimRetargetPair && this.generation === o.generation && this.presentationTime === o.presentationTime &&
            this.from.equals(o.from) && this.model.equals(o.model);
    }
}

export class TrimRetarget {
    static Outgoing = TrimRetargetOutgoing;
    static Pair = TrimRetargetPair;

    constructor(generation, model) {
        this.generation = generation;
        this.model = model;
    }

    static init$model(model) {
        if (!model.isFinite) return null;
        return new TrimRetarget(0, model.clone());
    }

    clone() { return new TrimRetarget(this.generation, this.model.clone()); }
    equals(o) { return o instanceof TrimRetarget && this.generation === o.generation && this.model.equals(o.model); }

    retarget(target, timestamp, outgoing) {
        if (!(target.isFinite && Number.isFinite(timestamp))) return null;
        let from = this.model;
        let sampledAt = null;
        if (outgoing !== null) {
            const time = outgoing.presentationTime(timestamp);
            if (time === null) return null;
            const sampled = new TrimEndpoints(outgoing.sampleStart(time), outgoing.sampleEnd(time));
            if (!sampled.isFinite) return null;
            from = sampled;
            sampledAt = time;
        }
        if (!(this.generation < Int.max)) return null;
        this.generation += 1;
        this.model = target.clone();
        return new TrimRetargetPair(this.generation, sampledAt, from.clone(), target.clone());
    }

    recycle(model) {
        if (!(model.isFinite && this.generation < Int.max)) return false;
        this.generation += 1;
        this.model = model.clone();
        return true;
    }

    isCurrent(pair) {
        return pair.generation === this.generation;
    }
}
