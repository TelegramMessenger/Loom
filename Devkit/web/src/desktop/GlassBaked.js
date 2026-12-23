import { ColorRef } from '../core/Style.js';
import { LoomGlassSpecPolicy } from '../core/GlassSpecPolicy.js';
import { LoomBakedGlassKey } from '../core/BakedGlass.js';
import { Gradient, Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { GlassHost, GlassLook } from './Glass.js';

export class BakedGlass {
    constructor(backdrop, palette, corner = 0, size, scale = GlassHost.scale) {
        const dark = GlassLook.appearance(backdrop, palette), spec = new LoomGlassSpecPolicy(backdrop, corner, () => (dark ? 0 : 1));
        const share = spec.untintedAlpha, tint = spec.tint$in(palette);
        let fill;
        if (dark && tint === null) {
            fill = LoomBakedGlassKey.darkFill(share);
        } else {
            const ink = tint ?? palette.ink$_$_(ColorRef.token('card'), 'card').opaque(share);
            fill = LoomBakedGlassKey.mix([ink.r, ink.g, ink.b, ink.a], dark);
        }
        this.key = new LoomBakedGlassKey(dark, fill, LoomBakedGlassKey.radius(spec.radius, size), scale, spec.shadow, spec.border);
    }

    get fill() { const f = this.key.fill; return new Ink(f[0], f[1], f[2], f[3]); }
    get line() { const h = this.key.hairline; return new Ink(h.white, h.white, h.white, h.alpha); }
    get coat() { const fill = this.fill; return this.key.shadow ? fill.opaque(fill.a * (2 - fill.a)) : fill; }

    get inside() {
        const coat = this.coat;
        if (!this.key.shadow) return coat;
        const alpha = 1 - (1 - coat.a) * (1 - this.key.shadowAlpha * this.fill.a), share = alpha > 0 ? coat.a / alpha : 0;
        return new Ink(coat.r * share, coat.g * share, coat.b * share, alpha);
    }

    rim(height) {
        const radius = this.key.radius, edge = Math.min(0.5, radius / height), share = radius / (2 * radius + 1), alphas = this.key.rimAlphas;
        const ink = at => new Ink(1, 1, 1, alphas.top + (alphas.bottom - alphas.top) * at);
        return new Gradient([{ at: 0, ink: ink(0) }, { at: edge, ink: ink(share) }, { at: 1 - edge, ink: ink(1 - share) }, { at: 1, ink: ink(1) }], 180);
    }

    paint(c, bounds) {
        if (!(bounds.width > 0 && bounds.height > 0)) return;
        const radii = Radii.init$_(this.key.radius).clamped(bounds.size), scale = this.key.scale;
        if (this.key.shadow) {
            c.shadow$_$radius$dx$dy$blur$_(bounds, radii.tl, 0, LoomBakedGlassKey.shadowDrop / scale, LoomBakedGlassKey.shadowBlur / 2 / scale,
                new Ink(0, 0, 0, this.key.shadowAlpha * this.fill.a));
        }
        c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, this.coat);
        if (!this.key.border) return;
        c.fill$_$_$_$gradient$border$borderInk$dash(bounds.insetBy(-0.5, -0.5), radii.map(r => r + 0.5), null, null, 0.5, this.line);
        c.rim(bounds, radii, this.rim(bounds.height), 1);
    }
}
