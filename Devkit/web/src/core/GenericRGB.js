import { ColorRef } from './Style.js';

function clamped(value) { return Math.max(0, Math.min(1, value)); }

class Primaries {
    constructor(red, green, blue) { this.red = red; this.green = green; this.blue = blue; }

    converted(r, g, b) {
        const { red, green, blue } = this;
        return [
            clamped(red[0] * r + red[1] * g + red[2] * b),
            clamped(green[0] * r + green[1] * g + green[2] * b),
            clamped(blue[0] * r + blue[1] * g + blue[2] * b),
        ];
    }
}

const gamma = 1.8;

const fromLinearSRGB = new Primaries(
    [0.9748595404, 0.0272938328, -0.0021534126],
    [-0.0200081405, 1.0542304567, -0.0342222652],
    [0.0016837457, 0.0015554102, 0.9967608709],
);

const toLinearSRGB = new Primaries(
    [1.0252417326, -0.0265452433, 0.0013035525],
    [0.0194007643, 0.9480088353, 0.0325903520],
    [-0.0017621303, -0.0014344937, 1.0031965971],
);

function linear(value) {
    const v = clamped(value);
    return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
}

function encoded(value) {
    return value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 1 / 2.4) - 0.055;
}

export class LoomGenericRGB {
    static components(c) {
        const [r, g, b] = fromLinearSRGB.converted(linear(c[0]), linear(c[1]), linear(c[2]));
        return [Math.pow(r, 1 / gamma), Math.pow(g, 1 / gamma), Math.pow(b, 1 / gamma), c[3]];
    }

    static sRGBComponents(c) {
        const [r, g, b] = toLinearSRGB.converted(Math.pow(clamped(c[0]), gamma), Math.pow(clamped(c[1]), gamma), Math.pow(clamped(c[2]), gamma));
        return [encoded(r), encoded(g), encoded(b), c[3]];
    }
}

const ColorRefStatics = {
    blendedComponents(from, to, t) {
        if (t <= 0) return from;
        if (t >= 1) return to;
        const a = LoomGenericRGB.components(from), b = LoomGenericRGB.components(to);
        const n = Math.min(a.length, b.length);
        const mixed = [];
        for (let i = 0; i < n; i++) mixed.push(a[i] + (b[i] - a[i]) * t);
        return LoomGenericRGB.sRGBComponents(mixed);
    },

    blendedHSBComponents(from, to, t) {
        if (t <= 0) return from;
        if (t >= 1) return to;
        return LoomGenericRGB.sRGBComponents(ColorRef.mixedHSBComponents(from, to, t));
    },
};

export function install() {
    Object.assign(ColorRef, ColorRefStatics);
}
