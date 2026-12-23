import { U64, splitMix64Unit } from './u64.js';
import { idiv } from './swift.js';
import { Value, K } from './Value.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const hypotF = new Float64Array(1);
const hypotU = new BigUint64Array(hypotF.buffer);
const SPLIT = 134217729;
function sq(x) {
    const xc = x * SPLIT;
    const xh = x - xc + xc;
    const xl = x - xh;
    const hi = x * x;
    const lo = xh * xh - hi + 2 * xh * xl + xl * xl;
    return [hi, lo];
}
export function hypot(x, y) {
    hypotF[0] = x;
    let ux = hypotU[0] & 0x7fffffffffffffffn;
    hypotF[0] = y;
    let uy = hypotU[0] & 0x7fffffffffffffffn;
    if (ux < uy) {
        const t = ux;
        ux = uy;
        uy = t;
    }
    const ex = Number(ux >> 52n);
    const ey = Number(uy >> 52n);
    hypotU[0] = ux;
    x = hypotF[0];
    hypotU[0] = uy;
    y = hypotF[0];
    if (ey === 0x7ff) return y;
    if (ex === 0x7ff || uy === 0n) return x;
    if (ex - ey > 64) return x + y;
    let z = 1;
    if (ex > 0x3ff + 510) {
        z = 2 ** 700;
        x *= 2 ** -700;
        y *= 2 ** -700;
    } else if (ey < 0x3ff - 450) {
        z = 2 ** -700;
        x *= 2 ** 700;
        y *= 2 ** 700;
    }
    const [hx, lx] = sq(x);
    const [hy, ly] = sq(y);
    return z * Math.sqrt(ly + lx + hy + hx);
}

class Term {
    static size = Object.freeze({ $: 'size' });
    static distance(_0, _1) { return { $: 'distance', _0, _1 }; }
    static room(_0) { return { $: 'room', _0 }; }
    static gap(spacing, overlap, cap) { return { $: 'gap', spacing, overlap, cap }; }
    static balance(_0, _1) { return { $: 'balance', _0, _1 }; }
    static align(_0) { return { $: 'align', _0 }; }
    static noise(_0) { return { $: 'noise', _0 }; }
}

class Weighted {
    constructor(term, weight, times) {
        this.term = term;
        this.weight = weight;
        this.times = times;
    }
    clone() { return new Weighted(this.term, this.weight, this.times); }
}

export class LoomDiscPlacement {
    static cellLimit = 20000;
    static obstacleLimit = 64;
    static workLimit = 2000000;
    static Term = Term;
    static Weighted = Weighted;

    constructor(width, height, xs, ys, rects, discs) {
        this.width = width;
        this.height = height;
        this.xs = xs;
        this.ys = ys;
        this.rects = rects;
        this.discs = discs;
    }

    clone() { return new LoomDiscPlacement(this.width, this.height, this.xs.slice(), this.ys.slice(), this.rects.slice(), this.discs.slice()); }

    static call(spec) {
        if (spec.k !== K.record) return Value.null;
        const r = spec.v;
        const size = LoomDiscPlacement.numbers(r.get('size'));
        if (size === null || size.length !== 2 || !(size[0] > 0) || !(size[1] > 0)) return Value.null;
        const rectList = LoomDiscPlacement.boxes(r.get('rects'), 4);
        if (rectList === null) return Value.null;
        const discList = LoomDiscPlacement.boxes(r.get('discs'), 3);
        if (discList === null) return Value.null;
        const points = LoomDiscPlacement.candidates(r, size[0], size[1]);
        if (points === null) return Value.null;
        const [xs, ys] = points;
        const placement = new LoomDiscPlacement(size[0], size[1], xs, ys, rectList, discList);
        const terms = LoomDiscPlacement.weighted(r.get('terms')) ?? [];
        if (!(xs.length * (idiv(rectList.length, 4) + idiv(discList.length, 3) * (2 + terms.length)) <= LoomDiscPlacement.workLimit)) return Value.null;
        const modeValue = r.get('mode');
        const mode = modeValue == null ? null : modeValue.asString;
        switch (mode) {
            case 'nearest': {
                const to = LoomDiscPlacement.numbers(r.get('to'));
                if (to === null || to.length !== 2) return Value.null;
                const inset = doubleField(r, 'inset');
                if (inset === null) return Value.null;
                const clearance = doubleField(r, 'clearance');
                if (clearance === null) return Value.null;
                const reach = doubleField(r, 'reach');
                const found = placement.nearest(to[0], to[1], reach, inset, clearance);
                return found === null ? Value.null : Value.list([Value.double(found[0]), Value.double(found[1])]);
            }
            case 'best': {
                const limit = doubleField(r, 'limit');
                if (limit === null) return Value.null;
                const minimum = doubleField(r, 'min');
                if (minimum === null) return Value.null;
                const room = LoomDiscPlacement.numbers(r.get('room'));
                if (room === null || room.length !== 3) return Value.null;
                const ease = LoomDiscPlacement.numbers(r.get('ease'));
                if (ease === null || ease.length !== 3) return Value.null;
                if (terms.length === 0) return Value.null;
                const found = placement.best(limit, minimum, room, ease, terms);
                return found === null ? Value.null : Value.list([Value.double(found[0]), Value.double(found[1]), Value.double(found[2])]);
            }
            default:
                return Value.null;
        }
    }

    static candidates(r, width, height) {
        const points = r.get('points');
        if (points != null && !points.isNull) {
            if (points.k !== K.list || points.v.length > LoomDiscPlacement.cellLimit) return null;
            const xs = [], ys = [];
            for (const item of points.v) {
                const p = LoomDiscPlacement.numbers(item);
                if (p === null || p.length !== 2) return null;
                xs.push(p[0]);
                ys.push(p[1]);
            }
            return [xs, ys];
        }
        const step = doubleField(r, 'step');
        if (step === null || !(step > 0) || !Number.isFinite(step)) return null;
        const margin = doubleField(r, 'margin');
        if (margin === null || !Number.isFinite(margin) || !Number.isFinite(width) || !Number.isFinite(height)) return null;
        const columns = Math.floor((width - 2 * margin) / step) + 1;
        const rows = Math.floor((height - 2 * margin) / step) + 1;
        if (!(columns >= 1) || !(rows >= 1)) return [[], []];
        if (!(columns * rows <= LoomDiscPlacement.cellLimit && margin + step > margin && height - margin + step > height - margin && width - margin + step > width - margin)) return null;
        const xs = [], ys = [];
        let rowsLeft = Math.trunc(rows) + 1;
        let y = margin;
        while (y <= height - margin) {
            rowsLeft -= 1;
            if (!(rowsLeft >= 0)) return null;
            let x = margin;
            while (x <= width - margin) {
                if (!(xs.length < LoomDiscPlacement.cellLimit)) return null;
                xs.push(x);
                ys.push(y);
                x += step;
            }
            y += step;
        }
        return [xs, ys];
    }

    static numbers(value) {
        if (value == null || value.k !== K.list || value.v.length > 8) return null;
        const out = [];
        for (const item of value.v) {
            const d = item.asDouble;
            if (d === null || !Number.isFinite(d)) return null;
            out.push(d);
        }
        return out;
    }

    static boxes(value, width) {
        if (value == null || value.isNull) return [];
        if (value.k !== K.list || value.v.length > LoomDiscPlacement.obstacleLimit) return null;
        const out = [];
        for (const item of value.v) {
            const n = LoomDiscPlacement.numbers(item);
            if (n === null || n.length !== width) return null;
            out.push(...n);
        }
        return out;
    }

    static weighted(value) {
        if (value == null || value.k !== K.list || value.v.length > 16) return null;
        const out = [];
        for (const item of value.v) {
            if (item.k !== K.record) return null;
            const t = item.v;
            const kindValue = t.get('term');
            const kind = kindValue == null ? null : kindValue.asString;
            if (kind === null) return null;
            const weight = doubleField(t, 'weight');
            if (weight === null) return null;
            const times = doubleField(t, 'times') ?? 1;
            let term;
            switch (kind) {
                case 'size': term = Term.size; break;
                case 'distance': {
                    const to = LoomDiscPlacement.numbers(t.get('to'));
                    if (to === null || to.length !== 2) return null;
                    term = Term.distance(to[0], to[1]);
                    break;
                }
                case 'room': {
                    const cap = doubleField(t, 'cap');
                    if (cap === null) return null;
                    term = Term.room(cap);
                    break;
                }
                case 'gap': {
                    const spacing = doubleField(t, 'spacing');
                    if (spacing === null) return null;
                    const overlap = doubleField(t, 'overlap');
                    if (overlap === null) return null;
                    const cap = doubleField(t, 'cap');
                    if (cap === null) return null;
                    term = Term.gap(spacing, overlap, cap);
                    break;
                }
                case 'balance': {
                    const to = LoomDiscPlacement.numbers(t.get('to'));
                    if (to === null || to.length !== 2) return null;
                    term = Term.balance(to[0], to[1]);
                    break;
                }
                case 'align': {
                    const width = doubleField(t, 'width');
                    if (width === null || !(width > 0)) return null;
                    term = Term.align(width);
                    break;
                }
                case 'noise': {
                    const seedValue = t.get('seed');
                    const seed = seedValue == null ? null : seedValue.asInt;
                    if (seed === null) return null;
                    term = Term.noise(seed);
                    break;
                }
                default: return null;
            }
            out.push(new Weighted(term, weight, times));
        }
        return out;
    }

    static noise(seed) { return splitMix64Unit(seed instanceof U64 ? seed : U64.ofInt(seed)); }

    rectRoom(x, y) {
        const rects = this.rects;
        let room = Number.MAX_VALUE;
        let i = 0;
        while (i < rects.length) {
            const minX = rects[i], minY = rects[i + 1], maxX = rects[i] + rects[i + 2], maxY = rects[i + 1] + rects[i + 3];
            room = smin(room, hypot(smin(smax(x, minX), maxX) - x, smin(smax(y, minY), maxY) - y));
            i += 4;
        }
        return room;
    }

    nearest(tx, ty, reach, inset, clearance) {
        const innerWidth = this.width - 2 * inset, innerHeight = this.height - 2 * inset;
        if (!(innerWidth >= 0) || !(innerHeight >= 0)) return null;
        const maxX = inset + innerWidth, maxY = inset + innerHeight;
        let best = null;
        let distance = Number.MAX_VALUE;
        const xs = this.xs, ys = this.ys;
        for (let i = 0; i < xs.length; i++) {
            const x = xs[i], y = ys[i];
            const d = hypot(x - tx, y - ty);
            if (d < distance && (reach === null || reach === undefined ? true : d <= reach) && this.fits(x, y, inset, maxX, maxY, clearance)) {
                best = [x, y];
                distance = d;
            }
        }
        return best;
    }

    fits(x, y, inset, maxX, maxY, clearance) {
        if (!(x >= inset && x < maxX && y >= inset && y < maxY)) return false;
        const rects = this.rects, discs = this.discs;
        let i = 0;
        while (i < rects.length) {
            const minX = rects[i], minY = rects[i + 1], rx = rects[i] + rects[i + 2], ry = rects[i + 1] + rects[i + 3];
            if (hypot(smin(smax(x, minX), rx) - x, smin(smax(y, minY), ry) - y) < clearance) return false;
            i += 4;
        }
        i = 0;
        while (i < discs.length) {
            if (hypot(discs[i] - x, discs[i + 1] - y) < discs[i + 2]) return false;
            i += 3;
        }
        return true;
    }

    best(limit, minimum, room, ease, terms) {
        let best = -Number.MAX_VALUE;
        let result = null;
        const xs = this.xs, ys = this.ys, discs = this.discs, width = this.width, height = this.height;
        for (let index = 0; index < xs.length; index++) {
            const x = xs[index], y = ys[index];
            const edgeRoom = smin(smin(x, width - x), smin(y, height - y));
            let sc = smin(limit, edgeRoom / room[0]);
            const obstacleRoom = this.rectRoom(x, y);
            sc = smin(sc, obstacleRoom / room[1]);
            let i = 0;
            while (i < discs.length) {
                sc = smin(sc, hypot(discs[i] - x, discs[i + 1] - y) / room[2] - discs[i + 2]);
                i += 3;
            }
            const edgeGap = edgeRoom - room[0] * sc;
            sc *= ease[0] + ease[1] * smin(1, smax(0, edgeGap / ease[2]));
            if (!(sc >= minimum)) continue;
            let score = 0.0;
            for (const t of terms) {
                score += t.weight * this.feature(t.term, x, y, sc, index, edgeRoom, obstacleRoom) * t.times;
            }
            if (score > best) {
                best = score;
                result = [x, y, sc];
            }
        }
        return result;
    }

    feature(term, x, y, sc, index, edgeRoom, obstacleRoom) {
        const discs = this.discs;
        switch (term.$) {
            case 'size':
                return sc;
            case 'distance':
                return hypot(x - term._0, y - term._1);
            case 'room':
                return smin(smin(edgeRoom, obstacleRoom), term._0);
            case 'gap': {
                let gap = Number.MAX_VALUE;
                let i = 0;
                while (i < discs.length) {
                    gap = smin(gap, hypot(discs[i] - x, discs[i + 1] - y) - term.spacing * (discs[i + 2] + sc));
                    i += 3;
                }
                return gap < 0 ? gap * term.overlap : smin(gap, term.cap);
            }
            case 'balance': {
                let mx = x * sc * sc, my = y * sc * sc, mw = sc * sc;
                let i = 0;
                while (i < discs.length) {
                    const w = discs[i + 2] * discs[i + 2];
                    mx += discs[i] * w;
                    my += discs[i + 1] * w;
                    mw += w;
                    i += 3;
                }
                return hypot(mx / mw - term._0, my / mw - term._1);
            }
            case 'align': {
                const w = term._0;
                let aligned = 0.0;
                let i = 0;
                while (i < discs.length) {
                    aligned += smax(0, 1 - Math.abs(discs[i + 1] - y) / w);
                    aligned += smax(0, 1 - Math.abs(discs[i] - x) / w);
                    i += 3;
                }
                return aligned;
            }
            case 'noise':
                return LoomDiscPlacement.noise(U64.ofInt(term._0).add(U64.ofInt(index)));
        }
        return 0;
    }
}

function doubleField(r, key) {
    const v = r.get(key);
    return v == null ? null : v.asDouble;
}
