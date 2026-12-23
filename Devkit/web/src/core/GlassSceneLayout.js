import { CGPoint, CGRect } from './geometry.js';
import { MetalGlassForeground, MetalGlassElement } from './MetalGlassModel.js';
import { MetalGlassPathSDF } from './MetalGlassPathSDF.js';
import { MetalGlassPlan, MetalGlassGroupLayout } from './GlassProgramPlan.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function glassBoxOf(r) { return [r.minX, r.minY, r.width, r.height]; }
function rectOfGlassBox(b) { return new CGRect(b[0], b[1], b[2], b[3]); }

export class GlassSceneLayout {
    constructor(look, spacing, single) {
        this.look = look;
        this.smoothness = spacing >= 0 ? spacing : 8;
        this.single = single;
        this.frames = [];
    }

    clone() {
        const c = Object.create(GlassSceneLayout.prototype);
        c.look = this.look;
        c.smoothness = this.smoothness;
        c.single = this.single;
        c.frames = this.frames.map(f => ({ frame: f.frame.slice(), cornerRadius: f.cornerRadius }));
        return c;
    }

    static usable(frame) {
        return frame.width >= 1 && frame.height >= 1 && MetalGlassPathSDF.usable([frame.minX, frame.minY, frame.maxX, frame.maxY]);
    }

    static radius(radius, frame) { return smax(0, smin(radius, smin(frame.width, frame.height) / 2)); }

    static rounded(frame, radius) {
        return new MetalGlassElement(glassBoxOf(frame), GlassSceneLayout.radius(radius, frame));
    }

    add(frame, radius = 0) {
        this.frames.push({ frame: glassBoxOf(frame), cornerRadius: GlassSceneLayout.radius(radius, frame) });
    }

    buildableGroup(boxes, paths, check) {
        if (boxes.length === 0) return true;
        let union = boxes[0];
        for (let i = 1; i < boxes.length; i++) union = union.union(boxes[i]);
        const m = smin(union.width, union.height);
        return paths.every(({ path, box }) => {
            const rect = MetalGlassPathSDF.groupImageRect(glassBoxOf(box), m, this.smoothness, this.look.dark);
            return check(path, rectOfGlassBox(rect));
        });
    }

    get union() {
        let u = CGRect.null;
        for (const f of this.frames) u = u.union(rectOfGlassBox(f.frame));
        return u;
    }

    plan(size, scale, gamma, pressScale, members, clipPath = false, groupLimit = 4096) {
        if (this.frames.length === 0 || !(size.width >= 1) || !(size.height >= 1)) return null;
        let elements = this.frames;
        let innerMin = null;
        const grouped = members === this.frames.length && members > 1;
        if (grouped) {
            for (const element of this.frames) {
                const box = rectOfGlassBox(element.frame);
                innerMin = smin(innerMin ?? Infinity, smin(box.width, box.height));
            }
            elements = [{ frame: glassBoxOf(this.union), cornerRadius: 0 }];
        }
        const scene = this.look.recipe(this.smoothness).scene(undefined, [size.width, size.height], scale, elements, this.single ? pressScale : 1);
        scene.renderOptions.targetGamma = gamma;
        if (innerMin !== null) scene.tuneGroup(innerMin);
        if (this.single && this.look.contentLensing) scene.foreground = MetalGlassForeground.contentLensing;
        if (clipPath) {
            for (const name of ['ShadowOpacity', 'RingShadowOpacity']) if (scene.inputs.numbers.has(name)) scene.inputs.numbers.set(name, 0);
        }
        const core = MetalGlassPlan.init$scene$pad(scene, 8);
        if (core === null) return null;
        if (!grouped) return { core, group: null };
        const group = new MetalGlassGroupLayout(this.frames.map(f => f.frame), this.smoothness, this.look.dark);
        if (!(group.rect[2] * scale <= groupLimit && group.rect[3] * scale <= groupLimit)) return { core, group: null };
        return { core, group };
    }

    static singleField(rect, scale) {
        const w = rect.width * scale, h = rect.height * scale;
        return w > 2 && h > 2 && w <= 4096 && h <= 4096;
    }
}

function lens(frame, bounds) {
    const rect = rectOfGlassBox(this.contentRect(glassBoxOf(frame)));
    const shifted = this.localRect(frame);
    const sx = bounds.width / smax(frame.width, 1), sy = bounds.height / smax(frame.height, 1);
    const local = new CGPoint(bounds.minX + (rect.minX - shifted.minX) * sx, bounds.minY + (rect.minY - shifted.minY) * sy);
    return { rect, local, frame: shifted };
}

function localRect(r) {
    if (Array.isArray(r)) return localRect.call(this, rectOfGlassBox(r));
    return r.offsetBy(-this.canvas[0], -this.canvas[1]);
}

function roundedMember(element) {
    const local = element.clone();
    local.frame[0] -= this.canvas[0];
    local.frame[1] -= this.canvas[1];
    local.gradientOvalization = this.root.elements[0].gradientOvalization;
    return local;
}

export function install() {
    Object.defineProperty(CGRect.prototype, 'glassBox', { configurable: true, get() { return glassBoxOf(this); } });
    CGRect.init$glassBox = rectOfGlassBox;
    Object.assign(MetalGlassPlan.prototype, { lens, localRect, roundedMember });
}
