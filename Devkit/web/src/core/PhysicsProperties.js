import { K } from './Value.js';

const f = Math.fround;

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const UINT32_MAX = 4294967295;
const EPSILON = f(0.000001);

function zero() { return [0, 0, 0]; }
function sub(a, b) { return [f(a[0] - b[0]), f(a[1] - b[1]), f(a[2] - b[2])]; }
function scale(a, s) { return [f(a[0] * s), f(a[1] * s), f(a[2] * s)]; }
function divide(a, s) { return [f(a[0] / s), f(a[1] / s), f(a[2] / s)]; }
function negate(a) { return [f(0 - a[0]), f(0 - a[1]), f(0 - a[2])]; }
function abs(a) { return a.map(x => (x < 0 ? -x : x)); }
function sum(a) { let r = -0; for (const x of a) r = f(r + x); return r; }
function lengthSquared(a) { return sum([f(a[0] * a[0]), f(a[1] * a[1]), f(a[2] * a[2])]); }
function length(a) { return f(Math.sqrt(lengthSquared(a))); }
function cross(a, b) {
    return [f(f(a[1] * b[2]) - f(a[2] * b[1])), f(f(a[2] * b[0]) - f(a[0] * b[2])), f(f(a[0] * b[1]) - f(a[1] * b[0]))];
}

export class LoomPhysicsMaterial {
    constructor(name) {
        let values;
        switch (name) {
            case 'rubber': values = [1.1, 0.85, 0.78]; break;
            case 'ice': values = [0.92, 0.025, 0.08]; break;
            case 'wood': values = [0.65, 0.55, 0.22]; break;
            case 'metal': values = [7.8, 0.35, 0.15]; break;
            case 'jelly': values = [1, 0.75, 0.05]; break;
            default: values = [1, 0.6, 0];
        }
        this.density = f(values[0]);
        this.friction = f(values[1]);
        this.restitution = f(values[2]);
    }

    clone() {
        const m = Object.create(LoomPhysicsMaterial.prototype);
        m.density = this.density;
        m.friction = this.friction;
        m.restitution = this.restitution;
        return m;
    }

    static bits(value, fallback) {
        const n = value?.asDouble ?? null;
        if (n === null || !Number.isFinite(n)) return fallback;
        return Math.trunc(smin(smax(n, 0), UINT32_MAX));
    }

    static pairs(value) {
        const list = value?.asList ?? null;
        if (list === null) return [];
        const out = [];
        for (const pair of list.slice(0, 16)) {
            const p = pair.asList;
            if (p === null || p.length !== 2) continue;
            out.push([LoomPhysicsMaterial.bits(p[0], 0), LoomPhysicsMaterial.bits(p[1], 0)]);
        }
        return out;
    }

    static pairMatches(pairs, a, b) {
        return pairs.some(p => ((a & p[0]) !== 0 && (b & p[1]) !== 0) || ((a & p[1]) !== 0 && (b & p[0]) !== 0));
    }

    static number(value, fallback, range) {
        const n = value?.asDouble ?? null;
        if (n === null || !Number.isFinite(n)) return fallback;
        return smin(smax(f(n), range.lowerBound), range.upperBound);
    }

    static vector(value, dimensions, limit = 100_000) {
        const a = value?.asList ?? null;
        if (a === null || a.length !== dimensions) return null;
        const range = { lowerBound: f(-limit), upperBound: f(limit) };
        return [LoomPhysicsMaterial.number(a[0], 0, range), LoomPhysicsMaterial.number(a[1], 0, range),
            dimensions === 3 ? LoomPhysicsMaterial.number(a[2], 0, range) : 0];
    }
}

export class LoomPhysicsFieldKind {
    constructor(name) { this.name = name; this.rawValue = name; Object.freeze(this); }
    static gravity = new LoomPhysicsFieldKind('gravity');
    static wind = new LoomPhysicsFieldKind('wind');
    static magnet = new LoomPhysicsFieldKind('magnet');
    static drag = new LoomPhysicsFieldKind('drag');
    static buoyancy = new LoomPhysicsFieldKind('buoyancy');
    static vortex = new LoomPhysicsFieldKind('vortex');
    static allCases = Object.freeze([LoomPhysicsFieldKind.gravity, LoomPhysicsFieldKind.wind, LoomPhysicsFieldKind.magnet,
        LoomPhysicsFieldKind.drag, LoomPhysicsFieldKind.buoyancy, LoomPhysicsFieldKind.vortex]);
    static fromRaw(raw) { return LoomPhysicsFieldKind.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }
}

export class LoomPhysicsField {
    static get Kind() { return LoomPhysicsFieldKind; }

    constructor(kind, center, halfSize, radius, vector, strength, mask) {
        this.kind = kind;
        this.center = center;
        this.halfSize = halfSize;
        this.radius = radius;
        this.vector = vector;
        this.strength = strength;
        this.mask = mask;
    }

    clone() { return this; }

    static parse(value, dimensions) {
        const list = value?.asList ?? null;
        if (list === null) return [];
        const out = [];
        for (const field of list.slice(0, 16)) {
            if (field.k !== K.record) continue;
            const r = field.v;
            const name = r.get('case')?.asString ?? null;
            if (name === null) continue;
            const kind = LoomPhysicsFieldKind.fromRaw(name);
            if (kind === null) continue;
            const center = LoomPhysicsMaterial.vector(r.get('center'), dimensions) ?? zero();
            const size = LoomPhysicsMaterial.vector(r.get('size'), dimensions);
            const vector = kind === LoomPhysicsFieldKind.vortex && dimensions === 2 ? zero() : LoomPhysicsMaterial.vector(r.get('vector'), dimensions) ?? zero();
            const radius = LoomPhysicsMaterial.number(r.get('radius'), 0, { lowerBound: 0, upperBound: 100_000 });
            const strength = LoomPhysicsMaterial.number(r.get('strength'), 1, { lowerBound: -20_000, upperBound: 20_000 });
            const mask = LoomPhysicsMaterial.bits(r.get('mask'), UINT32_MAX);
            out.push(new LoomPhysicsField(kind, center, size === null ? null : scale(abs(size), 0.5), radius, vector, strength, mask));
        }
        return out;
    }

    acceleration(point, velocity, gravity, category) {
        if (((this.mask & category) >>> 0) === 0) return zero();
        const delta = sub(this.center, point);
        if (this.halfSize !== null) {
            const d = abs(delta);
            if (d[0] > this.halfSize[0] || d[1] > this.halfSize[1] || d[2] > this.halfSize[2]) return zero();
        }
        const distanceSquared = lengthSquared(delta);
        const radius = this.radius;
        if (radius > 0 && distanceSquared > f(radius * radius)) return zero();
        const strength = this.strength;
        switch (this.kind) {
            case LoomPhysicsFieldKind.gravity: return sub(this.vector, gravity);
            case LoomPhysicsFieldKind.wind: return scale(this.vector, strength);
            case LoomPhysicsFieldKind.magnet: {
                if (!(distanceSquared > EPSILON)) return zero();
                const distance = f(Math.sqrt(distanceSquared));
                const falloff = radius > 0 ? f(1 - f(distance / radius)) : 1;
                return scale(delta, f(f(strength * falloff) / distance));
            }
            case LoomPhysicsFieldKind.drag: return scale(velocity, -smin(smax(strength, 0), 60));
            case LoomPhysicsFieldKind.buoyancy: return sub(scale(negate(gravity), strength), scale(velocity, 2));
            case LoomPhysicsFieldKind.vortex: {
                if (!(distanceSquared > EPSILON)) return zero();
                const distance = f(Math.sqrt(distanceSquared));
                const falloff = radius > 0 ? f(1 - f(distance / radius)) : 1;
                const len = length(this.vector);
                const axis = len > EPSILON ? divide(this.vector, len) : [0, 0, 1];
                const swirl = cross(axis, negate(delta));
                const swirlLength = length(swirl);
                if (!(swirlLength > EPSILON)) return zero();
                return scale(swirl, f(f(strength * falloff) / swirlLength));
            }
        }
        return zero();
    }
}
