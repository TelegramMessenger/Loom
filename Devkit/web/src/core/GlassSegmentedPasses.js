import { CGPoint, CGSize, CGRect } from './geometry.js';
import { MetalGlassPress } from './MetalGlassControls.js';
import { MetalGlassControlScenes } from './MetalGlassControlScenes.js';
import { MetalGlassVibrant } from './GlassProgramControls.js';
import { GlassProgramSegmented } from './GlassProgramSegmented.js';

const f32 = Math.fround;

export class GlassSegmentedLensShape {
    constructor(f) {
        const flex = f.state.platter.scale, stretch = f.state.lensScale;
        this.frame = f.flexed(f.state.rect);
        this.radius = this.frame.height / 2;
        const stretched = Math.abs(stretch.width - 1) > 1e-5 || Math.abs(stretch.height - 1) > 1e-5;
        const size = stretched ? new CGSize(this.frame.width / stretch.width, this.frame.height / stretch.height) : this.frame.size;
        this.unflexed = new CGRect(this.frame.minX / flex, this.frame.minY / flex, size.width / flex, size.height / flex);
        this.transform = stretched ? [this.frame.minX / flex, this.frame.minY / flex, stretch.width, stretch.height] : null;
    }
}

class Displacement {
    constructor(scene, lens, height, amount, flex) {
        this.scene = scene;
        this.lens = lens;
        this.height = height;
        this.amount = f32(amount);
        this.flex = f32(flex);
    }

    static init$lens$canvas$scale$progress(lens, canvas, scale, progress) {
        if (!(progress > 0)) return null;
        const scene = MetalGlassControlScenes.lens(lens, canvas, scale);
        if (scene === null) return null;
        scene.elements[0].gradientOvalization = 0.5;
        return new Displacement(scene, lens, lens.height * 36 / 70, f32(9 * progress * scale), 1);
    }

    static icons(lens, canvas, scale, progress, growth) {
        const r = lens.height / 2;
        const out = [];
        for (const [ovalization, amount, height] of [[0.5, 17.5 * growth, 11.2 * growth], [0, 0.4 * r, 0.32 * r]]) {
            if (!(progress > 0)) continue;
            const scene = MetalGlassControlScenes.lens(lens, canvas, scale);
            if (scene === null) continue;
            scene.elements[0].gradientOvalization = ovalization;
            out.push(new Displacement(scene, lens, height, f32(-amount * progress * scale), 1));
        }
        return out;
    }

    clone() { return new Displacement(this.scene.clone(), this.lens.clone(), this.height, this.amount, this.flex); }

    parameters(scale) {
        return [f32(this.lens.minX * scale), f32(this.lens.minY * scale), f32(this.lens.maxX * scale), f32(this.lens.maxY * scale), f32(this.height),
            this.amount, this.flex];
    }
}

class Pass {
    static displacement(d) { return { $: 'displacement', _0: d }; }
    static vibrant(v, label) { return { $: 'vibrant', _0: v, label }; }
}

class Lens {
    constructor(scene, foregroundAspect, opacity) {
        this.scene = scene;
        this.foregroundAspect = foregroundAspect;
        this.opacity = opacity;
    }
}

export class GlassSegmentedPasses {
    static Displacement = Displacement;
    static Pass = Pass;
    static Lens = Lens;

    constructor(f, root, labels) {
        this.platter = [];
        this.clones = [];
        this.lens = null;
        const layout = f.layout, state = f.state, scale = root.scale, flex = state.platter.scale;
        const shape = new GlassSegmentedLensShape(f);
        const outline = f.flexed(new CGRect(CGPoint.zero, layout.controlSize));
        const ink = MetalGlassVibrant.offset(f.labelOffset);
        const placed = [];
        for (let i = 0; i < layout.labels.length; i++) {
            if (!(i < labels.length)) continue;
            if (labels[i] !== null) placed.push({ index: i, rect: labels[i] });
        }
        const lensScene = () => {
            const scene = MetalGlassControlScenes.lens(shape.unflexed, root.canvas.map(v => v / flex), scale * flex);
            if (shape.transform !== null && scene !== null) scene.shapeTransform = shape.transform;
            return scene;
        };

        if (state.lifted && state.p > 0) {
            const scene = lensScene();
            if (scene !== null) {
                scene.elements[0].gradientOvalization = 0.5;
                this.platter.push(Pass.displacement(new Displacement(scene, shape.frame, layout.size.displacementHeight,
                    f32(9 * state.p * scale * flex), f32(flex))));
            }
        }
        const pill = state.lifted ? MetalGlassVibrant.layerOpacity(1 - state.p) : 1;
        if (pill > 0) {
            const vibrant = new MetalGlassVibrant(MetalGlassVibrant.offset(f.pillOffset), undefined, pill, [shape.frame, shape.radius], null,
                [outline, outline.height / 2]);
            for (let k = 0; k < Math.max(1, state.pillLayers); k++) this.platter.push(Pass.vibrant(vibrant, null));
        }
        if (!state.lifted) {
            const label = placed.find(l => l.index === state.selected);
            if (label !== undefined) {
                this.platter.push(Pass.vibrant(new MetalGlassVibrant(ink, undefined, undefined, null, f.contentLabelRect(label.rect)), label.index));
            }
        }
        for (const label of placed) {
            this.platter.push(Pass.vibrant(new MetalGlassVibrant(ink, undefined, undefined, null, f.contentLabelRect(label.rect), null,
                [shape.frame, shape.radius], null, null, true), label.index));
        }
        for (const v of MetalGlassVibrant.glows(state.platter, outline, p => f.flexed(p), flex, null, f.dark)) this.platter.push(Pass.vibrant(v, null));

        if (!state.lifted) return;
        this.clones = placed.map(label => {
            const box = f.cloneRect(f.flexed(layout.labelTextBox(label.index)), label.index);
            const offscreen = state.clonesGrouped || MetalGlassVibrant.cloneNeedsOffscreen(box, shape.frame, shape.radius);
            return Pass.vibrant(new MetalGlassVibrant(ink, undefined, undefined, null, f.cloneRect(f.labelRect(label.rect), label.index),
                [shape.frame, shape.radius], null, null, null, offscreen), label.index);
        });
        if (!(state.p > 0)) return;
        const scene = lensScene();
        if (scene === null) return;
        scene.renderOptions.targetGamma = root.renderOptions.targetGamma;
        const source = MetalGlassPress.lensSourceSize(shape.frame, scale);
        this.lens = new Lens(scene, source.width / source.height, MetalGlassVibrant.layerOpacity(state.p));
    }
}

function labelRect(raster) {
    return this.flexed(new CGRect(raster.minX - this.origin.x, raster.minY - this.origin.y, raster.width, raster.height));
}

function contentLabelRect(raster) {
    const placed = this.labelRect(raster);
    const anchor = (Math.floor(this.origin.x) + this.origin.x + this.layout.controlSize.width) / 2;
    return new CGRect(anchor + this.state.platter.scale * (raster.minX - anchor), placed.minY, placed.width, placed.height);
}

function cloneRect(rect, index) {
    const k = this.state.labelScale, c = this.flexed(this.layout.cloneAnchor(index));
    return new CGRect(c.x + k * (rect.minX - c.x), c.y + k * (rect.minY - c.y), rect.width * k, rect.height * k);
}

export function install() {
    Object.assign(GlassProgramSegmented.prototype, { labelRect, contentLabelRect, cloneRect });
}
