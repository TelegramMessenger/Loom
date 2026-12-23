import { CGRect } from './geometry.js';
import { rounded, eq, hashString } from './swift.js';

const PAD = 8;

export class LoomBakedGlassKey {
    static get pad() { return PAD; }
    static get fillLimit() { return 64; }
    static get shadowDrop() { return 2; }
    static get shadowBlur() { return 10; }

    constructor(dark, fill, radius, scale, shadow, border) {
        this.dark = dark;
        this.fill = fill;
        this.radius = radius;
        this.scale = scale;
        this.shadow = shadow;
        this.border = border;
    }

    clone() { return new LoomBakedGlassKey(this.dark, this.fill.slice(), this.radius, this.scale, this.shadow, this.border); }
    equals(o) {
        return o instanceof LoomBakedGlassKey && o.dark === this.dark && eq(o.fill, this.fill) && o.radius === this.radius
            && o.scale === this.scale && o.shadow === this.shadow && o.border === this.border;
    }
    hash() { return hashString(this.key); }
    get key() { return `${this.dark ? 1 : 0}|${this.fill.join(',')}|${this.radius}|${this.scale}|${this.shadow ? 1 : 0}|${this.border ? 1 : 0}`; }

    get shadowAlpha() { return this.dark ? 0.32 : 0.13; }
    get rimAlphas() { return this.dark ? { top: 0.22, bottom: 0.06 } : { top: 0.9, bottom: 0.35 }; }
    get hairline() { return this.dark ? { white: 1, alpha: 0.08 } : { white: 0, alpha: 0.05 }; }

    static radius(radius, size) {
        return rounded(Math.max(0, Math.min(radius, Math.min(size.width, size.height) / 2)));
    }

    get side() { return 2 * (PAD + this.radius) + 1; }
    get pixelSize() { return Math.trunc(Math.ceil(this.side * this.scale)); }
    get rect() {
        const side = this.side;
        return new CGRect(PAD, PAD, side - 2 * PAD, side - 2 * PAD);
    }

    get contentsCenter() {
        const side = this.side;
        const edge = (PAD + this.radius) / side;
        return new CGRect(edge, edge, 1 / side, 1 / side);
    }

    static darkFill(alpha) {
        return [0, 0, 0, rounded((0.12 + alpha * 0.6) * 255) / 255];
    }

    static mix(components, dark) {
        const base = dark ? [0.17, 0.17, 0.18] : [1, 1, 1];
        const rgb = LoomBakedGlassKey.srgb(components);
        const a = rgb[3];
        const mixed = [0, 1, 2].map(i => base[i] * (1 - a) + rgb[i] * a);
        return [...mixed, dark ? 0.94 : 0.97].map(v => rounded(v * 255) / 255);
    }

    static srgb(components) {
        const comps = components ?? [1, 1, 1, 1];
        switch (comps.length) {
            case 2: return [comps[0], comps[0], comps[0], comps[1]];
            case 4: return comps;
            default: return [1, 1, 1, 1];
        }
    }
}
