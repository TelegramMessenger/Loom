import { Value } from './Value.js';
import { LoomEventPhase } from './PointerEvents.js';

class Delivery {
    constructor(element, phase, momentum) {
        this.element = element;
        this.phase = phase;
        this.momentum = momentum;
    }
}

const Outcome = Object.freeze({
    passes: Object.freeze({ $: 'passes' }),
    swallowed: Object.freeze({ $: 'swallowed' }),
    delivers(_0) { return { $: 'delivers', _0 }; },
});

export class LoomScrollRoute {
    static Delivery = Delivery;
    static Outcome = Outcome;

    constructor() {
        this.target = null;
        this.isResolved = false;
        this.claimsMomentum = false;
        this.momentumTarget = null;
    }

    clone() {
        const r = new LoomScrollRoute();
        r.target = this.target;
        r.isResolved = this.isResolved;
        r.claimsMomentum = this.claimsMomentum;
        r.momentumTarget = this.momentumTarget;
        return r;
    }

    route(phase, momentum, find) {
        if (momentum !== 0) {
            if (!this.claimsMomentum) return Outcome.passes;
            const element = this.momentumTarget;
            if (momentum === LoomEventPhase.ended || momentum === LoomEventPhase.cancelled) {
                this.claimsMomentum = false;
                this.momentumTarget = null;
            }
            return element !== null ? Outcome.delivers(new Delivery(element, '', LoomScrollRoute.name(momentum))) : Outcome.swallowed;
        }
        if (phase === 0) return LoomScrollRoute.delivery(find(), '');
        if (phase === LoomEventPhase.mayBegin) return Outcome.passes;
        const ends = phase === LoomEventPhase.ended || phase === LoomEventPhase.cancelled;
        if (!ends && (phase === LoomEventPhase.began || !this.isResolved)) {
            this.isResolved = true;
            this.claimsMomentum = false;
            this.momentumTarget = null;
            this.target = find() ?? null;
        }
        const element = this.target;
        if (ends) {
            this.isResolved = false;
            this.target = null;
            this.claimsMomentum = phase === LoomEventPhase.ended && element !== null;
            this.momentumTarget = this.claimsMomentum ? element : null;
        }
        return LoomScrollRoute.delivery(element, LoomScrollRoute.name(phase));
    }

    cancel() {
        const target = this.target;
        this.target = null;
        this.isResolved = false;
        this.claimsMomentum = false;
        this.momentumTarget = null;
        return target;
    }

    static arguments(e, dx, dy, local, phase, momentum = '', time, precise, modifiers, inverted = false) {
        return [Value.double(e.rightToLeft ? -dx : dx), Value.double(dy), Value.string(phase), Value.bool(momentum.length !== 0),
            Value.double(local.x), Value.double(local.y), Value.double(time), Value.bool(precise), modifiers, Value.bool(inverted),
            Value.string(momentum)];
    }

    static delivery(element, phase) {
        return element !== null && element !== undefined ? Outcome.delivers(new Delivery(element, phase, '')) : Outcome.passes;
    }

    static name(phase) {
        return phase === LoomEventPhase.began ? 'began' : phase === LoomEventPhase.ended ? 'ended'
            : phase === LoomEventPhase.cancelled ? 'cancelled' : 'changed';
    }
}
