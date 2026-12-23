import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded, intTrunc, idiv, eq, hashString } from './swift.js';
import { MetalGlassLensStretch } from './MetalGlassLensStretch.js';
import { MetalGlassTint } from './MetalGlassModel.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function seqMin(a) { if (a.length === 0) return null; let r = a[0]; for (let i = 1; i < a.length; i++) if (a[i] < r) r = a[i]; return r; }
function seqMax(a) { if (a.length === 0) return null; let r = a[0]; for (let i = 1; i < a.length; i++) if (r < a[i]) r = a[i]; return r; }

export class MetalGlassSpring {
    constructor(response, dampingFraction) {
        this.response = response;
        this.dampingFraction = dampingFraction;
    }

    clone() { return new MetalGlassSpring(this.response, this.dampingFraction); }
    equals(o) { return o instanceof MetalGlassSpring && this.response === o.response && this.dampingFraction === o.dampingFraction; }
    hash() { return hashString(`${this.response}|${this.dampingFraction}`); }

    static lift = new MetalGlassSpring(0.2377, 1.050);
    static drop = new MetalGlassSpring(0.2378, 1.049);
    static move = new MetalGlassSpring(0.3397, 1.030);
    static flexPress = new MetalGlassSpring(0.235, 0.644);
    static platterPress = new MetalGlassSpring(0.13, 0.56);
    static platterRelease = new MetalGlassSpring(0.2365, 0.575);
    static glowRelease = new MetalGlassSpring(0.50, 0.98);

    static flex(w) {
        return new MetalGlassSpring(0.2436, w <= 100 ? 0.6458 : smin(0.6155, 0.5432 + 0.00295 * (w - 135.5)));
    }

    settleTime$d0$v0$eps(d0, v0, eps) {
        return this.settleTime$eps$_(eps, tau => Math.abs(this.evaluate(d0, v0, tau).d));
    }

    settleTime$eps$_(eps, remaining) {
        const dt = 0.0005;
        let last = -1;
        for (let i = 0; i <= 10000; i++) if (remaining(i * dt) >= eps) last = i;
        return (last + 1) * dt;
    }

    get omega0() { return 2 * Math.PI / this.response; }
    get stiffness() { return this.omega0 * this.omega0; }
    get damping() { return 2 * this.dampingFraction * this.omega0; }

    evaluate(d0, v0, tau) {
        const t = smax(0, tau);
        const w0 = this.omega0, z = this.dampingFraction;
        if (z < 1 - 1e-9) {
            const wd = w0 * Math.sqrt(1 - z * z);
            const b = (v0 + z * w0 * d0) / wd;
            const e = Math.exp(-z * w0 * t), c = Math.cos(wd * t), s = Math.sin(wd * t);
            const d = e * (d0 * c + b * s);
            const v = e * ((-z * w0) * (d0 * c + b * s) + (-d0 * wd * s + b * wd * c));
            return { d, v };
        }
        if (Math.abs(z - 1) <= 1e-9) {
            const e = Math.exp(-w0 * t);
            const b = v0 + w0 * d0;
            return { d: e * (d0 + b * t), v: e * (b - w0 * (d0 + b * t)) };
        }
        const s = Math.sqrt(z * z - 1);
        const r1 = -w0 * (z - s), r2 = -w0 * (z + s);
        const c2 = (v0 - r1 * d0) / (r2 - r1);
        const c1 = d0 - c2;
        const e1 = Math.exp(r1 * t), e2 = Math.exp(r2 * t);
        return { d: c1 * e1 + c2 * e2, v: c1 * r1 * e1 + c2 * r2 * e2 };
    }
}

export class MetalGlassSpringValue {
    constructor(value, spring = MetalGlassSpring.drop) {
        this.target = value;
        this.spring = spring;
        this.startTime = 0;
        this.startValue = value;
        this.startVelocity = 0;
        this.direct = false;
        this.quantum = 0;
        this.endAge = Infinity;
    }

    clone() { return Object.assign(Object.create(MetalGlassSpringValue.prototype), this); }
    equals(o) {
        return o instanceof MetalGlassSpringValue && this.target === o.target && this.spring.equals(o.spring) && this.startTime === o.startTime
            && this.startValue === o.startValue && this.startVelocity === o.startVelocity && this.direct === o.direct
            && this.quantum === o.quantum && this.endAge === o.endAge;
    }
    hash() { return hashString(`${this.target}|${this.spring.hash()}|${this.startTime}|${this.startValue}|${this.startVelocity}|${this.direct}|${this.quantum}|${this.endAge}`); }

    settled(t) { return Number.isFinite(this.endAge) && this.elapsed(t) >= this.endAge; }

    elapsed(t) {
        const tau = t - this.startTime;
        if (!(this.quantum > 0)) return tau;
        return (Math.floor(tau / this.quantum) + 0.5) * this.quantum;
    }

    value$at(t) {
        if (this.direct || t <= this.startTime) return this.direct ? this.target : this.startValue;
        if (this.settled(t)) return this.target;
        return this.target + this.spring.evaluate(this.startValue - this.target, this.startVelocity, this.elapsed(t)).d;
    }

    value$at$steps(t, n) {
        if (n === null || n === undefined || !(this.quantum > 0) || this.direct || !(t > this.startTime)) return this.value$at(t);
        const e = (n + 0.5) * this.quantum;
        if (Number.isFinite(this.endAge) && e >= this.endAge) return this.target;
        return this.target + this.spring.evaluate(this.startValue - this.target, this.startVelocity, e).d;
    }

    rawValue$at$steps(t, n) {
        if (n === null || n === undefined || !(this.quantum > 0) || this.direct || !(t > this.startTime)) return this.rawValue$at(t);
        return this.target + this.spring.evaluate(this.startValue - this.target, this.startVelocity, (n + 0.5) * this.quantum).d;
    }

    ended$at$steps(t, n) {
        if (n === null || n === undefined || !(this.quantum > 0) || this.direct || !(t > this.startTime)) return this.ended$at(t);
        return Number.isFinite(this.endAge) && (n + 0.5) * this.quantum >= this.endAge;
    }

    rawValue$at(t) {
        if (this.direct || t <= this.startTime) return this.direct ? this.target : this.startValue;
        return this.target + this.spring.evaluate(this.startValue - this.target, this.startVelocity, this.elapsed(t)).d;
    }

    ended$at(t) { return !this.direct && this.settled(t); }

    velocity(t) {
        if (this.direct || t <= this.startTime) return this.startVelocity;
        if (this.settled(t)) return 0;
        return this.spring.evaluate(this.startValue - this.target, this.startVelocity, this.elapsed(t)).v;
    }

    retarget(newTarget, s, t, q = 0) {
        let x = this.value$at(t), v = this.velocity(t);
        if (this.quantum > 0 && !this.direct && t > this.startTime && !this.settled(t)) {
            const e = this.spring.evaluate(this.startValue - this.target, this.startVelocity, t - this.startTime);
            x = this.target + e.d;
            v = e.v;
        }
        this.target = newTarget;
        this.spring = s;
        this.startTime = t;
        this.startValue = x;
        this.startVelocity = v;
        this.direct = false;
        this.quantum = q;
        this.endAge = Infinity;
    }

    end(age) { this.endAge = age; }

    displacement(tau) {
        return this.direct ? 0 : this.spring.evaluate(this.startValue - this.target, this.startVelocity, tau).d;
    }

    set(x, v = 0, t) {
        this.target = x;
        this.startValue = x;
        this.startTime = t;
        this.startVelocity = v;
        this.direct = true;
        this.endAge = Infinity;
    }

    isSettled(t, eps = 1e-3) {
        if (this.direct) return true;
        return Math.abs(this.value$at(t) - this.target) < eps && Math.abs(this.velocity(t)) < eps * 10;
    }
}

class Provisional {
    constructor(base, events = []) {
        this.base = base;
        this.events = events;
    }
    clone() {
        return new Provisional(this.base.map(b => b.clone()), this.events.map(e => ({ kind: e.kind, point: e.point.clone(), time: e.time })));
    }
}

class PressState {
    constructor(scale, glowCenter, glowSize, glowOpacity, bigGlowOpacity, active) {
        this.scale = scale;
        this.glowCenter = glowCenter;
        this.glowSize = glowSize;
        this.glowBaseSize = 90;
        this.glowLimit = MetalGlassPress.glowClamp;
        this.glowIsWhite = false;
        this.glowOpacity = glowOpacity;
        this.bigGlowOpacity = bigGlowOpacity;
        this.active = active;
    }
    clone() {
        const s = Object.assign(Object.create(PressState.prototype), this);
        s.glowCenter = this.glowCenter.clone();
        return s;
    }
    equals(o) {
        return o instanceof PressState && this.scale === o.scale && this.glowCenter.equals(o.glowCenter) && this.glowSize === o.glowSize
            && this.glowBaseSize === o.glowBaseSize && this.glowLimit === o.glowLimit && this.glowIsWhite === o.glowIsWhite && this.glowOpacity === o.glowOpacity && this.bigGlowOpacity === o.bigGlowOpacity && this.active === o.active;
    }
    static get rest() { return new PressState(1, CGPoint.zero, 90, 0, 0, false); }
}

export class MetalGlassPress {
    constructor(pressedScale, glowLevel, bigGlowLevel = 0, pressSpring = MetalGlassSpring.flexPress, releaseSpring = MetalGlassSpring.flexPress) {
        this.pressedScale = pressedScale;
        this.glowLevel = glowLevel;
        this.bigGlowLevel = bigGlowLevel;
        this.glowBaseSize = 90;
        this.glowLimit = MetalGlassPress.glowClamp;
        this.glowIsWhite = false;
        this.pressSpring = pressSpring;
        this.releaseSpring = releaseSpring;
        this.pressLead = 1.0 / 30;
        this.frameGrid = null;
        this.settleEpsilon = { d: 0.0095, v: 0.08 };
        this.scale = new MetalGlassSpringValue(1);
        this.pressed = false;
        this.pressTime = -Infinity;
        this.releaseTime = -Infinity;
        this.shownFrom = -Infinity;
        this.clockOrigin = 0.0;
        this.presentationLeaks = true;
        this.pressLeak = -Infinity;
        this.releaseLeak = -Infinity;
        this.pointer = CGPoint.zero;
        this.pressPoint = CGPoint.zero;
        this.glowScale = new MetalGlassSpringValue(1);
        this.glowOp = new MetalGlassSpringValue(1);
        this.glowRiseValue = new MetalGlassSpringValue(0);
        this.bigOp = new MetalGlassSpringValue(1);
        this.glowX = new MetalGlassSpringValue(0);
        this.glowY = new MetalGlassSpringValue(0);
        this.dragGlow = false;
        this.dragGlowDistance = 26;
        this.releaseCutoff = null;
        this.droppedOnRelease = false;
        this.nextPressUnanimated = false;
        this.pressedScaleSpring = null;
        this.provisional = null;
    }

    static init$width$height(width, height) {
        const g = MetalGlassPress.glowLevels(width);
        const p = new MetalGlassPress(MetalGlassPress.pressedScale(width, height), g.little, g.big, MetalGlassSpring.flex(width), MetalGlassSpring.flex(width));
        p.glowBaseSize = MetalGlassPress.glowSide(width, height);
        return p;
    }

    clone() {
        const c = Object.assign(Object.create(MetalGlassPress.prototype), this);
        c.frameGrid = this.frameGrid === null ? null : this.frameGrid.clone();
        c.settleEpsilon = { d: this.settleEpsilon.d, v: this.settleEpsilon.v };
        c.scale = this.scale.clone();
        c.pointer = this.pointer.clone();
        c.pressPoint = this.pressPoint.clone();
        c.glowScale = this.glowScale.clone();
        c.glowOp = this.glowOp.clone();
        c.glowRiseValue = this.glowRiseValue.clone();
        c.bigOp = this.bigOp.clone();
        c.glowX = this.glowX.clone();
        c.glowY = this.glowY.clone();
        c.pressedScaleSpring = this.pressedScaleSpring === null ? null : this.pressedScaleSpring.clone();
        c.provisional = this.provisional === null ? null : this.provisional.clone();
        return c;
    }

    static clockStep = 1.0 / 300;
    static boundarySlack = 1.5e-7;
    static glowRise = new MetalGlassSpring(0.088, 1.13);
    static glowRelease = new MetalGlassSpring(0.4894, 1.0214);
    static glowReleaseGrowth = 3.0;
    static glowFollow = new MetalGlassSpring(0.16, 1.0);
    static presentationLeakAge = 0.1925;
    static dragGlowSpring = new MetalGlassSpring(0.48, 1.0);

    follow(grid) {
        this.frameGrid = grid.clone();
        const p = this.provisional;
        if (!grid.live || p === null || p.base.length === 0) return;
        Object.assign(this, p.base[0].clone());
        this.frameGrid = grid.clone();
        for (const e of p.events) {
            switch (e.kind) {
                case 0: this.press(e.point, e.time); break;
                case 1: this.drag(e.point, e.time); break;
                default: this.endPress(e.point, e.time);
            }
        }
    }

    note(kind, p, t, start, before) {
        if (this.frameGrid?.delivered(start) === true) {
            this.provisional = null;
            return;
        }
        const pending = before.provisional !== null ? before.provisional.clone() : new Provisional([before]);
        pending.events.push({ kind, point: p.clone(), time: t });
        this.provisional = pending;
    }

    static releaseCutoff(w) { return w > 225 ? 0.41 : null; }

    static glowSide(w, h) { return smin(1.5 * smin(w, h), 160); }

    static pressedScale(w, h) {
        if (w <= 100) return 1 + 2.5 / w;
        if (h > 100) return 1 + 2.04 / w;
        return 1 + 2.25 / w;
    }

    static glowLevels(w) {
        const little = smin(0.2625, smax(0.0375, 0.1132 + 0.00891 * (151.5 - w)));
        const big = smin(0.75, smax(0, 0.0797 + 0.009375 * (151.5 - w)));
        return { little, big };
    }

    static littleGlowMatrix = [2.3229, -0.5962, -0.0600, 0, 0, -0.1772, 1.9040, -0.0602, 0, 0,
        -0.1773, -0.5958, 2.4399, 0, 0, 0, 0, 0, 1, 0];
    static glowClamp = 0;

    static littleGlowMatrixDark = [5.5748, -1.4308, -0.1440, 0, 0, -0.4252, 4.5696, -0.1444, 0, 0,
        -0.4256, -1.4300, 5.8556, 0, 0, 0, 0, 0, 1, 0];

    static whiteGlowMatrix = [0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0];

    static littleGlowMatrix$dark(dark) { return dark ? MetalGlassPress.littleGlowMatrixDark : MetalGlassPress.littleGlowMatrix; }

    static lensSourceSize(lens, scale) {
        const up64 = v => smax(64, Math.ceil(v / 64) * 64);
        return new CGSize(up64(lens.width * scale + 17), up64(lens.height * scale + 25));
    }

    static tabLensSourceSize(lens, canvas, scale) {
        const area = lens.insetBy(-100, -100).intersection(new CGRect(0, 0, canvas[0], canvas[1]));
        return MetalGlassPress.lensSourceSize(area.isEmpty ? lens : area, scale);
    }

    static littleGlowShadow(side) { return { sigma: 0.9404 * side / 2, amplitude: 0.7823 }; }

    static bigGlowMatrix = [1.1575, -0.1431, -0.0144, 0, 0.05, -0.0425, 1.057, -0.0145, 0, 0.05,
        -0.0426, -0.143, 1.1856, 0, 0.05, 0, 0, 0, 1, 0];

    leakFrame(start, ref) {
        const p = this.frameGrid?.period ?? 0.00625;
        return ref + smax(0, Math.ceil((start + MetalGlassPress.presentationLeakAge - ref) / p - 1e-6)) * p;
    }

    frameTarget(t, n) {
        return this.frameGrid?.target(t, n) ?? (t + 0.00568 + n * 0.00625);
    }

    endAge(s, d0, v0) {
        const a = smax(Math.abs(this.pressedScale - 1), 1e-9), q = MetalGlassPress.clockStep;
        for (let k = 0; k <= 1200; k++) {
            const e = s.evaluate(d0, v0, k * q);
            if (Math.abs(e.d) / a < this.settleEpsilon.d && Math.abs(e.v) / a < this.settleEpsilon.v) return k * q;
        }
        return Infinity;
    }

    press(p, t) {
        const before = this.clone();
        this.pressed = true;
        this.pressTime = t;
        this.pointer = p.clone();
        this.pressPoint = p.clone();
        this.dragGlow = false;
        this.glowX = new MetalGlassSpringValue(p.x);
        this.glowY = new MetalGlassSpringValue(p.y);
        const u1 = this.frameTarget(t, 1);
        const t0 = smax(u1 - this.pressLead, Number.isFinite(this.releaseTime) ? this.releaseTime : -Infinity);
        this.shownFrom = u1;
        this.clockOrigin = t0;
        this.pressLeak = this.leakFrame(t0, u1);
        this.releaseLeak = -Infinity;
        const q = MetalGlassPress.clockStep;
        this.scale.retarget(this.pressedScale, this.pressSpring, t0, q);
        this.scale.end(this.endAge(this.pressSpring, this.scale.startValue - this.pressedScale, this.scale.startVelocity));
        this.pressedScaleSpring = null;
        this.glowScale = new MetalGlassSpringValue(1);
        this.glowOp = new MetalGlassSpringValue(1);
        this.bigOp = new MetalGlassSpringValue(1);
        this.glowRiseValue = new MetalGlassSpringValue(0);
        this.glowRiseValue.retarget(1, MetalGlassPress.glowRise, t0, q);
        this.releaseTime = -Infinity;
        if (this.nextPressUnanimated) {
            this.nextPressUnanimated = false;
            this.scale = new MetalGlassSpringValue(this.pressedScale);
            this.glowRiseValue = new MetalGlassSpringValue(1);
            this.pressLeak = -Infinity;
        }
        this.note(0, p, t, this.shownFrom, before);
    }

    drag(p, t) {
        this.provisional?.events.push({ kind: 1, point: p.clone(), time: t });
        this.pointer = p.clone();
        if (this.pressed) {
            const q = MetalGlassPress.clockStep;
            const tq = this.clockOrigin + Math.ceil((t - this.clockOrigin) / q - 1e-6) * q;
            this.glowX.retarget(p.x, MetalGlassPress.glowFollow, smax(tq, this.glowX.startTime), q);
            this.glowY.retarget(p.y, MetalGlassPress.glowFollow, smax(tq, this.glowY.startTime), q);
        }
        if (this.pressed && !this.dragGlow && Math.hypot(p.x - this.pressPoint.x, p.y - this.pressPoint.y) >= this.dragGlowDistance) {
            this.dragGlow = true;
            this.glowScale.retarget(2, MetalGlassPress.dragGlowSpring, t);
            this.glowOp.retarget(0.5, MetalGlassPress.dragGlowSpring, t);
        }
    }

    endPress(p, t) {
        if (!this.pressed) return;
        const before = this.clone();
        this.pressed = false;
        this.pointer = p.clone();
        this.droppedOnRelease = false;
        const c = this.releaseCutoff;
        if (c !== null && t - this.pressTime >= c) {
            this.provisional?.events.push({ kind: 2, point: p.clone(), time: t });
            this.droppedOnRelease = true;
            this.nextPressUnanimated = true;
            this.scale = new MetalGlassSpringValue(1);
            this.glowOp = new MetalGlassSpringValue(0);
            this.bigOp = new MetalGlassSpringValue(0);
            this.releaseTime = -Infinity;
            this.pressedScaleSpring = null;
            return;
        }
        const q = MetalGlassPress.clockStep;
        const u0 = this.frameTarget(t, 0);
        const tr = this.clockOrigin + Math.ceil((u0 - this.clockOrigin) / q - 1e-6) * q;
        this.releaseTime = tr;
        this.releaseLeak = this.leakFrame(tr, u0);
        this.pressedScaleSpring = this.scale.clone();
        this.scale.retarget(1, this.releaseSpring, tr, q);
        this.scale.end(this.endAge(this.releaseSpring, this.scale.startValue - 1, this.scale.startVelocity));
        this.glowScale.retarget(1 + MetalGlassPress.glowReleaseGrowth, MetalGlassPress.glowRelease, tr, q);
        this.glowOp.retarget(0, MetalGlassPress.glowRelease, tr, q);
        this.bigOp.retarget(0, MetalGlassPress.glowRelease, tr, q);
        this.note(2, p, t, u0, before);
    }

    state(t) {
        const c = this.frameGrid?.live === true ? t + MetalGlassPress.boundarySlack : t;
        let op = 0.0, sz = this.glowBaseSize, big = 0.0;
        const shown = t >= this.shownFrom - 1e-4;
        if (this.pressed || Number.isFinite(this.releaseTime)) {
            const f = smax(0, this.glowOp.value$at(c)) * smin(1, smax(0, this.glowRiseValue.value$at(c)));
            op = shown ? this.glowLevel * f : 0;
            sz = this.glowBaseSize * this.glowScale.value$at(c);
            const rise = smin(1, smax(0, this.glowRiseValue.value$at(c)));
            big = shown ? this.bigGlowLevel * rise * smin(1, smax(0, this.bigOp.value$at(c))) : 0;
        }
        let s = (this.pressed && !shown) ? 1 : this.scale.value$at(c);
        if (!this.pressed && t < this.releaseTime && this.pressedScaleSpring !== null) s = this.pressedScaleSpring.value$at(c);
        if (this.presentationLeaks) {
            const half = (this.frameGrid?.period ?? 0.00625) / 2;
            if (Math.abs(t - this.pressLeak) < half && (this.pressed || t < this.releaseTime)) s = this.pressedScale;
            if (Math.abs(t - this.releaseLeak) < half && !this.pressed) s = 1;
        }
        const active = this.pressed || Math.abs(s - 1) > 1e-5 || op > 1e-4 || (Number.isFinite(this.releaseTime) && t < this.releaseTime);
        const gc = (this.pressed || Number.isFinite(this.releaseTime)) ? new CGPoint(this.glowX.value$at(c), this.glowY.value$at(c)) : this.pointer.clone();
        const st = new PressState(s, gc, sz, op, big, active);
        st.glowBaseSize = this.glowBaseSize;
        st.glowLimit = this.glowLimit;
        st.glowIsWhite = this.glowIsWhite;
        return st;
    }
}
MetalGlassPress.State = PressState;

export class MetalGlassSegmentSize {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(raw) { return MetalGlassSegmentSize.allCases.find(c => c.rawValue === raw) ?? null; }

    static init$name(name) {
        switch (name.toLowerCase()) {
            case 'xl': case 'extralarge': case 'x-large': case 'unified': return MetalGlassSegmentSize.extraLarge;
            case 'l': case 'large': case 'expanded': return MetalGlassSegmentSize.large;
            case 'r': case 'regular': case 'compact': case 'unifiedcompact': return MetalGlassSegmentSize.regular;
            default: return null;
        }
    }

    get height() { return this === MetalGlassSegmentSize.extraLarge ? 36 : this === MetalGlassSegmentSize.large ? 28 : 24; }
    get pillInset() { return this === MetalGlassSegmentSize.extraLarge ? 4 : 2; }
    get labelPadding() { return this === MetalGlassSegmentSize.extraLarge ? 7 : this === MetalGlassSegmentSize.large ? 6 : 5; }
    get pillGap() { return 5; }
    get pillHeight() { return this.height - 2 * this.pillInset; }
    get liftOutsetX() { return this === MetalGlassSegmentSize.extraLarge ? 10 : this === MetalGlassSegmentSize.large ? 8 : 7; }
    get liftOutsetY() { return (this.pillHeight * 1.5 + 2 - this.pillHeight) / 2; }
    get displacementHeight() { return 0.75 * this.height; }
    hash() { return hashString(this.rawValue); }
    toString() { return this.name; }
}
MetalGlassSegmentSize.extraLarge = new MetalGlassSegmentSize('extraLarge', 'xl');
MetalGlassSegmentSize.large = new MetalGlassSegmentSize('large', 'large');
MetalGlassSegmentSize.regular = new MetalGlassSegmentSize('regular', 'regular');
MetalGlassSegmentSize.allCases = Object.freeze([MetalGlassSegmentSize.extraLarge, MetalGlassSegmentSize.large, MetalGlassSegmentSize.regular]);

export class MetalGlassSegmentedLayout {
    constructor(labels, advances, size) {
        this.size = size;
        this.labels = labels;
        this.advances = advances;
        this.textWidths = advances.map(a => Math.ceil(a * 2) / 2 + 2);
        let x = size.pillInset;
        const frames = [];
        for (const w of this.textWidths) {
            const pw = smax(size.pillHeight, w + 2 * size.labelPadding);
            frames.push(new CGRect(x, size.pillInset, pw, size.pillHeight));
            x += pw + size.pillGap;
        }
        this.pillFrames = frames;
        this.controlSize = new CGSize(frames.length === 0 ? 2 * size.pillInset : x - size.pillGap + size.pillInset, size.height);
    }

    static fontSize = 13.0;

    clone() {
        const l = Object.create(MetalGlassSegmentedLayout.prototype);
        l.size = this.size;
        l.labels = this.labels.slice();
        l.textWidths = this.textWidths.slice();
        l.advances = this.advances.slice();
        l.pillFrames = this.pillFrames.map(r => r.clone());
        l.controlSize = this.controlSize.clone();
        return l;
    }
    equals(o) {
        return o instanceof MetalGlassSegmentedLayout && this.size === o.size && eq(this.labels, o.labels) && eq(this.textWidths, o.textWidths)
            && eq(this.advances, o.advances) && eq(this.pillFrames, o.pillFrames) && this.controlSize.equals(o.controlSize);
    }

    get count() { return this.labels.length; }

    pressedFrame(i, selected) {
        const r = this.pillFrames[i].clone();
        if (i === selected) return r;
        let l = r.minX, rr = r.maxX;
        if (this.size !== MetalGlassSegmentSize.extraLarge) {
            if (i === 0) l += 1; else if (selected === 0) l -= 1;
            return new CGRect(l, r.minY, rr - l, r.height);
        }
        if (i === 0) l -= 1; else if (selected === 0) l += 1;
        if (i === this.count - 1) rr += 2; else if (selected === this.count - 1) rr -= 2;
        r.origin.x = l;
        r.size.width = rr - l;
        return r;
    }

    lifted(r) {
        return r.insetBy(-this.size.liftOutsetX, -this.size.liftOutsetY);
    }

    segment(x) {
        let best = 0, bd = Infinity;
        this.pillFrames.forEach((f, i) => {
            const d = x < f.minX ? f.minX - x : (x > f.maxX ? x - f.maxX : 0);
            if (d < bd) {
                bd = d;
                best = i;
            }
        });
        return best;
    }

    cloneAnchor(i) {
        return new CGPoint(this.slotFrame(i).midX, this.size.height / 2);
    }

    slotFrame(i) {
        const x0 = i === 0 ? 0 : this.pillFrames[i - 1].maxX + 2;
        const x1 = i === this.count - 1 ? this.controlSize.width : this.pillFrames[i].maxX + 2;
        return new CGRect(x0, 0, x1 - x0, this.size === MetalGlassSegmentSize.regular ? 25 : this.size.height);
    }

    labelTextBox(i) {
        const f = this.pillFrames[i];
        const w = this.textWidths[i];
        const x = f.minX + rounded((f.width - w) / 2 * 2) / 2;
        const top = Math.ceil((this.size.height - 13) / 2);
        return new CGRect(x, top, w, 13);
    }
}

class Latency {
    constructor() {
        this.press = 0.01819;
        this.releaseInFlight = 0.00568;
        this.releaseSettled = 0.01818;
        this.releaseSettledOther = 0.02443;
        this.releaseAfterDrag = 0.024;
        this.drag = 0.0011;
        this.animatedSelection = 0.0143;
        this.animatedSelectionFrames = 1;
        this.selectionJump = 0.0095;
        this.settleAge = 0.36;
        this.pressFrames = 2;
        this.releaseInFlightFrames = 0;
        this.releaseIdleFrames = 1;
        this.releaseRunningFrames = 2;
        this.releaseAfterDragFrames = 2;
        this.releaseStallFrames = 1;
        this.pressSettleEpsilon = 6.1e-4;
        this.pressAnimationEndLift = 0.6037;
        this.pressAnimationEndMove = 0.7853;
        this.pressAnimationEndWideMove = 1.1;
        this.wideWidthChange = 40.0;
    }
    clone() { return Object.assign(new Latency(), this); }
}

class FrameGrid {
    constructor(origin = 0, period = 0) {
        this.origin = origin;
        this.period = period;
        this.callbackWindow = 0.001;
        this.startOffset = 0.0;
        this.known = [];
        this.linkTimes = [];
        this.live = false;
    }

    static init$origin$period(origin, period) { return new FrameGrid(origin, period); }

    static init$targets(targets) {
        const ts = targets.slice().sort((a, b) => a - b);
        if (!(ts.length >= 2)) return null;
        let ds = [];
        for (let i = 1; i < ts.length; i++) ds.push(ts[i] - ts[i - 1]);
        ds = ds.filter(d => d > 1e-4).sort((a, b) => a - b);
        if (ds.length === 0) return null;
        const med = ds[idiv(ds.length, 2)];
        ds = ds.filter(d => Math.abs(d - med) < 0.25 * med);
        let p = ds.reduce((s, x) => s + x, 0) / Math.max(ds.length, 1);
        const k = ts.map(x => rounded((x - ts[0]) / p));
        const n = ts.length, sk = k.reduce((s, x) => s + x, 0), st = ts.reduce((s, x) => s + x, 0);
        let skk = 0;
        for (const x of k) skk = skk + x * x;
        let skt = 0;
        for (let i = 0; i < k.length; i++) skt = skt + k[i] * ts[i];
        const den = n * skk - sk * sk;
        if (den > 0) p = (n * skt - sk * st) / den;
        const g = new FrameGrid((st - p * sk) / n, p);
        g.known = ts;
        return g;
    }

    clone() {
        const g = Object.assign(Object.create(FrameGrid.prototype), this);
        g.known = this.known.slice();
        g.linkTimes = this.linkTimes.slice();
        return g;
    }
    equals(o) {
        return o instanceof FrameGrid && this.origin === o.origin && this.period === o.period && this.callbackWindow === o.callbackWindow
            && this.startOffset === o.startOffset && eq(this.known, o.known) && eq(this.linkTimes, o.linkTimes) && this.live === o.live;
    }

    knownIndex(x) {
        const known = this.known;
        const tol = smin(5e-4, this.period / 4);
        let lo = 0, hi = known.length;
        while (lo < hi) {
            const m = idiv(lo + hi, 2);
            if (known[m] < x - tol) lo = m + 1; else hi = m;
        }
        return lo < known.length && Math.abs(known[lo] - x) < tol ? lo : null;
    }

    linkSteps(a, b, rate) {
        if (this.linkTimes.length !== this.known.length) return null;
        const ia = this.knownIndex(a);
        if (ia === null) return null;
        const ib = this.knownIndex(b);
        if (ib === null) return null;
        return intTrunc(Math.floor((this.linkTimes[ib] - this.linkTimes[ia]) * rate));
    }

    frame$after(t) {
        const known = this.known;
        let lo = 0, hi = known.length;
        while (lo < hi) {
            const m = idiv(lo + hi, 2);
            if (known[m] <= t + 1e-6) lo = m + 1; else hi = m;
        }
        if (lo < known.length && (lo > 0 || known[lo] - t < 1.5 * this.period)) return known[lo];
        if (this.live) return Infinity;
        if (known.length > 0 && lo === known.length && Math.abs(known[known.length - 1] - t) < 1e-6) return t + this.period;
        return this.origin + (Math.floor((t + 1e-6 - this.origin) / this.period) + 1) * this.period;
    }

    frame$before(t) {
        const known = this.known;
        let lo = 0, hi = known.length;
        while (lo < hi) {
            const m = idiv(lo + hi, 2);
            if (known[m] <= t) lo = m + 1; else hi = m;
        }
        if (lo > 0 && (lo < known.length || t - known[lo - 1] < this.period)) return known[lo - 1];
        return this.origin + Math.floor((t - this.origin) / this.period) * this.period;
    }

    noteFrame(target, timestamp, p = null, limit = 512) {
        if (this.linkTimes.length !== this.known.length) {
            this.known = [];
            this.linkTimes = [];
        }
        this.live = true;
        if (p !== null && p > 0) {
            this.origin = target;
            this.period = p;
        }
        while (this.known.length > 0 && target <= this.known[this.known.length - 1] + 1e-6) {
            this.known.pop();
            this.linkTimes.pop();
        }
        this.known.push(target);
        this.linkTimes.push(timestamp);
        if (this.known.length > limit) {
            this.known.splice(0, this.known.length - limit);
            this.linkTimes.splice(0, this.linkTimes.length - limit);
        }
    }

    target(t, n) {
        const j = Math.ceil((t - this.callbackWindow - this.origin) / this.period) + 1;
        let t0 = this.origin + (j + n) * this.period;
        const known = this.known;
        if (known.length !== 0) {
            let lo = 0, hi = known.length;
            while (lo < hi) {
                const m = idiv(lo + hi, 2);
                if (known[m] < t0) lo = m + 1; else hi = m;
            }
            const predicted = t0;
            for (const i of [lo - 1, lo]) if (i >= 0 && i < known.length && Math.abs(known[i] - t0) < this.period / 2) t0 = known[i];
            if (this.live && t0 === predicted && lo < known.length) t0 = known[lo];
        }
        return t0 + this.startOffset;
    }

    deliveredTarget(t, n) {
        const u0 = this.origin + (Math.ceil((t - this.callbackWindow - this.origin) / this.period) + 1) * this.period;
        const known = this.known;
        let lo = 0, hi = known.length;
        while (lo < hi) {
            const m = idiv(lo + hi, 2);
            if (known[m] < u0 - this.period / 4) lo = m + 1; else hi = m;
        }
        if (!(lo < known.length && known[lo] - u0 < this.period / 2)) return this.target(t, n);
        if (lo + n < known.length) return known[lo + n] + this.startOffset;
        return known[known.length - 1] + (lo + n - known.length + 1) * this.period + this.startOffset;
    }

    delivered(target) {
        if (!this.live || this.known.length === 0) return false;
        return target <= this.known[this.known.length - 1] + 1e-6;
    }

    lastTarget(t) {
        const known = this.known;
        let lo = 0, hi = known.length;
        while (lo < hi) {
            const m = idiv(lo + hi, 2);
            if (known[m] <= t) lo = m + 1; else hi = m;
        }
        return lo > 0 ? known[lo - 1] : null;
    }
}

class FrameStart {
    constructor(receipt, count, offset = 0.0, stall = 0) {
        this.receipt = receipt;
        this.count = count;
        this.offset = offset;
        this.stall = stall;
    }
}

class LensState {
    constructor(rect, p, lifted, selected, platter, animating) {
        this.rect = rect;
        this.p = p;
        this.lifted = lifted;
        this.selected = selected;
        this.platter = platter;
        this.animating = animating;
        this.pillLayers = 1;
        this.clonesGrouped = false;
        this.lensScale = new CGSize(1, 1);
    }
    get labelScale() { return 1 + 0.1 * this.p; }
    clone() {
        const s = Object.assign(Object.create(LensState.prototype), this);
        s.rect = this.rect.clone();
        s.platter = this.platter.clone();
        s.lensScale = this.lensScale.clone();
        return s;
    }
}

export class MetalGlassSegmentedLens {
    constructor(layout, selected = 0) {
        this._frameGrid = null;
        this.latency = new Latency();
        this.clockQuantum = 1.0 / 300;
        this.onSelectionChange = null;
        this.pending = [];
        this.seq = 0;
        this.releaseSeq = 0;
        this.countsDeliveredFrames = true;
        this.pressing = false;
        this.releasedSelection = null;
        this.pressSeg = 0;
        this.pressX = 0.0;
        this.pressTxTime = -Infinity;
        this.pressSpring = MetalGlassSpring.lift;
        this.dragging = false;
        this.dragOffset = 0.0;
        this.morphed = false;
        this.trackWidth = 0.0;
        this.lastDrag = null;
        this.pressDoubled = false;
        this.pillStuck = false;
        this.hoverSeg = null;
        this.hoverTarget = null;
        this.hoverChanges = [];
        this.hoverFrames = 1;
        this.pillStaysAfterFlexDrop = true;
        this.clonesGrouped = false;
        this.stretch = new MetalGlassLensStretch();
        this.stretchEnabled = true;
        this.hidStallRepeat = true;
        this.stallTargets = [];
        this.settleEpsilon = 0.265;
        this.sizeSettleEpsilon = null;
        this.liftSettleEpsilon = 0.28;
        this.pressSlot = new CGRect(0, 0, 1, 1);

        this.layout = layout;
        const s = Math.max(0, Math.min(selected, layout.count - 1));
        this.selected = s;
        const r = layout.pillFrames.length === 0 ? CGRect.zero : layout.pillFrames[s];
        this.x = new MetalGlassSpringValue(r.minX);
        this.w = new MetalGlassSpringValue(r.width);
        this.h = new MetalGlassSpringValue(r.height);
        this.p = new MetalGlassSpringValue(0);
        this.cy = r.midY;
        this.platter = MetalGlassSegmentedLens.makePlatter(layout);
    }

    get frameGrid() { return this._frameGrid; }
    set frameGrid(newValue) {
        this._frameGrid = newValue;
        const g = this._frameGrid;
        if (g === null || g === undefined || !g.live) return;
        this.platter.follow(g);
        for (const change of this.hoverChanges) change.t = this.hoverTime(change.receipt);
        if (!this.pending.some(e => e.frame !== null)) return;
        for (const e of this.pending) {
            const f = e.frame;
            if (f !== null) e.t = this.startTarget(g, f.receipt, f.count, f.stall) + f.offset;
        }
        this.sortPending();
    }

    sortPending() {
        this.pending.sort((a, b) => {
            const less = (x, y) => (x.t !== y.t ? x.t < y.t : x.seq < y.seq);
            return less(a, b) ? -1 : less(b, a) ? 1 : 0;
        });
    }

    dragStart(t) {
        const g = this.frameGrid;
        if (g === null || !g.live) return t;
        return g.lastTarget(t) ?? t;
    }

    startTarget(g, t, n, stall = 0) {
        const shown = g.target(t, n + stall);
        return this.countsDeliveredFrames ? smax(shown, g.deliveredTarget(t, n)) : shown;
    }

    transactionTime(t, n, stall = 0, fallback) {
        const g = this.frameGrid;
        return g !== null && g !== undefined ? this.startTarget(g, t, n, stall) : (t + fallback);
    }

    get pillDoubled() { return this.pressDoubled || this.pillStuck || (this.hoverSeg !== null && this.hoverSeg === this.selected); }

    get stretchLaw() { return this.stretch.law; }
    set stretchLaw(newValue) { this.stretch.law = newValue; }

    stepStretch(t) {
        this.stretch.step(t, this.frameGrid, s => (this.x.direct ? this.x.value$at(s) : null));
    }

    startStretch(t) {
        if (!this.stretchEnabled || this.stretch.active) return;
        this.stretch.start(t, this.x.value$at(t), this.pressSlot, this.frameGrid);
    }

    static makePlatter(l) {
        const w = l.controlSize.width;
        const gw = MetalGlassPress.glowLevels(w);
        const platter = new MetalGlassPress(MetalGlassPress.pressedScale(w, l.size.height), gw.little, gw.big, MetalGlassSpring.flex(w), MetalGlassSpring.flex(w));
        platter.glowBaseSize = smin(90, 1.5 * l.size.height);
        platter.releaseCutoff = MetalGlassPress.releaseCutoff(w);
        return platter;
    }

    get platterPressLead() { return this.platter.pressLead; }
    set platterPressLead(newValue) { this.platter.pressLead = newValue; }

    get platterPresentationLead() { return this.frameGrid?.period ?? 1.0 / 160; }

    schedule(t, frame = null, f) {
        this.seq += 1;
        this.pending.push({ t, seq: this.seq, frame: frame ?? null, apply: f });
        this.sortPending();
    }

    pointerMoved(px, t) {
        this.advance(t);
        return this.setHover(this.layout.count > 0 && px >= 0 && px <= this.layout.controlSize.width ? this.layout.segment(px) : null, t);
    }

    pointerExited(t) {
        this.advance(t);
        return this.setHover(null, t);
    }

    setHover(seg, t) {
        if (seg === this.hoverTarget) return false;
        this.hoverTarget = seg;
        this.hoverChanges.push({ t: this.hoverTime(t), receipt: t, seg });
        return true;
    }

    hoverTime(t) {
        const g = this.frameGrid;
        return smax(t, g !== null ? g.target(t, this.hoverFrames) - g.period - 1e-4 : (t + this.hoverFrames / 160));
    }

    advance(t) {
        while (this.hoverChanges.length > 0 && this.hoverChanges[0].t <= t) {
            const first = this.hoverChanges.shift();
            this.hoverSeg = first.seg;
        }
        while (this.pending.length > 0 && this.pending[0].t <= t) {
            const first = this.pending.shift();
            this.stepStretch(first.t);
            first.apply(this, first.t);
        }
    }

    finishRelease() {
        const release = this.pending.find(e => e.seq === this.releaseSeq);
        if (release === undefined) return;
        this.advance(release.t);
    }

    retargetRect(r, s, t) {
        this.x.retarget(r.minX, s, t, this.clockQuantum);
        this.w.retarget(r.width, s, t, this.clockQuantum);
        this.h.retarget(r.height, s, t, this.clockQuantum);
        if (!(this.settleEpsilon > 0)) return;
        const xs = this.x.clone(), ws = this.w.clone(), hs = this.h.clone();
        const ex = !s.equals(MetalGlassSpring.move) ? this.liftSettleEpsilon : this.settleEpsilon;
        this.x.end(s.settleTime$eps$_(ex, tau => Math.abs(xs.displacement(tau))));
        const size = s.settleTime$eps$_(this.sizeSettleEpsilon ?? 2 * ex, tau => smax(Math.abs(ws.displacement(tau)), Math.abs(hs.displacement(tau))));
        this.w.end(size);
        this.h.end(size);
    }

    mouseDown(px, py = 0, t) {
        this.advance(t);
        if (!(this.layout.count > 0)) return;
        this.finishRelease();
        const layout = this.layout;
        const seg = layout.segment(px);
        this.pressing = true;
        this.pressSeg = seg;
        this.pressX = px;
        this.dragging = false;
        this.morphed = false;
        this.lastDrag = null;
        this.clonesGrouped = false;
        this.stretch.stop();
        this.platter.frameGrid = this.frameGrid === null ? null : this.frameGrid.clone();
        this.platter.press(new CGPoint(px, py), t);
        const sel = this.selected;
        const target = layout.lifted(layout.pressedFrame(seg, sel));
        const spring = seg === sel ? MetalGlassSpring.lift : MetalGlassSpring.move;
        this.trackWidth = target.width;
        this.pressSlot = layout.slotFrame(seg).offsetBy(-target.minX, 0);
        if (seg === sel) {
            const g = this.frameGrid;
            const tr = g !== null ? g.target(t, 0) - g.period : (t - 0.0006);
            const offset = -(g?.period ?? 0) - 1e-4;
            this.schedule(tr - 1e-4, new FrameStart(t, 0, offset), (m, _) => { m.pressDoubled = true; });
        }
        this.pressSpring = spring;
        this.schedule(this.transactionTime(t, this.latency.pressFrames, 0, this.latency.press), new FrameStart(t, this.latency.pressFrames), (m, ts) => {
            m.retargetRect(target, spring, ts);
            m.p.retarget(1, spring, ts, m.clockQuantum);
            m.pressTxTime = ts;
        });
    }

    mouseDragged(px, py = 0, t) {
        this.advance(t);
        if (!this.pressing) return;
        if (this.hoverTarget !== null) this.pointerMoved(px, t);
        this.platter.drag(new CGPoint(px, py), t);
        const layout = this.layout;
        const cw = layout.controlSize.width;
        if (!this.dragging) {
            this.dragging = true;
            const lens = layout.lifted(layout.pressedFrame(this.pressSeg, this.selected));
            this.dragOffset = lens.midX - this.pressX;
        }
        const ts = t + this.latency.drag;
        const tw = this.trackWidth;
        this.schedule(ts, null, (m, _) => { m.clonesGrouped = true; });
        if (px > cw + 10 || px < -10) {
            if (!this.morphed) {
                this.morphed = true;
                const end = px > cw ? layout.count - 1 : 0;
                const target = layout.lifted(layout.pressedFrame(end, this.selected));
                this.schedule(ts, null, (m, tt) => {
                    m.startStretch(tt);
                    m.retargetRect(target, MetalGlassSpring.move, m.dragStart(tt));
                });
            }
            return;
        }
        const wasMorphed = this.morphed;
        this.morphed = false;
        let c = rounded(px * 2) / 2 + this.dragOffset;
        const lo = layout.lifted(layout.pressedFrame(0, this.selected)).minX;
        const hi = layout.lifted(layout.pressedFrame(layout.count - 1, this.selected)).maxX;
        const cmin = lo + tw / 2, cmax = smax(cmin, hi - tw / 2);
        c = smin(smax(c, cmin), cmax);
        let v;
        const ld = this.lastDrag;
        if (ld !== null && t > ld.t) v = (c - ld.c) / (t - ld.t); else v = 0;
        this.lastDrag = { t, c };
        const cc = c;
        this.schedule(ts, null, (m, tt) => {
            if (wasMorphed) m.w.retarget(tw, MetalGlassSpring.move, m.dragStart(tt), m.clockQuantum);
            const wn = m.w.value$at(tt);
            m.startStretch(tt);
            m.x.set(cc - wn / 2, v, tt);
        });
    }

    mouseUp(px, py = 0, t) {
        this.advance(t);
        if (!this.pressing) return;
        if (this.hoverTarget !== null) this.pointerMoved(px, t);
        this.pressing = false;
        this.platter.frameGrid = this.frameGrid === null ? null : this.frameGrid.clone();
        this.platter.endPress(new CGPoint(px, py), t);
        const flexDropped = this.platter.droppedOnRelease && this.pillStaysAfterFlexDrop && this.hoverTarget !== null;
        const layout = this.layout;
        const latency = this.latency;
        let newSel, spring, txAt, frames;
        let stall = latency.releaseStallFrames;
        let inFlight = false;
        const wasDragging = this.dragging;
        if (this.dragging) {
            const c = this.lastDrag?.c ?? px;
            newSel = this.morphed ? (px > layout.controlSize.width ? layout.count - 1 : 0) : layout.segment(c);
            spring = MetalGlassSpring.move;
            frames = latency.releaseAfterDragFrames;
            txAt = this.transactionTime(t, frames, stall, latency.releaseAfterDrag);
        } else {
            newSel = this.pressSeg;
            spring = MetalGlassSpring.drop;
            const age = t - (this.pending.length === 0 ? this.pressTxTime : this.transactionTime(t, latency.pressFrames, 0, latency.press));
            const pEnd = this.pressSpring.settleTime$d0$v0$eps(-1, 0, latency.pressSettleEpsilon);
            const wide = Math.abs(layout.pillFrames[this.pressSeg].width - layout.pillFrames[this.selected].width) > latency.wideWidthChange;
            const animEnd = this.pressSpring.equals(MetalGlassSpring.lift) ? latency.pressAnimationEndLift : (wide ? latency.pressAnimationEndWideMove : latency.pressAnimationEndMove);
            if (age < pEnd) {
                inFlight = true;
                frames = latency.releaseInFlightFrames;
                stall = 0;
                txAt = this.transactionTime(t, frames, 0, latency.releaseInFlight);
            } else if (age < animEnd) {
                frames = latency.releaseRunningFrames;
                txAt = this.transactionTime(t, frames, stall, latency.releaseSettledOther);
            } else {
                frames = latency.releaseIdleFrames;
                txAt = this.transactionTime(t, frames, stall, latency.releaseSettled);
            }
        }
        const target = layout.pillFrames[newSel];
        this.releasedSelection = newSel;
        this.schedule(txAt, new FrameStart(t, frames, 0, stall), (m, ts) => {
            m.pending = [];
            if (m.x.direct) {
                const xv = m.x.value$at(ts);
                m.x = new MetalGlassSpringValue(xv);
                m.x.set(xv, 0, ts);
                m.x.direct = false;
            }
            m.pressDoubled = false;
            m.pillStuck = flexDropped;
            m.stretch.release(ts, MetalGlassSpring.move, m.clockQuantum, m.frameGrid);
            m.retargetRect(target, spring, ts);
            m.p.retarget(0, spring, ts, m.clockQuantum);
            if (m.selected !== newSel) {
                m.selected = newSel;
                m.onSelectionChange?.(newSel);
            }
        });
        this.releaseSeq = this.seq;
        this.dragging = false;
        this.morphed = false;
        const g = this.frameGrid;
        if (g !== null && this.hidStallRepeat) {
            this.stallTargets = this.stallTargets.filter(x => !(x < t - 1));
            if (inFlight || wasDragging) this.stallTargets.push(g.target(t, 2));
            else this.stallTargets.push(g.target(t, 1), g.target(t, 2));
        }
    }

    cancel(t) {
        this.advance(t);
        if (!this.pressing) return;
        this.pressing = false;
        this.dragging = false;
        this.morphed = false;
        this.platter.frameGrid = this.frameGrid === null ? null : this.frameGrid.clone();
        this.platter.endPress(this.platter.pointer.clone(), t);
        const target = this.layout.pillFrames[this.selected];
        const frames = this.latency.releaseInFlightFrames;
        this.schedule(this.transactionTime(t, frames, 0, this.latency.releaseInFlight), new FrameStart(t, frames), (m, ts) => {
            m.pending = [];
            m.pressDoubled = false;
            m.x.direct = false;
            m.retargetRect(target, MetalGlassSpring.drop, ts);
            m.p.retarget(0, MetalGlassSpring.drop, ts, m.clockQuantum);
        });
        this.releaseSeq = this.seq;
    }

    setSelected(i, animated, t, frames = null) {
        this.advance(t);
        if (!(i >= 0 && i < this.layout.count)) return;
        this.finishRelease();
        this.selected = i;
        const r = this.layout.pillFrames[i];
        if (animated) {
            const fallback = this.latency.animatedSelection;
            const start = frames !== null ? this.transactionTime(t, frames, 0, fallback) : (t + fallback);
            this.schedule(start, frames !== null ? new FrameStart(t, frames) : null, (m, ts) => { m.retargetRect(r, MetalGlassSpring.move, ts); });
        } else {
            this.schedule(t + this.latency.selectionJump, null, (m, _) => {
                m.x = new MetalGlassSpringValue(r.minX);
                m.w = new MetalGlassSpringValue(r.width);
                m.h = new MetalGlassSpringValue(r.height);
            });
        }
    }

    setLayout(l, s = null) {
        this.layout = l;
        this.selected = Math.max(0, Math.min(s ?? this.selected, l.count - 1));
        const r = l.pillFrames.length === 0 ? CGRect.zero : l.pillFrames[this.selected];
        this.x = new MetalGlassSpringValue(r.minX);
        this.w = new MetalGlassSpringValue(r.width);
        this.h = new MetalGlassSpringValue(r.height);
        this.p = new MetalGlassSpringValue(0);
        this.cy = r.midY;
        this.pending = [];
        this.pressing = false;
        this.dragging = false;
        this.morphed = false;
        this.pressDoubled = false;
        this.pillStuck = false;
        this.hoverSeg = null;
        this.hoverTarget = null;
        this.hoverChanges = [];
        this.stretch.stop();
        const lead = this.platter.pressLead;
        this.platter = MetalGlassSegmentedLens.makePlatter(l);
        this.platter.pressLead = lead;
    }

    state(t) {
        const st = this.liveState(t);
        const g = this.frameGrid;
        if (g !== null && this.stallTargets.some(x => Math.abs(x - g.period - t) < g.period / 2)) {
            st.platter = this.platter.state(t + this.platterPresentationLead - g.period);
        }
        return st;
    }

    liveState(t) {
        this.advance(t);
        this.stepStretch(t);
        const rate = this.clockQuantum > 0 ? rounded(1 / this.clockQuantum) : 0;
        const n = s => (rate > 0 ? (this.frameGrid?.linkSteps(s.startTime, t, rate) ?? null) : null);
        const x = this.x, w = this.w, h = this.h;
        let xv = x.value$at$steps(t, n(x)), wv = w.value$at$steps(t, n(w)), hv = h.value$at$steps(t, n(h));
        const pRaw = this.p.value$at$steps(t, n(this.p));
        const pv = smin(1, smax(0, pRaw));
        const dropping = this.p.target === 0;
        if (this.settleEpsilon === 0 && dropping && pRaw < 0.052 && !this.pressing) {
            const dx = Math.abs(xv - x.target), dw = Math.abs(wv - w.target), dh = Math.abs(hv - h.target);
            if (smax(smax(dx, dw), dh) < 0.62) {
                xv = x.target;
                wv = w.target;
                hv = h.target;
            }
        }
        const lifted = this.pressing || this.pending.length !== 0 || !dropping || pRaw >= 6e-4;
        const yh = this.settleEpsilon > 0 && !h.direct ? (x.ended$at$steps(t, n(x)) ? h.target : h.rawValue$at$steps(t, n(h))) : hv;
        let rect = new CGRect(xv, this.cy - yh / 2, wv, hv);
        let lensScale = new CGSize(1, 1);
        const now = lifted && this.stretch.active ? this.stretch.values(t, this.frameGrid, this.frameGrid?.live === true ? n : null) : { delta: 0, offset: 0 };
        if (!lifted) this.stretch.stop();
        const stretched = now.delta !== 0 || now.offset !== 0;
        if (stretched && wv > 1) {
            const sx = 1 + now.delta / this.stretch.slot.width, sy = 1 - now.delta / this.stretch.slot.height;
            rect = new CGRect(xv - now.offset, this.cy - hv * sy / 2, wv * sx, hv * sy);
            lensScale = new CGSize(sx, sy);
        }
        const pl = this.platter.state(t + this.platterPresentationLead);
        const moving = this.pending.length !== 0 || this.hoverChanges.length !== 0 || this.pressing || stretched
            || !(x.isSettled(t) && w.isSettled(t) && h.isSettled(t)) || pRaw >= 6e-4 || pl.active;
        const st = new LensState(rect, lifted ? pv : 0, lifted, this.selected, pl, moving);
        st.pillLayers = this.pillDoubled ? 2 : 1;
        if (!lifted) this.clonesGrouped = false;
        st.clonesGrouped = lifted && this.clonesGrouped;
        st.lensScale = lensScale;
        return st;
    }
}
MetalGlassSegmentedLens.Latency = Latency;
MetalGlassSegmentedLens.FrameGrid = FrameGrid;
MetalGlassSegmentedLens.FrameStart = FrameStart;
MetalGlassSegmentedLens.State = LensState;

export class MetalGlassTintRule {
    static lumaWeights = [0.2126, 0.7152, 0.0722];
    static nonKeyMatrix = [0.763779998, 0.214508116, 0.021711912,
        0.063790202, 0.914557517, 0.021652289,
        0.06374377, 0.214596272, 0.721660018];
    static achromaticChroma = 3.5e-4;

    static matrix(color, dark, clear, keyWindow = true) {
        const c = color.slice(0, 3), alpha = color.length > 3 ? color[3] : 1;
        const m = new Array(20).fill(0);
        m[18] = alpha;
        if (c.length !== 3) return m;
        if (!keyWindow && !clear) {
            for (let i = 0; i < 3; i++) {
                for (let j = 0; j < 3; j++) m[i * 5 + j] = MetalGlassTintRule.nonKeyMatrix[i * 3 + j];
                m[i * 5 + 4] = dark ? 0.1 : -0.1;
            }
            return m;
        }
        const mx = seqMax(c) ?? 0, mn = seqMin(c) ?? 0, l = (mx + mn) / 2;
        if (mx - mn < MetalGlassTintRule.achromaticChroma) {
            const s = 0.3125 / (1 + 0.05 * l * (1 - l));
            for (let i = 0; i < 3; i++) {
                m[i * 5 + i] = s;
                m[i * 5 + 4] = s * (3.8 * l - 0.8);
            }
            return m;
        }
        const d = smin(l, 1 - l), sat = d > 0 ? (mx - mn) / (2 * d) : 0;
        const u = c.map(x => (x - l) * 2 / (mx - mn));
        const hsl = (lv, sv) => u.map(x => smin(1, smax(0, lv + sv * smin(lv, 1 - lv) * x)));
        const [ya, a, yb, b] = (dark && !clear)
            ? [0.15, c, 0.75, hsl(1.1 * l, 0.95 * sat)]
            : [0.15, hsl(0.6 * l, 1.2 * sat), 1, c];
        for (let i = 0; i < 3; i++) {
            const k = (b[i] - a[i]) / (yb - ya);
            for (let j = 0; j < 3; j++) m[i * 5 + j] = k * MetalGlassTintRule.lumaWeights[j];
            m[i * 5 + 4] = a[i] - ya * k;
        }
        return m;
    }

    static tint(color, dark, clear = false, keyWindow = true) {
        return new MetalGlassTint(MetalGlassTintRule.matrix(color, dark, clear, keyWindow), 1.2, [-1, 0, 10], [1, 1, 0], dark ? 0 : -0.5);
    }
}
