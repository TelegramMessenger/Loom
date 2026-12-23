import { CGPoint, CGRect } from './geometry.js';
import { K } from './Value.js';
import { ColorRef } from './Style.js';
import { eq, rounded, Int } from './swift.js';
import { U64 } from './u64.js';
import { LoomPieChartSimulation } from './PieChartSimulation.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class PieChartCount {
    constructor(value, time) {
        this.value = value;
        this.time = time;
    }
    clone() { return new PieChartCount(this.value, this.time); }
    equals(o) { return o instanceof PieChartCount && this.value === o.value && this.time === o.time; }
}

class Item {
    constructor(id, count, color, badge = null, particle = null) {
        this.id = id;
        this.count = count;
        this.color = color;
        this.badge = badge;
        this.particle = particle;
    }
    clone() { return new Item(this.id, this.count, this.color, this.badge, this.particle); }
    equals(o) {
        return o instanceof Item && this.id === o.id && this.count === o.count && eq(this.color, o.color) && eq(this.badge, o.badge)
            && eq(this.particle, o.particle);
    }
}

function firstWins(pairs) {
    const m = new Map();
    for (const [k, v] of pairs) if (!m.has(k)) m.set(k, v);
    return m;
}

export class PieChartModel {
    static Count = PieChartCount;
    static Item = Item;

    constructor(items = []) {
        this.items = items;
        this.text = '';
        this.stroke = null;
        this.strokeWidth = 1;
        this.textColor = null;
        this.labelColor = null;
        this.tooltipTint = null;
        this.dark = false;
        this.particleScale = 2;
    }

    clone() { const c = Object.assign(Object.create(PieChartModel.prototype), this); c.items = this.items.map(i => i.clone()); return c; }
    equals(o) {
        return o instanceof PieChartModel && eq(this.items, o.items) && this.text === o.text && eq(this.stroke, o.stroke)
            && this.strokeWidth === o.strokeWidth && eq(this.textColor, o.textColor) && eq(this.labelColor, o.labelColor)
            && eq(this.tooltipTint, o.tooltipTint) && this.dark === o.dark && this.particleScale === o.particleScale;
    }

    static items(value, color, badge, particle) {
        const out = [];
        (value.asList ?? []).forEach((entry, index) => {
            if (entry.k !== K.record) return;
            const fields = entry.v;
            const d = fields.get('count')?.asDouble ?? null;
            const count = d === null ? 0 : (Number.isFinite(d) ? Math.trunc(smax(0, smin(9.2e18, d))) : 0);
            const id = fields.get('id');
            const c = fields.get('color');
            const b = fields.get('badge');
            const p = fields.get('particle')?.asString ?? null;
            out.push(new Item(id != null ? id.text : String(index), count, color(c != null ? ColorRef.init$_(c) : null),
                b != null ? badge(b) : null, p === null ? null : (p.length === 0 ? null : particle(p))));
        });
        return out;
    }

    shown(item, counting) {
        return counting.get(item.id)?.value ?? item.count;
    }

    counts(previous, counting, animated) {
        const updated = new Map(counting);
        const old = firstWins(previous.items.map(i => [i.id, i]));
        for (const item of this.items) {
            const prev = old.get(item.id);
            if (prev !== undefined) {
                if (prev.equals(item)) continue;
                const c = updated.get(item.id);
                if (c !== undefined) {
                    updated.set(item.id, new PieChartCount(c.value, 0));
                } else if (animated) {
                    updated.set(item.id, new PieChartCount(prev.count, 0));
                }
            } else if (animated) {
                updated.set(item.id, new PieChartCount(0, 0));
            }
        }
        if (previous.items.length === 0 && this.items.length !== 0) {
            const average = this.items.reduce((s, i) => s + i.count, 0) / this.items.length;
            const mean = Math.trunc(smin(9.2e18, average));
            for (const item of this.items) updated.set(item.id, new PieChartCount(mean, 0));
        }
        const valid = new Set(this.items.map(i => i.id));
        const out = new Map();
        for (const [k, v] of updated) if (valid.has(k)) out.set(k, v);
        return out;
    }

    stepCount(counting) {
        const targets = firstWins(this.items.map(i => [i.id, i.count]));
        for (const [key, value] of Array.from(counting)) {
            const target = targets.get(key);
            if (target === undefined) continue;
            const d = target - value.value;
            const time = value.time + 0.016 / 3;
            const result = d * LoomPieChartSimulation.easeInOut(time);
            const current = Math.trunc(result < 0 ? Math.floor(result) : Math.ceil(result));
            if (current === 0) {
                counting.delete(key);
            } else {
                counting.set(key, new PieChartCount(value.value + current, time));
            }
        }
    }

    item(point, size, slice) {
        const id = this.click(point, size, slice);
        if (id === null) return null;
        return this.items.find(i => i.id === id) ?? null;
    }

    click(point, size, slice) {
        const slices = [];
        for (const i of this.items) { const s = slice(i.id); if (s != null) slices.push(s); }
        return LoomPieChartSimulation.hitSliceId(point, size, this.strokeWidth, slices);
    }
}

export class PieChartSector {
    constructor(index, count, start, end, radius) {
        this.index = index;
        this.count = count;
        this.start = start;
        this.end = end;
        this.radius = radius;
    }
    clone() { return new PieChartSector(this.index, this.count, this.start, this.end, this.radius); }
    equals(o) {
        return o instanceof PieChartSector && this.index === o.index && this.count === o.count && this.start === o.start
            && this.end === o.end && this.radius === o.radius;
    }

    get middle() { return (this.start + this.end) / 2; }
}

export class PieChartCountUp {
    static rate = 60.0;

    constructor() {
        this.counts = new Map();
        this.steps = 0;
        this.start = 0.0;
    }

    clone() { const c = new PieChartCountUp(); c.counts = new Map(this.counts); c.steps = this.steps; c.start = this.start; return c; }

    get isRunning() { return this.counts.size !== 0; }

    cancel() { this.counts = new Map(); }

    begin(model, previous, animated, time) {
        this.counts = model.counts(previous, this.counts, animated);
        if (!this.isRunning) return;
        this.start = time;
        this.steps = 1;
        model.stepCount(this.counts);
    }

    advance(model, time) {
        if (!this.isRunning) return false;
        const raw = rounded((time - this.start) * PieChartCountUp.rate + 0.0001, 'down');
        if (!Number.isFinite(raw)) return false;
        const due = 1 + Math.trunc(smax(0, smin(Int.max - 2, raw)));
        if (!(due > this.steps)) return false;
        while (this.steps < due && this.isRunning) {
            model.stepCount(this.counts);
            this.steps += 1;
        }
        return true;
    }
}

export class PieChartHover {
    constructor() {
        this.ids = [];
        this.frames = 1;
        this.selection = [];
        this.shrinks = [];
        this.start = 0.0;
    }

    clone() {
        const c = new PieChartHover();
        c.ids = this.ids.slice(); c.frames = this.frames; c.selection = this.selection.slice(); c.shrinks = this.shrinks.slice(); c.start = this.start;
        return c;
    }

    frame(time) {
        if (!(this.frames > 1)) return 0;
        const raw = rounded((time - this.start) * LoomPieChartSimulation.hoverRate + 0.0001, 'down');
        if (!Number.isFinite(raw)) return raw > 0 ? this.frames - 1 : 0;
        return Math.trunc(smax(0, smin(this.frames - 1, raw)));
    }

    isRunning(time) {
        return this.frames > 1 && time < this.start + (this.frames - 1) / LoomPieChartSimulation.hoverRate;
    }

    shrink(index, frame) { return index < this.ids.length ? this.shrinks[frame * this.ids.length + index] : 0; }

    retarget(ids, selected, time) {
        const row = this.frame(time) * this.ids.length;
        const previous = firstWins(this.ids.map((element, offset) => [element, row + offset]));
        const at = (list, id) => { const p = previous.get(id); return p === undefined ? 0 : list[p]; };
        const index = selected === null ? -1 : ids.indexOf(selected);
        const result = LoomPieChartSimulation.simulate(ids.map(id => at(this.selection, id)), ids.map(id => at(this.shrinks, id)),
            index < 0 ? null : index);
        this.ids = ids.slice();
        this.selection = result.selection;
        this.shrinks = result.radius;
        this.frames = result.count;
        this.start = time;
    }

    finish(time) { this.start = time - this.frames / LoomPieChartSimulation.hoverRate; }
}

const fontFraction = Math.PI / 4;

export class PieChartLayout {
    static initialAngle = Math.PI / 3;
    static side = 200;

    constructor(size, strokeWidth) {
        this.size = size;
        this.strokeWidth = strokeWidth;
        this.center = new CGPoint(100, 100);
    }

    get chartFrame() { return new CGRect(this.size.width / 2 - 100, this.size.height / 2 - 100, PieChartLayout.side, PieChartLayout.side); }
    get innerRadius() { return smin(this.size.width, this.size.height) / 5; }
    get baseRadius() { return smin(this.size.width, this.size.height) / 2 - this.strokeWidth - 8; }

    radius(shrink, visibleCount) {
        return smax(this.innerRadius, visibleCount > 1 ? this.baseRadius - 5 * shrink : this.baseRadius);
    }

    sectors(model, counting, shrink) {
        const counts = model.items.map(i => model.shown(i, counting));
        const visible = counts.reduce((s, c) => (c > 0 ? s + 1 : s), 0);
        const total = counts.reduce((s, c) => (c > 0 ? s + c : s), 0);
        const sectors = [];
        let start = PieChartLayout.initialAngle;
        counts.forEach((count, index) => {
            if (!(count > 0)) return;
            const end = start + 2 * Math.PI * (count / total);
            sectors.push(new PieChartSector(index, count, start, end, this.radius(shrink(index), visible)));
            start = end;
        });
        return { sectors, total };
    }

    offset(radius) {
        const diagramRadius = radius - 5;
        return diagramRadius / 2 + diagramRadius / 2 * (1 - fontFraction) + 15;
    }

    percentage(count, total) {
        const fraction = count / total;
        return fraction >= 0.04 && fraction !== 1 ? `${Math.trunc(count * 100 / total)}%` : null;
    }

    label(middle, r) {
        const fontSize = Math.floor(4 + (r / 7 - 4) * fontFraction);
        const offset = this.offset(r);
        return [fontSize, new CGPoint(this.center.x + Math.cos(middle) * offset, this.center.y + Math.sin(middle) * offset)];
    }

    tooltipOrigin(slice) {
        const offset = this.offset(this.baseRadius);
        const center = new CGPoint(this.size.width / 2, this.size.height / 2);
        const angle = (slice.start + slice.end) / 2;
        const vector = new CGPoint(Math.cos(angle), Math.sin(angle));
        return new CGPoint(Math.floor(vector.x * offset + center.x + vector.x * 5), Math.floor(vector.y * offset + center.y + vector.y * 5));
    }
}

class Life {
    constructor(velocity, alpha, scale) {
        this.velocity = velocity;
        this.alpha = alpha;
        this.scale = scale;
    }
    get duration() { return (110 - this.start) / this.velocity; }
    get start() { return 0.4 * 105; }
}

class Track {
    constructor(direction, cycle) {
        this.direction = direction;
        this.cycle = cycle;
        this.total = cycle.reduce((s, l) => s + l.duration, 0);
    }

    at(time) {
        let left = time % this.total;
        if (left < 0) left += this.total;
        for (const life of this.cycle) {
            if (left < life.duration) return { life, distance: life.start + life.velocity * left };
            left -= life.duration;
        }
        return { life: this.cycle[0], distance: this.cycle[0].start };
    }

    point(offset) {
        return new CGPoint(100 + this.direction.x * offset, 100 + this.direction.y * offset);
    }

    frames(body) {
        let t = 0;
        for (const life of this.cycle) {
            body(life, this.point(life.start), this.point(110), t / this.total, (t + life.duration) / this.total);
            t += life.duration;
        }
        return this.total;
    }
}

const GOLDEN = new U64(0x9E3779B9, 0x7F4A7C15);
const MIX1 = new U64(0xBF58476D, 0x1CE4E5B9);
const MIX2 = new U64(0x94D049BB, 0x133111EB);
class Seeded {
    constructor(state) { this.state = state; }
    next() {
        this.state.add(GOLDEN);
        const z = this.state.clone();
        z.xor(z.clone().shr(30)).mul(MIX1);
        z.xor(z.clone().shr(27)).mul(MIX2);
        return z.xor(z.clone().shr(31));
    }
}

const TWO53 = 9007199254740992;
function lessThan(w, hi, lo) { return w.hi < hi || (w.hi === hi && w.lo < lo); }

function randomHalfOpen(lower, upper, g) {
    const delta = upper - lower;
    for (;;) {
        const rand = g.next().low53;
        const randFloat = delta * (rand * (Number.EPSILON / 2)) + lower;
        if (randFloat !== upper) return randFloat;
    }
}

function nextBelowTwo53PlusOne(g) {
    const product = r => {
        const shifted = r.clone().shl(53);
        const low = shifted.clone().add(r);
        const carry = lessThan(low, shifted.hi, shifted.lo) ? 1 : 0;
        const high = r.hi * 2097152 + (r.lo >>> 11) + carry;
        return { low, high };
    };
    let m = product(g.next());
    if (lessThan(m.low, 0x200000, 1)) {
        while (lessThan(m.low, 0x1FFFFF, 0xFFFFF801)) m = product(g.next());
    }
    return m.high;
}

function randomClosed(lower, upper, g) {
    const delta = upper - lower;
    const rand = nextBelowTwo53PlusOne(g);
    if (rand === TWO53) return upper;
    return delta * (rand * (Number.EPSILON / 2)) + lower;
}

let tracks = null;

export const PieChartParticles = Object.freeze({
    Life,
    Track,
    count: 24,
    instances: 8,
    lives: 8,
    delay: 0.37,
    lead: 997,

    get tracks() {
        if (tracks !== null) return tracks;
        const g = new Seeded(new U64(0x50494543, 0x48415254));
        const { count, instances, lives } = PieChartParticles;
        tracks = [];
        for (let i = 0; i < Math.trunc(count / instances); i++) {
            const angle = i / count * Math.PI * 2;
            const cycle = [];
            for (let j = 0; j < lives; j++) {
                const velocity = randomHalfOpen(20.0, 40.0, g);
                const alpha = Math.fround(randomHalfOpen(0.1, 0.4, g));
                const scale = randomClosed(0.5, 1.0, g) * 0.22;
                cycle.push(new Life(velocity, alpha, scale));
            }
            tracks.push(new Track(new CGPoint(Math.cos(angle), Math.sin(angle)), cycle));
        }
        return tracks;
    },
});
