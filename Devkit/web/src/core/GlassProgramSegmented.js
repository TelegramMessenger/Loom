import { CGPoint, CGSize, CGRect } from './geometry.js';
import { MetalGlassRecipe, MetalGlassPacker } from './MetalGlassModel.js';
import { MetalGlassPress } from './MetalGlassControls.js';
import { MetalGlassControlScenes } from './MetalGlassControlScenes.js';
import { MetalGlassPlan } from './GlassProgramPlan.js';
import { MetalGlassVibrant } from './GlassProgramControls.js';
import { GlassSegmentedPasses } from './GlassSegmentedPasses.js';
import { GlassProgramBuilder, GlassProgramGlass } from './GlassProgramBuilder.js';
import { GlassProgramShader, GlassProgramEntry, GlassProgramFormat, GlassProgramTarget, GlassProgramBinding, GlassProgramBlend } from './GlassProgram.js';

const f32 = Math.fround;

export class GlassProgramSegmented {
    static platterPad = 12;
    static lensPad = 4;

    constructor(layout, state, dark, key, origin) {
        this.layout = layout;
        this.state = state;
        this.dark = dark;
        this.key = key;
        this.origin = origin;
    }

    clone() { return new GlassProgramSegmented(this.layout, this.state.clone(), this.dark, this.key, this.origin.clone()); }

    get pillOffset() { return this.dark ? 0.08 : -0.08; }
    get labelOffset() { return this.dark ? (this.key ? 0.95 : 0.2) : (this.key ? -1 : -0.3); }

    static labelBaseline(layout, index) {
        const box = layout.labelTextBox(index);
        return new CGPoint(box.minX + 1, box.minY + 10.75);
    }

    flexed(p) {
        if (p instanceof CGRect) {
            const r = p;
            const a = this.flexed(r.origin);
            return new CGRect(a.x, a.y, r.width * this.state.platter.scale, r.height * this.state.platter.scale);
        }
        const size = this.layout.controlSize;
        const fs = this.state.platter.scale;
        const cc = new CGPoint(this.origin.x + size.width / 2, this.origin.y + size.height / 2);
        return new CGPoint(cc.x + fs * (p.x - size.width / 2), cc.y + fs * (p.y - size.height / 2));
    }

    plan$canvas$scale$gamma(canvas, scale, gamma) {
        const base = MetalGlassControlScenes.platter(this.layout.size, this.dark, this.key);
        if (base === null) return null;
        return this.plan$platter$canvas$scale$gamma(base, canvas, scale, gamma);
    }

    plan$platter$canvas$scale$gamma(base, canvas, scale, gamma) {
        const platter = base.clone();
        const size = this.layout.controlSize;
        const pr = this.flexed(new CGRect(CGPoint.zero, size));
        platter.canvas = canvas;
        platter.scale = scale;
        platter.elements[0].frame = [pr.minX, pr.minY, pr.width, pr.height];
        platter.elements[0].cornerRadius = pr.height / 2;
        platter.renderOptions.targetGamma = gamma;
        const edge = MetalGlassRecipe.edgeHighlight(scale);
        platter.inputs.numbers.set('KeyFillHighlightHeight', edge);
        platter.inputs.numbers.set('KeyFillHighlightEffectOffset', -edge);
        if (scale > 2) platter.inputs.numbers.set('KeyFillHighlightColorBias', (platter.inputs.numbers.get('KeyFillHighlightColorBias') ?? 0) * 1.2);
        const fixed = platter.clone();
        const rest = new CGRect(this.origin, size);
        fixed.elements[0].frame = [rest.minX, rest.minY, rest.width, rest.height];
        const shared = MetalGlassPlan.init$scene$pad(fixed, GlassProgramSegmented.platterPad);
        if (shared === null) return null;
        return { plan: shared.sharing(platter), platter };
    }
}

function segmented(f, plan, labels) {
    const scene = plan.root;
    const passes = new GlassSegmentedPasses(f, scene, labels.map(l => (l === null ? null : l.rect)));
    const canvas = new CGSize(scene.canvas[0], scene.canvas[1]);
    const put = (pass, builder) => {
        switch (pass.$) {
            case 'displacement':
                return builder.displacement(plan, pass._0);
            case 'vibrant': {
                const vibrant = pass._0, label = pass.label;
                let mask = label === null ? null : labels[label];
                if (vibrant.mask !== null && mask !== null) {
                    mask = mask.clone();
                    mask.rect = vibrant.mask;
                }
                return this.vibrant(vibrant, mask, canvas, scene.scale, scene.renderOptions.targetGamma);
            }
        }
        return false;
    };
    if (!(this.glass(new GlassProgramGlass(plan), builder => passes.platter.every(p => put(p, builder)))
        && passes.clones.every(p => put(p, this)))) return false;
    const lens = passes.lens;
    if (lens === null) return true;
    const base = plan.clone();
    base.canvas = plan.canvas.map(v => v / f.state.platter.scale);
    return this.glass(new GlassProgramGlass(base.sharing(lens.scene), undefined, undefined, lens.foregroundAspect, lens.opacity));
}

function displacement(plan, d) {
    const s = plan.root.scale;
    const area = this.box(d.lens, s);
    if (area === null) return true;
    const platter = plan.root.clone();
    platter.originPx = [this.frame.originPixels[0], this.frame.originPixels[1]];
    const ds = d.scene.clone();
    ds.originPx = platter.originPx.slice();
    const clip = this.texture(area.width, area.height, GlassProgramFormat.rgba8Unorm);
    const platterU = GlassProgramBuilder.padded(MetalGlassPacker.pack(platter, plan.pyramid.geometry), 332);
    const lensU = GlassProgramBuilder.padded(MetalGlassPacker.pack(ds, plan.pyramid.geometry), 332);
    this.draw(GlassProgramShader.controls, GlassProgramEntry.clipFrag,
        this.controlBindings(GlassProgramBinding.frame, platterU, undefined, this.controlParameters(undefined, undefined, area)),
        GlassProgramTarget.texture(clip, 0), undefined, null);
    const p = new Array(23).fill(0);
    p.splice(0, 7, ...d.parameters(s));
    p[22] = f32(s);
    this.draw(GlassProgramShader.controls, GlassProgramEntry.displaceFrag,
        this.controlBindings(GlassProgramBinding.frame, lensU, undefined, this.controlParameters(p, area), GlassProgramBinding.texture(clip)),
        GlassProgramTarget.frame, undefined, area);
    return true;
}

function lens(rect, canvas, scale, progress, dark, drawsPill = true, plan) {
    const size = new CGSize(canvas[0], canvas[1]);
    if (drawsPill && progress < 1 && !this.vibrant(new MetalGlassVibrant(MetalGlassVibrant.offset(dark ? 0.08 : -0.08), undefined, 1 - progress,
        [rect, rect.height / 2]), null, size, scale, 2.2)) return false;
    if (!(progress > 0.001)) return true;
    const z = drawsPill ? MetalGlassPress.lensSourceSize(rect, scale) : MetalGlassPress.tabLensSourceSize(rect, canvas, scale);
    return this.glass(new GlassProgramGlass(plan, undefined, undefined, z.width / z.height, progress));
}

function lensPlan(rect, canvas, scale) {
    const lens = MetalGlassControlScenes.lens(rect, canvas, scale);
    if (lens === null) return null;
    lens.renderOptions.targetGamma = 2.2;
    return MetalGlassPlan.init$scene$pad(lens, GlassProgramSegmented.lensPad);
}

export function install() {
    Object.assign(GlassProgramBuilder.prototype, { segmented, displacement, lens });
    Object.assign(GlassProgramBuilder, { lensPlan });
}
