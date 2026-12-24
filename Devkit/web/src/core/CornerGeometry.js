import { K } from './Value.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomCornerGeometry {
    constructor(topLeading, topTrailing, bottomLeading, bottomTrailing) {
        this.topLeading = topLeading;
        this.topTrailing = topTrailing;
        this.bottomLeading = bottomLeading;
        this.bottomTrailing = bottomTrailing;
    }

    static init$_$fallback(value, fallback) {
        if (value.k !== K.record) return null;
        const fields = value.v;
        const all = fields.get('all')?.asDouble ?? fallback;
        const radius = name => smax(0, fields.get(name)?.asDouble ?? all);
        return new LoomCornerGeometry(radius('topLeading'), radius('topTrailing'), radius('bottomLeading'), radius('bottomTrailing'));
    }

    clone() { return new LoomCornerGeometry(this.topLeading, this.topTrailing, this.bottomLeading, this.bottomTrailing); }
    equals(o) {
        return o instanceof LoomCornerGeometry && this.topLeading === o.topLeading && this.topTrailing === o.topTrailing &&
            this.bottomLeading === o.bottomLeading && this.bottomTrailing === o.bottomTrailing;
    }

    fitted(size, inset = 0, proportional = false) {
        const limit = smin(size.width, size.height) / 2;
        const radius = value => smax(0, proportional ? value - inset : smin(value - inset, limit));
        const tl = radius(this.topLeading), tr = radius(this.topTrailing);
        const bl = radius(this.bottomLeading), br = radius(this.bottomTrailing);
        const scale = (side, a, b) => a + b > side ? smax(0, side) / (a + b) : 1;
        const factor = proportional
            ? smin(smin(smin(scale(size.width, tl, tr), scale(size.width, bl, br)), scale(size.height, tl, bl)), scale(size.height, tr, br))
            : 1;
        return new LoomCornerGeometry(tl * factor, tr * factor, bl * factor, br * factor);
    }
}
