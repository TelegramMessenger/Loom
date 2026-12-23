function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const bits = new DataView(new ArrayBuffer(8));
function ulp(x) {
    if (!Number.isFinite(x)) return NaN;
    bits.setFloat64(0, x);
    const exponent = (bits.getUint32(0) >>> 20) & 0x7ff;
    if (exponent === 0) return Number.MIN_VALUE;
    return 2 ** (exponent - 1075);
}

const StateProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) if (this[key] !== o[key]) return false;
        return true;
    },
};
function state(fields) { return Object.freeze(Object.assign(Object.create(StateProto), fields)); }

export const ReplicaPhaseState = Object.freeze({
    inactive(untilStart) { return state({ $: 'inactive', untilStart }); },
    active(elapsed, cycle, phase, reversed) { return state({ $: 'active', elapsed, cycle, phase, reversed }); },
    finished(phase, reversed) { return state({ $: 'finished', phase, reversed }); },
});

export class ReplicaPhase {
    static State = ReplicaPhaseState;

    constructor(duration, delay, repeatCount, autoreverses, alternatesDirection) {
        this.duration = duration;
        this.delay = delay;
        this.repeatCount = repeatCount;
        this.autoreverses = autoreverses;
        this.alternatesDirection = alternatesDirection;
    }

    static init$duration$delay$repeatCount$autoreverses$alternatesDirection(duration, delay = 0, repeatCount = 1, autoreverses = false, alternatesDirection = false) {
        if (!(Number.isFinite(duration) && duration > 0 && Number.isFinite(delay))) return null;
        if (!(!Number.isNaN(repeatCount) && repeatCount > 0)) return null;
        return new ReplicaPhase(duration, delay, repeatCount, autoreverses, alternatesDirection);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ReplicaPhase && this.duration === o.duration && this.delay === o.delay && this.repeatCount === o.repeatCount &&
            this.autoreverses === o.autoreverses && this.alternatesDirection === o.alternatesDirection;
    }

    get cycleDuration() {
        return this.autoreverses ? this.duration * 2 : this.duration;
    }

    get activeDuration() {
        return this.cycleDuration * this.repeatCount;
    }

    localElapsed(timestamp, start, copyIndex) {
        return this.sampleTime(timestamp, start, copyIndex)?.local ?? null;
    }

    sampleTime(timestamp, start, copyIndex) {
        if (!(Number.isFinite(timestamp) && Number.isFinite(start) && copyIndex >= 0)) return null;
        const offset = copyIndex * this.delay;
        const copyStart = start + offset;
        if (copyStart !== start && timestamp === copyStart) return { local: 0, copyStart };
        const useCopyStart = Number.isFinite(copyStart) && (offset === 0 || Math.abs(offset) >= ulp(start));
        const local = useCopyStart ? timestamp - copyStart : timestamp - start - offset;
        if (!Number.isFinite(local)) return null;
        return { local, copyStart: useCopyStart ? copyStart : null };
    }

    state(timestamp, start, copyIndex) {
        const sampled = this.sampleTime(timestamp, start, copyIndex);
        if (sampled === null) return null;
        const { local, copyStart } = sampled;
        if (local < 0) {
            return ReplicaPhaseState.inactive(-local);
        }

        const duration = this.duration;
        const since = elapsed => {
            if (copyStart === null) return local - elapsed;
            const boundary = copyStart + elapsed;
            return boundary > copyStart && duration >= ulp(boundary) ? timestamp - boundary : local - elapsed;
        };

        if (local > 0 && since(this.activeDuration) >= 0) {
            const fraction = this.repeatCount - Math.floor(this.repeatCount);
            const last = fraction === 0 ? 1 : fraction;
            const phase = this.autoreverses ? 2 * smin(last, 1 - last) : last;
            const end = this.directed({ phase, reversed: this.autoreverses && last > 0.5 }, copyIndex);
            return ReplicaPhaseState.finished(end.phase, end.reversed);
        }

        const cycleDuration = this.cycleDuration;
        const cycles = Math.floor(local / cycleDuration);
        if (!(cycles < 2 ** 63)) return null;
        let cycle = cycles;
        if (cycle > 0 && since(cycles * cycleDuration) < 0) {
            cycle -= 1;
        } else if (cycle + 1 > cycles && since((cycle + 1) * cycleDuration) >= 0) {
            cycle += 1;
        }
        const cycleTime = cycle === 0 ? local : smax(0, since(cycle * cycleDuration));
        const turn = (cycle * 2 + 1) * duration;
        const sinceTurn = this.autoreverses && duration >= ulp(turn) ? since(turn) : cycleTime - duration;
        const phase = this.autoreverses && sinceTurn >= 0 ? smax(0, 1 - sinceTurn / duration) : smin(1, cycleTime / duration);
        const position = this.directed({ phase, reversed: this.autoreverses && sinceTurn > 0 }, copyIndex);
        return ReplicaPhaseState.active(local, cycle, position.phase, position.reversed);
    }

    static reversed(phase) {
        return 1 - phase;
    }

    directed(position, copyIndex) {
        if (!(this.alternatesDirection && copyIndex % 2 === 1)) return position;
        return { phase: ReplicaPhase.reversed(position.phase), reversed: !position.reversed };
    }
}
