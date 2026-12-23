import { LoomTrust } from './Library.js';

function clampTo(v, lo, hi) { return Math.min(hi, Math.max(lo, v)); }

export class AlphaMorphologyStage {
    static morphology(r) { return { $: 'morphology', _0: r }; }
    static blur(r) { return { $: 'blur', _0: r }; }
    static matrix(gain, bias, red, green, blue) { return { $: 'matrix', gain, bias, red, green, blue }; }
    static clamp = Object.freeze({ $: 'clamp' });
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'morphology': case 'blur': return a._0 === b._0;
            case 'matrix': return a.gain === b.gain && a.bias === b.bias && a.red === b.red && a.green === b.green && a.blue === b.blue;
            default: return true;
        }
    }
}

export class AlphaMorphologyPlan {
    static Stage = AlphaMorphologyStage;

    constructor(radius, blur, threshold, invert) {
        this.radius = radius;
        this.blur = blur;
        this.threshold = threshold;
        this.invert = invert;
    }

    static limit(blur, trust) {
        return Math.min(blur, trust === LoomTrust.untrusted ? 8 : 64);
    }

    static init$value$limit(value, limit) {
        const fields = value.asRecord;
        if (fields === null) return null;
        const number = (key, fallback, lo, hi) => {
            const v = fields.get(key)?.asDouble ?? null;
            if (v === null || !Number.isFinite(v)) return fallback;
            return clampTo(v, lo, hi);
        };
        const radius = number('radius', 0, -limit, limit);
        const blur = number('blur', 0, 0, limit);
        let threshold;
        if ((fields.get('threshold')?.asDouble ?? null) !== null) {
            const cutoff = number('threshold', 0.5, 0, 1);
            const width = number('softness', 1 / 255, 1 / 255, 1);
            threshold = { gain: 1 / width, bias: 0.5 - cutoff / width };
        } else {
            threshold = null;
        }
        const invert = fields.get('invert')?.isTruthy === true;
        return new AlphaMorphologyPlan(radius, blur, threshold, invert);
    }

    tintMatrix(alpha) {
        return this.invert ? { gain: -alpha, bias: alpha } : { gain: alpha, bias: 0 };
    }

    filters(tint, make) {
        const chain = [];
        if (this.radius !== 0) {
            const filter = make(AlphaMorphologyStage.morphology(this.radius));
            if (filter == null) return null;
            chain.push(filter);
        }
        if (this.blur > 0) {
            const filter = make(AlphaMorphologyStage.blur(this.blur));
            if (filter == null) return null;
            chain.push(filter);
        }
        const ramp = this.threshold;
        if (ramp !== null) {
            const matrix = make(AlphaMorphologyStage.matrix(ramp.gain, ramp.bias, 0, 0, 0));
            if (matrix == null) return null;
            const clamp = make(AlphaMorphologyStage.clamp);
            if (clamp == null) return null;
            chain.push(matrix);
            chain.push(clamp);
        }
        const rgba = tint();
        if (rgba == null || rgba.length !== 4) return null;
        const color = this.tintMatrix(rgba[3]);
        const filter = make(AlphaMorphologyStage.matrix(color.gain, color.bias, rgba[0], rgba[1], rgba[2]));
        if (filter == null) return null;
        chain.push(filter);
        return chain;
    }

    clone() { return this; }
}
