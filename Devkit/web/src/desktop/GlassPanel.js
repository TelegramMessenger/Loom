import { ColorRef } from '../core/Style.js';
import { LoomGlassSpecPolicy } from '../core/GlassSpecPolicy.js';
import { Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { GlassLook } from './Glass.js';
import { Painter } from './Painter.js';

const field = (v, name) => v.asRecord?.get(name) ?? null;

export class GlassPanel {
    constructor(backdrop, palette, corner = 0) {
        const dark = GlassLook.appearance(backdrop, palette);
        this.spec = new LoomGlassSpecPolicy(backdrop, corner, () => (dark ? 0 : 1));
        const tint = this.spec.tint$in(palette) ?? palette.ink$_$_(ColorRef.token('card'), 'card').opaque(this.spec.untintedAlpha);
        const base = dark ? new Ink(0.17, 0.17, 0.18) : new Ink(1, 1, 1);
        this.fill = base.mixed(tint.opaque(1), tint.a).opaque(dark ? 0.94 : 0.97);
        this.line = !this.spec.border ? null : dark ? new Ink(1, 1, 1, 0.12) : new Ink(0, 0, 0, 0.06);
    }

    static covers(backdrop) {
        return backdrop.asString === 'glass' || field(backdrop, 'material')?.text === 'glass' || field(backdrop, 'tint') !== null;
    }

    radii(own, size) {
        return own.isZero || this.spec.explicitRadius != null ? Radii.init$_(this.spec.radius).clamped(size) : own;
    }
}

export function install() {
    Object.defineProperty(LoomGlassSpecPolicy.prototype, 'untintedAlpha', {
        configurable: true,
        get() { return Math.max(0, Math.min(1, this.tintAlpha)); },
    });

    Object.assign(LoomGlassSpecPolicy.prototype, {
        tint$in(palette) { return this.tint == null ? null : GlassLook.tint(this.tint, palette, this.colorAlpha ?? null); },
    });

    Object.assign(Painter.prototype, {
        surface(backdrop, c, bounds, own) {
            if (!GlassPanel.covers(backdrop)) {
                let radii = own;
                const radius = (field(backdrop, 'radius') ?? field(backdrop, 'cornerRadius'))?.asDouble ?? null;
                if (radii.isZero && radius !== null) radii = Radii.init$_(radius).clamped(bounds.size);
                return c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, this.palette.ink$_$_(ColorRef.token('elevatedBackground'), 'card').faded(0.9));
            }
            const panel = this.panel(backdrop), radii = panel.radii(own, bounds.size);
            if (panel.spec.shadow) c.shadow$_$_$dx$dy$blur$_(bounds, radii, 0, 1, 6, new Ink(0, 0, 0, 0.12));
            c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, panel.fill, null, panel.line === null ? 0 : 0.5, panel.line ?? Ink.clear);
        },

        panel(backdrop) {
            this.flatPanels += 1;
            return new GlassPanel(backdrop, this.palette);
        },
    });
}
