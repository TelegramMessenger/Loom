import { ColorRef } from './Style.js';
import { K } from './Value.js';
import { rounded, intTrunc } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomHSBColor {
    constructor(hue, saturation, brightness) {
        this.hue = hue;
        this.saturation = saturation;
        this.brightness = brightness;
    }
    static init$hue$saturation$brightness(hue, saturation, brightness) { return new LoomHSBColor(hue, saturation, brightness); }

    static init$red$green$blue(red, green, blue) {
        const high = smax(smax(red, green), blue), low = smin(smin(red, green), blue), delta = high - low;
        if (!(delta > 0)) return new LoomHSBColor(0, 0, high);
        let hue;
        if (high === red) {
            hue = (green - blue) / delta;
        } else if (high === green) {
            hue = (blue - red) / delta + 2;
        } else {
            hue = (red - green) / delta + 4;
        }
        hue /= 6;
        if (hue < 0) hue += 1;
        return new LoomHSBColor(hue, delta / high, high);
    }

    clone() { return new LoomHSBColor(this.hue, this.saturation, this.brightness); }
    equals(o) { return o instanceof LoomHSBColor && this.hue === o.hue && this.saturation === o.saturation && this.brightness === o.brightness; }

    get rgb() {
        const turn = (this.hue - rounded(this.hue, 'down')) * 6;
        const f = turn - rounded(turn, 'down');
        const v = this.brightness, s = this.saturation;
        const p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
        switch (intTrunc(turn) % 6) {
            case 0: return { red: v, green: t, blue: p };
            case 1: return { red: q, green: v, blue: p };
            case 2: return { red: p, green: v, blue: t };
            case 3: return { red: p, green: q, blue: v };
            case 4: return { red: t, green: p, blue: v };
            default: return { red: v, green: p, blue: q };
        }
    }

    mixed(other, fraction) {
        let arc = other.hue - this.hue;
        if (arc > 0.5) arc -= 1;
        if (arc < -0.5) arc += 1;
        return new LoomHSBColor((this.hue + arc * fraction + 1) % 1,
            this.saturation + (other.saturation - this.saturation) * fraction,
            this.brightness + (other.brightness - this.brightness) * fraction);
    }
}

export function install() {
    Object.assign(ColorRef, {
        shadedToken(token) {
            if (token.endsWith('.darker')) return { base: token.slice(0, -7), factor: 1 - ColorRef.shadeAmount };
            if (token.endsWith('.lighter')) return { base: token.slice(0, -8), factor: 1 + ColorRef.shadeAmount };
            return null;
        },

        mixedHSBComponents(a, b, t) {
            const from = LoomHSBColor.init$red$green$blue(a[0], a[1], a[2]), to = LoomHSBColor.init$red$green$blue(b[0], b[1], b[2]);
            const mixed = from.mixed(to, t).rgb;
            return [mixed.red, mixed.green, mixed.blue, a[3] + (b[3] - a[3]) * t];
        },

        tokenOverrides(layers) {
            const overrides = [];
            for (const layer of layers) {
                if (layer == null || layer.k !== K.record) continue;
                for (const [token, value] of layer.v) {
                    const text = value.asString;
                    if (text == null) continue;
                    const color = ColorRef.init$string(text);
                    if (color != null) overrides.push({ token, color });
                }
            }
            return overrides;
        },
    });
}
