import { CGSize } from './geometry.js';
import { rounded, intTrunc } from './swift.js';
import { MetalGlassSpringValue } from './MetalGlassControls.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class MetalGlassLensStretchLaw {
    constructor() {
        this.maxStretch = 4.232306;
        this.accelerationScale = 3130.0;
        this.velocitySmoothing1 = 0.4372402;
        this.velocitySmoothing2 = 0.2328377;
        this.accelerationSmoothing = 0.3302751;
        this.referenceFrame = 1.0 / 160;
        this.stiffness = 200.0;
        this.dampingFraction = 0.56;
        this.quantum = 1.0 / 300;
    }
    clone() { return Object.assign(new MetalGlassLensStretchLaw(), this); }
    equals(o) {
        return o instanceof MetalGlassLensStretchLaw && ['maxStretch', 'accelerationScale', 'velocitySmoothing1', 'velocitySmoothing2',
            'accelerationSmoothing', 'referenceFrame', 'stiffness', 'dampingFraction', 'quantum'].every(k => this[k] === o[k]);
    }
}

export class MetalGlassLensStretch {
    constructor() {
        this.law = new MetalGlassLensStretchLaw();
        this.active = false;
        this.slot = new CGSize(1, 1);
        this.left = 0.0;
        this.right = 1.0;
        this.frame = 0.0;
        this.u1 = 0.0;
        this.u2 = 0.0;
        this.v1 = 0.0;
        this.v2 = 0.0;
        this.a = 0.0;
        this.target = 0.0;
        this.fraction = 1.0;
        this.clockStart = null;
        this.done = 0;
        this.d = 0.0;
        this.dv = 0.0;
        this.o = 0.0;
        this.ov = 0.0;
        this.released = null;
    }

    clone() {
        const c = Object.assign(Object.create(MetalGlassLensStretch.prototype), this);
        c.law = this.law.clone();
        c.slot = this.slot.clone();
        c.released = this.released === null ? null : { d: this.released.d.clone(), o: this.released.o.clone() };
        return c;
    }

    start(t0, u, s, grid) {
        this.active = true;
        this.released = null;
        this.slot = s.size.clone();
        this.left = s.minX;
        this.right = s.maxX;
        this.frame = grid?.frame$before(t0) ?? t0;
        this.u1 = u;
        this.u2 = u;
        this.v1 = 0;
        this.v2 = 0;
        this.a = 0;
        this.target = 0;
        this.fraction = this.right / smax(s.width, 1);
        this.clockStart = null;
        this.done = 0;
        this.d = 0;
        this.dv = 0;
        this.o = 0;
        this.ov = 0;
    }

    stop() {
        this.active = false;
        this.released = null;
    }

    steps(t, grid) {
        const s = this.clockStart;
        if (s === null || !(t > s)) return 0;
        return grid?.linkSteps(s, t, rounded(1 / this.law.quantum)) ?? intTrunc(Math.floor((t - s) / this.law.quantum));
    }

    integrate(n) {
        if (!(n > 0)) return;
        const h = this.law.quantum, k = this.law.stiffness, c = 2 * this.law.dampingFraction * Math.sqrt(this.law.stiffness), g = this.target * this.fraction;
        for (let i = 0; i < n; i++) {
            this.dv += h * (k * (this.target - this.d) - c * this.dv);
            this.d += h * this.dv;
            this.ov += h * (k * (g - this.o) - c * this.ov);
            this.o += h * this.ov;
        }
        this.done += n;
    }

    step(t, grid, position) {
        if (!this.active || this.released !== null) return;
        const law = this.law;
        while (true) {
            const f = grid?.frame$after(this.frame) ?? this.frame + law.referenceFrame;
            if (!(f <= t + 1e-9 && f > this.frame)) return;
            this.integrate(this.steps(f, grid) - this.done);
            const dt = f - this.frame;
            this.v1 += ((this.u1 - this.u2) / dt - this.v1) * (1 - Math.pow(1 - law.velocitySmoothing1, dt / law.referenceFrame));
            const before = Math.abs(this.v2);
            this.v2 += (this.v1 - this.v2) * law.velocitySmoothing2;
            this.a += ((Math.abs(this.v2) - before) / dt - this.a) * law.accelerationSmoothing;
            this.target = law.maxStretch * Math.tanh(this.a / law.accelerationScale);
            if (Math.abs(this.v2) > 1e-9) this.fraction = (this.v2 > 0 ? this.right : this.left) / smax(this.slot.width, 1);
            if (this.clockStart === null && this.target !== 0) this.clockStart = f;
            this.u2 = this.u1;
            this.u1 = position(f) ?? this.u1;
            this.frame = f;
        }
    }

    release(ts, spring, quantum = 0, grid) {
        if (!this.active || this.released !== null) return;
        this.integrate(this.steps(ts, grid) - this.done);
        const x = new MetalGlassSpringValue(this.d), y = new MetalGlassSpringValue(this.o);
        x.set(this.d, this.dv, ts);
        x.retarget(0, spring, ts, quantum);
        y.set(this.o, this.ov, ts);
        y.retarget(0, spring, ts, quantum);
        this.released = { d: x, o: y };
    }

    values(t, grid, n = null) {
        if (!this.active) return { delta: 0, offset: 0 };
        const r = this.released;
        if (r !== null) {
            return { delta: r.d.value$at$steps(t, n ? (n(r.d) ?? null) : null), offset: r.o.value$at$steps(t, n ? (n(r.o) ?? null) : null) };
        }
        const c = this.clone();
        c.integrate(c.steps(t, grid) - c.done);
        return { delta: c.d, offset: c.o };
    }
}
