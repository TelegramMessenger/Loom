import { Range, eq, utf8 } from '../core/swift.js';
import { U64 } from '../core/u64.js';
import { Value } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { NodeKind } from '../core/Document.js';
import { Ink, Log } from './Theme.js';

export class Spark {
    constructor(fields) {
        this.x = 0.0;
        this.y = 0.0;
        this.scale = 1.0;
        this.turn = 0.0;
        this.ink = Ink.clear;
        if (fields) Object.assign(this, fields);
    }
    clone() { return new Spark(this); }
    equals(o) { return o instanceof Spark && this.x === o.x && this.y === o.y && this.scale === o.scale && this.turn === o.turn && this.ink.equals(o.ink); }
}

const GOLDEN = new U64(0x9E3779B9, 0x7F4A7C15);
const CELL = new U64(0x9E3779B9, 0x7F4A7C15);
const NUMBER = new U64(0xD1B54A32, 0xD192ED03);
const MIX1 = new U64(0xBF58476D, 0x1CE4E5B9);
const MIX2 = new U64(0x94D049BB, 0x133111EB);
const FNV_OFFSET = new U64(0xcbf29ce4, 0x84222325);
const FNV_PRIME = new U64(0x00000100, 0x000001b3);

class Random {
    constructor(seed, cell, number) {
        this.state = seed.clone().xor(U64.ofInt(cell).mul(CELL)).xor(U64.ofInt(number).mul(NUMBER));
    }

    next() {
        this.state.add(GOLDEN);
        const z = this.state.clone();
        z.xor(z.clone().shr(30)).mul(MIX1);
        z.xor(z.clone().shr(27)).mul(MIX2);
        z.xor(z.clone().shr(31));
        return z.unit;
    }

    signed() { return this.next() * 2 - 1; }
}

class Run {
    constructor(from, base, length) {
        this.from = from;
        this.base = base;
        this.length = length;
    }
}

class Cell {
    constructor() {
        this.rate = 10.0;
        this.life = 2.0;
        this.lifeRange = 0.0;
        this.velocity = 40.0;
        this.velocityRange = 0.0;
        this.direction = -Math.PI / 2;
        this.spread = 0.0;
        this.spin = 0.0;
        this.spinRange = 0.0;
        this.scale = 1.0;
        this.scaleRange = 0.0;
        this.scaleSpeed = 0.0;
        this.alphaSpeed = 0.0;
        this.alphaRange = 0.0;
        this.ax = 0.0;
        this.ay = 0.0;
        this.colorRange = 0.0;
        this.explicitInk = null;
        this.keys = [];
    }
    get longest() { return this.life + this.lifeRange; }
}

const CELLS = 16;
const LONGEST = 600.0;

export class Particles {
    static most = 1500.0;
    static frame = 1.0 / 60;

    constructor() {
        this.sparks = [];
        this.ranges = [];
        this.names = [];
        this.sides = [];
        this.tinted = [];
        this.cells = [];
        this.runs = [];
        this.shape = Value.null;
        this.paletteColors = new Map();
        this.dark = false;
        this.foreground = null;
        this.foregroundInk = new Ink(1, 1, 1);
        this.playing = false;
        this.since = 0.0;
        this.seed = new U64();
        this.duration = null;
        this.form = 'point';
        this.mode = 'volume';
    }

    static of(e) {
        const particles = e.renderObject instanceof Particles ? e.renderObject : new Particles();
        e.renderObject = particles;
        return particles;
    }

    static field(v, name) { return v.asRecord?.get(name) ?? null; }

    static number(v, name) { return Particles.field(v, name)?.asFiniteDouble ?? null; }

    static image(e) { return e.kind === NodeKind.particles ? e.style.image : ''; }

    static native(e) { return Particles.image(e).endsWith('.sks') || Particles.field(e.style.particles, 'engine')?.text === 'spritekit'; }

    static shape(e) {
        const r = e.style.particles.asRecord;
        if (r === null) return Value.list([e.style.particles, Value.string(Particles.image(e))]);
        const copy = r.clone();
        for (const key of ['playing', 'x', 'y', 'width', 'height']) copy.set(key, null);
        return Value.list([Value.record(copy), Value.string(Particles.image(e))]);
    }

    static keys(v, palette) {
        const r = v.asRecord;
        const items = r?.get('colors')?.asList ?? null;
        if (items === null || items.length === 0 || items.length > 64) return [];
        let times = items.map((_, i) => items.length === 1 ? 0 : i / (items.length - 1));
        const given = r.get('times')?.asList ?? null;
        if (given !== null && given.length === items.length) {
            times = given.map(g => Math.min(Math.max(g.asFiniteDouble ?? 0, 0), 1));
            for (let i = 1; i < times.length; i++) times[i] = Math.max(times[i], times[i - 1]);
        }
        const inks = items.map(item => palette.ink$_$_(ColorRef.init$_(item), 'white'));
        const seen = [];
        inks.forEach((ink, i) => { if (ink.a > 0) seen.push(i); });
        for (let i = 0; i < inks.length; i++) {
            if (inks[i].a !== 0 || seen.length === 0) continue;
            let near = seen[0];
            for (const j of seen) if (Math.abs(j - i) < Math.abs(near - i)) near = j;
            inks[i] = inks[near].opaque(0);
        }
        return times.map((at, i) => ({ at, ink: inks[i] }));
    }

    static sample(keys, t) {
        if (keys.length === 0) return Ink.clear;
        const first = keys[0], last = keys[keys.length - 1];
        if (t <= first.at) return first.ink;
        for (let i = 1; i < keys.length; i++) {
            if (!(t <= keys[i].at)) continue;
            const a = keys[i - 1], b = keys[i];
            return b.at > a.at ? a.ink.mixed(b.ink, (t - a.at) / (b.at - a.at)) : b.ink;
        }
        return last.ink;
    }

    build(e, palette) {
        const v = e.style.particles;
        let specs = [v];
        const list = Particles.field(v, 'cells')?.asList ?? null;
        if (list !== null && list.length > 0) specs = list.slice(0, CELLS);
        const keys = Particles.keys(v, palette);
        this.names = [];
        this.sides = [];
        this.cells = specs.map(spec => {
            const n = (name, d) => Particles.number(spec, name) ?? Particles.number(v, name) ?? d;
            const radians = (name, d) => n(name, d) * Math.PI / 180;
            const cell = new Cell();
            cell.rate = Math.max(0, n('birthRate', 10));
            cell.life = Math.min(Math.max(0, n('lifetime', 2)), LONGEST);
            cell.lifeRange = Math.min(Math.max(0, n('lifetimeRange', 0)), LONGEST);
            cell.velocity = n('velocity', 40);
            cell.velocityRange = n('velocityRange', 0);
            cell.direction = radians('direction', -90);
            cell.spread = radians('emissionRange', 0);
            cell.spin = radians('spin', 0);
            cell.spinRange = radians('spinRange', 0);
            cell.scale = n('scale', 1);
            cell.scaleRange = n('scaleRange', 0);
            cell.scaleSpeed = n('scaleSpeed', 0);
            cell.ax = n('xAcceleration', 0);
            cell.ay = n('yAcceleration', 0);
            if (keys.length === 0) {
                const value = Particles.field(spec, 'color') ?? Particles.field(v, 'color');
                const color = value === null ? null : ColorRef.init$_(value);
                cell.explicitInk = color === null ? null : palette.ink$_$_(color, 'white');
                cell.alphaSpeed = n('alphaSpeed', 0);
                cell.alphaRange = n('alphaRange', 0);
                cell.colorRange = n('colorRange', 0);
            }
            cell.keys = keys;
            this.names.push((Particles.field(spec, 'image') ?? Particles.field(v, 'image'))?.text ?? Particles.image(e));
            this.sides.push(n('size', 8));
            return cell;
        });
        const duration = Particles.number(v, 'duration');
        this.duration = duration === null ? null : duration > 0 ? Math.min(duration, LONGEST) : null;
        const live = this.cells.reduce((sum, c) => sum + c.rate * Math.max(this.duration ?? c.longest, 0.01), 0);
        if (live > Particles.most) for (const c of this.cells) c.rate *= Particles.most / live;
        this.form = Particles.field(v, 'shape')?.text ?? 'point';
        this.mode = Particles.field(v, 'mode')?.text ?? 'volume';
        const seed = FNV_OFFSET.clone();
        for (const byte of utf8(e.style.id)) seed.xor(new U64(0, byte)).mul(FNV_PRIME);
        this.seed = seed;
    }

    place(r) {
        const mode = this.mode;
        switch (this.form) {
            case 'line':
                return { x: mode === 'points' ? (r.next() < 0.5 ? -0.5 : 0.5) : r.next() - 0.5, y: 0 };
            case 'rectangle': case 'cuboid':
                switch (mode) {
                    case 'points': return { x: r.next() < 0.5 ? -0.5 : 0.5, y: r.next() < 0.5 ? -0.5 : 0.5 };
                    case 'outline': {
                        const t = r.next() * 4, u = t - Math.floor(t) - 0.5;
                        switch (Math.trunc(t)) {
                            case 0: return { x: u, y: -0.5 };
                            case 1: return { x: 0.5, y: u };
                            case 2: return { x: -u, y: 0.5 };
                            default: return { x: -0.5, y: -u };
                        }
                    }
                    default: return { x: r.next() - 0.5, y: r.next() - 0.5 };
                }
            case 'circle': case 'sphere': {
                const angle = mode === 'points' ? Math.floor(r.next() * 4) * Math.PI / 2 : r.next() * 2 * Math.PI;
                const reach = mode === 'points' || mode === 'outline' ? 0.5 : 0.5 * Math.sqrt(r.next());
                return { x: Math.cos(angle) * reach, y: Math.sin(angle) * reach };
            }
            default:
                return { x: 0, y: 0 };
        }
    }

    update(e, palette, time, size) {
        this.sparks = [];
        this.ranges = [];
        this.tinted = [];
        if (Particles.native(e)) {
            Log.note('particles with SpriteKit');
            return false;
        }
        const v = e.style.particles, now = Particles.shape(e);
        const restart = !now.equals(this.shape) || time < this.since;
        const rebuild = restart || palette.isDark !== this.dark || !eq(palette.colors, this.paletteColors);
        if (rebuild) this.build(e, palette);
        const color = e.style.foreground ?? null;
        if ((rebuild || !eq(color, this.foreground)) && this.cells.some(c => c.explicitInk === null && c.keys.length === 0)) {
            this.foregroundInk = palette.ink$_$_(color, 'white');
        }
        this.shape = now;
        this.paletteColors = new Map(palette.colors);
        this.dark = palette.isDark;
        this.foreground = color;
        if (restart) {
            this.since = time;
            this.runs = [];
            this.playing = false;
        }
        const play = Particles.field(v, 'playing')?.isTruthy ?? true;
        if (play && !this.playing) {
            const last = this.runs.length > 0 ? this.runs[this.runs.length - 1] : null;
            this.runs.push(new Run(time, last !== null ? last.base + last.length : 0, this.duration ?? Infinity));
        } else if (!play && this.playing && this.runs.length > 0) {
            const last = this.runs[this.runs.length - 1];
            last.length = Math.min(last.length, time - last.from);
        }
        this.playing = play;
        const longest = this.cells.length === 0 ? 0 : Math.max(...this.cells.map(c => c.longest));
        while (this.runs.length > 1 && this.runs[0].from + this.runs[0].length < time - longest) this.runs.shift();
        const width = size.width, height = size.height;
        const cx = width * (Particles.number(v, 'x') ?? 0.5), cy = height * (Particles.number(v, 'y') ?? 0.5);
        const w = width * (Particles.number(v, 'width') ?? 1), h = height * (Particles.number(v, 'height') ?? 1);
        const white = new Ink(1, 1, 1);
        let alive = false;
        this.cells.forEach((cell, index) => {
            const baseInk = cell.explicitInk ?? this.foregroundInk, inks = cell.keys.length === 0 ? [baseInk] : cell.keys.map(k => k.ink);
            this.tinted.push(cell.colorRange !== 0 || inks.some(i => !i.opaque(1).equals(white)));
            const first = this.sparks.length;
            for (const run of this.runs) {
                if (!(cell.rate > 0)) continue;
                const end = Math.min(run.length, time - run.from), begin = Math.max(0, time - run.from - cell.longest);
                if (!(end >= begin)) continue;
                const low = Math.ceil((run.base + begin) * cell.rate), high = Math.floor((run.base + end) * cell.rate);
                if (!(low <= high)) continue;
                for (let number = low; number <= high; number++) {
                    if (!(this.sparks.length < Particles.most)) break;
                    const born = number / cell.rate - run.base;
                    const age = time - run.from - born;
                    const r = new Random(this.seed, index, number);
                    const life = Math.max(0.01, cell.life + cell.lifeRange * r.signed());
                    if (!(born < run.length && age >= 0 && age < life)) continue;
                    alive = true;
                    const speed = cell.velocity + cell.velocityRange * r.signed(), angle = cell.direction + cell.spread * r.signed();
                    const spot = this.place(r);
                    const turn = (cell.spin + cell.spinRange * r.signed()) * age;
                    const scale = cell.scale + cell.scaleRange * r.signed() + cell.scaleSpeed * age;
                    let ink = Particles.sample(cell.keys, age / life);
                    if (cell.keys.length === 0) {
                        const unit = d => Math.min(Math.max(d, 0), 1);
                        const spread = cell.colorRange;
                        const red = unit(baseInk.r + spread * r.signed()), green = unit(baseInk.g + spread * r.signed()), blue = unit(baseInk.b + spread * r.signed());
                        ink = new Ink(red, green, blue, unit(baseInk.a + cell.alphaRange * r.signed() + cell.alphaSpeed * age));
                    }
                    if (!(scale > 0 && ink.a > 0.001)) continue;
                    this.sparks.push(new Spark({
                        x: cx + spot.x * w + Math.cos(angle) * speed * age + cell.ax * age * age / 2,
                        y: cy + spot.y * h + Math.sin(angle) * speed * age + cell.ay * age * age / 2, scale, turn, ink,
                    }));
                }
            }
            this.ranges.push(new Range(first, this.sparks.length));
        });
        const lastRun = this.runs.length > 0 ? this.runs[this.runs.length - 1] : null;
        const emitting = this.playing && this.cells.some(c => c.rate > 0) && lastRun !== null && time < lastRun.from + lastRun.length;
        return emitting || alive;
    }
}

export class ParticleOverlay {
    constructor(owner) {
        this.owner = owner;
        this.turn = 0;
        this.dust = null;
        this.particles = null;
    }
}
