import { VectorContent, VectorPaint } from './Vector.js';

const f = Math.fround;

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const F_04045 = f(0.04045), F_12_92 = f(12.92), F_055 = f(0.055), F_1_055 = f(1.055), F_2_4 = f(2.4), F_0031308 = f(0.0031308);
const F_INV_2_4 = f(1 / F_2_4);
const F_R = f(0.2225), F_G = f(0.7169), F_B = f(0.0606);

function powf(x, y) { return f(Math.pow(x, y)); }

let linear = null;
function linearTable() {
    if (linear === null) {
        linear = new Float32Array(256);
        for (let i = 0; i < 256; i++) linear[i] = LoomLinearGray.decode(f(i / 255));
    }
    return linear;
}

function roundedFloat(x) { return x < 0 ? -Math.floor(-x + 0.5) : Math.floor(x + 0.5); }

function gray(r, g, b, a) {
    const table = linearTable();
    const light = v => (a === 255 ? table[v] : LoomLinearGray.decode(smin(1, f(v / a))));
    const y = f(f(f(F_R * light(r)) + f(F_G * light(g))) + f(F_B * light(b)));
    return smax(0, smin(a, roundedFloat(f(LoomLinearGray.encode(y) * a))));
}

export const LoomLinearGray = Object.freeze({
    decode(v) { return v <= F_04045 ? f(v / F_12_92) : powf(f(f(v + F_055) / F_1_055), F_2_4); },
    encode(v) { return v <= F_0031308 ? f(v * F_12_92) : f(f(F_1_055 * powf(v, F_INV_2_4)) - F_055); },

    convert(bytes, width, height, row) {
        if (!(width > 0 && height > 0 && width <= Math.trunc(row / 4) && width <= Math.trunc(bytes.length / 4)
            && height - 1 <= Math.trunc((bytes.length - width * 4) / row))) return false;
        let lb = 0, lg = 0, lr = 0, la = 0, lgray = 0;
        for (let y = 0; y < height; y++) {
            for (let x = 0; x < width; x++) {
                const i = y * row + x * 4;
                const b = bytes[i], g = bytes[i + 1], r = bytes[i + 2], a = bytes[i + 3];
                if (a === 0 || (r === g && g === b)) continue;
                if (b !== lb || g !== lg || r !== lr || a !== la) {
                    lb = b; lg = g; lr = r; la = a;
                    lgray = gray(r, g, b, a);
                }
                bytes[i] = lgray;
                bytes[i + 1] = lgray;
                bytes[i + 2] = lgray;
            }
        }
        return true;
    },

    rgba(color) {
        const r = (color >>> 24) & 0xff, g = (color >>> 16) & 0xff, b = (color >>> 8) & 0xff;
        if (!(r !== g || g !== b)) return color;
        const shade = gray(r, g, b, 255);
        return ((shade << 24) | (shade << 16) | (shade << 8) | (color & 0xff)) >>> 0;
    },
});

function recolored(change) {
    const paint = p => (p.$ === 'color' ? VectorPaint.color(change(p._0)) : p);
    const made = this.clone();
    for (const node of made.nodes) {
        node.fill = paint(node.fill);
        node.stroke = paint(node.stroke);
    }
    for (const gradient of made.gradients) gradient.colors = gradient.colors.map(change);
    return made;
}

export function install() {
    VectorContent.prototype.recolored = recolored;
}
