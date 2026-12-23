function smax(x, y) { return y >= x ? y : x; }

const ResultProto = {
    equals(o) { return o != null && o.$ === this.$ && this.at === o.at; },
};

export const SpringRestResult = Object.freeze({
    settled(at) { return Object.freeze(Object.assign(Object.create(ResultProto), { $: 'settled', at })); },
    nonsettling: Object.freeze(Object.assign(Object.create(ResultProto), { $: 'nonsettling' })),
});

export class SpringRest {
    static Result = SpringRestResult;

    constructor(mass, stiffness, damping, displacement, initialVelocity) {
        this.mass = mass;
        this.stiffness = stiffness;
        this.damping = damping;
        this.displacement = displacement;
        this.initialVelocity = initialVelocity;
    }

    static init$mass$stiffness$damping$displacement$initialVelocity(mass, stiffness, damping, displacement, initialVelocity) {
        if (!(Number.isFinite(mass) && mass > 0 && Number.isFinite(stiffness) && stiffness > 0)) return null;
        if (!(Number.isFinite(damping) && damping >= 0)) return null;
        if (!(Number.isFinite(displacement) && Number.isFinite(initialVelocity))) return null;
        return new SpringRest(mass, stiffness, damping, displacement, initialVelocity);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof SpringRest && this.mass === o.mass && this.stiffness === o.stiffness && this.damping === o.damping &&
            this.displacement === o.displacement && this.initialVelocity === o.initialVelocity;
    }

    restTime(displacementTolerance, speedTolerance) {
        if (!(Number.isFinite(displacementTolerance) && displacementTolerance > 0)) return null;
        if (!(Number.isFinite(speedTolerance) && speedTolerance > 0)) return null;
        if (this.displacement === 0 && this.initialVelocity === 0) return SpringRestResult.settled(0);

        const decay = this.damping / (2 * this.mass);
        const natural = Math.sqrt(this.stiffness / this.mass);
        const x0 = this.displacement;
        const v0 = this.initialVelocity;

        if (decay === 0) return SpringRestResult.nonsettling;

        const difference = decay * decay - natural * natural;
        if (difference < 0) {
            const damped = Math.sqrt(-difference);
            const b = (v0 + decay * x0) / damped;
            const amplitude = Math.hypot(x0, b);
            const byDisplacement = SpringRest.logRatio(amplitude, displacementTolerance) / decay;
            const bySpeed = SpringRest.logRatio(amplitude * natural, speedTolerance) / decay;
            return SpringRest.finite(smax(smax(0, byDisplacement), bySpeed));
        }

        if (difference === 0) {
            const slope = v0 + decay * x0;
            const peak = Math.abs(slope) > 0 ? smax(0, 1 / decay - Math.abs(x0) / Math.abs(slope)) : 0;
            const speedPeak = Math.abs(slope) > 0 ? smax(0, 1 / decay - Math.abs(v0) / (decay * Math.abs(slope))) : 0;
            const start = smax(peak, speedPeak);
            return SpringRest.search(start, 1 / decay, t => {
                const envelope = Math.exp(-decay * t);
                const x = (Math.abs(x0) + Math.abs(slope) * t) * envelope;
                const v = (Math.abs(v0) + decay * Math.abs(slope) * t) * envelope;
                return x <= displacementTolerance && v <= speedTolerance;
            });
        }

        const root = Math.sqrt(difference);
        const fast = -decay - root;
        const slow = (this.stiffness / this.mass) / fast;
        const c1 = (v0 - fast * x0) / (slow - fast);
        const c2 = x0 - c1;
        return SpringRest.search(0, 1 / -slow, t => {
            const slowTerm = Math.exp(slow * t);
            const fastTerm = Math.exp(fast * t);
            const x = Math.abs(c1) * slowTerm + Math.abs(c2) * fastTerm;
            const v = Math.abs(c1 * slow) * slowTerm + Math.abs(c2 * fast) * fastTerm;
            return x <= displacementTolerance && v <= speedTolerance;
        });
    }

    static search(start, scale, within) {
        if (!(Number.isFinite(start) && Number.isFinite(scale) && scale > 0)) return null;
        if (within(start)) return SpringRestResult.settled(start);
        let low = start;
        let high = start + scale;
        let steps = 0;
        while (!within(high)) {
            low = high;
            high = start + (high - start) * 2;
            steps += 1;
            if (!(steps < 128 && Number.isFinite(high))) return null;
        }
        for (let i = 0; i < 128; i++) {
            const middle = (low + high) / 2;
            if (middle <= low || middle >= high) break;
            if (within(middle)) high = middle; else low = middle;
        }
        return SpringRestResult.settled(high);
    }

    static logRatio(value, tolerance) {
        return value <= tolerance ? 0 : Math.log(value) - Math.log(tolerance);
    }

    static finite(time) {
        return Number.isFinite(time) ? SpringRestResult.settled(time) : null;
    }
}
