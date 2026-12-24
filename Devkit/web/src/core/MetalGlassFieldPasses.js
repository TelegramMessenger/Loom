import { rounded, eq } from './swift.js';
import { MetalGlassPathSDF } from './MetalGlassPathSDF.js';
import { MetalGlassPacker } from './MetalGlassModel.js';

const f32 = Math.fround;
function smin(x, y) { return y < x ? y : x; }

class Image {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static distance = new Image('distance', 0);
    static seeds = new Image('seeds', 1);
    static spareSeeds = new Image('spareSeeds', 2);
    static across = new Image('across', 3);
    static blurred = new Image('blurred', 4);
    static allCases = Object.freeze([Image.distance, Image.seeds, Image.spareSeeds, Image.across, Image.blurred]);
    toString() { return this.name; }
}

class Pass {
    static exact(segments) { return { $: 'exact', _0: segments }; }
    static edges(into) { return { $: 'edges', into }; }
    static jump(jump, from, into) { return { $: 'jump', _0: jump, from, into }; }
    static nearest(from) { return { $: 'nearest', from }; }
    static blur(parameters, from, into) { return { $: 'blur', _0: parameters, from, into }; }
    static gradients = Object.freeze({ $: 'gradients' });

    static equals(a, b) {
        return a.$ === b.$ && eq(a._0 ?? null, b._0 ?? null) && (a.from ?? null) === (b.from ?? null) && (a.into ?? null) === (b.into ?? null);
    }
}

export class MetalGlassFieldPasses {
    static Image = Image;
    static Pass = Pass;

    constructor(steps, width, height) {
        let passes;
        const outline = MetalGlassPathSDF.exactSegments(steps, width, height);
        if (outline !== null) {
            this.floods = false;
            this.images = [Image.distance, Image.across, Image.blurred];
            passes = [Pass.exact(outline)];
        } else {
            this.floods = true;
            this.images = [Image.distance, Image.seeds, Image.spareSeeds, Image.across, Image.blurred];
            let from = Image.seeds, to = Image.spareSeeds;
            passes = [Pass.edges(from)];
            for (const jump of MetalGlassPathSDF.jumps(width, height)) {
                passes.push(Pass.jump(jump, from, to));
                [from, to] = [to, from];
            }
            passes.push(Pass.nearest(from));
        }
        const sigma = f32(MetalGlassPathSDF.normalSigmaPixels);
        passes.push(Pass.blur([1, 0, sigma], Image.distance, Image.across), Pass.blur([0, 1, sigma], Image.across, Image.blurred), Pass.gradients);
        this.passes = passes;
    }

    clone() { return Object.assign(Object.create(MetalGlassFieldPasses.prototype), this, { images: this.images.slice(), passes: this.passes.slice() }); }
    equals(o) {
        return o instanceof MetalGlassFieldPasses && this.floods === o.floods && eq(this.images, o.images)
            && this.passes.length === o.passes.length && this.passes.every((p, i) => Pass.equals(p, o.passes[i]));
    }

    index(image) { const i = this.images.indexOf(image); return i < 0 ? 0 : i; }
}

class Part {
    constructor(width, height, from, into, parameters) {
        this.width = width;
        this.height = height;
        this.from = from;
        this.into = into;
        this.parameters = parameters;
    }
    clone() { return new Part(this.width, this.height, this.from, this.into, this.parameters.slice()); }
    equals(o) {
        return o instanceof Part && this.width === o.width && this.height === o.height && this.from === o.from && this.into === o.into
            && eq(this.parameters, o.parameters);
    }
}

export class MetalGlassFieldUnion {
    static Part = Part;

    constructor(width, height, clamp, depth, parts) {
        this.width = width;
        this.height = height;
        this.clamp = clamp;
        this.depth = depth;
        this.parts = parts;
    }

    static init$_$rect$smoothness$clamp$scale(members, rect, smoothness, clamp, scale) {
        const pixels = r => {
            if (!MetalGlassPathSDF.usable([r.origin.x, r.origin.y + r.size.height])) return null;
            return MetalGlassPathSDF.pixelSize(r.size.width, r.size.height, scale);
        };
        if (members.length === 0) return null;
        const size = pixels(rect);
        if (size === null) return null;
        const parts = [];
        let side = Infinity;
        for (const { rect: r, shape } of members) {
            const own = pixels(r);
            if (own === null) return null;
            side = smin(side, smin(shape.width, shape.height));
            const x = (r.origin.x - rect.origin.x) * scale;
            const y = (rect.origin.y + rect.size.height - r.origin.y - r.size.height) * scale;
            parts.push(new Part(own.width, own.height, parts.length % 2, 1 - parts.length % 2,
                [f32(rounded(x)), f32(rounded(y)), f32(smoothness), f32(clamp)]));
        }
        return new MetalGlassFieldUnion(size.width, size.height, clamp, side / 2, parts);
    }

    clone() { return new MetalGlassFieldUnion(this.width, this.height, this.clamp, this.depth, this.parts.map(p => p.clone())); }
    equals(o) {
        return o instanceof MetalGlassFieldUnion && this.width === o.width && this.height === o.height && this.clamp === o.clamp
            && this.depth === o.depth && eq(this.parts, o.parts);
    }

    get distances() { return { zero: this.clamp, one: -this.depth }; }
    get result() { return this.parts.length % 2; }
}

function distances(side, dark) { return { zero: MetalGlassPathSDF.margin$m$dark(side, dark), one: -side / 2 }; }

function exactSegments(steps, width, height) {
    const outline = MetalGlassPathSDF.segments(steps);
    if (outline === null || !MetalGlassPathSDF.affordable(width, height, Math.trunc(outline.length / 4))) return null;
    return outline;
}

function roundedParameters(element, rect, pixel) {
    const a = MetalGlassPacker.sdfArgs(element);
    const x = rect.origin.x - element.frame[0] - element.frame[2] / 2;
    const y = (rect.origin.y + rect.size.height) - element.frame[1] - element.frame[3] / 2;
    return [f32(x), f32(y), f32(pixel), 0, ...a.arg, ...a.arg2];
}

export function install() {
    Object.assign(MetalGlassPathSDF, { distances, exactSegments, roundedParameters });
}
