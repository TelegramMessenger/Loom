function smax(x, y) { return y >= x ? y : x; }

export class LoomAnimationTimingTrack {
    constructor(repeatCount, repeatDuration, autoreverses, speed, startTime, duration) {
        this.repeatCount = repeatCount;
        this.repeatDuration = repeatDuration;
        this.autoreverses = autoreverses;
        this.speed = speed;
        this.startTime = startTime;
        this.duration = duration;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof LoomAnimationTimingTrack && this.repeatCount === o.repeatCount && this.repeatDuration === o.repeatDuration &&
            this.autoreverses === o.autoreverses && this.speed === o.speed && this.startTime === o.startTime && this.duration === o.duration;
    }
}

export class LoomFrameCommitSchedulerTimedWork {
    constructor(due, work) {
        this.due = due;
        this.work = work;
    }
}

export class LoomFrameCommitSchedulerEndResult {
    constructor(releaseRetired, timedWork, shouldScheduleDrain) {
        this.releaseRetired = releaseRetired;
        this.timedWork = timedWork;
        this.shouldScheduleDrain = shouldScheduleDrain;
    }
}

const FrameDecisionProto = {
    equals(o) { return o != null && o.$ === this.$ && o.shouldBracket === this.shouldBracket; },
};

export const LoomFrameCommitSchedulerFrameDecision = Object.freeze({
    nested: Object.freeze(Object.assign(Object.create(FrameDecisionProto), { $: 'nested' })),
    topLevel(shouldBracket) { return Object.freeze(Object.assign(Object.create(FrameDecisionProto), { $: 'topLevel', shouldBracket })); },
});

export class LoomFrameCommitScheduler {
    static TimedWork = LoomFrameCommitSchedulerTimedWork;
    static EndResult = LoomFrameCommitSchedulerEndResult;
    static FrameDecision = LoomFrameCommitSchedulerFrameDecision;

    constructor() {
        this.deliveries = [];
        this.hostWork = [];
        this.refreshesShaders = false;
        this.frameWork = [];
        this.timedWork = [];
        this.frames = 0;
        this.drainScheduled = false;
        this.steppedSinceTick = false;
        this.depth = 0;
    }

    clone() {
        const c = new LoomFrameCommitScheduler();
        Object.assign(c, this);
        c.deliveries = this.deliveries.slice();
        c.hostWork = this.hostWork.slice();
        c.frameWork = this.frameWork.slice();
        c.timedWork = this.timedWork.slice();
        return c;
    }

    get defers() { return this.frames > 0; }
    get inFrame() { return this.depth > 0; }
    get hasPending() { return this.deliveries.length > 0 || this.frameWork.length > 0 || this.hostWork.length > 0; }
    get pendingTimedCount() { return this.timedWork.length; }

    queuesHostWork(isMainThread) {
        return isMainThread && ((this.frames > 0 && this.depth === 0) || this.hostWork.length > 0);
    }

    beginFrames() {
        this.frames += 1;
    }

    endFrames() {
        this.frames -= 1;
        let released = false;
        let takenTimed = [];
        if (this.frames === 0) {
            released = true;
            takenTimed = this.timedWork;
            this.timedWork = [];
        }
        let shouldScheduleDrain = false;
        if (this.frames === 0 && this.hasPending && !this.drainScheduled) {
            this.drainScheduled = true;
            shouldScheduleDrain = true;
        }
        return new LoomFrameCommitSchedulerEndResult(released, takenTimed, shouldScheduleDrain);
    }

    finishScheduledDrain() {
        this.drainScheduled = false;
        return this.frames === 0 && this.hasPending;
    }

    enqueueDelivery(refreshingShaders = false, action) {
        if (!(this.frames > 0 || this.deliveries.length > 0)) return false;
        this.deliveries.push(action);
        if (refreshingShaders) this.refreshesShaders = true;
        return true;
    }

    enqueueHostWork(isMainThread, action) {
        if (!this.queuesHostWork(isMainThread)) return false;
        this.hostWork.push(action);
        return true;
    }

    deferWork(work) {
        if (!(this.frames > 0)) return false;
        this.frameWork.push(work);
        return true;
    }

    scheduleAfterAnimations(now, tracks, work) {
        if (!(this.frames > 0)) return false;
        let due = now;
        for (const track of tracks) {
            if (!(track.repeatCount === 0 && track.repeatDuration === 0 && !track.autoreverses && track.speed > 0)) return false;
            const start = track.startTime ?? now;
            due = smax(due, start + track.duration / track.speed);
        }
        this.timedWork.push(new LoomFrameCommitSchedulerTimedWork(due, work));
        return true;
    }

    scheduleInNextFrame(now, work) {
        if (!(this.frames > 0)) return false;
        let index = this.timedWork.length;
        while (index > 0 && this.timedWork[index - 1].due > now) index -= 1;
        this.timedWork.splice(index, 0, new LoomFrameCommitSchedulerTimedWork(now, work));
        return true;
    }

    restore(work) {
        this.timedWork = work.concat(this.timedWork);
    }

    takeDueWork(now) {
        if (this.timedWork.length === 0) return [];
        const due = [];
        this.timedWork = this.timedWork.filter(item => {
            if (!(item.due <= now)) return true;
            due.push(item.work);
            return false;
        });
        return due;
    }

    enterFrame(bracket = false, drains = true) {
        if (!(this.depth === 0 && drains)) {
            this.depth += 1;
            return LoomFrameCommitSchedulerFrameDecision.nested;
        }
        this.steppedSinceTick = true;
        this.depth += 1;
        return LoomFrameCommitSchedulerFrameDecision.topLevel(bracket || this.hasPending);
    }

    exitFrame() {
        this.depth -= 1;
    }

    shouldBracketTick(active) {
        return active || (!this.steppedSinceTick && this.hasPending);
    }

    finishTick() {
        this.steppedSinceTick = false;
    }

    takeFrameWork() {
        if (this.frameWork.length === 0) return [];
        const taken = this.frameWork;
        this.frameWork = [];
        return taken;
    }

    takeHostWork() {
        if (this.hostWork.length === 0) return [];
        const taken = this.hostWork;
        this.hostWork = [];
        return taken;
    }

    takeDeliveries() {
        if (this.deliveries.length === 0) return { deliveries: [], refreshesShaders: false };
        const taken = this.deliveries;
        this.deliveries = [];
        const shaders = this.refreshesShaders;
        this.refreshesShaders = false;
        return { deliveries: taken, refreshesShaders: shaders };
    }
}
