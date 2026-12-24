import { CGPoint } from './geometry.js';
import { rounded } from './swift.js';
import { U64, splitMix64Unit, U64Constants } from './u64.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class FireTimerGeometry {
    constructor(side, origin, radius) {
        this.side = side;
        this.origin = origin;
        this.radius = radius;
    }

    clone() { return new FireTimerGeometry(this.side, this.origin.clone(), this.radius); }
    equals(o) { return o instanceof FireTimerGeometry && this.side === o.side && this.origin.equals(o.origin) && this.radius === o.radius; }

    get center() { return new CGPoint(this.side / 2, this.side / 2); }

    head(angle) {
        const center = this.center;
        return new CGPoint(center.x + Math.cos(angle) * this.radius, center.y + Math.sin(angle) * this.radius);
    }

    static make(size, lineWidth) {
        const diameter = size.width - 8;
        const side = diameter + 7;
        return new FireTimerGeometry(side, new CGPoint(size.width - side, rounded((size.height - side) / 2)), smax(0, (diameter - lineWidth / 2) / 2));
    }
}

export class FireTimerTiming {
    static share(remaining, timeout) {
        return smax(0, smin(0.99, remaining / timeout));
    }

    static angle(share) {
        return -Math.PI / 2 + 2 * Math.PI * (1 - share);
    }

    static longitude(angle) {
        return angle - Math.PI / 2 + Math.PI / 6;
    }
}

export class FireTimerCountdown {
    constructor() {
        this.pauseStart = null;
        this.pausedTotal = 0.0;
    }

    clone() {
        const c = new FireTimerCountdown();
        c.pauseStart = this.pauseStart;
        c.pausedTotal = this.pausedTotal;
        return c;
    }
    equals(o) { return o instanceof FireTimerCountdown && this.pauseStart === o.pauseStart && this.pausedTotal === o.pausedTotal; }

    retime(paused, now) {
        this.pausedTotal = 0;
        this.pauseStart = paused ? now : null;
    }

    setPaused(paused, now) {
        if (paused) {
            this.pauseStart = now;
        } else if (this.pauseStart !== null) {
            this.pausedTotal += now - this.pauseStart;
            this.pauseStart = null;
        }
    }

    remaining(deadline, timeout, now) {
        if (!Number.isFinite(deadline)) return timeout;
        const held = this.pausedTotal + (this.pauseStart !== null ? now - this.pauseStart : 0);
        return smin(timeout, smax(0, deadline - now + held));
    }
}

export class FireTimerPace {
    static delay(remaining, timeout, radius, scale, wall, colorCount, perSecondStep) {
        if (!(remaining > 0)) return null;
        const pixelsPerSecond = 2 * Math.PI * radius * scale / timeout;
        const hold = remaining - 0.99 * timeout;
        let delay = hold > 0 ? hold : pixelsPerSecond > 0 ? 0.5 / pixelsPerSecond : remaining;
        const steps = perSecondStep * 255;
        if (colorCount > 1 && steps > 0) {
            const perStep = timeout / steps;
            delay = smin(delay, perStep <= 1 ? rounded(wall, 'down') + 1.001 - wall : perStep);
        }
        return smax(1.0 / 120, smin(delay, remaining));
    }
}

export class FireTimerWake {
    static due(now, deadline, timeout, remaining, hasEvents, halfSent, timeoutSent, paused) {
        if (!hasEvents) return null;
        let due = Infinity;
        if (!halfSent) due = smin(due, deadline - timeout / 2);
        if (!timeoutSent && !paused) due = smin(due, now + remaining);
        return Number.isFinite(due) ? due : null;
    }

    static events(now, deadline, timeout, remaining, hasEvents, halfSent, timeoutSent, paused) {
        if (!hasEvents) return { half: false, timeout: false };
        return { half: !halfSent && now >= deadline - timeout / 2 - 0.001, timeout: !timeoutSent && !paused && remaining <= 0.001 };
    }
}

export class FireTimerEvent {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static half = new FireTimerEvent('half', 'half');
    static timeout = new FireTimerEvent('timeout', 'timeout');
    static allCases = Object.freeze([FireTimerEvent.half, FireTimerEvent.timeout]);
    static fromRaw(raw) { return FireTimerEvent.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }
}

export class FireTimerState {
    constructor() {
        this.deadline = 0.0;
        this.timeout = 0.0;
        this.paused = false;
        this.countdown = new FireTimerCountdown();
        this.sent = new Set();
        this.started = false;
    }

    clone() {
        const c = new FireTimerState();
        c.deadline = this.deadline;
        c.timeout = this.timeout;
        c.paused = this.paused;
        c.countdown = this.countdown.clone();
        c.sent = new Set(this.sent);
        c.started = this.started;
        return c;
    }

    set(deadline, timeout, paused, restart = false, now) {
        const retimed = restart || !this.started || deadline !== this.deadline || timeout !== this.timeout;
        if (!(retimed || paused !== this.paused)) return false;
        if (retimed) {
            this.countdown.retime(paused, now);
            this.sent = new Set();
        } else {
            this.countdown.setPaused(paused, now);
        }
        this.started = true;
        this.deadline = deadline;
        this.timeout = timeout;
        this.paused = paused;
        return true;
    }

    get timed() { return this.timeout > 0 && this.deadline > 0 && Number.isFinite(this.timeout) && !Number.isNaN(this.deadline); }
    get counting() { return this.timed && Number.isFinite(this.deadline); }

    remaining(now) {
        return this.timed ? this.countdown.remaining(this.deadline, this.timeout, now) : 0;
    }

    due(now, hasEvents) {
        if (!this.counting) return null;
        return FireTimerWake.due(now, this.deadline, this.timeout, this.remaining(now), hasEvents,
            this.sent.has(FireTimerEvent.half), this.sent.has(FireTimerEvent.timeout), this.paused);
    }

    events(now, hasEvents) {
        if (!this.counting) return [];
        const due = FireTimerWake.events(now, this.deadline, this.timeout, this.remaining(now), hasEvents,
            this.sent.has(FireTimerEvent.half), this.sent.has(FireTimerEvent.timeout), this.paused);
        const events = (due.half ? [FireTimerEvent.half] : []).concat(due.timeout ? [FireTimerEvent.timeout] : []);
        for (const e of events) this.sent.add(e);
        return events;
    }
}

export class FireTimerBlend {
    constructor(components) {
        this.components = components;
        let delta = 0.0, opacityDelta = 0.0;
        for (let i = 0; i + 1 < components.length; i++) {
            const from = components[i], to = components[i + 1];
            if (from == null || to == null) continue;
            opacityDelta = smax(opacityDelta, Math.abs(from[3] - to[3]));
            delta = smax(smax(smax(delta, Math.abs(from[0] - to[0])), Math.abs(from[1] - to[1])), Math.abs(from[2] - to[2]));
        }
        const intervals = Math.max(1, components.length - 1);
        this.perSecondStep = delta * intervals;
        this.redrawStep = smax(delta, opacityDelta) * intervals;
    }

    static progress(deadline, timeout, wall) {
        if (!(Number.isFinite(deadline) && deadline > 0 && timeout > 0)) return null;
        return 1 - (rounded(deadline, 'down') - rounded(wall, 'down')) / timeout;
    }

    at(progress) {
        const components = this.components;
        if (!(components.length > 1)) return { index: 0, color: components.length !== 0 ? components[0] ?? null : null };
        const place = smax(0, smin(1, progress)) * (components.length - 1);
        const index = Math.min(Math.trunc(place), components.length - 2);
        const from = components[index], to = components[index + 1];
        if (from == null || to == null) return { index, color: null };
        const t = place - index;
        return { index, color: from.map((f, i) => (1 - t) * f + t * to[i]) };
    }
}

class Spark {
    constructor(position, opacity) { this.position = position; this.opacity = opacity; }
    clone() { return new Spark(this.position.clone(), this.opacity); }
    equals(o) { return o instanceof Spark && this.position.equals(o.position) && this.opacity === o.opacity; }
}

const RATE = 60.0;
const LIFETIME = 0.895;
const LIFETIME_RANGE = 0.495;
const VELOCITY = 6.6;
const VELOCITY_RANGE = 0.6;
const SPREAD = 140 * Math.PI / 180;
const FADE = 1.12;

function intExactly(d) { return Number.isFinite(d) && Math.abs(d) < 2 ** 63 ? d : null; }

function signed(seed) {
    const unit = splitMix64Unit(seed);
    seed.add(U64Constants.GOLDEN);
    return unit * 2 - 1;
}

export class FireTimerEmitter {
    static Spark = Spark;
    static get rate() { return RATE; }
    static get lifetime() { return LIFETIME; }
    static get lifetimeRange() { return LIFETIME_RANGE; }
    static get velocity() { return VELOCITY; }
    static get velocityRange() { return VELOCITY_RANGE; }
    static get spread() { return SPREAD; }
    static get fade() { return FADE; }

    static diameter(lineWidth) { return lineWidth / 2 + 0.15; }

    static sparks(geometry, timeout, remaining) {
        if (!(timeout > 0 && remaining > 0 && remaining <= 0.99 * timeout)) return [];
        const elapsed = timeout - remaining, oldest = smax(0.01 * timeout, elapsed - LIFETIME - LIFETIME_RANGE);
        const first = intExactly(rounded(oldest * RATE, 'up')), last = intExactly(rounded(elapsed * RATE, 'down'));
        if (first === null || last === null || !(first <= last)) return [];
        const out = [];
        for (let index = first; index <= last; index++) {
            const birth = index / RATE, age = elapsed - birth;
            const seed = U64.ofInt(index);
            const opacity = 1 - FADE * age;
            if (!(age <= LIFETIME + LIFETIME_RANGE * signed(seed) && opacity > 0)) continue;
            const angle = FireTimerTiming.angle(FireTimerTiming.share(timeout - birth, timeout)), head = geometry.head(angle);
            const direction = FireTimerTiming.longitude(angle) + SPREAD / 2 * signed(seed), distance = (VELOCITY + VELOCITY_RANGE * signed(seed)) * age;
            out.push(new Spark(new CGPoint(head.x + Math.cos(direction) * distance, head.y + Math.sin(direction) * distance), opacity));
        }
        return out;
    }
}
