import { LoomRuntimeLimits } from './Limits.js';
import { rounded, intTrunc } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

class Pixels {
    constructor(x, y, width, height) { this.x = x; this.y = y; this.width = width; this.height = height; }
    clone() { return new Pixels(this.x, this.y, this.width, this.height); }
    equals(o) { return o instanceof Pixels && this.x === o.x && this.y === o.y && this.width === o.width && this.height === o.height; }
}

export class LoomRasterPlan {
    static Pixels = Pixels;

    constructor(rect, scale, flipped, width, height) {
        this.rect = rect;
        this.scale = scale;
        this.flipped = flipped;
        this.width = width;
        this.height = height;
    }

    static init$_$scale$flipped(rect, scale, flipped) {
        if (!LoomRuntimeLimits.isSane(rect) || !(scale > 0)) return null;
        const pixels = LoomRuntimeLimits.bitmap(rect.size.width, rect.size.height, scale);
        if (pixels === null) return null;
        return new LoomRasterPlan(rect.clone(), scale, flipped, pixels.width, pixels.height);
    }

    clone() { return new LoomRasterPlan(this.rect.clone(), this.scale, this.flipped, this.width, this.height); }
    equals(o) {
        return o instanceof LoomRasterPlan && this.rect.equals(o.rect) && this.scale === o.scale && this.flipped === o.flipped
            && this.width === o.width && this.height === o.height;
    }

    static cut(rect, canvas, scale) {
        if (!LoomRuntimeLimits.isSane(rect) || rect.isEmpty || !(scale > 0)) return null;
        const whole = LoomRuntimeLimits.bitmap(canvas.width, canvas.height, scale);
        if (whole === null) return null;
        const edge = (value, rounding, limit) => {
            const pixels = value * scale, near = rounded(pixels);
            return smin(limit, smax(0, intTrunc(Math.abs(pixels - near) < 0.001 ? near : rounded(pixels, rounding))));
        };
        const x = edge(rect.minX, 'down', whole.width), y = edge(rect.minY, 'down', whole.height);
        const width = edge(rect.maxX, 'up', whole.width) - x, height = edge(rect.maxY, 'up', whole.height) - y;
        return width > 0 && height > 0 ? new Pixels(x, y, width, height) : null;
    }

    place(scaleBy, translateBy) {
        scaleBy(this.scale, this.scale);
        if (this.flipped) {
            translateBy(0, this.rect.height);
            scaleBy(1, -1);
        }
        translateBy(-this.rect.minX, -this.rect.minY);
    }
}
