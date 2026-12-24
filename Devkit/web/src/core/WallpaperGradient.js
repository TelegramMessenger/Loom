import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded, intTrunc } from './swift.js';
import { K } from './Value.js';

const f = Math.fround;
const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const BASE = Object.freeze([
    [0.80, 0.10],
    [0.60, 0.20],
    [0.35, 0.25],
    [0.25, 0.60],
    [0.20, 0.90],
    [0.40, 0.80],
    [0.65, 0.75],
    [0.75, 0.40],
]);

const F092 = f(0.92), F035 = f(0.35), F08 = f(0.8);

function byte(x) { return x >= 0 ? Math.trunc(x) : 0; }

function fill(bytes, rowBytes, width, height, points, flipVertical) {
    const four = points.length === 4;
    const xs = [0, 0, 0, 0], ys = [0, 0, 0, 0];
    const reds = [0, 0, 0, 0], greens = [0, 0, 0, 0], blues = [0, 0, 0, 0];
    if (four) {
        for (let i = 0; i < 4; i++) {
            const c = points[i];
            xs[i] = c.x;
            ys[i] = c.y;
            reds[i] = c.red;
            greens[i] = c.green;
            blues[i] = c.blue;
        }
    }
    const sum = (v) => f(f(f(v[0] + v[1]) + v[2]) + v[3]);
    const weights = [0, 0, 0, 0];
    const product = (a, b) => [f(a[0] * b[0]), f(a[1] * b[1]), f(a[2] * b[2]), f(a[3] * b[3])];
    for (let y = 0; y < height; y++) {
        const directPixelY = f(f(y) / f(height));
        const centerDistanceY = f(directPixelY - 0.5);
        const centerDistanceY2 = f(centerDistanceY * centerDistanceY);
        const line = rowBytes * (flipVertical ? height - 1 - y : y);
        for (let x = 0; x < width; x++) {
            const directPixelX = f(f(x) / f(width));
            const centerDistanceX = f(directPixelX - 0.5);
            const centerDistance = f(Math.sqrt(f(f(centerDistanceX * centerDistanceX) + centerDistanceY2)));
            const swirlFactor = f(F035 * centerDistance);
            const theta = f(f(f(swirlFactor * swirlFactor) * F08) * 8);
            const sinTheta = f(Math.sin(theta)), cosTheta = f(Math.cos(theta));
            const px = f(f(0.5 + f(centerDistanceX * cosTheta)) - f(centerDistanceY * sinTheta));
            const py = f(f(0.5 + f(centerDistanceX * sinTheta)) + f(centerDistanceY * cosTheta));
            const pixelX = smax(0, smin(1, px));
            const pixelY = smax(0, smin(1, py));
            let distanceSum = 0, r = 0, g = 0, b = 0;
            if (four) {
                for (let i = 0; i < 4; i++) {
                    const dx = f(pixelX - xs[i]), dy = f(pixelY - ys[i]);
                    const falloff = f(F092 - f(Math.sqrt(f(f(dx * dx) + f(dy * dy)))));
                    const d = falloff < 0 ? 0 : falloff;
                    weights[i] = f(f(d * d) * d);
                }
                distanceSum = sum(weights);
                r = sum(product(weights, reds));
                g = sum(product(weights, greens));
                b = sum(product(weights, blues));
            } else {
                for (const c of points) {
                    const dx = f(pixelX - c.x), dy = f(pixelY - c.y);
                    let distance = smax(0, f(F092 - f(Math.sqrt(f(f(dx * dx) + f(dy * dy))))));
                    distance = f(f(distance * distance) * distance);
                    distanceSum = f(distanceSum + distance);
                    r = f(r + f(distance * c.red));
                    g = f(g + f(distance * c.green));
                    b = f(b + f(distance * c.blue));
                }
            }
            const p = line + x * 4;
            if (distanceSum === 0) distanceSum = 1;
            bytes[p] = byte(smin(f(f(b / distanceSum) * 255), 255));
            bytes[p + 1] = byte(smin(f(f(g / distanceSum) * 255), 255));
            bytes[p + 2] = byte(smin(f(f(r / distanceSum) * 255), 255));
            bytes[p + 3] = 0xff;
        }
    }
}

export class LoomWallpaperGradient {
    static get basePositions() { return BASE.map(([x, y]) => new CGPoint(x, y)); }

    static positions(phase) {
        const p = ((phase % 8) + 8) % 8;
        const out = [];
        for (let i = 0; i < 4; i++) {
            const [x, y] = BASE[(2 * i + p) % 8];
            out.push(new CGPoint(x, y));
        }
        return out;
    }

    static imageSize(size) {
        let s = size;
        if (s.width > 16) s = new CGSize(16, Math.ceil(s.height * 16 / smax(s.width, 1)));
        if (s.height > 16) s = new CGSize(Math.ceil(s.width * 16 / smax(s.height, 1)), 16);
        return new CGSize(Math.floor(s.width), Math.floor(s.height));
    }

    static pixels(width, height, rowBytes, colors, positions, flipVertical = false) {
        const bytes = new Uint8Array(Math.max(0, rowBytes * height));
        const count = smin(colors.length, positions.length);
        const points = [];
        for (let i = 0; i < count; i++) {
            const color = colors[i];
            points.push({
                x: f(positions[i].x), y: f(1 - positions[i].y),
                red: color.length > 0 ? f(color[0]) : 0,
                green: color.length > 1 ? f(color[1]) : 0,
                blue: color.length > 2 ? f(color[2]) : 0,
            });
        }
        fill(bytes, rowBytes, width, height, points, flipVertical);
        return bytes;
    }

    static curve(x) {
        const x1 = 0.23, y1 = 1.0, x2 = 0.32, y2 = 1.0;
        const a = (a1, a2) => 1.0 - 3.0 * a2 + 3.0 * a1;
        const b = (a1, a2) => 3.0 * a2 - 6.0 * a1;
        const c = (a1) => 3.0 * a1;
        const bezier = (t, a1, a2) => ((a(a1, a2) * t + b(a1, a2)) * t + c(a1)) * t;
        const slope = (t, a1, a2) => 3.0 * a(a1, a2) * t * t + 2.0 * b(a1, a2) * t + c(a1);
        let t = x;
        for (let i = 0; i < 4; i++) {
            const s = slope(t, x1, x2);
            if (s === 0) break;
            t -= (bezier(t, x1, x2) - x) / s;
        }
        const value = bezier(t, y1, y2);
        return value >= 0.997 ? 1.0 : value;
    }

    static morphSteps(duration) {
        if (!(Number.isFinite(duration) && duration > 0)) return [];
        const maxFrame = intTrunc(Math.min(duration * 30, 3600));
        if (!(maxFrame > 1)) return [];
        const out = [];
        for (let frameIndex = 0; frameIndex < maxFrame; frameIndex++) {
            const t = LoomWallpaperGradient.curve(frameIndex / (maxFrame - 1));
            const globalStep = intTrunc(t * maxFrame);
            out.push(smin(1, globalStep / (maxFrame - 1)));
        }
        return out;
    }

    static morphedPositions(start, end, step) {
        return start.map((s, i) => new CGPoint(s.x * (1 - step) + end[i].x * step, s.y * (1 - step) + end[i].y * step));
    }
}

export class LoomWallpaperLayout {
    static points(size, rotation) {
        if (!Number.isFinite(rotation)) return [new CGPoint(0.5, 1), new CGPoint(0.5, 0)];
        const angle = rotation * Math.PI / 180;
        const aspect = Number.isFinite(size.width) && Number.isFinite(size.height) && size.width > 0 && size.height > 0 ? size.width / size.height : 1;
        const x = aspect * Math.sin(angle);
        const y = Math.cos(angle);
        const length = x * x + y * y;
        if (!(Number.isFinite(length) && length > 0)) return [new CGPoint(0.5, 1), new CGPoint(0.5, 0)];
        const dx = x / length / 2, dy = y / length / 2;
        return [new CGPoint(0.5 - dx, 0.5 + dy), new CGPoint(0.5 + dx, 0.5 - dy)];
    }

    static canvas(value, screen) {
        if (value == null) return null;
        if (value.k === K.string && value.v === 'screen') return screen;
        if (value.k === K.list && value.v.length === 2) {
            const sides = value.v;
            const width = sides[0].asDouble ?? 0, height = sides[1].asDouble ?? 0;
            if (!(Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0)) return null;
            return new CGSize(smin(width, 16384), smin(height, 16384));
        }
        return null;
    }

    static tileRects(bounds, image, tiled) {
        const frame = new CGSize(bounds.width, smax(500, bounds.height));
        if (!(image.width > 0 && image.height > 0 && frame.width > 0)) return [];
        const fitted = () => {
            const s = smin(frame.width / smax(1, image.width), frame.height / smax(1, image.height));
            return new CGSize(Math.floor(image.width * s), Math.floor(image.height * s));
        };
        const filled = () => {
            const s = smax(frame.width / smax(1, image.width), frame.height / smax(1, image.height));
            const size = new CGSize(Math.ceil(image.width * s), Math.ceil(image.height * s));
            return new CGRect(rounded((frame.width - size.width) / 2), rounded((frame.height - size.height) / 2), size.width, size.height);
        };
        const tile = fitted();
        if (!(tiled && tile.width > 0 && tile.width < frame.width)) return [filled()];
        const rects = [];
        let x = 0;
        while (x < frame.width && rects.length < 256) {
            rects.push(new CGRect(x, (frame.height - tile.height) / 2, tile.width, tile.height));
            x += tile.width;
        }
        return rects;
    }
}
