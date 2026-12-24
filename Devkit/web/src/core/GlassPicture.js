import { CGPoint } from './geometry.js';
import { rounded, eq, hashString, hashCombine } from './swift.js';
import { MetalGlassPress, MetalGlassSegmentedLayout } from './MetalGlassControls.js';
import { MetalGlassVibrant } from './GlassProgramControls.js';
import { GlassProgramSegmented } from './GlassProgramSegmented.js';

export class GlassPicture {
    constructor(numbers, text) {
        this.numbers = numbers;
        this.text = text;
    }
    clone() { return this; }
    equals(o) { return o instanceof GlassPicture && eq(this.numbers, o.numbers) && eq(this.text, o.text); }
    hash() {
        let h = 0;
        for (const n of this.numbers) h = hashCombine(h, hashString(String(n)));
        for (const t of this.text) h = hashString(t, h);
        return h;
    }
}

export function install() {
    Object.defineProperty(MetalGlassPress.State.prototype, 'pictureNumbers', {
        configurable: true,
        get() {
            const big = this.bigGlowOpacity > MetalGlassVibrant.visibleGlow ? this.bigGlowOpacity : 0;
            if (!(this.glowOpacity > MetalGlassVibrant.visibleGlow)) return [this.scale, big, big > 0 ? this.glowLimit : 0, 0, 0, 0, 0, 0];
            return [this.scale, big, this.glowLimit, this.glowOpacity, this.glowSize, this.glowBaseSize, this.glowCenter.x, this.glowCenter.y];
        },
    });

    Object.defineProperty(GlassProgramSegmented.prototype, 'picture', {
        configurable: true,
        get() {
            const state = this.state, rect = state.rect;
            const place = [this.origin.x, this.origin.y, rect.minX, rect.minY, rect.width, rect.height, state.lensScale.width, state.lensScale.height];
            const flags = [state.lifted, state.clonesGrouped, this.dark, this.key].map(b => (b ? 1.0 : 0));
            return new GlassPicture([...place, ...flags, state.p, state.selected, state.pillLayers, ...state.platter.pictureNumbers],
                [this.layout.size.rawValue, ...this.layout.labels]);
        },
    });

    Object.assign(MetalGlassSegmentedLayout.prototype, {
        origin(host) {
            return new CGPoint(host.minX + rounded((host.width - this.controlSize.width) / 2), host.minY + rounded((host.height - this.controlSize.height) / 2));
        },

        pill(x) {
            const reach = this.size.pillGap / 2;
            const i = this.pillFrames.findIndex(f => x >= f.minX - reach && x < f.maxX + reach);
            return i < 0 ? null : i;
        },
    });
}
