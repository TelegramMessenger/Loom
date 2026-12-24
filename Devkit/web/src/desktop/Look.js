import { K, Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { ElementStyle } from '../core/ElementStyle.js';
import { Radii } from './Canvas.js';
import { Blend } from './Blend.js';
import { Ink } from './Theme.js';
import { GlassLook } from './Glass.js';
import { ShaderEffect } from './ShaderEffect.js';
import { BoxLook, BoxShadow } from './BoxLook.js';
import { LoomShadowPlan } from '../core/ShadowPlan.js';
import { LoomTextPathSpec } from '../core/TextPathGeometry.js';

const isNull = v => v.k === K.null;

const Surface = Object.freeze({
    none: Object.freeze({ $: 'none', isSeen: false }),
    plain: (ink, border, line) => ({ $: 'plain', _0: ink, border, _2: line, isSeen: true }),
    custom: box => ({ $: 'custom', _0: box, isSeen: true }),
});

class Text {
    constructor(e, type, width, ink) {
        this.width = width;
        this.ink = ink;
        const text = type.text(e, true, ink);
        this.content = text.content;
        this.block = type.block$_$_$width(e, text, width);
    }
}

function sameInk(a, b) { return a == null ? b == null : a.equals(b); }

export class Look {
    static Surface = Surface;
    static Text = Text;

    constructor(e, palette, generation) {
        const s = e.style, scrolls = e.kind.isScroll;
        this.hasParticleOverlay = e.kind !== NodeKind.particles && !isNull(s.particles);
        this.stamp = e.styleStamp;
        this.palette = generation;
        this.effect = isNull(s.shader) ? null : ShaderEffect.init$_(e);
        this.isShaded = this.effect !== null || (!isNull(s.alphaMorphology) && ShaderEffect.covers(e));
        this.hidden = s.hidden;
        const blending = s.blend;
        this.blend = blending.length === 0 ? null : Blend.init$_(blending);
        this.cuts = Blend.cuts(blending) && !s.hidden && !s.maskContent;
        this.skipped = s.hidden || s.maskContent || this.cuts;
        this.groups = s.glassGroup >= 0;
        this.draws = Look.draws(e.kind);
        const backdrop = s.backdrop, clipsChildren = s.clip && !GlassLook.isGlass(backdrop) && !GlassLook.isBaked(backdrop);
        this.clips = (clipsChildren || scrolls) && s.shadow === 0 && s.pathData.length === 0;
        this.bounded = s.clip || scrolls;
        this.hasMask = !isNull(s.mask);
        this.bendsBottom = s.bendsBottom;
        this.guarded = s.preventsCapture;
        this.oneSided = s.hidesBackface;
        this.opacity = Look.opacity(e);
        this.padding = s.padding;
        this.blur = Look.blur(e);
        this.shadow = BoxShadow.init$_$_$opacity(LoomShadowPlan.init$_(s), palette);
        this.surface = Look.surface(e, this.shadow, palette);
        this.posed = s.scale !== 1 || s.scaleX !== 1 || s.scaleY !== 1 || s.rotation !== 0 || s.offsetX !== 0 || s.offsetY !== 0 || !isNull(s.rotation3D);
        this.path = e.kind === NodeKind.text ? LoomTextPathSpec.init$_(s.alongPath) : null;
        this.isPlain = this.path === null && this.opacity === 1 && this.blur === 0 && this.blend === null && !this.posed && !this.oneSided && !this.guarded && !this.hasParticleOverlay
            && !this.hasMask && this.shadow?.plan.usesPath !== false && !this.isShaded;
        this.isFrameOnly = !this.surface.isSeen && !this.draws && !this.groups && !this.clips && !scrolls;
        this.rounded = s.cornerRadius !== 0 || !isNull(s.corners);
        this.corners = null;
        this._text = null;
        this.textChanges = false;
        this.changes = null;
        this.children = null;
        this.digits = null;
        this.checkmark = null;
        this.slide = null;
        this.linear = null;
        this.reach = null;
        this.pathText = null;
    }

    static opacity(e) { return e.style.opacity * (e.kind === NodeKind.segments && e.style.disabled ? 0.45 : 1); }

    static blur(e) { return Math.min(200, Math.max(0, e.style.blur)); }

    static draws(kind) {
        switch (kind) {
            case NodeKind.vstack: case NodeKind.hstack: case NodeKind.zstack: case NodeKind.spacer: case NodeKind.button: case NodeKind.scroll:
            case NodeKind.hscroll: case NodeKind.list: case NodeKind.hlist: case NodeKind.grid: case NodeKind.wrap: case NodeKind.fits: case NodeKind.rect:
            case NodeKind.circle: case NodeKind.conditional: case NodeKind.forEach: case NodeKind.group: case NodeKind.bind:
                return false;
            default:
                return true;
        }
    }

    static surface(e, shadow, palette) {
        const s = e.style, isPlain = shadow === null && isNull(s.gradient) && isNull(s.borderSides) && isNull(s.dash);
        if (!(s.ripple == null && e.kind !== NodeKind.textField && e.kind !== NodeKind.searchField && (isPlain || e.kind !== NodeKind.segments)
            && s.pathData.length === 0 && isNull(s.backdrop) && isNull(s.mask) && isNull(s.shader) && isNull(s.alphaMorphology) && s.pressColor == null && s.hoverColor == null)) return Surface.custom(null);
        let ink;
        switch (e.kind) {
            case NodeKind.circle: case NodeKind.rect: ink = palette.ink$_(s.background ?? s.foreground); break;
            case NodeKind.divider: case NodeKind.slider: case NodeKind.progress: case NodeKind.toggle: case NodeKind.segments: case NodeKind.stepSlider:
            case NodeKind.radialProgress:
                ink = null;
                break;
            default: ink = palette.ink$_(s.background);
        }
        if (!isPlain) return Surface.custom(BoxLook.init$_$_$_$_(e, ink, shadow, palette));
        const border = e.kind === NodeKind.segments ? 0 : s.borderWidth;
        if (ink == null && border <= 0) return Surface.none;
        return Surface.plain(ink, border, border > 0 ? palette.ink$_$_(s.borderColor, 'separator') : Ink.clear);
    }

    moves(e) { return this.posed || e.rightToLeft; }

    radii(e, size) {
        if (e.kind === NodeKind.circle) return Radii.init$_(Math.min(size.width, size.height) / 2);
        if (!this.rounded) return new Radii();
        if (this.corners !== null && this.corners.size.equals(size)) return this.corners.radii;
        const radii = Radii.init$_$_(e.style, size);
        this.corners = { size, radii };
        return radii;
    }

    text(e, type, width, ink = null, isGone = false) {
        const text = this._text;
        if (text !== null && (isGone || (!this.textChanges && text.width === width && sameInk(text.ink, ink)))) {
            type.keep(text.block);
            return text;
        }
        const made = new Text(e, type, width, ink);
        this._text = made;
        this.textChanges = made.content.marks.some(m => m.image != null || m.spoiler);
        return made;
    }
}

export function install() {
    Object.defineProperty(ElementStyle.prototype, 'desktopBackdrop', {
        configurable: true,
        get() {
            const value = this.backdrop;
            if (value.k === K.record && value.v.get('material')?.asString === 'variableBlur') return Value.null;
            return value;
        },
    });
}
