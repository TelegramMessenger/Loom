import { rounded, intTrunc, sortBy } from './swift.js';
import { MetalGlassHalf } from './MetalGlassModel.js';

const f32 = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const floatView = new DataView(new ArrayBuffer(4));
function floatExponent(a) {
    floatView.setFloat32(0, a);
    return ((floatView.getUint32(0) >>> 23) & 0xff) - 127;
}

class Step {
    static move(p) { return { $: 'move', _0: p }; }
    static line(p) { return { $: 'line', _0: p }; }
    static quad(b, c) { return { $: 'quad', _0: b, _1: c }; }
    static cubic(b, c, d) { return { $: 'cubic', _0: b, _1: c, _2: d }; }
    static close = Object.freeze({ $: 'close' });

    static equals(a, b) {
        if (a.$ !== b.$) return false;
        const same = (x, y) => x === y || (x != null && y != null && x.length === y.length && x.every((v, i) => v === y[i]));
        return same(a._0, b._0) && same(a._1, b._1) && same(a._2, b._2);
    }
}

function sameArray(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}

const MARGIN_TABLE = Object.freeze([
    [0, 8.890357668551713], [1.0 / 6, 8.890357668551713], [31.0 / 96, 13.50482282025848], [0.375, 15.20403615531149],
    [50.0 / 96, 20.28562952656624], [53.39189147949219 / 96, 21.53216791375664], [0.6875, 26.2473000454228],
    [86.0 / 96, 33.9567669781506], [1, 37.90279930729474],
].map(([t, margin]) => Object.freeze({ t, margin })));

const DARK_MARGIN_TABLE = Object.freeze([
    [79.397, 8.890357668551713], [80, 9.108050347595269], [84, 10.55233872163963],
    [86, 11.28155120366447], [90, 12.75407376036804], [95, 14.62043122145985],
    [100, 16.51394288682274], [104, 18.04720109831908], [108, 19.5959636229923],
    [112, 21.15945097432702], [118, 23.53071199123908], [122, 25.12794171889977],
    [126, 26.73757728463126], [130, 28.35906798674353], [134, 29.99190449532945],
    [138, 31.6356164888688], [142, 33.28976861216415], [146, 34.8158951514297],
    [150, 36.24367288349053], [154, 37.67537878239997], [157, 38.75173620680967],
    [160, 39.83030308810147],
].map(([m, margin]) => Object.freeze({ m, margin })));

export class MetalGlassPathSDF {
    static Step = Step;

    static normalSigmaPixels = 3.2;
    static threshold = f32(0.5);

    static marginTable = MARGIN_TABLE;
    static darkMarginTable = DARK_MARGIN_TABLE;

    static margin$m$dark(m, dark = false) {
        return dark ? MetalGlassPathSDF.margin$at$_(m, DARK_MARGIN_TABLE.map(e => ({ x: e.m, margin: e.margin })))
            : MetalGlassPathSDF.margin$at$_(smin(smax((m - 64) / 96, 0), 1), MARGIN_TABLE.map(e => ({ x: e.t, margin: e.margin })));
    }

    static margin$at$_(x, table) {
        if (x <= table[0].x) return table[0].margin;
        for (let k = 1; k < table.length; k++) {
            if (!(x <= table[k].x)) continue;
            const a = table[k - 1], b = table[k];
            return a.margin + (b.margin - a.margin) * (x - a.x) / (b.x - a.x);
        }
        return table[table.length - 1].margin;
    }

    static imageRect(box, dark = false) {
        const M = MetalGlassPathSDF.margin$m$dark(smin(box[2], box[3]), dark);
        const x0 = Math.floor(box[0] - M), y0 = Math.floor(box[1] - M);
        const x1 = Math.ceil(box[0] + box[2] + M), y1 = Math.ceil(box[1] + box[3] + M);
        return [x0, y0, x1 - x0, y1 - y0];
    }

    static groupClamp(m, s, dark = false) { return smax(MetalGlassPathSDF.margin$m$dark(m, dark), s) + 4; }

    static groupImageRect(box, m, s, dark = false) {
        const g = MetalGlassPathSDF.groupClamp(m, s, dark) - 4;
        const x0 = Math.floor(box[0] - g), y0 = Math.floor(box[1] - g);
        const x1 = Math.ceil(box[0] + box[2] + g), y1 = Math.ceil(box[1] + box[3] + g);
        return [x0, y0, x1 - x0, y1 - y0];
    }

    static segmentLimit = 2048;
    static coordinateLimit = 1e6;
    static workLimit = 200_000_000;
    static elementLimit = 1 << 15;
    static analysisSegmentLimit = 1 << 14;
    static intersectionLimit = 1000;
    static pairLimit = 1_000_000;
    static cachedFields = 16;
    static cachedFieldPixels = 1 << 24;

    static fillable(steps, scale) {
        const s = MetalGlassPathSDF.segments(steps, 0.5 / scale, MetalGlassPathSDF.analysisSegmentLimit);
        if (s === null) return false;
        return MetalGlassPathSDF.intersections(s, MetalGlassPathSDF.intersectionLimit) !== null;
    }

    static intersections(s, limit) {
        const n = Math.trunc(s.length / 4);
        const range = axis => {
            const low = [], high = [];
            for (let i = 0; i < n; i++) {
                low.push(smin(s[i * 4 + axis], s[i * 4 + axis + 2]));
                high.push(smax(s[i * 4 + axis], s[i * 4 + axis + 2]));
            }
            let hi = null, lo = null;
            for (const v of high) if (hi === null || hi < v) hi = v;
            for (const v of low) if (lo === null || v < lo) lo = v;
            const extent = f32((hi ?? 0) - (lo ?? 0));
            let overlap = Infinity;
            if (extent > 0) {
                let sum = 0;
                for (let i = 0; i < n; i++) sum = f32(f32(sum + high[i]) - low[i]);
                overlap = f32(sum / extent);
            }
            return { low, high, overlap };
        };
        const across = range(0), down = range(1);
        const [sweep, other] = across.overlap < down.overlap ? [across, down] : [down, across];
        const low = sweep.low, high = sweep.high, left = other.low, right = other.high;
        const order = sortBy([...Array(n).keys()], (a, b) => low[a] < low[b]);
        const eps = f32(1e-4), top = f32(1 - eps);
        let found = 0, pairs = 0;
        for (let k = 0; k < n; k++) {
            const i = order[k];
            let m = k + 1;
            while (m < n && low[order[m]] <= high[i]) {
                const j = order[m];
                m += 1;
                pairs += 1;
                if (pairs > MetalGlassPathSDF.pairLimit) return null;
                if (left[j] > right[i] || right[j] < left[i]) continue;
                const rx = f32(s[i * 4 + 2] - s[i * 4]), ry = f32(s[i * 4 + 3] - s[i * 4 + 1]);
                const sx = f32(s[j * 4 + 2] - s[j * 4]), sy = f32(s[j * 4 + 3] - s[j * 4 + 1]);
                const d = f32(f32(rx * sy) - f32(ry * sx));
                if (d === 0) continue;
                const qx = f32(s[j * 4] - s[i * 4]), qy = f32(s[j * 4 + 1] - s[i * 4 + 1]);
                const t = f32(f32(f32(qx * sy) - f32(qy * sx)) / d), u = f32(f32(f32(qx * ry) - f32(qy * rx)) / d);
                if (t > eps && t < top && u > eps && u < top) {
                    found += 1;
                    if (found > limit) return null;
                }
            }
        }
        return found;
    }

    static usable(values) { return values.every(v => Math.abs(v) <= MetalGlassPathSDF.coordinateLimit); }

    static pixelSize(width, height, scale) {
        const w = rounded(width * scale), h = rounded(height * scale);
        if (!(w > 2 && h > 2 && w <= 4096 && h <= 4096)) return null;
        return { width: intTrunc(w), height: intTrunc(h) };
    }

    static affordable(width, height, segments) { return width * height * segments <= MetalGlassPathSDF.workLimit; }

    static segments(steps, tolerance = 0.02, limit = MetalGlassPathSDF.segmentLimit) {
        const usable = MetalGlassPathSDF.usable;
        const out = [];
        let start = [0.0, 0.0], at = null;
        const line = p => {
            if (!(usable(p) && out.length < limit * 4)) return false;
            if (at !== null && !sameArray(p, at)) out.push(f32(at[0]), f32(at[1]), f32(p[0]), f32(p[1]));
            at = p;
            return true;
        };
        const bend = (a, b, c) => Math.hypot(a[0] - 2 * b[0] + c[0], a[1] - 2 * b[1] + c[1]);
        const curve = (deviation, point) => {
            const count = Math.ceil(Math.sqrt(deviation / tolerance));
            if (!(count <= limit)) return false;
            const n = Math.max(1, intTrunc(count));
            for (let i = 1; i <= n; i++) if (!line(point(i / n))) return false;
            return true;
        };
        for (const step of steps) {
            let drawn = true;
            switch (step.$) {
                case 'move': {
                    const p = step._0;
                    if (at !== null) drawn = line(start);
                    drawn = drawn && usable(p);
                    start = p;
                    at = p;
                    break;
                }
                case 'line':
                    if (at !== null) drawn = line(step._0);
                    break;
                case 'quad': {
                    const a = at;
                    if (a === null) continue;
                    const b = step._0, c = step._1;
                    drawn = usable([...b, ...c]) && curve(bend(a, b, c) / 4, t => {
                        const u = 1 - t, p = u * u, q = 2 * u * t, r = t * t;
                        return [0, 1].map(k => p * a[k] + q * b[k] + r * c[k]);
                    });
                    break;
                }
                case 'cubic': {
                    const a = at;
                    if (a === null) continue;
                    const b = step._0, c = step._1, d = step._2;
                    drawn = usable([...b, ...c, ...d]) && curve(smax(bend(a, b, c), bend(b, c, d)) * 0.75, t => {
                        const u = 1 - t, p = u * u * u, q = 3 * u * u * t, r = 3 * u * t * t, s = t * t * t;
                        return [0, 1].map(k => p * a[k] + q * b[k] + r * c[k] + s * d[k]);
                    });
                    break;
                }
                case 'close':
                    if (at !== null) drawn = line(start);
                    break;
            }
            if (!drawn) return null;
        }
        if (at !== null && !line(start)) return null;
        return out.length === 0 ? null : out;
    }

    static jumps(width, height) {
        let jump = 1;
        while (jump * 2 < Math.max(width, height)) jump *= 2;
        const out = [];
        while (jump >= 1) {
            out.push(jump);
            jump = Math.trunc(jump / 2);
        }
        return out;
    }

    static halves(v) {
        const out = [];
        for (const x of v) {
            const b = MetalGlassPathSDF.halfBits(x);
            out.push(b & 0xff, b >>> 8);
        }
        return out;
    }

    static halfBits(x) {
        x = f32(x);
        if (Number.isNaN(x)) return 0x7e00;
        const r = MetalGlassHalf.round(x);
        if (r === 0) return Object.is(r, -0) ? 0x8000 : 0;
        if (!Number.isFinite(r)) return r < 0 ? 0xfc00 : 0x7c00;
        const sign = r < 0 ? 0x8000 : 0;
        const a = Math.abs(r);
        if (a < 6.103515625e-05) return sign | rounded(f32(a / 5.960464477539063e-08));
        const exp = floatExponent(a);
        const e = exp + 15;
        const significand = a / 2 ** exp;
        const m = rounded(f32(f32(significand - 1) * 1024));
        return sign | (e << 10) | m;
    }
}
