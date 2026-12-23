import { rounded } from './swift.js';
import { MetalGlassPress } from './MetalGlassControls.js';
import { MetalGlassGlowTables } from './MetalGlassGlowTables.js';

const f32 = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const doubleView = new DataView(new ArrayBuffer(8));
function doubleExponent(v) {
    const a = Math.abs(v);
    doubleView.setFloat64(0, a);
    const bits = (doubleView.getUint32(0) >>> 20) & 0x7ff;
    if (bits !== 0) return bits - 1023;
    return Math.floor(Math.log2(a));
}

export class MetalGlassVibrant {
    static glowShadowExtent = 1.8972;
    static glowShadowExtentBias = 0.635;
    static glowDitherScale = 2.0 / 255;
    static cloneClipInset = (1 - Math.sqrt(0.5)) * 1.52866;
    static visibleGlow = 1e-4;

    constructor(matrix, clamp = 1, opacity = 1, shape = null, mask = null, clip = null, knock = null, boxShadow = null,
        shadowBaseSide = null, offscreen8 = false, glow = false, direct = false) {
        this.matrix = matrix;
        this.clamp = clamp;
        this.opacity = opacity;
        this.shape = shape;
        this.mask = mask;
        this.clip = clip;
        this.knock = knock;
        this.boxShadow = boxShadow;
        this.shadowBaseSide = shadowBaseSide;
        this.offscreen8 = offscreen8;
        this.glow = glow;
        this.direct = direct;
    }

    clone() {
        const pair = t => (t === null ? null : [t[0].clone(), t[1]]);
        return new MetalGlassVibrant(this.matrix.slice(), this.clamp, this.opacity, pair(this.shape), this.mask === null ? null : this.mask.clone(),
            pair(this.clip), pair(this.knock), pair(this.boxShadow), this.shadowBaseSide, this.offscreen8, this.glow, this.direct);
    }

    static cloneNeedsOffscreen(box, lens, radius) {
        if (!box.intersects(lens)) return false;
        const inset = MetalGlassVibrant.cloneClipInset * radius;
        const inner = lens.insetBy(inset, inset);
        return box.minX < inner.minX || box.minY < inner.minY || box.maxX > inner.maxX || box.maxY > inner.maxY;
    }

    static offset(o) { return [1, 0, 0, 0, o, 0, 1, 0, 0, o, 0, 0, 1, 0, o, 0, 0, 0, 1, 0]; }

    static layerOpacity(o) {
        const value = f32(rounded(o * 255) / 255);
        if (!Number.isFinite(value) || value === 0) return value;
        const step = 2 ** (doubleExponent(value) - 10);
        return rounded(value / step, 'toNearestOrEven') * step;
    }

    get shadowTable() {
        const base = this.shadowBaseSide;
        if (this.boxShadow === null || base === null || !(base > 0)) return null;
        const i = MetalGlassGlowTables.shadows.findIndex(s => Math.abs(s.baseSide - base) < 1e-6);
        return i < 0 ? null : i;
    }

    parameters(canvas, scale, gamma) {
        const p = new Array(76).fill(0);
        for (let k = 0; k < 20; k++) p[k] = f32(this.matrix[k]);
        p[20] = f32(this.clamp > 0 ? Math.pow(this.clamp, 1 / gamma) : 0);
        p[21] = f32(this.glow ? MetalGlassVibrant.layerOpacity(this.opacity) : this.opacity);
        p[22] = f32(scale);
        const put = (i, r) => {
            p[i] = f32(r.minX);
            p[i + 1] = f32(r.minY);
            p[i + 2] = f32(r.width);
            p[i + 3] = f32(r.height);
        };
        if (this.shape !== null) {
            const [r, rad] = this.shape;
            put(24, r);
            p[28] = f32(rad);
            p[29] = 1;
        }
        if (this.mask !== null) {
            put(32, this.mask);
            p[36] = 1;
        }
        if (this.clip !== null) {
            const [r, rad] = this.clip;
            put(40, r);
            p[44] = f32(rad);
            p[45] = 1;
        }
        if (this.knock !== null) {
            const [r, rad] = this.knock;
            put(48, r);
            p[52] = f32(rad);
            p[53] = 1;
        }
        if (this.boxShadow !== null) {
            const [c, side] = this.boxShadow;
            const g = MetalGlassPress.littleGlowShadow(side);
            p[56] = 1;
            p[57] = f32(c.x);
            p[58] = f32(c.y);
            p[59] = f32(side / 2);
            p[60] = f32(g.sigma);
            p[61] = f32(g.amplitude);
            const base = this.shadowBaseSide;
            if (base !== null && base > 0) {
                const pitch = Math.pow(2, Math.ceil(Math.log2(base / 2 / 8)));
                p[70] = f32(pitch * side / base);
                const k = this.shadowTable;
                if (k !== null) p[73] = f32(k + 1);
            }
        }
        if (this.offscreen8) p[62] = 1;
        p[46] = 1;
        p[47] = 1;
        if (this.glow) {
            p[69] = this.direct ? 2 : 1;
            p[71] = f32(MetalGlassVibrant.glowDitherScale);
        }
        if (this.glow && this.direct && this.boxShadow !== null) {
            const hpx = rounded(canvas.height * scale);
            p[63] = 1;
            p[66] = f32(rounded(canvas.width * scale));
            p[67] = f32(hpx);
            p[68] = f32(hpx);
        } else if (this.glow && this.boxShadow !== null && this.clip !== null) {
            const [c, side] = this.boxShadow;
            const clip = this.clip[0];
            const hpx = rounded(canvas.height * scale);
            const e = MetalGlassVibrant.glowShadowExtent * side + MetalGlassVibrant.glowShadowExtentBias;
            const x0 = smax(Math.floor(clip.minX * scale) - 1, Math.floor((c.x - e) * scale));
            const x1 = smin(Math.ceil(clip.maxX * scale) + 1, Math.ceil((c.x + e) * scale));
            const yd0 = smax(Math.floor(clip.minY * scale) - 1, Math.floor((c.y - e) * scale));
            const yd1 = smin(Math.ceil(clip.maxY * scale) + 1, Math.ceil((c.y + e) * scale));
            p[63] = 1;
            p[64] = f32(x0);
            p[65] = f32(hpx - yd1);
            p[66] = f32(x1);
            p[67] = f32(hpx - yd0);
            p[68] = f32(hpx);
        }
        if (this.glow && !this.direct) p[47] = 2;
        return p;
    }

    static glows(g, pr, map, fs, radius = null, dark = false) {
        const r = radius ?? pr.height / 2;
        const platter = radius === null;
        const out = [];
        if (g.bigGlowOpacity > MetalGlassVibrant.visibleGlow) {
            out.push(new MetalGlassVibrant(MetalGlassPress.bigGlowMatrix, g.glowLimit, g.bigGlowOpacity, platter ? null : [pr, r], null,
                platter ? [pr, r] : null, null, null, null, false, true));
        }
        if (g.glowOpacity > MetalGlassVibrant.visibleGlow) {
            const gc = map(g.glowCenter);
            const side = g.glowSize * fs;
            out.push(new MetalGlassVibrant(g.glowIsWhite ? MetalGlassPress.whiteGlowMatrix : MetalGlassPress.littleGlowMatrix$dark(dark), g.glowLimit, g.glowOpacity, null, null, [pr, r], null,
                [gc, side], g.glowBaseSize, false, true, fs === 1));
        }
        return out;
    }
}
