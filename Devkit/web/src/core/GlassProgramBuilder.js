import { CGPoint, CGRect, CGSize } from './geometry.js';
import { idiv, rounded } from './swift.js';
import { U64 } from './u64.js';
import {
    GlassProgram, GlassProgramAction, GlassProgramBinding, GlassProgramBlend, GlassProgramEntry, GlassProgramFormat, GlassProgramImage,
    GlassProgramShader, GlassProgramStep, GlassProgramTarget, GlassProgramTexture, GlassProgramWriter,
} from './GlassProgram.js';
import { MetalGlassPacker, MetalGlassTintPacker, MetalGlassForegroundPacker } from './MetalGlassModel.js';
import { MetalGlassPathSDF } from './MetalGlassPathSDF.js';
import { MetalGlassFieldPasses, MetalGlassFieldUnion } from './MetalGlassFieldPasses.js';
import { MetalGlassGlowTables } from './MetalGlassGlowTables.js';
import { MetalGlassVibrant } from './GlassProgramControls.js';

const f32 = Math.fround;
const LIMIT = f32(1e30);

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class GlassProgramFrame {
    constructor(originPixels, size) {
        this.originPixels = originPixels;
        this.size = size;
    }
    clone() { return new GlassProgramFrame(this.originPixels.slice(), this.size.slice()); }
    equals(o) {
        return o instanceof GlassProgramFrame && this.originPixels.length === o.originPixels.length && this.originPixels.every((v, i) => v === o.originPixels[i])
            && this.size.length === o.size.length && this.size.every((v, i) => v === o.size[i]);
    }

    static crop(plan) { return new GlassProgramFrame(plan.originPixels.slice(), [plan.width, plan.height]); }
    static window(pixels) { return new GlassProgramFrame([0, 0], pixels.slice()); }
}

export class GlassProgramMask {
    constructor(coverage, width, height, rect) {
        this.coverage = coverage;
        this.width = width;
        this.height = height;
        this.rect = rect;
    }
    clone() { return new GlassProgramMask(this.coverage.slice(), this.width, this.height, this.rect.clone()); }
}

export class GlassProgramContent {
    constructor(rgba, width, height, rect) {
        this.rgba = rgba;
        this.width = width;
        this.height = height;
        this.rect = rect;
    }
    clone() { return new GlassProgramContent(this.rgba.slice(), this.width, this.height, this.rect.slice()); }
}

export class GlassProgramOutline {
    constructor(steps, box, rect, coverage = null) {
        this.steps = steps;
        this.box = box;
        this.rect = rect;
        this.coverage = coverage;
    }
    clone() { return new GlassProgramOutline(this.steps.slice(), this.box.slice(), this.rect.slice(), this.coverage); }

    get localSteps() {
        const rect = this.rect;
        const p = v => [v[0] - rect[0], rect[1] + rect[3] - v[1]];
        const Step = MetalGlassPathSDF.Step;
        return this.steps.map(step => {
            switch (step.$) {
                case 'move': return Step.move(p(step._0));
                case 'line': return Step.line(p(step._0));
                case 'quad': return Step.quad(p(step._0), p(step._1));
                case 'cubic': return Step.cubic(p(step._0), p(step._1), p(step._2));
                case 'close': return Step.close;
            }
            return step;
        });
    }
}

export class GlassProgramMember {
    constructor($, _0, rect) {
        this.$ = $;
        this._0 = _0;
        if ($ === 'rounded') Object.defineProperty(this, 'rect', { value: rect, enumerable: true });
        Object.freeze(this);
    }
    static rounded(element, rect) { return new GlassProgramMember('rounded', element, rect); }
    static path(outline) { return new GlassProgramMember('path', outline); }

    get rect() { return this._0.rect; }

    get box() { return this.$ === 'rounded' ? this._0.frame : this._0.box; }
}

export class GlassProgramShape {
    static analytic = Object.freeze({ $: 'analytic' });
    static path(outline, dark) { return { $: 'path', _0: outline, dark }; }
    static group(members, rect, smoothness, clamp) { return { $: 'group', _0: members, rect, smoothness, clamp }; }
}

export class GlassProgramPress {
    constructor(state, frame, radius, dark) {
        this.state = state;
        this.frame = frame;
        this.radius = radius;
        this.dark = dark;
    }
    clone() { return new GlassProgramPress(this.state.clone(), this.frame.clone(), this.radius, this.dark); }
}

export class GlassProgramGlass {
    constructor(plan, shape = GlassProgramShape.analytic, content = null, foregroundAspect = null, opacity = null, press = []) {
        this.plan = plan;
        this.shape = shape;
        this.content = content;
        this.foregroundAspect = foregroundAspect;
        this.opacity = opacity;
        this.press = press;
    }
    clone() {
        return new GlassProgramGlass(this.plan.clone(), this.shape, this.content === null ? null : this.content.clone(), this.foregroundAspect,
            this.opacity, this.press.map(p => p.clone()));
    }
}

export class GlassProgramBox {
    constructor(x, y, width, height) {
        this.x = x;
        this.y = y;
        this.width = width;
        this.height = height;
    }
    clone() { return new GlassProgramBox(this.x, this.y, this.width, this.height); }
    equals(o) { return o instanceof GlassProgramBox && this.x === o.x && this.y === o.y && this.width === o.width && this.height === o.height; }

    get origin() { return [f32(this.x), f32(this.y)]; }
    get area() { return [f32(this.x), f32(this.y), f32(this.width), f32(this.height)]; }

    union(o) {
        const l = Math.min(this.x, o.x), t = Math.min(this.y, o.y);
        return new GlassProgramBox(l, t, Math.max(this.x + this.width, o.x + o.width) - l, Math.max(this.y + this.height, o.y + o.height) - t);
    }
}

export class GlassProgramField {
    constructor(image, rect) {
        this.image = image;
        this.rect = rect;
    }
    clone() { return new GlassProgramField(this.image, this.rect.slice()); }
}

const FNV_OFFSET = new U64(0xcbf29ce4, 0x84222325);
const FNV_PRIME = new U64(0x00000100, 0x000001b3);

const B = GlassProgramBinding;
const S = GlassProgramShader;
const E = GlassProgramEntry;
const F = GlassProgramFormat;
const T = GlassProgramTarget;

export class GlassProgramBuilder {
    constructor(frame) {
        this.frame = frame;
        this.textures = [];
        this.images = [];
        this.steps = [];
        this.bounds = null;
        this.failed = false;
    }

    finish() {
        if (this.failed || this.bounds === null || this.steps.length === 0) return null;
        const program = new GlassProgram(this.bounds.area, this.textures, this.images, this.steps);
        return program.isValid ? program : null;
    }

    fail() {
        this.failed = true;
        return false;
    }

    static padded(v, count) {
        const out = v.slice(0, count).map(x => (Number.isNaN(x) ? x : smin(smax(f32(x), -LIMIT), LIMIT)));
        while (out.length < count) out.push(0);
        return out;
    }

    box(r, scale, outset = 1, even = true) {
        const frame = this.frame;
        const ox = frame.originPixels[0], oy = frame.originPixels[1];
        const clamp = (v, hi) => Math.trunc(smin(smax(v, 0), hi));
        if (![r.minX, r.minY, r.maxX, r.maxY].every(v => Number.isFinite(v))) return null;
        let x0 = clamp(rounded(r.minX * scale - ox, 'down') - outset, frame.size[0]);
        let y0 = clamp(rounded(r.minY * scale - oy, 'down') - outset, frame.size[1]);
        const x1 = clamp(rounded(r.maxX * scale - ox, 'up') + outset, frame.size[0]);
        const y1 = clamp(rounded(r.maxY * scale - oy, 'up') + outset, frame.size[1]);
        if (even) {
            x0 &= ~1;
            y0 &= ~1;
        }
        if (!(x1 > x0 && y1 > y0)) return null;
        return new GlassProgramBox(x0, y0, x1 - x0, y1 - y0);
    }

    get whole() { return new GlassProgramBox(0, 0, this.frame.size[0], this.frame.size[1]); }

    cropped(plan) {
        const frame = this.frame;
        const x = plan.originPixels[0] - frame.originPixels[0], y = plan.originPixels[1] - frame.originPixels[1];
        const left = Math.max(x, 0) & ~1, top = Math.max(y, 0) & ~1;
        const right = Math.min(x + plan.width, frame.size[0]), bottom = Math.min(y + plan.height, frame.size[1]);
        if (!(right > left && bottom > top)) return null;
        return new GlassProgramBox(left, top, right - left, bottom - top);
    }

    cover(b) {
        this.bounds = this.bounds !== null ? this.bounds.union(b) : b;
    }

    texture(width, height, format, mips = 1) {
        this.textures.push(new GlassProgramTexture(width, height, format, mips));
        return this.textures.length - 1;
    }

    static hash(bytes) {
        const h = FNV_OFFSET.clone();
        const b = new U64();
        for (const byte of bytes) {
            b.lo = byte;
            h.xor(b).mul(FNV_PRIME);
        }
        return h;
    }

    image(texture, content) {
        const w = new GlassProgramWriter();
        w.texture(texture);
        switch (content.$) {
            case 'pixels':
                w.int(0);
                for (const b of content._0) w.bytes.push(b);
                break;
            case 'steps':
                w.int(1);
                content.textures.forEach(t => w.texture(t));
                content.steps.forEach(s => w.step(s, i => this.images[i].id));
                break;
        }
        const id = GlassProgramBuilder.hash(w.bytes);
        const probe = new GlassProgramImage(id, texture, content);
        const i = this.images.findIndex(m => m.equals(probe));
        if (i >= 0) return i;
        this.images.push(probe);
        return this.images.length - 1;
    }

    pixels(width, height, format, data) {
        return this.image(new GlassProgramTexture(width, height, format), GlassProgramImage.Content.pixels(data));
    }

    noField() { return this.pixels(1, 1, F.rgba16Float, new Array(8).fill(0)); }

    noise() {
        const side = MetalGlassGlowTables.noiseSide;
        return this.pixels(side, side, F.r8Unorm, MetalGlassGlowTables.noise);
    }

    compute(shader, entry, bindings, target, size) {
        return new GlassProgramStep(shader, entry, target, GlassProgramAction.compute(idiv(size[0] + 7, 8), idiv(size[1] + 7, 8)), bindings);
    }

    draw(shader, entry, bindings, target, blend = GlassProgramBlend.replace, area) {
        this.steps.push(new GlassProgramStep(shader, entry, target, GlassProgramAction.draw(blend, 0, 3, area?.area ?? null), bindings));
        if (target.$ === 'frame' && area != null) this.cover(area);
    }

    pyramid(plan) {
        const p = plan.pyramid;
        const stored = p.storedSize;
        const format = p.captureHalf ? F.rgba16Float : F.rgba8Unorm;
        const cap = this.texture(p.capSize[0], p.capSize[1], format);
        const pyr = p.skipsPyramid ? cap : this.texture(stored[0], stored[1], F.rgba8Unorm, p.mips);
        const ro = plan.scene.renderOptions;
        const pass = (entry, source, target, mip, size, params) => {
            const half = target === cap && p.captureHalf;
            this.steps.push(this.compute(half ? S.pyramid16 : S.pyramid8, entry,
                [source, B.target, B.uniform(GlassProgramBuilder.padded(params, 16)), B.linearSampler],
                T.texture(target, mip), size));
        };
        const co = p.capOriginCanvas;
        pass(E.capture, B.frame, cap, 0, p.capSize, p.captureParameters(plan.rootPixels, this.frame.originPixels));
        const captured = new CGRect(co[0] * p.cpx, co[1] * p.cpx, p.capSize[0] * p.cpx, p.capSize[1] * p.cpx);
        const b = this.box(captured, 1, 2);
        if (b !== null) this.cover(b);
        if (p.skipsPyramid) return B.texture(cap);
        const copy = (entry, level, size) => {
            pass(entry, B.texture(cap), pyr, level, [size.width, size.height], p.copyValues(size.width, size.height, ro.pyramidEdgeMode, x => f32(x)));
        };
        if (!p.noBaseMip) copy(E.copyBase, 0, p.levelSize(0));
        if (p.blurredLevel < p.mips) copy(E.copyBlur, p.blurredLevel, p.blurredSize);
        for (const l of p.downsampledLevels) {
            const size = p.levelSize(l);
            pass(E.downsample, B.textureMip(pyr, l - 1), pyr, l, [size.width, size.height], p.downsampleParameters(size.width, size.height));
        }
        return B.texture(pyr);
    }

    uniforms(plan, offset = [0, 0]) {
        const s = plan.root.clone();
        s.originPx = [this.frame.originPixels[0] + offset[0], this.frame.originPixels[1] + offset[1]];
        return GlassProgramBuilder.padded(MetalGlassPacker.pack(s, plan.pyramid.geometry), 332);
    }

    glassBindings(source, u, v, field) {
        return [source, B.linearSampler, B.uniform(u), B.uniform(GlassProgramBuilder.padded(v, 52)), B.image(field != null ? field.image : this.noField()),
            B.uniform(field != null ? field.rect : [0, 0, 1, 1])];
    }

    controlBindings(source, u = null, values = [], params, aux = null, field = null) {
        const head = this.glassBindings(source, u ?? new Array(332).fill(0), values, field);
        const auxBinding = aux ?? B.image(this.noField());
        return head.concat([B.uniform(GlassProgramBuilder.padded(params, 84)), auxBinding, B.image(this.noise())]);
    }

    controlParameters(values = [], aux = null, target = null, table = [0, 0]) {
        const p = GlassProgramBuilder.padded(values, 76);
        p.push(f32(this.frame.originPixels[0]), f32(this.frame.originPixels[1]));
        p.push(...(aux !== null ? aux.origin : [0, 0]));
        p.push(...(target !== null ? target.origin : [0, 0]));
        p.push(...table);
        return p;
    }

    composite(texture, area, opacity, hardware) {
        const p = this.controlParameters([f32(opacity)], area);
        this.draw(S.controls, hardware ? E.overFrag : E.groupFrag, this.controlBindings(B.frame, null, [], p, B.texture(texture)), T.frame,
            hardware ? GlassProgramBlend.sourceOver : GlassProgramBlend.replace, area);
    }

    mixed(area, opacity, body) {
        if (!(opacity != null && opacity < 1)) return body();
        const kept = this.texture(area.width, area.height, F.rgba8Unorm);
        const p = [f32(area.x), f32(area.y), f32(opacity), 0];
        this.draw(S.opacity, E.keepFrag, [B.frame, B.image(this.noField()), B.uniform(p)], T.texture(kept, 0), GlassProgramBlend.replace, null);
        body();
        this.draw(S.opacity, E.mixFrag, [B.frame, B.texture(kept), B.uniform(p)], T.frame, GlassProgramBlend.replace, area);
    }

    pathPasses(outline, size, scale, distances, target, own, inner) {
        const plan = new MetalGlassFieldPasses(outline.localSteps, size[0], size[1]);
        const first = own.length, pixel = f32(1 / scale), thr = MetalGlassPathSDF.threshold;
        const Image = MetalGlassFieldPasses.Image;
        for (const image of plan.images) {
            const seeds = image === Image.seeds || image === Image.spareSeeds;
            own.push(new GlassProgramTexture(size[0], size[1], seeds ? F.rgba8Unorm : F.r32Float));
        }
        let mask = [];
        if (plan.floods) {
            const coverage = outline.coverage !== null ? outline.coverage(size[0], size[1]) : null;
            if (!(coverage != null && coverage.length === size[0] * size[1])) return false;
            mask = [B.image(this.pixels(size[0], size[1], F.r8Unorm, coverage))];
        }
        const source = image => B.texture(first + plan.index(image));
        const into = image => T.texture(first + plan.index(image), 0);
        for (const pass of plan.passes) {
            switch (pass.$) {
                case 'exact': {
                    const segments = pass._0;
                    const buffer = [f32(Math.trunc(segments.length / 4)), pixel, 0, 0].concat(segments);
                    inner.push(this.compute(S.sdf, E.pathCS, [B.storage(GlassProgramBuilder.padded(buffer, (MetalGlassPathSDF.segmentLimit + 1) * 4)), B.target],
                        into(Image.distance), size));
                    break;
                }
                case 'edges':
                    inner.push(this.compute(S.flood, E.floodInitCS, [B.uniform([thr, 0, 0, 0]), B.target, ...mask], into(pass.into), size));
                    break;
                case 'jump':
                    inner.push(this.compute(S.flood, E.floodJumpCS, [B.uniform([f32(pass._0), thr, 0, 0]), B.target, ...mask, source(pass.from)], into(pass.into), size));
                    break;
                case 'nearest':
                    inner.push(this.compute(S.flood, E.floodFieldCS, [B.uniform([thr, pixel, 0, 0]), B.target, ...mask, source(pass.from)], into(Image.distance), size));
                    break;
                case 'blur':
                    inner.push(this.compute(S.sdf, E.blurCS, [B.uniform(GlassProgramBuilder.padded(pass._0, 16)), B.target, source(pass.from)], into(pass.into), size));
                    break;
                case 'gradients':
                    inner.push(this.compute(S.sdf, E.gradientsCS, [B.uniform(GlassProgramBuilder.padded([f32(distances.zero), f32(distances.one)], 16)), B.target,
                        source(Image.distance), source(Image.blurred)], target, size));
                    break;
            }
        }
        return true;
    }

    bordered(source, size) {
        return this.compute(S.sdf, E.borderCS, [B.uniform(new Array(16).fill(0)), B.target, source], T.image, [size[0] + 2, size[1] + 2]);
    }

    field(plan, rect, size, own, inner) {
        const image = this.image(new GlassProgramTexture(size[0] + 2, size[1] + 2, F.rgba16Float), GlassProgramImage.Content.steps(own, inner));
        const r = plan.rootRect(rect);
        const tw = r[2] / size[0], th = r[3] / size[1];
        return new GlassProgramField(image, [f32(r[0] - tw), f32(r[1] - th), f32(r[2] + 2 * tw), f32(r[3] + 2 * th)]);
    }

    pathField(outline, dark, plan) {
        const scale = plan.scene.scale;
        const px = MetalGlassPathSDF.pixelSize(outline.rect[2], outline.rect[3], scale);
        if (px === null) return null;
        const w = px.width, h = px.height;
        const own = [new GlassProgramTexture(w, h, F.rgba16Float)];
        const inner = [];
        if (!this.pathPasses(outline, [w, h], scale, MetalGlassPathSDF.distances(Math.min(outline.box[2], outline.box[3]), dark),
            T.texture(0, 0), own, inner)) return null;
        inner.push(this.bordered(B.texture(0), [w, h]));
        return this.field(plan, outline.rect, [w, h], own, inner);
    }

    groupField(group, rect, smoothness, clamp, plan) {
        const scale = plan.scene.scale;
        const members = group.map(m => ({ rect: new CGRect(m.rect[0], m.rect[1], m.rect[2], m.rect[3]), shape: new CGSize(m.box[2], m.box[3]) }));
        const union = MetalGlassFieldUnion.init$_$rect$smoothness$clamp$scale(members, new CGRect(rect[0], rect[1], rect[2], rect[3]), smoothness, clamp, scale);
        if (union === null) return null;
        const size = [union.width, union.height];
        const own = [0, 1].map(() => new GlassProgramTexture(size[0], size[1], F.rgba16Float));
        const inner = [this.compute(S.sdf, E.clearCS, [B.uniform(GlassProgramBuilder.padded([f32(clamp)], 16)), B.target], T.texture(0, 0), size)];
        for (let i = 0; i < union.parts.length; i++) {
            const part = union.parts[i];
            const textures = [];
            let passes = [];
            const member = group[i];
            switch (member.$) {
                case 'rounded': {
                    const values = MetalGlassPathSDF.roundedParameters(member._0, members[i].rect, f32(1 / scale));
                    passes = [this.compute(S.sdf, E.roundedCS, [B.uniform(GlassProgramBuilder.padded(values, 16)), B.target], T.image, [part.width, part.height])];
                    break;
                }
                case 'path':
                    if (!this.pathPasses(member._0, [part.width, part.height], scale, union.distances, T.image, textures, passes)) return null;
                    break;
            }
            const made = this.image(new GlassProgramTexture(part.width, part.height, F.rgba16Float), GlassProgramImage.Content.steps(textures, passes));
            inner.push(this.compute(S.sdf, E.unionCS, [B.uniform(GlassProgramBuilder.padded(part.parameters, 16)), B.target, B.texture(part.from), B.image(made)],
                T.texture(part.into, 0), size));
        }
        inner.push(this.bordered(B.texture(union.result), size));
        return this.field(plan, rect, size, own, inner);
    }

    glass(g, beforeRim = null) {
        const plan = g.plan;
        const scene = plan.root;
        const scale = scene.scale, gamma = scene.renderOptions.targetGamma;
        const extra = () => {
            for (const press of g.press) {
                const k = press.state.scale;
                const map = q => new CGPoint(press.frame.minX + q.x * k, press.frame.minY + q.y * k);
                for (const v of MetalGlassVibrant.glows(press.state, press.frame, map, press.state.scale, press.radius, press.dark)) {
                    this.vibrant(v, null, new CGSize(scene.canvas[0], scene.canvas[1]), scale, gamma);
                }
            }
            return beforeRim !== null ? beforeRim(this) : true;
        };
        if (!(scene.renderOptions.drawGlass && scene.elements.length !== 0)) return extra();
        const area = this.cropped(plan);
        if (area === null) return extra();
        const analytic = g.shape.$ === 'analytic';
        if (g.opacity != null && g.opacity < 1 && g.content == null && analytic) {
            return this.group(g, area, g.opacity, extra);
        }
        const source = this.pyramid(plan);
        const u = this.uniforms(plan);
        let sdf;
        switch (g.shape.$) {
            case 'analytic': sdf = null; break;
            case 'path':
                sdf = this.pathField(g.shape._0, g.shape.dark, plan);
                if (sdf === null) return this.fail();
                break;
            case 'group':
                sdf = this.groupField(g.shape._0, g.shape.rect, g.shape.smoothness, g.shape.clamp, plan);
                if (sdf === null) return this.fail();
                break;
        }
        this.mixed(area, g.opacity, () => {
            this.draw(S.body, E.glassFrag, this.glassBindings(source, u, [], sdf), T.frame, GlassProgramBlend.sourceOver, area);
        });
        const t = scene.tint;
        if (t != null) {
            this.draw(S.overlay, E.tintFrag, this.glassBindings(B.frame, u, MetalGlassTintPacker.pack(t, gamma, true), sdf), T.frame, GlassProgramBlend.replace, area);
        }
        const fill = scene.contentFill;
        if (fill != null) {
            this.draw(S.overlay, E.tintFrag, this.glassBindings(B.frame, u, MetalGlassTintPacker.pack(fill, gamma), sdf), T.frame, GlassProgramBlend.replace, area);
        }
        const f = scene.foreground;
        const content = g.content;
        if (f != null && content != null) {
            if (!(content.rgba.length === content.width * content.height * 4 && content.width > 0 && content.height > 0)) return this.fail();
            const r = plan.rootRect(content.rect);
            const v = MetalGlassForegroundPacker.pack$_$scale$width$height$content(f, scale, content.width, content.height, new CGRect(r[0], r[1], r[2], r[3]));
            const picture = this.pixels(content.width, content.height, F.rgba8Unorm, content.rgba);
            this.draw(S.controls, E.foregroundFrag, this.controlBindings(B.image(picture), u, v, this.controlParameters(), null, sdf), T.frame,
                GlassProgramBlend.sourceOver, area);
        } else if (f != null) {
            const v = this.foregroundValues(f, plan, g.foregroundAspect);
            this.mixed(area, g.opacity, () => {
                this.draw(S.controls, E.foregroundFrag, this.controlBindings(B.frame, u, v, this.controlParameters(), null, sdf), T.frame,
                    GlassProgramBlend.sourceOver, area);
            });
        }
        if (!extra()) return this.fail();
        const rim = scene.rimValues();
        if (rim != null) {
            this.mixed(area, g.opacity, () => {
                this.draw(S.overlay, E.rimFrag, this.glassBindings(B.frame, u, rim, sdf), T.frame, GlassProgramBlend.replace, area);
            });
        }
        return true;
    }

    foregroundValues(f, plan, aspect) {
        return MetalGlassForegroundPacker.pack$_$scale$width$height$aspect(f, plan.root.scale, plan.rootPixels[0], plan.rootPixels[1], aspect)
            .concat([f32(this.frame.originPixels[0]), f32(this.frame.originPixels[1])]);
    }

    group(g, area, o, extra) {
        const plan = g.plan;
        const scene = plan.root;
        const source = this.pyramid(plan);
        const off = this.texture(area.width, area.height, F.rgba8Unorm);
        const shifted = this.uniforms(plan, [area.x, area.y]);
        this.draw(S.body, E.glassFrag, this.glassBindings(source, shifted, [], null), T.texture(off, 0), GlassProgramBlend.replace, null);
        this.composite(off, area, o, false);
        const f = scene.foreground;
        if (f != null) {
            const v = this.foregroundValues(f, plan, g.foregroundAspect);
            this.draw(S.controls, E.foregroundFrag, this.controlBindings(B.frame, shifted, v, this.controlParameters()), T.texture(off, 0),
                GlassProgramBlend.replace, null);
            this.composite(off, area, o, true);
        }
        if (!extra()) return this.fail();
        const values = scene.rimValues(o);
        if (values != null) {
            this.draw(S.overlay, E.rimFrag, this.glassBindings(B.frame, this.uniforms(plan), values, null), T.frame, GlassProgramBlend.replace, area);
        }
        return true;
    }

    vibrant(vibrant, mask = null, canvas, scale, gamma) {
        let v = vibrant;
        let aux = null;
        let table = [0, 0];
        if (mask != null) {
            const w = mask.width, h = mask.height;
            if (!(w > 0 && h > 0 && w < GlassProgram.maxSide && h < GlassProgram.maxSide && mask.coverage.length === w * h)) return this.fail();
            const texels = new Array((w + 2) * (h + 2)).fill(0);
            for (let row = 0; row < h; row++) {
                const start = (row + 1) * (w + 2) + 1;
                for (let i = 0; i < w; i++) texels[start + i] = mask.coverage[row * w + i];
            }
            const tw = mask.rect.width / w, th = mask.rect.height / h;
            v = v.clone();
            v.mask = mask.rect.insetBy(-tw, -th);
            aux = B.image(this.pixels(w + 2, h + 2, F.r8Unorm, texels));
        } else if (v.mask != null) {
            return this.fail();
        } else {
            const k = v.shadowTable;
            if (k != null) {
                const t = MetalGlassGlowTables.shadows[k];
                aux = B.image(this.pixels(t.side, t.side, F.r8Unorm, MetalGlassGlowTables.shadowTexels.slice(t.offset, t.offset + t.side * t.side)));
                table = [f32(t.left), f32(t.top)];
            }
        }
        const values = v.parameters(canvas, scale, gamma);
        let reach = null;
        for (const r of [v.shape?.[0] ?? null, v.mask ?? null, v.clip?.[0] ?? null]) {
            if (r === null) continue;
            reach = reach !== null ? reach.intersection(r) : r;
        }
        let area;
        if (reach !== null) {
            if (reach.isNull) return true;
            const b = this.box(reach, scale);
            if (b === null) return true;
            area = b;
        } else {
            area = this.whole;
        }
        if (v.glow && !v.direct) {
            const off = this.texture(area.width, area.height, F.rgba8Unorm);
            const p = this.controlParameters(values, null, area, table);
            this.draw(S.controls, E.vibrantFrag, this.controlBindings(B.frame, null, [], p, aux), T.texture(off, 0), GlassProgramBlend.replace, null);
            this.composite(off, area, 1, true);
        } else {
            const p = this.controlParameters(values, null, null, table);
            this.draw(S.controls, E.vibrantFrag, this.controlBindings(B.frame, null, [], p, aux), T.frame, GlassProgramBlend.replace, area);
        }
        return true;
    }
}
