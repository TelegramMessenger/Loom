export class StrokeSpringRegime {
    constructor(rawValue) { this.rawValue = rawValue; Object.freeze(this); }
    static underdamped = new StrokeSpringRegime('underdamped');
    static critical = new StrokeSpringRegime('critical');
    static overdamped = new StrokeSpringRegime('overdamped');
    static fromRaw(raw) {
        switch (raw) {
            case 'underdamped': return StrokeSpringRegime.underdamped;
            case 'critical': return StrokeSpringRegime.critical;
            case 'overdamped': return StrokeSpringRegime.overdamped;
            default: return null;
        }
    }
    toString() { return this.rawValue; }
}

export class StrokeSpringSample {
    constructor(position, velocity) {
        this.position = position;
        this.velocity = velocity;
    }
    equals(o) { return o instanceof StrokeSpringSample && this.position === o.position && this.velocity === o.velocity; }
}

export class StrokeSpring {
    static Regime = StrokeSpringRegime;
    static Sample = StrokeSpringSample;

    constructor(mass, stiffness, damping, initialDisplacement, initialVelocity, naturalFrequency, dampingRatio, regime, decayRate) {
        this.mass = mass;
        this.stiffness = stiffness;
        this.damping = damping;
        this.initialDisplacement = initialDisplacement;
        this.initialVelocity = initialVelocity;
        this.naturalFrequency = naturalFrequency;
        this.dampingRatio = dampingRatio;
        this.regime = regime;
        this.decayRate = decayRate;
    }

    static init$mass$stiffness$damping$displacement$initialVelocity(mass, stiffness, damping, displacement, initialVelocity) {
        if (!(Number.isFinite(mass) && mass > 0 && Number.isFinite(stiffness) && stiffness > 0 &&
            Number.isFinite(damping) && damping >= 0 && Number.isFinite(displacement) && Number.isFinite(initialVelocity))) {
            return null;
        }
        const omega0 = Math.sqrt(stiffness / mass);
        const gamma = damping / (2 * mass);
        if (!(Number.isFinite(omega0) && omega0 > 0 && Number.isFinite(gamma) && gamma >= 0)) return null;
        const zeta = gamma / omega0;
        if (!(Number.isFinite(zeta) && zeta >= 0)) return null;
        let regime;
        if (Math.abs(zeta - 1) <= 1e-9) {
            regime = StrokeSpringRegime.critical;
        } else if (zeta < 1) {
            regime = StrokeSpringRegime.underdamped;
        } else {
            regime = StrokeSpringRegime.overdamped;
        }
        return new StrokeSpring(mass, stiffness, damping, displacement, initialVelocity, omega0, zeta, regime, gamma);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof StrokeSpring && this.mass === o.mass && this.stiffness === o.stiffness && this.damping === o.damping &&
            this.initialDisplacement === o.initialDisplacement && this.initialVelocity === o.initialVelocity &&
            this.naturalFrequency === o.naturalFrequency && this.dampingRatio === o.dampingRatio && this.regime === o.regime &&
            this.decayRate === o.decayRate;
    }

    sample(elapsedSeconds) {
        if (!(Number.isFinite(elapsedSeconds) && elapsedSeconds >= 0)) return null;

        const t = elapsedSeconds;
        const x0 = this.initialDisplacement;
        const v0 = this.initialVelocity;
        const gamma = this.decayRate;
        const omega0Sq = this.stiffness / this.mass;

        if (t === 0) return new StrokeSpringSample(x0, v0);

        const envelope = Math.exp(-gamma * t);
        const accelCoeff = gamma * v0 + omega0Sq * x0;
        const disc = omega0Sq - gamma * gamma;
        const s = disc * t * t;

        let position;
        let velocity;

        if (Math.abs(s) <= 1e-4) {
            const s2 = s * s;
            const s3 = s2 * s;
            const cTerm = 1 - s / 2 + s2 / 24 - s3 / 720;
            const sTerm = 1 - s / 6 + s2 / 120 - s3 / 5040;
            const velCoeff = v0 + gamma * x0;
            position = envelope * (x0 * cTerm + velCoeff * t * sTerm);
            velocity = envelope * (v0 * cTerm - accelCoeff * t * sTerm);
        } else if (disc > 0) {
            const omegaD = Math.sqrt(disc);
            const phase = omegaD * t;
            const cosP = Math.cos(phase);
            const sinOverOmegaD = Math.sin(phase) / omegaD;
            const velCoeff = v0 + gamma * x0;
            position = envelope * (x0 * cosP + velCoeff * sinOverOmegaD);
            velocity = envelope * (v0 * cosP - accelCoeff * sinOverOmegaD);
        } else {
            const alpha = Math.sqrt(-disc);
            const r2 = -(gamma + alpha);
            const r1 = -omega0Sq / (gamma + alpha);
            const twoAlpha = 2 * alpha;
            const c1 = (v0 - r2 * x0) / twoAlpha;
            const c2 = (r1 * x0 - v0) / twoAlpha;
            const e1 = Math.exp(r1 * t);
            const e2 = Math.exp(r2 * t);
            position = c1 * e1 + c2 * e2;
            velocity = c1 * r1 * e1 + c2 * r2 * e2;
        }

        if (!(Number.isFinite(position) && Number.isFinite(velocity))) return null;
        return new StrokeSpringSample(position, velocity);
    }
}
