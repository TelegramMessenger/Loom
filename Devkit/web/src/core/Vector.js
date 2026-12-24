import { U64 } from './u64.js';
import { eq, hashString, hashCombine, Int32 } from './swift.js';
import { CGAffineTransform, CGSize } from './geometry.js';
import { LoomTrust } from './Library.js';
import { Writer, Reader, DecodeLimits } from './Binary.js';

export class VectorLimits {
    constructor(maxNodes, maxPoints, maxStops, maxDepth, maxGradients, maxClips, maxDash, maxSourceBytes, maxUseDepth) {
        this.maxNodes = maxNodes;
        this.maxPoints = maxPoints;
        this.maxStops = maxStops;
        this.maxDepth = maxDepth;
        this.maxGradients = maxGradients;
        this.maxClips = maxClips;
        this.maxDash = maxDash;
        this.maxSourceBytes = maxSourceBytes;
        this.maxUseDepth = maxUseDepth;
    }

    static get app() { return new VectorLimits(50_000, 1_000_000, 256, 48, 4_096, 4_096, 32, 8 << 20, 8); }
    static get untrusted() { return new VectorLimits(2_000, 40_000, 32, 24, 256, 128, 16, 256 << 10, 4); }
    static get skinIcon() { return new VectorLimits(256, 8_192, 16, 12, 16, 16, 8, 32 << 10, 2); }

    static of(trust) { return trust === LoomTrust.untrusted ? VectorLimits.untrusted : VectorLimits.app; }

    clone() {
        return new VectorLimits(this.maxNodes, this.maxPoints, this.maxStops, this.maxDepth, this.maxGradients, this.maxClips, this.maxDash, this.maxSourceBytes, this.maxUseDepth);
    }

    equals(o) {
        return o instanceof VectorLimits && this.maxNodes === o.maxNodes && this.maxPoints === o.maxPoints && this.maxStops === o.maxStops
            && this.maxDepth === o.maxDepth && this.maxGradients === o.maxGradients && this.maxClips === o.maxClips && this.maxDash === o.maxDash
            && this.maxSourceBytes === o.maxSourceBytes && this.maxUseDepth === o.maxUseDepth;
    }

    hash() {
        let h = 0x811c9dc5;
        for (const v of [this.maxNodes, this.maxPoints, this.maxStops, this.maxDepth, this.maxGradients, this.maxClips, this.maxDash, this.maxSourceBytes, this.maxUseDepth]) h = hashCombine(h, v);
        return h;
    }
}

export class VectorVerb {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static fromRaw(n) { return VectorVerb.allCases[n] ?? null; }

    get pointCount() {
        switch (this) {
            case VectorVerb.move: case VectorVerb.line: return 1;
            case VectorVerb.quad: return 2;
            case VectorVerb.cubic: return 3;
            case VectorVerb.close: return 0;
        }
        return 0;
    }
}
VectorVerb.move = new VectorVerb('move', 0);
VectorVerb.line = new VectorVerb('line', 1);
VectorVerb.quad = new VectorVerb('quad', 2);
VectorVerb.cubic = new VectorVerb('cubic', 3);
VectorVerb.close = new VectorVerb('close', 4);
VectorVerb.allCases = Object.freeze([VectorVerb.move, VectorVerb.line, VectorVerb.quad, VectorVerb.cubic, VectorVerb.close]);

export class VectorPaint {
    constructor($, _0) {
        this.$ = $;
        if (_0 !== undefined) this._0 = _0;
        Object.freeze(this);
    }

    static color(c) { return new VectorPaint('color', c >>> 0); }
    static gradient(g) { return new VectorPaint('gradient', g | 0); }

    get isNone() { return this.$ === 'none'; }

    equals(o) { return o instanceof VectorPaint && o.$ === this.$ && o._0 === this._0; }
    hash() { return hashCombine(hashString(this.$), this._0 ?? 0); }
}
VectorPaint.none = new VectorPaint('none');
VectorPaint.current = new VectorPaint('current');

export class VectorNode {
    constructor() {
        this.group = false;
        this.end = 0;
        this.transform = -1;
        this.opacity = 1;
        this.clip = -1;
        this.verbStart = 0;
        this.verbCount = 0;
        this.pointStart = 0;
        this.fill = VectorPaint.color(0x0000_00ff);
        this.fillOpacity = 1;
        this.evenOdd = false;
        this.stroke = VectorPaint.none;
        this.strokeOpacity = 1;
        this.strokeWidth = 1;
        this.cap = 0;
        this.join = 0;
        this.miter = 4;
        this.dashStart = 0;
        this.dashCount = 0;
        this.dashOffset = 0;
    }

    clone() { return Object.assign(new VectorNode(), this); }

    equals(o) {
        if (!(o instanceof VectorNode)) return false;
        for (const k of NODE_FIELDS) if (!eq(this[k], o[k])) return false;
        return true;
    }

    hash() {
        let h = 0x811c9dc5;
        for (const k of NODE_FIELDS) {
            const v = this[k];
            h = hashCombine(h, typeof v === 'boolean' ? (v ? 1 : 0) : typeof v === 'number' ? hashString(String(v)) : v.hash());
        }
        return h;
    }
}
const NODE_FIELDS = ['group', 'end', 'transform', 'opacity', 'clip', 'verbStart', 'verbCount', 'pointStart', 'fill', 'fillOpacity', 'evenOdd',
    'stroke', 'strokeOpacity', 'strokeWidth', 'cap', 'join', 'miter', 'dashStart', 'dashCount', 'dashOffset'];

export class VectorGradient {
    constructor() {
        this.radial = false;
        this.userSpace = false;
        this.spread = 0;
        this.transform = -1;
        this.coords = [];
        this.offsets = [];
        this.colors = [];
    }

    clone() {
        const g = new VectorGradient();
        g.radial = this.radial;
        g.userSpace = this.userSpace;
        g.spread = this.spread;
        g.transform = this.transform;
        g.coords = this.coords.slice();
        g.offsets = this.offsets.slice();
        g.colors = this.colors.slice();
        return g;
    }

    equals(o) {
        return o instanceof VectorGradient && this.radial === o.radial && this.userSpace === o.userSpace && this.spread === o.spread
            && this.transform === o.transform && eq(this.coords, o.coords) && eq(this.offsets, o.offsets) && eq(this.colors, o.colors);
    }

    hash() {
        return hashString(`${this.radial}|${this.userSpace}|${this.spread}|${this.transform}|${this.coords}|${this.offsets}|${this.colors}`);
    }
}

export class VectorClip {
    constructor() {
        this.userSpace = true;
        this.transform = -1;
        this.start = 0;
        this.end = 0;
    }

    clone() { return Object.assign(new VectorClip(), this); }

    equals(o) {
        return o instanceof VectorClip && this.userSpace === o.userSpace && this.transform === o.transform && this.start === o.start && this.end === o.end;
    }

    hash() { return hashString(`${this.userSpace}|${this.transform}|${this.start}|${this.end}`); }
}

export class VectorContent {
    constructor() {
        this.width = 0;
        this.height = 0;
        this.viewBox = [0, 0, 0, 0];
        this.align = 5;
        this.slice = false;
        this.nodes = [];
        this.clipNodes = [];
        this.verbs = [];
        this.points = [];
        this.transforms = [];
        this.dashes = [];
        this.gradients = [];
        this.clips = [];
    }

    clone() {
        const c = new VectorContent();
        c.width = this.width;
        c.height = this.height;
        c.viewBox = this.viewBox.slice();
        c.align = this.align;
        c.slice = this.slice;
        c.nodes = this.nodes.map(n => n.clone());
        c.clipNodes = this.clipNodes.map(n => n.clone());
        c.verbs = this.verbs.slice();
        c.points = this.points.slice();
        c.transforms = this.transforms.slice();
        c.dashes = this.dashes.slice();
        c.gradients = this.gradients.map(g => g.clone());
        c.clips = this.clips.map(k => k.clone());
        return c;
    }

    equals(o) {
        if (!(o instanceof VectorContent)) return false;
        return this.width === o.width && this.height === o.height && eq(this.viewBox, o.viewBox) && this.align === o.align && this.slice === o.slice
            && eq(this.nodes, o.nodes) && eq(this.clipNodes, o.clipNodes) && eq(this.verbs, o.verbs) && eq(this.points, o.points)
            && eq(this.transforms, o.transforms) && eq(this.dashes, o.dashes) && eq(this.gradients, o.gradients) && eq(this.clips, o.clips);
    }

    hash() {
        let h = hashString(`${this.width}|${this.height}|${this.viewBox}|${this.align}|${this.slice}`);
        h = hashCombine(h, this.nodes.length);
        h = hashCombine(h, this.points.length);
        h = hashCombine(h, this.verbs.length);
        return h;
    }

    get pointCount() { return Math.trunc(this.points.length / 2); }

    transform(index) {
        const i = index * 6;
        if (!(index >= 0 && i + 6 <= this.transforms.length)) return CGAffineTransform.identity;
        const t = this.transforms;
        return new CGAffineTransform(t[i], t[i + 1], t[i + 2], t[i + 3], t[i + 4], t[i + 5]);
    }

    validate(limits) {
        const finiteSmall = f => Number.isFinite(f) && Math.abs(f) < 1e7;
        if (!(this.viewBox.length === 4 && this.viewBox.every(finiteSmall) && this.viewBox[2] > 0 && this.viewBox[3] > 0)) return 'bad viewBox';
        const { width, height } = this;
        if (!(Number.isFinite(width) && Number.isFinite(height) && width >= 0 && height >= 0 && width <= 100_000 && height <= 100_000)) return 'bad size';
        if (!(this.align <= 9)) return 'bad alignment';
        if (!(this.nodes.length + this.clipNodes.length <= limits.maxNodes)) return 'too many elements';
        if (!(Math.trunc(this.points.length / 2) <= limits.maxPoints && this.points.length % 2 === 0 && this.verbs.length <= limits.maxPoints * 2)) return 'too many path points';
        if (!(this.gradients.length <= limits.maxGradients && this.clips.length <= limits.maxClips)) return 'too many paint servers';
        if (!(this.transforms.length % 6 === 0 && Math.trunc(this.transforms.length / 6) <= limits.maxNodes + limits.maxGradients + limits.maxClips)) return 'bad transforms';
        for (const f of this.points) if (!finiteSmall(f)) return 'bad coordinate';
        for (const f of this.transforms) if (!finiteSmall(f)) return 'bad transform';
        for (const f of this.dashes) if (!(Number.isFinite(f) && f >= 0 && f < 1e7)) return 'bad dash';
        for (const v of this.verbs) if (VectorVerb.fromRaw(v) === null) return 'bad path verb';
        const transformCount = Math.trunc(this.transforms.length / 6);
        for (const g of this.gradients) {
            if (!(g.coords.length === (g.radial ? 6 : 4) && g.coords.every(finiteSmall))) return 'bad gradient';
            if (!(g.offsets.length === g.colors.length && g.offsets.length >= 2 && g.offsets.length <= limits.maxStops)) return 'bad gradient stops';
            let last = 0;
            for (const o of g.offsets) {
                if (!(Number.isFinite(o) && o >= last && o <= 1)) return 'bad gradient offset';
                last = o;
            }
            if (!(g.spread <= 2 && g.transform < transformCount)) return 'bad gradient';
        }
        for (const c of this.clips) {
            if (!(c.start >= 0 && c.start <= c.end && c.end <= this.clipNodes.length && c.transform < transformCount)) return 'bad clip';
        }
        const verbBudget = { value: limits.maxPoints * 2 };
        const e = this.check(this.clipNodes, false, limits, verbBudget);
        if (e !== null) return e;
        return this.check(this.nodes, true, limits, verbBudget);
    }

    check(list, nested, limits, verbBudget) {
        const ends = [];
        const transformCount = Math.trunc(this.transforms.length / 6);
        for (let index = 0; index < list.length; index++) {
            const n = list[index];
            while (ends.length > 0 && ends[ends.length - 1] <= index) ends.pop();
            if (!(n.transform < transformCount && Number.isFinite(n.opacity) && n.opacity >= 0 && n.opacity <= 1)) return 'bad node';
            if (!(n.clip < this.clips.length && (nested || n.clip < 0))) return 'bad clip reference';
            if (n.group) {
                if (!(nested && n.end > index && n.end <= (ends.length > 0 ? ends[ends.length - 1] : list.length))) return 'bad group';
                ends.push(n.end);
                if (!(ends.length <= limits.maxDepth)) return 'drawing nested too deeply';
                continue;
            }
            if (n.end !== index + 1) return 'bad shape';
            if (!(n.verbStart >= 0 && n.verbCount >= 0 && n.pointStart >= 0 && n.verbStart + n.verbCount <= this.verbs.length)) return 'bad path range';
            verbBudget.value -= n.verbCount;
            if (!(verbBudget.value >= 0)) return 'too many path references';
            let need = 0;
            for (let k = n.verbStart; k < n.verbStart + n.verbCount; k++) {
                if (k === n.verbStart && this.verbs[k] !== VectorVerb.move.rawValue) return 'path must start with a move';
                need += VectorVerb.fromRaw(this.verbs[k])?.pointCount ?? 0;
            }
            if (!(n.pointStart + need * 2 <= this.points.length)) return 'path past its points';
            for (const p of [n.fill, n.stroke]) {
                if (p.$ === 'gradient' && (p._0 < 0 || p._0 >= this.gradients.length)) return 'bad paint reference';
            }
            if (!(Number.isFinite(n.fillOpacity) && Number.isFinite(n.strokeOpacity) && Number.isFinite(n.strokeWidth) && n.strokeWidth >= 0 && n.strokeWidth < 1e6
                && Number.isFinite(n.miter) && n.miter >= 1 && n.miter < 1e4 && Number.isFinite(n.dashOffset) && Math.abs(n.dashOffset) < 1e7)) return 'bad stroke';
            if (!(n.cap <= 2 && n.join <= 2)) return 'bad stroke style';
            if (!(n.dashStart >= 0 && n.dashCount >= 0 && n.dashCount <= limits.maxDash && n.dashStart + n.dashCount <= this.dashes.length)) return 'bad dash range';
        }
        return null;
    }
}

const FNV_PRIME = new U64(0x100, 0x1b3);

export class LoomVector {
    constructor(content, digest) {
        this.content = content;
        if (digest === undefined) {
            const w = new Writer();
            LoomVector.encode$_$_$VectorContent(content, w);
            digest = LoomVector.fnv(w.bytes);
        }
        this.digest = digest;
        this.renderCache = null;
    }

    static init$_(content) { return new LoomVector(content); }
    static init$_$digest(content, digest) { return new LoomVector(content, digest); }

    get size() { return new CGSize(this.content.width, this.content.height); }

    equals(b) { return this === b || (b instanceof LoomVector && this.digest === b.digest && this.content.equals(b.content)); }
    hash() { return this.digest >>> 0; }

    static fnv(bytes, start = 0, end = bytes.length) {
        const h = new U64(0xcbf29ce4, 0x84222325);
        for (let i = start; i < end; i++) {
            h.lo = (h.lo ^ bytes[i]) >>> 0;
            h.mul(FNV_PRIME);
        }
        return h.low53;
    }

    encoded() {
        const w = new Writer();
        LoomVector.encode$_$_$VectorContent(this.content, w);
        return w.bytes;
    }

    static decode$_$limits(bytes, limits = VectorLimits.app) {
        const dl = new DecodeLimits();
        dl.vectors = limits;
        const r = new Reader(bytes, dl);
        const v = LoomVector.decode$_(r);
        if (r.pos !== bytes.length) throw r.fail('trailing bytes');
        return v;
    }

    static decode(source, limits = VectorLimits.app) {
        if (Array.isArray(source) || ArrayBuffer.isView(source)) return LoomVector.decode$_$limits(source, limits);
        return LoomVector.decode$_(source);
    }

    static encode(x, a, b) {
        if (x instanceof VectorContent) return LoomVector.encode$_$_$VectorContent(x, a);
        if (x instanceof VectorNode) return LoomVector.encode$_$index$_(x, a, b);
        return LoomVector.encode$_$_$VectorPaint(x, a);
    }

    static encode$_$_$VectorContent(c, w) {
        w.u8(0);
        for (const f of [c.width, c.height, ...c.viewBox]) w.float(f);
        w.u8(c.align);
        w.u8(c.slice ? 1 : 0);
        w.uint(c.verbs.length);
        for (const v of c.verbs) w.u8(v);
        for (const list of [c.points, c.transforms, c.dashes]) {
            w.uint(list.length);
            for (const f of list) w.float(f);
        }
        w.uint(c.gradients.length);
        for (const g of c.gradients) {
            w.u8(((g.radial ? 1 : 0) | (g.userSpace ? 2 : 0) | (g.spread << 2)) & 0xff);
            w.uint(g.transform + 1);
            for (const f of g.coords) w.float(f);
            w.uint(g.offsets.length);
            const n = Math.min(g.offsets.length, g.colors.length);
            for (let i = 0; i < n; i++) { w.float(g.offsets[i]); w.u32(g.colors[i]); }
        }
        w.uint(c.clips.length);
        for (const k of c.clips) {
            w.u8(k.userSpace ? 1 : 0);
            w.uint(k.transform + 1);
            w.uint(k.start);
            w.uint(k.end);
        }
        for (const list of [c.clipNodes, c.nodes]) {
            w.uint(list.length);
            list.forEach((n, i) => LoomVector.encode$_$index$_(n, i, w));
        }
    }

    static encode$_$index$_(n, index, w) {
        w.u8((n.group ? 1 : 0) | (n.evenOdd ? 2 : 0));
        w.uint(n.transform + 1);
        w.float(n.opacity);
        w.uint(n.clip + 1);
        if (n.group) {
            w.uint(n.end - index);
            return;
        }
        w.uint(n.verbStart);
        w.uint(n.verbCount);
        w.uint(n.pointStart);
        LoomVector.encode$_$_$VectorPaint(n.fill, w);
        w.float(n.fillOpacity);
        LoomVector.encode$_$_$VectorPaint(n.stroke, w);
        if (n.stroke.isNone) return;
        w.float(n.strokeOpacity);
        w.float(n.strokeWidth);
        w.u8((n.cap | (n.join << 4)) & 0xff);
        w.float(n.miter);
        w.uint(n.dashStart);
        w.uint(n.dashCount);
        w.float(n.dashOffset);
    }

    static encode$_$_$VectorPaint(p, w) {
        switch (p.$) {
            case 'none': w.u8(0); break;
            case 'color': w.u8(1); w.u32(p._0); break;
            case 'current': w.u8(2); break;
            case 'gradient': w.u8(3); w.uint(p._0); break;
        }
    }

    static decode$_(r) {
        const start = r.pos;
        const limits = r.limits.vectors;
        if (r.u8() !== 0) throw r.fail('unknown vector format');
        const c = new VectorContent();
        c.width = r.float();
        c.height = r.float();
        c.viewBox = [r.float(), r.float(), r.float(), r.float()];
        c.align = r.u8();
        c.slice = r.u8() !== 0;
        const verbCount = r.uint(limits.maxPoints * 2);
        if (!(verbCount <= r.bytes.length - r.pos)) throw r.fail('verbs past end');
        c.verbs = Array.from(r.bytes.slice(r.pos, r.pos + verbCount));
        r.pos += verbCount;
        c.points = r.floats(limits.maxPoints * 2);
        c.transforms = r.floats((limits.maxNodes + limits.maxGradients + limits.maxClips) * 6);
        c.dashes = r.floats(limits.maxNodes * limits.maxDash);
        const gradientCount = r.uint(limits.maxGradients);
        for (let gi = 0; gi < gradientCount; gi++) {
            const g = new VectorGradient();
            const flags = r.u8();
            g.radial = (flags & 1) !== 0;
            g.userSpace = (flags & 2) !== 0;
            g.spread = flags >> 2;
            g.transform = r.uint(Int32.max) - 1;
            for (let i = 0; i < (g.radial ? 6 : 4); i++) g.coords.push(r.float());
            const stops = r.uint(limits.maxStops);
            for (let i = 0; i < stops; i++) {
                g.offsets.push(r.float());
                g.colors.push(r.u32());
            }
            c.gradients.push(g);
        }
        const clipCount = r.uint(limits.maxClips);
        for (let ci = 0; ci < clipCount; ci++) {
            const k = new VectorClip();
            k.userSpace = r.u8() !== 0;
            k.transform = r.uint(Int32.max) - 1;
            k.start = r.uint(limits.maxNodes);
            k.end = r.uint(limits.maxNodes);
            c.clips.push(k);
        }
        c.clipNodes = LoomVector.decodeNodes(r, limits);
        c.nodes = LoomVector.decodeNodes(r, limits);
        const problem = c.validate(limits);
        if (problem !== null) throw r.fail(`vector: ${problem}`);
        return new LoomVector(c, LoomVector.fnv(r.bytes, start, r.pos));
    }

    static decodeNodes(r, limits) {
        const count = r.uint(limits.maxNodes);
        const out = [];
        for (let i = 0; i < count; i++) {
            const n = new VectorNode();
            const flags = r.u8();
            if ((flags & ~3) !== 0) throw r.fail('bad vector node');
            n.group = (flags & 1) !== 0;
            n.evenOdd = (flags & 2) !== 0;
            n.transform = r.uint(Int32.max) - 1;
            n.opacity = r.float();
            n.clip = r.uint(Int32.max) - 1;
            if (n.group) {
                n.end = i + r.uint(limits.maxNodes);
                out.push(n);
                continue;
            }
            n.end = i + 1;
            n.verbStart = r.uint(Int32.max);
            n.verbCount = r.uint(Int32.max);
            n.pointStart = r.uint(Int32.max);
            n.fill = LoomVector.decodePaint(r);
            n.fillOpacity = r.float();
            n.stroke = LoomVector.decodePaint(r);
            if (!n.stroke.isNone) {
                n.strokeOpacity = r.float();
                n.strokeWidth = r.float();
                const style = r.u8();
                n.cap = style & 0xf;
                n.join = style >> 4;
                n.miter = r.float();
                n.dashStart = r.uint(Int32.max);
                n.dashCount = r.uint(Int32.max);
                n.dashOffset = r.float();
            }
            out.push(n);
        }
        return out;
    }

    static decodePaint(r) {
        switch (r.u8()) {
            case 0: return VectorPaint.none;
            case 1: return VectorPaint.color(r.u32());
            case 2: return VectorPaint.current;
            case 3: return VectorPaint.gradient(r.uint(Int32.max));
            default: throw r.fail('bad paint');
        }
    }
}

const f32 = new Float32Array(1);
const u32 = new Uint32Array(f32.buffer);

function writerFloat(f) {
    f32[0] = f;
    const bits = u32[0];
    this.u8(bits & 0xff);
    this.u8((bits >>> 8) & 0xff);
    this.u8((bits >>> 16) & 0xff);
    this.u8((bits >>> 24) & 0xff);
}

function writerU32(v) {
    v = v >>> 0;
    this.u8((v >>> 24) & 0xff);
    this.u8((v >>> 16) & 0xff);
    this.u8((v >>> 8) & 0xff);
    this.u8(v & 0xff);
}

function readerU32() {
    const bytes = this.bytes, pos = this.pos;
    if (!(pos + 4 <= bytes.length)) throw this.fail('unexpected end');
    this.pos += 4;
    return ((bytes[pos] << 24) | (bytes[pos + 1] << 16) | (bytes[pos + 2] << 8) | bytes[pos + 3]) >>> 0;
}

function readerFloat() {
    const bytes = this.bytes, pos = this.pos;
    if (!(pos + 4 <= bytes.length)) throw this.fail('unexpected end');
    this.pos += 4;
    u32[0] = (bytes[pos] | (bytes[pos + 1] << 8) | (bytes[pos + 2] << 16) | (bytes[pos + 3] << 24)) >>> 0;
    return f32[0];
}

function readerFloats(max) {
    const n = this.uint(max);
    if (!(n <= Math.floor((this.bytes.length - this.pos) / 4))) throw this.fail('floats past end');
    const out = new Array(n);
    for (let i = 0; i < n; i++) out[i] = this.float();
    return out;
}

export function install() {
    Object.assign(Writer.prototype, { float: writerFloat, u32: writerU32 });
    Object.assign(Reader.prototype, { u32: readerU32, float: readerFloat, floats: readerFloats });
}
