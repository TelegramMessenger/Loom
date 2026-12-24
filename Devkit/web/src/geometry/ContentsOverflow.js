import { CGPoint, CGRect, CGSize } from '../core/geometry.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomContentsGravity {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomContentsGravity.allCases[n] ?? null; }
    equals(o) { return this === o; }
}
LoomContentsGravity.allCases = Object.freeze(['resize', 'aspect', 'fill', 'center', 'left', 'right', 'top', 'bottom', 'topLeft', 'topRight', 'bottomLeft', 'bottomRight']
    .map((name, i) => (LoomContentsGravity[name] = new LoomContentsGravity(name, i))));

export class LoomContentsSpill {
    constructor(bounds, area) {
        this.bounds = bounds;
        this.area = area;
    }
    clone() { return new LoomContentsSpill(this.bounds.clone(), this.area === null ? null : this.area.clone()); }
    equals(o) {
        return o instanceof LoomContentsSpill && this.bounds.equals(o.bounds) && (this.area === null ? o.area === null : this.area.equals(o.area));
    }
}

export class LoomContentsOverflow {
    static placed(size0, gravity, bounds) {
        const G = LoomContentsGravity;
        let size = size0;
        if (gravity === G.aspect || gravity === G.fill) {
            const x = bounds.width / size.width, y = bounds.height / size.height;
            const ratio = gravity === G.aspect ? smin(x, y) : smax(x, y);
            size = new CGSize(size.width * ratio, size.height * ratio);
        }
        const origin = new CGPoint(bounds.midX - size.width / 2, bounds.midY - size.height / 2);
        switch (gravity) {
            case G.left: case G.topLeft: case G.bottomLeft: origin.x = bounds.minX; break;
            case G.right: case G.topRight: case G.bottomRight: origin.x = bounds.maxX - size.width; break;
            default: break;
        }
        switch (gravity) {
            case G.top: case G.topLeft: case G.topRight: origin.y = bounds.maxY - size.height; break;
            case G.bottom: case G.bottomLeft: case G.bottomRight: origin.y = bounds.minY; break;
            default: break;
        }
        return new CGRect(origin.x, origin.y, size.width, size.height);
    }

    static naturalSize(pixelWidth, pixelHeight, contentsRect, scale) {
        const density = smax(0.01, scale);
        return new CGSize(pixelWidth * contentsRect.width / density, pixelHeight * contentsRect.height / density);
    }

    static area(drawingSize, drawingGravity, fills, pixelWidth, pixelHeight, contentsRect, scale, gravity, bounds) {
        if (drawingSize != null && drawingGravity != null) return LoomContentsOverflow.placed(drawingSize, drawingGravity, bounds);
        if (fills) return null;
        const natural = LoomContentsOverflow.naturalSize(pixelWidth, pixelHeight, contentsRect, scale);
        if (!(natural.width > 0 && natural.height > 0)) return null;
        return LoomContentsOverflow.placed(natural, gravity, bounds);
    }

    static clips(masksToBounds, cornerRadius, bounds, clip) {
        const covers = clip.minX >= bounds.minX && clip.minY >= bounds.minY && clip.maxX <= bounds.maxX && clip.maxY <= bounds.maxY;
        return masksToBounds && (cornerRadius > 0 || !covers);
    }
}

export class LoomContentsSpillCache {
    constructor() {
        this.entries = new Map();
        this.hits = 0;
        this.misses = 0;
    }

    spill(id, bounds, measure) {
        const known = this.entries.get(id);
        if (known !== undefined && known.bounds.equals(bounds)) {
            this.hits += 1;
            return known;
        }
        this.misses += 1;
        const spill = new LoomContentsSpill(bounds, measure() ?? null);
        this.entries.set(id, spill);
        return spill;
    }

    invalidate(id) { this.entries.delete(id); }
    invalidateAll() { this.entries.clear(); }
}
