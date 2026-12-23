import { CGSize } from '../core/geometry.js';
import { ColorRef } from '../core/Style.js';
import { MetalGlassLook } from '../core/GlassLook.js';
import { LoomGlassTouchPlan } from '../core/GlassTouchPlan.js';
import { Ink, Log } from './Theme.js';
import { H, boolResult } from './host.js';

export class GlassBackend {
    constructor(name) { this.name = name; this.rawValue = name; Object.freeze(this); }
    static gpui = new GlassBackend('gpui');
    static flat = new GlassBackend('flat');
    static allCases = Object.freeze([GlassBackend.gpui, GlassBackend.flat]);
    static fromRaw(raw) { return GlassBackend.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }
}

let reported = null;

export class GlassSetting {
    static requested = null;
    static environment = null;
    static supported = () => boolResult(H.loom_glass_supported());
    static reducesTransparency = false;

    static get wanted() { return GlassSetting.requested ?? GlassSetting.environment ?? GlassBackend.gpui; }
    static get active() {
        return GlassSetting.wanted === GlassBackend.gpui && !GlassSetting.reducesTransparency && GlassSetting.supported() ? GlassBackend.gpui : GlassBackend.flat;
    }

    static get summary() {
        const wanted = GlassSetting.wanted, active = GlassSetting.active;
        if (wanted === active) return `glass: ${active.rawValue}`;
        const reason = GlassSetting.reducesTransparency ? 'the system reduces transparency' : `this renderer has no effects for ${wanted.rawValue}`;
        return `glass: ${active.rawValue}, ${reason}`;
    }

    static report() {
        if (!Log.verbose) return;
        const summary = GlassSetting.summary;
        if (summary === reported) return;
        reported = summary;
        Log.warn(summary);
    }
}

export class GlassHost {
    static size = new CGSize(0, 0);
    static scale = 2.0;
    static capturing = false;
}

export { MetalGlassLook as GlassLook };

const field = (v, name) => v.asRecord?.get(name) ?? null;

export function install() {
    Object.assign(MetalGlassLook, {
        appearance(value, palette) {
            return MetalGlassLook.isDark(value, palette.isDark, () => {
                const ink = palette.ink$_$_(ColorRef.token('background'), 'background');
                return 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b;
            });
        },

        isGlass(value) {
            if (value.asRecord === null) return false;
            return field(value, 'material')?.text === 'glass' && field(value, 'look')?.text !== 'baked';
        },

        isBaked(value) {
            if (value.asRecord === null) return false;
            return field(value, 'material')?.text === 'glass' && field(value, 'look')?.text === 'baked';
        },

        tint(named, palette, alpha) {
            let tint;
            const parts = named.asList;
            if (parts !== null && (parts.length === 3 || parts.length === 4)) {
                const c = parts.map(part => { const d = part.asDouble; return d === null ? 0 : Number.isNaN(d) ? 0 : Math.max(0, Math.min(1, d)); });
                tint = new Ink(c[0], c[1], c[2], c.length === 4 ? c[3] : 1);
            } else {
                tint = palette.ink$_$_(ColorRef.init$_(named), 'card');
            }
            if (alpha != null && !Number.isNaN(alpha)) tint = tint.opaque(Math.max(0, Math.min(1, alpha)));
            return tint;
        },

        of(e, palette, keyWindow, pressed) {
            const value = e.glassBackdrop;
            if (!MetalGlassLook.isGlass(value)) return null;
            return MetalGlassLook.init$_$cornerRadius$dark$keyWindow$interacting$tint(value, e.style.cornerRadius, MetalGlassLook.appearance(value, palette), keyWindow,
                pressed && LoomGlassTouchPlan.isInteractive(e), (named, alpha) => {
                    const ink = MetalGlassLook.tint(named, palette, alpha);
                    return [ink.r, ink.g, ink.b, ink.a];
                });
        },
    });

    Object.defineProperty(MetalGlassLook.prototype, 'numbers', {
        configurable: true,
        get() {
            return [this.dark, this.clear, this.keyWindow, this.interacting, this.clip, this.contentLensing].map(b => (b ? 1 : 0))
                .concat([this.radius], this.tint ?? [-1]);
        },
    });
}
