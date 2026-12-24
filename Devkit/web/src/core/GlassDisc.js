import { CGPoint } from './geometry.js';
import { LoomGlassWaveRandom, LoomGlassWaveSpec, LoomGlassWaveModel } from './GlassWave.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const POINT_COUNT = 8;
const CENTRE_SCALE = 0.45;
const NEAR_SCALE = 0.57 * 1.1;
const FAR_SCALE = 0.45 * (1 + Math.sqrt(5)) * (1 + Math.sqrt(5)) / 4;
const LEVEL_SMOOTHING = 0.9;
const RESTING_PRESENCE = 0.75;
const PRESENCE_IN = 0.35, PRESENCE_OUT = 0.15;
const HANDLE = (() => {
    const angle = 2 * Math.PI / POINT_COUNT;
    return 4 / 3 * Math.tan(angle / 4) / Math.sin(angle / 2) / 2;
})();

class Ring {
    constructor(from, to) {
        this.from = from;
        this.to = to;
        this.elapsed = 0;
        this.duration = 1 / 0.9;
        this.peak = 0;
    }

    clone() {
        const r = new Ring(this.from, this.to);
        r.elapsed = this.elapsed;
        r.duration = this.duration;
        r.peak = this.peak;
        return r;
    }
}

export class LoomGlassDiscModel {
    static get pointCount() { return POINT_COUNT; }
    static get sampleCount() { return 256; }
    static get centreScale() { return CENTRE_SCALE; }
    static get nearScale() { return NEAR_SCALE; }
    static get farScale() { return FAR_SCALE; }
    static get levelSmoothing() { return LEVEL_SMOOTHING; }
    static get restingPresence() { return RESTING_PRESENCE; }
    static get presenceIn() { return PRESENCE_IN; }
    static get presenceOut() { return PRESENCE_OUT; }
    static get handle() { return HANDLE; }

    constructor(seed = null) {
        const random = new LoomGlassWaveRandom(seed);
        this.rings = [0, 1].map(() => {
            const from = LoomGlassDiscModel.points(random);
            return new Ring(from, LoomGlassDiscModel.points(random));
        });
        this.random = random;
        this.presenceFrom = RESTING_PRESENCE;
        this.presenceElapsed = 0;
        this.presence = RESTING_PRESENCE;
        this.target = 0;
        this.level = 0;
        this.active = false;
        this.settled = true;
    }

    clone() {
        const m = Object.create(LoomGlassDiscModel.prototype);
        Object.assign(m, this);
        m.rings = this.rings.map(r => r.clone());
        m.random = this.random.clone();
        return m;
    }

    static side(disc) {
        const reach = disc / CENTRE_SCALE * FAR_SCALE * 1.05;
        return 2 * Math.ceil(reach / 2 + (LoomGlassWaveSpec.shadowDrop + 3 * LoomGlassWaveSpec.shadowBlur + LoomGlassWaveSpec.rimWidth * 0.5));
    }

    setLevel(value) {
        this.target = smin(1, smax(Number.isFinite(value) ? value : 0, 0));
        for (const ring of this.rings) ring.peak = smax(ring.peak, this.target);
    }

    setActive(value) {
        if (value === this.active) return;
        this.active = value;
        this.settled = false;
        this.presenceFrom = this.presence;
        this.presenceElapsed = 0;
    }

    advance(seconds) {
        const smoothing = Math.pow(LEVEL_SMOOTHING, seconds * 60);
        this.level = this.level * smoothing + this.target * (1 - smoothing);
        for (const ring of this.rings) {
            ring.elapsed += seconds;
            while (ring.elapsed >= ring.duration) {
                ring.elapsed -= ring.duration;
                ring.from = ring.to;
                ring.to = LoomGlassDiscModel.points(this.random);
                ring.duration = 1 / (0.9 + 3.1 * ring.peak);
                ring.peak = 0;
            }
        }
        const duration = this.active ? PRESENCE_IN : PRESENCE_OUT, goal = this.active ? 1 : RESTING_PRESENCE;
        this.presenceElapsed = smin(duration, this.presenceElapsed + seconds);
        this.presence = this.presenceFrom + (goal - this.presenceFrom) * LoomGlassWaveModel.ease(this.presenceElapsed / duration);
        this.settled = !this.active && this.presenceElapsed >= duration;
    }

    static points(random) {
        const angle = 2 * Math.PI / POINT_COUNT, jitter = angle * 0.1, least = 1 / 1.1;
        const start = angle * random.next();
        const out = [];
        for (let i = 0; i < POINT_COUNT; i++) {
            const radius = (least + random.next() * (1 - least)) / 2;
            const step = angle + angle * (jitter * random.next() - jitter * 0.5);
            const phase = start + i * step;
            out.push(new CGPoint(Math.sin(phase) * radius, Math.cos(phase) * radius));
        }
        return out;
    }

    parameters(disc, flat) {
        const f = Math.fround;
        const circle = [];
        for (let i = 0; i < POINT_COUNT; i++) {
            const angle = 2 * Math.PI * i / POINT_COUNT;
            circle.push(new CGPoint(Math.sin(angle) / 2, Math.cos(angle) / 2));
        }
        const still = new Ring(circle, circle);
        const outer = (NEAR_SCALE + (FAR_SCALE - NEAR_SCALE) * this.level) * this.presence;
        const shapes = flat ? [[still, CENTRE_SCALE], [still, CENTRE_SCALE], [still, CENTRE_SCALE]]
            : [[this.rings[0], outer], [this.rings[1], Math.sqrt(CENTRE_SCALE * outer)], [still, CENTRE_SCALE]];
        const out = [];
        for (const [ring, scale] of shapes) {
            for (const p of ring.from) out.push(f(p.x), f(p.y));
            for (const p of ring.to) out.push(f(p.x), f(p.y));
            out.push(f(LoomGlassWaveModel.ease(smax(0, smin(1, ring.elapsed / ring.duration)))), f(scale));
        }
        out.push(f(disc / CENTRE_SCALE), f(HANDLE));
        return out;
    }
}
