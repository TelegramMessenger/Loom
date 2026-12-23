function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Step {
    constructor($, _0) { this.$ = $; this._0 = _0; Object.freeze(this); }
    static enlarge(_0) { return new Step('enlarge', _0); }
    static halve(_0) { return new Step('halve', _0); }
    equals(o) { return o instanceof Step && o.$ === this.$ && o._0 === this._0; }
    hash() { return (this.$ === 'enlarge' ? 0 : 0x9e3779b9) ^ this._0; }
}

const largestFactor = 64;
const pixelLimit = 1 << 24;

export class LoomImageSampling {
    constructor(rawValue) { this.rawValue = rawValue; Object.freeze(this); }

    static nearest = new LoomImageSampling('nearest');
    static linear = new LoomImageSampling('linear');
    static trilinear = new LoomImageSampling('trilinear');
    static allCases = Object.freeze([LoomImageSampling.nearest, LoomImageSampling.linear, LoomImageSampling.trilinear]);

    static get Step() { return Step; }

    static fromRaw(name) { return LoomImageSampling.allCases.find(c => c.rawValue === name) ?? null; }

    static init$_(name) { return LoomImageSampling.fromRaw(name) ?? LoomImageSampling.linear; }

    step(width, height, shown) {
        if (!(width > 0 && height > 0 && shown.width > 0 && shown.height > 0 && Number.isFinite(shown.width) && Number.isFinite(shown.height))) return null;
        const across = shown.width / width, down = shown.height / height;
        switch (this) {
            case LoomImageSampling.linear: return null;
            case LoomImageSampling.nearest: {
                let factor = 1;
                while (factor < smax(across, down) - 0.001 && factor < largestFactor && width * height <= Math.trunc(pixelLimit / (factor * factor * 4))) factor *= 2;
                return factor > 1 ? Step.enlarge(factor) : null;
            }
            default: {
                let times = 0;
                while (smax(across, down) * 2 ** (times + 1) <= 1.001 && Math.floor(smin(width, height) / 2 ** (times + 1)) > 0) times += 1;
                return times > 0 ? Step.halve(times) : null;
            }
        }
    }

    static apply(step, pixels, width, height) {
        if (!(width > 0 && height > 0 && pixels.length === width * height * 4)) return null;
        switch (step.$) {
            case 'enlarge': {
                const factor = step._0;
                return factor > 0 ? { pixels: enlarged(pixels, width, height, factor), width: width * factor } : null;
            }
            case 'halve': {
                let made = { pixels, width, height };
                for (let i = 0; i < step._0; i++) {
                    if (made.width > 1 && made.height > 1) made = halved(made.pixels, made.width, made.height);
                }
                return { pixels: made.pixels, width: made.width };
            }
        }
        return null;
    }
}

function enlarged(pixels, width, height, factor) {
    const made = new Uint8Array(pixels.length * factor * factor);
    const rowBytes = width * 4 * factor;
    let count = 0;
    for (let y = 0; y < height; y++) {
        const start = count;
        for (let x = 0; x < width; x++) {
            const i = (y * width + x) * 4;
            for (let f = 0; f < factor; f++) {
                made[count] = pixels[i];
                made[count + 1] = pixels[i + 1];
                made[count + 2] = pixels[i + 2];
                made[count + 3] = pixels[i + 3];
                count += 4;
            }
        }
        for (let f = 1; f < factor; f++) {
            made.copyWithin(count, start, start + rowBytes);
            count += rowBytes;
        }
    }
    return made;
}

function halved(pixels, width, height) {
    const across = Math.trunc(width / 2), down = Math.trunc(height / 2);
    const made = new Uint8Array(across * down * 4);
    for (let y = 0; y < down; y++) {
        const rowStart = y * 2, rowEnd = y === down - 1 ? height : y * 2 + 2;
        for (let x = 0; x < across; x++) {
            const columnStart = x * 2, columnEnd = x === across - 1 ? width : x * 2 + 2;
            let s0 = 0, s1 = 0, s2 = 0, s3 = 0;
            for (let row = rowStart; row < rowEnd; row++) {
                for (let column = columnStart; column < columnEnd; column++) {
                    const i = (row * width + column) * 4;
                    s0 += pixels[i];
                    s1 += pixels[i + 1];
                    s2 += pixels[i + 2];
                    s3 += pixels[i + 3];
                }
            }
            const count = (rowEnd - rowStart) * (columnEnd - columnStart), i = (y * across + x) * 4;
            const half = Math.trunc(count / 2);
            made[i] = Math.trunc((s0 + half) / count);
            made[i + 1] = Math.trunc((s1 + half) / count);
            made[i + 2] = Math.trunc((s2 + half) / count);
            made[i + 3] = Math.trunc((s3 + half) / count);
        }
    }
    return { pixels: made, width: across, height: down };
}
