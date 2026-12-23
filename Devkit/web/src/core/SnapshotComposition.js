import { CGPoint, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { LoomRuntimeLimits } from './Limits.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSnapshotComposition {
    constructor(raised) {
        this.layers = [];
        if (raised != null) this.layers.push({ view: raised, origin: CGPoint.zero, clip: null });
    }

    clone() {
        const c = new LoomSnapshotComposition(null);
        c.layers = this.layers.slice();
        return c;
    }

    addMedia(view, container, document) {
        const origin = new CGPoint(container.minX + document.minX, container.minY + document.minY);
        this.addScroll(view, origin, container);
    }

    addScroll(view, origin, clip) {
        this.layers.push({ view, origin, clip });
    }

    render(controls, belongsTo, drawLayer, drawControl) {
        const seen = new Set();
        const groups = this.layers.map(() => []);
        for (const control of controls) {
            if (seen.has(control)) continue;
            seen.add(control);
            const index = this.layers.findIndex(layer => belongsTo(control, layer.view));
            if (index >= 0) groups[index].push(control); else drawControl(control);
        }
        this.layers.forEach((layer, index) => {
            drawLayer(layer.view, layer.origin, layer.clip);
            groups[index].forEach(c => drawControl(c));
        });
    }
}

function valid(rect) {
    return LoomRuntimeLimits.isSane(rect) && rect.size.width > 0 && rect.size.height > 0;
}

function crop(region, bounds, scale, interpolationMargin) {
    const slice = (start, length, low, high) => {
        const pixels = rounded(length * scale, 'up');
        const density = pixels / length;
        if (!(Number.isFinite(density) && density > 0)) return null;
        const first = smax(0, rounded((low - start) * density, 'down') - interpolationMargin);
        const last = smin(pixels, rounded((high - start) * density, 'up') + interpolationMargin);
        if (first === 0 && last === pixels) return { origin: start, size: length, pixels };
        return { origin: start + first / density, size: (last - first) / density, pixels: last - first };
    };
    const x = slice(bounds.minX, bounds.width, region.minX, region.maxX);
    if (x === null) return null;
    const y = slice(bounds.minY, bounds.height, region.minY, region.maxY);
    if (y === null) return null;
    const pixels = LoomRuntimeLimits.bitmap(x.pixels, y.pixels, 1);
    if (pixels === null) return null;
    return { rect: new CGRect(x.origin, y.origin, x.size, y.size), width: pixels.width, height: pixels.height };
}

const isNormal = d => Number.isFinite(d) && Math.abs(d) >= 2.2250738585072014e-308;

export class LoomSnapshotCapture {
    constructor(fields) { Object.assign(this, fields); }

    clone() { return this; }

    static init$bounds$visible$scale$alpha$hostFlipped$spaceFlipped$viewFlipped$convert(bounds, visible, scale, alpha, hostFlipped, spaceFlipped, viewFlipped, convert) {
        if (!(isNormal(scale) && scale > 0 && Number.isFinite(alpha) && alpha > 0 && valid(bounds) && valid(visible))) return null;
        let region = bounds.intersection(visible);
        if (region.isEmpty) return null;
        const fullFrame = convert(bounds);
        const resampled = rounded(scale) !== scale || !fullFrame.size.equals(bounds.size);
        if (resampled && LoomRuntimeLimits.bitmap(bounds.width, bounds.height, scale) !== null) region = bounds;
        const raster = crop(region, bounds, scale, 1) ?? crop(region, bounds, scale, 0);
        if (raster === null) return null;
        const flipped = spaceFlipped === viewFlipped;
        const capture = raster.rect.clone();
        if (flipped !== hostFlipped) capture.origin.y = bounds.minY + (bounds.maxY - raster.rect.maxY);
        const out = new LoomSnapshotCapture({
            source: capture,
            width: raster.width,
            height: raster.height,
            frame: raster.rect.equals(bounds) ? fullFrame : convert(raster.rect),
            clip: convert(visible),
            alpha,
            flipped,
        });
        if (!(valid(out.source) && valid(out.frame) && valid(out.clip))) return null;
        return out;
    }
}
