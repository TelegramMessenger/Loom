import { CGSize } from './geometry.js';
import { hashString } from './swift.js';

export class LoomColor {
    constructor(red, green, blue, alpha = 1) {
        this.red = red;
        this.green = green;
        this.blue = blue;
        this.alpha = alpha;
    }

    static #black = null;
    static get black() { return LoomColor.#black ??= new LoomColor(0, 0, 0); }

    static get fallbackInk() { return LoomColor.black; }

    equals(o) {
        return o instanceof LoomColor && this.red === o.red && this.green === o.green && this.blue === o.blue && this.alpha === o.alpha;
    }

    hash() {
        let h = 0x811c9dc5;
        for (const c of [this.red, this.green, this.blue, this.alpha]) h = hashString(String(c), h);
        return h;
    }

    get key() { return `${this.red},${this.green},${this.blue},${this.alpha}`; }
}

export class LoomColorSpace {
    static get sRGB() { return 'kCGColorSpaceSRGB'; }

    constructor(name) {
        this.name = name;
    }

    equals(o) { return o instanceof LoomColorSpace && this.name === o.name; }
    hash() { return hashString(this.name, 0x811c9dc5); }
}

export class LoomPixelImage {
    constructor(width, height, bytesPerRow, pixels) {
        this.width = width;
        this.height = height;
        this.bytesPerRow = bytesPerRow;
        this.pixels = pixels;
    }

    static init$width$height$bytesPerRow$pixels(width, height, bytesPerRow, pixels) {
        if (!(width > 0 && height > 0 && bytesPerRow >= width * 4 && pixels.length >= bytesPerRow * height)) return null;
        return new LoomPixelImage(width, height, bytesPerRow, pixels);
    }

    get pixelSize() { return new CGSize(this.width, this.height); }

    pointSize(scale) {
        const divisor = scale > 0 ? scale : 1;
        return new CGSize(this.width / divisor, this.height / divisor);
    }

    get rasterByteCount() { return this.bytesPerRow * this.height; }
}
