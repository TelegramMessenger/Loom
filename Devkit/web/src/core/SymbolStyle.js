import { CGRect, CGSize } from './geometry.js';
import { K } from './Value.js';
import { hashString } from './swift.js';
import { LoomSymbolAvailability } from './SymbolAvailability.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSymbolStyle {
    constructor(r) {
        const size = r.get('size')?.asDouble ?? 0;
        this.size = Number.isFinite(size) ? smax(0, smin(size, 1024)) : 0;
        const weight = r.get('weight')?.asString ?? null;
        this.weight = weight == null || weight.length === 0 ? null : weight;
        const fallback = r.get('fallback')?.asString ?? null;
        this.fallback = fallback == null || fallback.length === 0 ? null : fallback;
    }
    static init$_(value) {
        if (value == null || value.k !== K.record) return null;
        return new LoomSymbolStyle(value.v);
    }

    equals(o) { return o instanceof LoomSymbolStyle && this.size === o.size && this.weight === o.weight && this.fallback === o.fallback; }
    hash() { return hashString(`${this.size}\u0000${this.weight}\u0000${this.fallback}`); }

    static style(value, isSymbol) {
        if (!(value.k === K.record && isSymbol)) return null;
        return LoomSymbolStyle.init$_(value);
    }

    static fallback(value, isSymbol, available) {
        const style = LoomSymbolStyle.style(value, isSymbol);
        if (style == null || style.fallback == null || available()) return null;
        return style.fallback;
    }

    static isAvailable(name) { return LoomSymbolAvailability.isAvailable$_(name); }

    static rasterSize(natural, mode, hasSliceOrNine, scale) {
        if (!(mode.length !== 0 && !hasSliceOrNine && scale > 0)) return null;
        return new CGSize(Math.ceil(natural.width * scale) / scale, Math.ceil(natural.height * scale) / scale);
    }

    natural(art) {
        const side = smax(art.width, art.height);
        if (!(this.size > 0 && side > 0 && Number.isFinite(side))) return null;
        return new CGSize(art.width * this.size / side, art.height * this.size / side);
    }

    static drawRect(natural, size, shrinkOnly) {
        const fit = smin(size.width / smax(natural.width, 1), size.height / smax(natural.height, 1));
        const f = shrinkOnly ? smin(fit, 1) : fit;
        const w = natural.width * f, h = natural.height * f;
        return new CGRect((size.width - w) / 2, (size.height - h) / 2, w, h);
    }
}
