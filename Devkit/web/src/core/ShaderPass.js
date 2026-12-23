import { K } from './Value.js';
import { utf8Count, eq, hashString, hashCombine } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);
const f32 = Math.fround;

const fields = new Set(['blur', 'shader', 'args', 'scale', 'edge', 'within', 'linear', 'pointer']);
const isString = (v, s) => v !== null && v.k === K.string && v.v === s;
const isBool = (v, b) => v !== null && v.k === K.bool && v.v === b;
const sameRect = (a, b) => (a === null ? b === null : b !== null && a.x === b.x && a.y === b.y && a.z === b.z && a.w === b.w);

export class LoomShaderPass {
    static maxCount = 8;
    static maxRadius = 100;
    static minScale = 0.125;
    static fields = fields;

    constructor(name, radius, radiusY = null, args, scale, scaleY = null, extendsEdges = false, within = null, linearLight = false) {
        this.name = name;
        this.radius = radius;
        this.radiusY = radiusY ?? radius;
        this.args = args;
        this.scale = scale;
        this.scaleY = scaleY ?? scale;
        this.extendsEdges = extendsEdges || within !== null;
        this.within = within;
        this.linearLight = linearLight;
        this.pointerSlot = null;
    }

    clone() {
        const c = Object.assign(Object.create(LoomShaderPass.prototype), this);
        c.args = this.args.slice();
        c.within = this.within === null ? null : { ...this.within };
        return c;
    }

    equals(o) {
        return o instanceof LoomShaderPass && this.name === o.name && this.radius === o.radius && this.radiusY === o.radiusY && eq(this.args, o.args)
            && this.scale === o.scale && this.scaleY === o.scaleY && this.extendsEdges === o.extendsEdges && sameRect(this.within, o.within)
            && this.linearLight === o.linearLight && this.pointerSlot === o.pointerSlot;
    }

    hash() {
        let h = hashString(this.name ?? '');
        for (const x of [this.radius, this.radiusY, this.scale, this.scaleY, ...this.args]) h = hashCombine(h, hashString(String(x)));
        return h;
    }

    static list(value, trusted, pack) {
        if (!(value.k === K.list && value.v.length <= LoomShaderPass.maxCount)) return null;
        const out = [];
        for (const item of value.v) {
            const pass = LoomShaderPass.init$_$trusted$pack(item, trusted, pack);
            if (pass === null) return null;
            out.push(pass);
        }
        return out;
    }

    static rect(value) {
        if (value === null) return { value: null };
        if (!(value.k === K.list && value.v.length === 4)) return null;
        const numbers = value.v.map(v => v.asDouble).filter(d => d !== null);
        if (!(numbers.length === 4 && numbers.every(Number.isFinite) && numbers[2] > 0 && numbers[3] > 0)) return null;
        return { value: { x: f32(numbers[0]), y: f32(numbers[1]), z: f32(numbers[2]), w: f32(numbers[3]) } };
    }

    static axes(value, fallback) {
        if (value === null) return [fallback, fallback];
        if (value.k === K.list) {
            const items = value.v;
            if (items.length !== 2) return null;
            const x = items[0].asDouble, y = items[1].asDouble;
            if (!(x !== null && y !== null && Number.isFinite(x) && Number.isFinite(y))) return null;
            return [x, y];
        }
        const d = value.asDouble;
        if (!(d !== null && Number.isFinite(d))) return null;
        return [d, d];
    }

    static init$_$trusted$pack(value, trusted, pack) {
        if (value.k !== K.record) return null;
        const record = value.v;
        for (const key of record.keys) if (!fields.has(key)) return null;
        const field = key => record.get(key);
        const requestedScale = LoomShaderPass.axes(field('scale'), 1);
        if (requestedScale === null) return null;
        const minScale = LoomShaderPass.minScale;
        const self = Object.create(LoomShaderPass.prototype);
        self.linearLight = false;
        self.pointerSlot = null;
        self.scale = f32(smax(minScale, smin(1, requestedScale[0])));
        self.scaleY = f32(smax(minScale, smin(1, requestedScale[1])));
        const blur = field('blur'), shader = field('shader');
        if (blur !== null && shader === null) {
            if (field('args') !== null || field('pointer') !== null) return null;
            const r = LoomShaderPass.axes(blur, 0);
            if (r === null) return null;
            const rect = LoomShaderPass.rect(field('within'));
            if (rect === null) return null;
            const edge = field('edge');
            if (edge === null || isString(edge, 'clear')) self.extendsEdges = rect.value !== null;
            else if (isString(edge, 'extend')) self.extendsEdges = true;
            else return null;
            const linear = field('linear');
            if (linear === null || isBool(linear, false)) self.linearLight = false;
            else if (isBool(linear, true)) self.linearLight = true;
            else return null;
            self.within = rect.value;
            self.name = null;
            const maxRadius = LoomShaderPass.maxRadius;
            self.radius = f32(smax(0, smin(maxRadius, r[0])));
            self.radiusY = f32(smax(0, smin(maxRadius, r[1])));
            self.args = [];
        } else if (blur === null && shader !== null && shader.k === K.string) {
            const name = shader.v;
            if (!(trusted && field('edge') === null && field('within') === null && field('linear') === null && name.length !== 0 && utf8Count(name) <= 200)) return null;
            const args = field('args');
            const values = args !== null ? (args.asList ?? []) : [];
            if (!(values.length <= 8)) return null;
            self.name = name;
            self.radius = 0;
            self.radiusY = 0;
            self.extendsEdges = false;
            self.within = null;
            self.args = pack(values);
            const slot = field('pointer');
            if (slot !== null) {
                const index = slot.asInt;
                if (!(index !== null && index >= 0 && index < 8)) return null;
                self.pointerSlot = index;
            }
        } else {
            return null;
        }
        return self;
    }

    static inject(value, passes) {
        let changed = false;
        for (let i = 0; i < passes.length; i++) {
            const slot = passes[i].pointerSlot;
            if (slot === null || !(passes[i].args.length >= slot * 4 + 4)) continue;
            const offset = slot * 4;
            const values = [value.x, value.y, value.z, value.w];
            let copied = false;
            for (let j = 0; j < 4; j++) {
                if (passes[i].args[offset + j] === values[j]) continue;
                if (!copied) {
                    passes[i] = passes[i].clone();
                    copied = true;
                }
                passes[i].args[offset + j] = values[j];
                changed = true;
            }
        }
        return changed;
    }

    sameShape(other) {
        return this.name === other.name && this.scale === other.scale && this.scaleY === other.scaleY && this.extendsEdges === other.extendsEdges
            && this.linearLight === other.linearLight && (this.within === null) === (other.within === null) && this.args.length === other.args.length;
    }

    static mix(a, b, t) {
        if (a.length !== b.length) return b;
        const lerp = (x, y) => f32(x + f32(f32(y - x) * t));
        return b.map((pass, i) => {
            if (!a[i].sameShape(pass)) return pass;
            const out = pass.clone();
            out.radius = lerp(a[i].radius, pass.radius);
            out.radiusY = lerp(a[i].radiusY, pass.radiusY);
            const from = a[i].within, to = pass.within;
            if (from !== null && to !== null) out.within = { x: lerp(from.x, to.x), y: lerp(from.y, to.y), z: lerp(from.z, to.z), w: lerp(from.w, to.w) };
            for (let j = 0; j < out.args.length; j++) out.args[j] = lerp(a[i].args[j], pass.args[j]);
            return out;
        });
    }
}
