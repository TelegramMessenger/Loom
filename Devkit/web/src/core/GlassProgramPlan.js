import { rounded, intTrunc, eq } from './swift.js';
import { MetalGlassPyramidPlan, MetalGlassForeground, MetalGlassElement, MetalGlassScene } from './MetalGlassModel.js';
import { MetalGlassPathSDF } from './MetalGlassPathSDF.js';
import { MetalGlassControlScenes } from './MetalGlassControlScenes.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function seqMin(a) { if (a.length === 0) return null; let r = a[0]; for (let i = 1; i < a.length; i++) if (a[i] < r) r = a[i]; return r; }
function seqMax(a) { if (a.length === 0) return null; let r = a[0]; for (let i = 1; i < a.length; i++) if (r < a[i]) r = a[i]; return r; }
function clearLowBit(n) { return Math.floor(n / 2) * 2; }

export class MetalGlassPlan {
    constructor(root, scene, pyramid, geometry, canvas, originPixels, rootPixels, width, height) {
        this.root = root;
        this.scene = scene;
        this.pyramid = pyramid;
        this.geometry = geometry;
        this.canvas = canvas;
        this.originPixels = originPixels;
        this.rootPixels = rootPixels;
        this.width = width;
        this.height = height;
    }

    static init$scene$pad(scene, pad) {
        const k = scene.scale;
        const pyramid = new MetalGlassPyramidPlan(scene);
        const u = scene.unionFrame;
        const m = scene.marginWidth + pad;
        const x0 = smax(0, clearLowBit(intTrunc(Math.floor((u[0] - m) * k)))), y0 = smax(0, clearLowBit(intTrunc(Math.floor((u[1] - m) * k))));
        const x1 = smin(intTrunc(rounded(scene.canvas[0] * k)), intTrunc(Math.ceil((u[0] + u[2] + m) * k)));
        const y1 = smin(intTrunc(rounded(scene.canvas[1] * k)), intTrunc(Math.ceil((u[1] + u[3] + m) * k)));
        const width = x1 - x0, height = y1 - y0;
        if (!(width > 0 && height > 0 && width <= 8192 && height <= 8192 && width * height <= 16_777_216)) return null;
        const ox = x0 / k, oy = y0 / k;
        const geometry = pyramid.geometry.clone();
        geometry.originPoints = [geometry.originPoints[0] - ox, geometry.originPoints[1] - oy];
        const local = scene.offset(ox, oy, [width / k, height / k]);
        return new MetalGlassPlan(scene, local, pyramid, geometry, [ox, oy, width / k, height / k], [x0, y0],
            [intTrunc(rounded(scene.canvas[0] * k)), intTrunc(rounded(scene.canvas[1] * k))], width, height);
    }

    static init$scene$sharingCanvas$originPixels$rootPixels$width$height(scene, canvas, originPixels, rootPixels, width, height) {
        const pyramid = new MetalGlassPyramidPlan(scene);
        const ox = canvas[0], oy = canvas[1];
        const geometry = pyramid.geometry.clone();
        geometry.originPoints = [geometry.originPoints[0] - ox, geometry.originPoints[1] - oy];
        const local = scene.offset(ox, oy, [canvas[2], canvas[3]]);
        return new MetalGlassPlan(scene, local, pyramid, geometry, canvas, originPixels, rootPixels, width, height);
    }

    clone() {
        return new MetalGlassPlan(this.root.clone(), this.scene.clone(), this.pyramid.clone(), this.geometry.clone(), this.canvas.slice(),
            this.originPixels.slice(), this.rootPixels.slice(), this.width, this.height);
    }
    equals(o) {
        return o instanceof MetalGlassPlan && this.root.equals(o.root) && this.scene.equals(o.scene) && this.pyramid.equals(o.pyramid)
            && this.geometry.equals(o.geometry) && eq(this.canvas, o.canvas) && eq(this.originPixels, o.originPixels)
            && eq(this.rootPixels, o.rootPixels) && this.width === o.width && this.height === o.height;
    }

    sharing(scene) {
        return MetalGlassPlan.init$scene$sharingCanvas$originPixels$rootPixels$width$height(scene, this.canvas, this.originPixels, this.rootPixels,
            this.width, this.height);
    }

    rootRect(r) { return [r[0] + this.canvas[0], r[1] + this.canvas[1], r[2], r[3]]; }

    contentRect(f) {
        const k = this.root.scale;
        const px = [(f[0] - this.canvas[0]) * k, (f[1] - this.canvas[1]) * k, f[2] * k, f[3] * k];
        const o = MetalGlassForeground.contentOffscreen(px);
        return [o[0] / k, o[1] / k, o[2] / k, o[3] / k];
    }
}

export class MetalGlassGroupLayout {
    constructor(boxes, spacing, dark) {
        const x0 = seqMin(boxes.map(b => b[0])) ?? 0, y0 = seqMin(boxes.map(b => b[1])) ?? 0;
        const x1 = seqMax(boxes.map(b => b[0] + b[2])) ?? 0, y1 = seqMax(boxes.map(b => b[1] + b[3])) ?? 0;
        const m = smin(x1 - x0, y1 - y0);
        this.clamp = MetalGlassPathSDF.groupClamp(m, spacing, dark);
        this.rects = boxes.map(b => MetalGlassPathSDF.groupImageRect(b, m, spacing, dark));
        const left = seqMin(this.rects.map(r => r[0])) ?? 0, top = seqMin(this.rects.map(r => r[1])) ?? 0;
        this.rect = [left, top, (seqMax(this.rects.map(r => r[0] + r[2])) ?? 0) - left, (seqMax(this.rects.map(r => r[1] + r[3])) ?? 0) - top];
    }

    clone() {
        const c = Object.create(MetalGlassGroupLayout.prototype);
        c.clamp = this.clamp;
        c.rects = this.rects.map(r => r.slice());
        c.rect = this.rect.slice();
        return c;
    }
}

function tuneGroup(m) {
    if (!this.inputs.numbers.has('InnerRefractionAmount')) return;
    this.inputs.numbers.set('InnerRefractionAmount', -smin(60, m / 2));
    this.inputs.numbers.set('InnerRefractionHeight', smin(20, m / 4));
}

function platter(size, dark, key) {
    return MetalGlassControlScenes.scene(`${size.rawValue}_${dark ? 'dark' : 'light'}_${key ? 'key' : 'nonkey'}`);
}

function lens(frame, canvas, scale, followsTabs = false) {
    const s = MetalGlassControlScenes.scene('lens');
    if (s === null) return null;
    const h = frame.height, r = h / 2;
    s.canvas = canvas;
    s.scale = scale;
    s.elements = [new MetalGlassElement([frame.minX, frame.minY, frame.width, h], r, true, 0)];
    s.inputs.numbers.set('InnerRefractionAmount', -0.15 * h);
    s.inputs.numbers.set('InnerRefractionHeight', 0.10 * h);
    s.inputs.numbers.set('ShadowAmount', 0.25 * h);
    if (followsTabs) s.inputs.numbers.set('KeyFillHighlightEffectOffset', -2 / smax(2, scale));
    if (s.foreground !== null) {
        const f = s.foreground.clone();
        f.aberrationAmount = (followsTabs ? 1 : -1) * h / 19;
        f.aberrationOffset = r / 0.9;
        f.edgeStart = -0.4 * r;
        if (f.aberrationHeight === 0) f.aberrationHeight = 1e-3;
        if (f.refractionHeight === 0) f.refractionHeight = 1e-3;
        s.foreground = f;
    }
    return s;
}

export function install() {
    Object.assign(MetalGlassScene.prototype, { tuneGroup });
    Object.assign(MetalGlassControlScenes, { platter, lens, lens$frame$canvas$scale: lens, lens$frame$canvas$scale$followsTabs: lens });
}
