import { rounded, intTrunc } from './swift.js';
import { LoomCurve, LoomCurveKind } from './Motion.js';
import { LoomStepSliderGeometry } from './StepSliderGeometry.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomStepSliderMotionLens {
    constructor(name) { this.name = name; Object.freeze(this); }
    static unchanged = new LoomStepSliderMotionLens('unchanged');
    static remove = new LoomStepSliderMotionLens('remove');
    static update = new LoomStepSliderMotionLens('update');
    equals(o) { return this === o; }
}

let settleCurve = null, sampleTimes = null, samples = null;

export class LoomStepSliderMotion {
    static Lens = LoomStepSliderMotionLens;
    static get settle() { return settleCurve ??= new LoomCurve(LoomCurveKind.bezier(0.5, 1 + 0.4 / 3, 1, 1), 0.35, 0); }
    static applyDelay = 0.42;
    static commitHold = 1;
    static lensDuration = 0.4;
    static fadeDuration = 0.2;
    static get sampleTimes() {
        if (sampleTimes === null) {
            sampleTimes = [];
            for (let i = 0; i <= 60; i++) sampleTimes.push(i / 60);
        }
        return sampleTimes;
    }
    static get samples() {
        const settle = LoomStepSliderMotion.settle;
        return samples ??= LoomStepSliderMotion.sampleTimes.map(t => settle.progress(t * settle.duration));
    }
}

export class LoomStepSliderSettleDotTrack {
    constructor() {
        this.passed = [];
        this.times = [0];
    }
    clone() { const c = new LoomStepSliderSettleDotTrack(); c.passed = this.passed.slice(); c.times = this.times.slice(); return c; }
    equals(o) {
        return o instanceof LoomStepSliderSettleDotTrack && this.passed.length === o.passed.length && this.passed.every((p, i) => p === o.passed[i])
            && this.times.length === o.times.length && this.times.every((t, i) => t === o.times[i]);
    }
}

export class LoomStepSliderSettle {
    static DotTrack = LoomStepSliderSettleDotTrack;

    constructor(from, to, begin) {
        this.from = from;
        this.to = to;
        this.begin = begin;
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomStepSliderSettle && this.from === o.from && this.to === o.to && this.begin === o.begin; }

    get positions() { return LoomStepSliderMotion.samples.map(s => this.from + (this.to - this.from) * s); }

    position(time) {
        return this.from + (this.to - this.from) * LoomStepSliderMotion.settle.progress(time - this.begin);
    }

    dotTrack(index) {
        const track = new LoomStepSliderSettleDotTrack();
        const times = LoomStepSliderMotion.sampleTimes, positions = this.positions;
        for (let i = 0; i < times.length && i < positions.length; i++) {
            const passed = LoomStepSliderGeometry.isPassed(index, positions[i]);
            if (track.passed.length > 0 && track.passed[track.passed.length - 1] === passed) continue;
            if (track.passed.length > 0) track.times.push(times[i]);
            track.passed.push(passed);
        }
        if (!(track.passed.length > 1)) return null;
        track.times.push(1);
        return track;
    }
}

export class LoomStepSliderStateRelease {
    constructor(from, index, changes) {
        this.from = from;
        this.index = index;
        this.changes = changes;
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomStepSliderStateRelease && this.from === o.from && this.index === o.index && this.changes === o.changes; }
}

export class LoomStepSliderState {
    static Release = LoomStepSliderStateRelease;

    constructor() {
        this.current = 0;
        this.settleState = null;
        this.pressState = null;
        this.committed = null;
        this.hostCurrent = 0;
        this.count = 0;
        this.shown = false;
    }

    clone() {
        const c = Object.assign(Object.create(LoomStepSliderState.prototype), this);
        c.pressState = this.pressState === null ? null : { ...this.pressState };
        c.committed = this.committed === null ? null : { ...this.committed };
        return c;
    }

    get tracking() { return this.pressState !== null; }
    get lifted() { return this.pressState?.lifted === true; }
    get dragPosition() { return this.pressState?.position ?? null; }
    get target() { return this.pressState?.position ?? this.current; }
    get heldUntil() { return this.committed?.until ?? null; }

    lens(installed, reduceMotion, enabled) {
        if (reduceMotion) return LoomStepSliderMotionLens.remove;
        if (!(this.lifted || installed)) return LoomStepSliderMotionLens.unchanged;
        if (!(this.count > 0 && enabled())) return LoomStepSliderMotionLens.remove;
        return LoomStepSliderMotionLens.update;
    }

    position(time) { return this.settleState !== null ? this.settleState.position(time) : this.target; }

    settle(time) {
        const s = this.settleState;
        return s !== null && time < s.begin + LoomStepSliderMotion.settle.duration ? s : null;
    }

    show(value, count, changed, time) {
        this.count = count;
        this.hostCurrent = LoomStepSliderGeometry.index(value, count);
        let next = this.hostCurrent;
        const held = this.committed;
        if (held !== null) {
            if (this.hostCurrent === held.value || time > held.until || held.value >= count) this.committed = null; else next = held.value;
        }
        if (!(changed || next !== this.current || !this.shown)) return false;
        this.shown = true;
        this.current = next;
        if (!this.tracking) this.settleState = null;
        return true;
    }

    press(point, geometry, lifts, reduceMotion, time) {
        if (!(geometry.count > 0 && geometry.pressArea.contains(point))) return null;
        const from = this.position(time);
        this.committed = null;
        this.pressState = { position: geometry.position(point.x), lifted: lifts && !reduceMotion };
        this.current = LoomStepSliderGeometry.index(this.target, this.count);
        this.move(from, reduceMotion, time);
        return from;
    }

    drag(x, geometry) {
        if (!(this.tracking && geometry.count > 0)) return false;
        this.settleState = null;
        this.pressState = { ...this.pressState, position: geometry.position(x) };
        this.current = LoomStepSliderGeometry.index(this.target, this.count);
        return true;
    }

    release(reduceMotion, time) {
        if (!this.tracking) return null;
        if (!(this.count > 0)) {
            this.cancelPress();
            return null;
        }
        const from = this.position(time);
        this.current = LoomStepSliderGeometry.index(this.target, this.count);
        this.pressState = null;
        this.move(from, reduceMotion, time);
        const changes = this.hostCurrent !== this.current;
        this.committed = changes ? { value: this.current, until: time + LoomStepSliderMotion.applyDelay + LoomStepSliderMotion.commitHold } : null;
        return new LoomStepSliderStateRelease(from, this.current, changes);
    }

    cancelPress() {
        if (!this.tracking) return false;
        this.pressState = null;
        this.current = this.hostCurrent;
        this.settleState = null;
        return true;
    }

    dropCommit() { this.committed = null; }

    step(delta) {
        if (!(this.count > 0)) return null;
        const next = smin(this.count - 1, smax(0, this.current + delta));
        if (next === this.current) return null;
        this.committed = null;
        this.current = next;
        this.settleState = null;
        return next;
    }

    move(position, reduceMotion, time) {
        this.settleState = Math.abs(position - this.target) > 0.001 && !reduceMotion ? new LoomStepSliderSettle(position, this.target, time) : null;
    }
}
