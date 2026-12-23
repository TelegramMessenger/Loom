import { ColorRef } from './Style.js';
import { MetalGlassTintRule } from './MetalGlassControls.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Tint {
    static srgb(r, g, b, a) { return { $: 'srgb', _0: r, _1: g, _2: b, _3: a }; }
    static themed(color, defaultToken) { return { $: 'themed', _0: color, defaultToken }; }

    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ === 'srgb') return a._0 === b._0 && a._1 === b._1 && a._2 === b._2 && a._3 === b._3;
        const same = a._0 === b._0 || (a._0 !== null && b._0 !== null && typeof a._0.equals === 'function' && a._0.equals(b._0));
        return same && a.defaultToken === b.defaultToken;
    }
}

function number(key, fields) {
    const v = fields === null ? null : fields.get(key);
    const d = v === null ? null : v.asDouble;
    return d === null || Number.isNaN(d) ? null : d;
}

function explicitRadius(fields) { return number('radius', fields) ?? number('cornerRadius', fields); }

export class LoomGlassSpecPolicy {
    static Tint = Tint;

    constructor(value, cornerRadius, backgroundLightness) {
        const fields = value.asRecord;
        this.explicitRadius = explicitRadius(fields);
        this.radius = LoomGlassSpecPolicy.radius(fields, cornerRadius);
        const alpha = number('tintAlpha', fields);
        const t = fields === null ? null : fields.get('tint');
        this.tint = t === null || t.isNull ? null : t;
        const customTint = fields === null ? null : fields.get('customTint');
        this.customTint = this.tint !== null && customTint !== null && customTint.isTruthy;
        this.colorAlpha = this.tint !== null && !this.customTint ? alpha : null;
        this.tintAlpha = this.colorAlpha === null ? (alpha ?? 0.3) : 0.3;
        const appearance = fields === null ? null : fields.get('appearance');
        switch (appearance === null ? null : appearance.text) {
            case 'dark': this.appearance = 'dark'; break;
            case 'light': this.appearance = 'light'; break;
            case 'chrome': this.appearance = backgroundLightness() < 0.5 ? 'dark' : 'light'; break;
            default: this.appearance = null;
        }
        const enabled = key => {
            const field = fields === null ? null : fields.get(key);
            if (field === null || field.isNull) return true;
            return field.isTruthy;
        };
        this.shadow = enabled('shadow');
        this.border = enabled('border');
        const forceBlur = fields === null ? null : fields.get('forceBlur');
        this.forceBlur = forceBlur !== null && forceBlur.isTruthy;
    }

    equals(o) {
        return o instanceof LoomGlassSpecPolicy && this.radius === o.radius && this.explicitRadius === o.explicitRadius
            && (this.tint === o.tint || (this.tint !== null && o.tint !== null && this.tint.equals(o.tint)))
            && this.tintAlpha === o.tintAlpha && this.colorAlpha === o.colorAlpha && this.customTint === o.customTint
            && this.appearance === o.appearance && this.shadow === o.shadow && this.border === o.border && this.forceBlur === o.forceBlur;
    }

    static radius(fields, cornerRadius) {
        return explicitRadius(fields) ?? (cornerRadius > 0 ? cornerRadius : 16);
    }

    static glassTint(value) {
        const list = value.asList;
        if (list !== null && (list.length === 3 || list.length === 4)) {
            const c = list.map(v => {
                const d = v.asDouble;
                return smax(0, smin(1, d === null || Number.isNaN(d) ? 0 : d));
            });
            return Tint.srgb(c[0], c[1], c[2], c.length === 4 ? c[3] : 1);
        }
        return Tint.themed(ColorRef.init$_(value), 'card');
    }

    static lightness(rgb) {
        const weights = MetalGlassTintRule.lumaWeights;
        return weights[0] * rgb[0] + weights[1] * rgb[1] + weights[2] * rgb[2];
    }
}
