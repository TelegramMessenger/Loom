function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Step {
    static none = Object.freeze({ $: 'none' });
    static begin(d) { return { $: 'begin', _0: d }; }
    static track(d) { return { $: 'track', _0: d }; }
    static cancel = Object.freeze({ $: 'cancel' });
    static release(velocity) { return { $: 'release', velocity }; }
}

class Axis {
    constructor(name) { this.name = name; Object.freeze(this); }
    static undecided = new Axis('undecided');
    static horizontal = new Axis('horizontal');
    static vertical = new Axis('vertical');
}

class Sample {
    constructor(timestamp, delta) {
        this.timestamp = timestamp;
        this.delta = delta;
    }
    clone() { return new Sample(this.timestamp, this.delta); }
    equals(o) { return o instanceof Sample && this.timestamp === o.timestamp && this.delta === o.delta; }
}

class Gesture {
    constructor() {
        this.axis = Axis.undecided;
        this.beganPassedThrough = false;
        this.samples = [];
    }
}

export class LoomPagingState {
    static Step = Step;
    static Axis = Axis;
    static Sample = Sample;

    static settleDuration = 0.4;
    static velocityWindow = 0.1;
    static switchVelocity = 180;
    static switchFraction = 0.35;

    constructor() {
        this.gesture = null;
        this.swallowsMomentum = false;
    }

    clone() {
        const c = new LoomPagingState();
        if (this.gesture !== null) {
            c.gesture = new Gesture();
            c.gesture.axis = this.gesture.axis;
            c.gesture.beganPassedThrough = this.gesture.beganPassedThrough;
            c.gesture.samples = this.gesture.samples.slice();
        }
        c.swallowsMomentum = this.swallowsMomentum;
        return c;
    }

    get isPaging() { return this.gesture?.axis === Axis.horizontal; }

    reset() {
        this.gesture = null;
        this.swallowsMomentum = false;
    }

    static fingerDelta(scrollingDeltaX, inverted) { return inverted ? scrollingDeltaX : -scrollingDeltaX; }

    handle(momentumActive, momentumEnded, phaseEmpty, phaseBegins, phaseBegan, phaseEnded, phaseCancelled,
        scrollingDeltaX, scrollingDeltaY, timestamp, inverted, canBegin) {
        if (momentumActive) {
            if (!this.swallowsMomentum) return { consumed: false, step: Step.none };
            if (momentumEnded) this.swallowsMomentum = false;
            return { consumed: true, step: Step.none };
        }
        if (phaseEmpty) return { consumed: false, step: Step.none };
        if (phaseBegins) {
            this.swallowsMomentum = false;
            this.gesture = new Gesture();
        }
        if (this.gesture === null) return { consumed: false, step: Step.none };
        const axis = this.gesture.axis;
        const isEnd = phaseEnded || phaseCancelled;
        switch (axis) {
            case Axis.undecided: {
                if (isEnd) {
                    this.gesture = null;
                    return { consumed: false, step: Step.none };
                }
                if (scrollingDeltaX === 0 && scrollingDeltaY === 0) {
                    if (phaseBegan) this.gesture.beganPassedThrough = true;
                    return { consumed: false, step: Step.none };
                }
                const delta = LoomPagingState.fingerDelta(scrollingDeltaX, inverted);
                if (Math.abs(scrollingDeltaX) > Math.abs(scrollingDeltaY) && canBegin(delta)) {
                    this.gesture.axis = Axis.horizontal;
                    this.gesture.samples.push(new Sample(timestamp, delta));
                    return { consumed: true, step: Step.begin(delta) };
                }
                this.gesture.axis = Axis.vertical;
                return { consumed: false, step: Step.none };
            }
            case Axis.vertical:
                if (isEnd) this.gesture = null;
                return { consumed: false, step: Step.none };
            case Axis.horizontal: {
                if (isEnd) {
                    const current = this.gesture;
                    this.gesture = null;
                    this.swallowsMomentum = true;
                    const consumed = !current.beganPassedThrough;
                    if (phaseCancelled) return { consumed, step: Step.cancel };
                    return { consumed, step: Step.release(LoomPagingState.velocity(timestamp, current.samples)) };
                }
                const delta = LoomPagingState.fingerDelta(scrollingDeltaX, inverted);
                this.gesture.samples.push(new Sample(timestamp, delta));
                return { consumed: true, step: Step.track(delta) };
            }
        }
        return { consumed: false, step: Step.none };
    }

    static velocity(timestamp, samples) {
        const recent = samples.filter(s => timestamp - s.timestamp <= LoomPagingState.velocityWindow);
        if (recent.length === 0) return 0;
        const span = smax(timestamp - recent[0].timestamp, 1.0 / 60.0);
        return recent.reduce((sum, s) => sum + s.delta, 0) / span;
    }

    static offset(offset, delta, selected, count, width) {
        const minOffset = selected === count - 1 ? 0 : -width;
        const maxOffset = selected === 0 ? 0 : width;
        return smin(smax(offset + delta, minOffset), maxOffset);
    }

    static neighbor(selected, offset) {
        return offset > 0 ? selected - 1 : (offset < 0 ? selected + 1 : null);
    }

    static target(selected, offset, width, velocity) {
        if (offset === 0) return selected;
        const neighbor = offset > 0 ? selected - 1 : selected + 1;
        if (Math.abs(velocity) > LoomPagingState.switchVelocity) {
            return (velocity > 0) === (offset > 0) ? neighbor : selected;
        }
        return Math.abs(offset) > width * LoomPagingState.switchFraction ? neighbor : selected;
    }
}
