import { CGPoint, CGSize, CGRect } from './geometry.js';
import { K } from './Value.js';

function smax(x, y) { return y >= x ? y : x; }

export const LoomParabola = Object.freeze({
    points(a, b, elevation, count = 10) {
        const mid = new CGPoint((a.x + b.x) / 2, a.y + (a.y > b.y ? elevation : -elevation));
        const straight = Math.abs(a.y - b.y) < 5 && Math.abs(a.x - b.x) < 5;
        const out = [];
        for (let i = 0; i < count; i++) {
            const k = i / (count - 1);
            const x = a.x * (1 - k) + b.x * k;
            if (straight) { out.push(new CGPoint(x, a.y * (1 - k) + b.y * k)); continue; }
            const y = a.y * 2 * (k - 0.5) * (k - 1) - mid.y * 4 * k * (k - 1) + b.y * 2 * k * (k - 0.5);
            out.push(new CGPoint(x, y));
        }
        return out;
    },
});

export class LoomOverlayOptions {
    constructor(value) {
        this.then = null;
        this.elevation = 50;
        this.scale = 2.0;
        this._size = null;
        this.anchor = 'center';
        this.inset = 0;
        this._duration = null;
        if (value.k !== K.record) return;
        const fields = value.v;
        const name = fields.get('then')?.asString ?? null;
        if (name !== null && name.length !== 0) this.then = name;
        this.elevation = fields.get('elevation')?.asFiniteDouble ?? 50;
        this.scale = fields.get('scale')?.asFiniteDouble ?? 2;
        this._size = fields.get('size');
        this.anchor = fields.get('anchor')?.asString ?? 'center';
        this.inset = fields.get('inset')?.asFiniteDouble ?? 0;
        this._duration = fields.get('duration')?.asDouble ?? null;
    }

    clone() { return Object.assign(Object.create(LoomOverlayOptions.prototype), this); }
    equals(o) {
        return o instanceof LoomOverlayOptions && this.then === o.then && this.elevation === o.elevation && this.scale === o.scale
            && (this._size === null ? o._size === null : o._size !== null && this._size.equals(o._size))
            && this.anchor === o.anchor && this.inset === o.inset && this._duration === o._duration;
    }

    duration(fallback) { return smax(0, this._duration ?? fallback); }

    size(fallback) {
        const size = this._size;
        if (size === null) return fallback.clone();
        if (size.k === K.list) {
            const sides = size.v;
            const width = (sides.length > 0 ? sides[0].asFiniteDouble : null) ?? fallback.width;
            const height = (sides.length > 1 ? sides[1].asFiniteDouble : null) ?? width;
            return new CGSize(smax(0, width), smax(0, height));
        }
        const d = size.asFiniteDouble;
        return d === null ? fallback.clone() : new CGSize(smax(0, d), smax(0, d));
    }

    center(rect, rightToLeft) {
        switch (this.anchor) {
            case 'leading': return new CGPoint(rightToLeft ? rect.maxX - this.inset : rect.minX + this.inset, rect.midY);
            case 'trailing': return new CGPoint(rightToLeft ? rect.minX + this.inset : rect.maxX - this.inset, rect.midY);
            case 'top': return new CGPoint(rect.midX, rect.minY + this.inset);
            case 'bottom': return new CGPoint(rect.midX, rect.maxY - this.inset);
            default: return new CGPoint(rect.midX, rect.midY);
        }
    }

    static rect(value) {
        const sides = value.asList;
        if (sides === null || sides.length !== 4) return null;
        const n = sides.map(s => s.asDouble).filter(d => d !== null);
        if (n.length !== 4 || !n.every(Number.isFinite)) return null;
        return new CGRect(n[0], n[1], n[2], n[3]);
    }
}
