import { LoomPoint, LoomRect } from './LoomGeometry.js';
import { hypot } from '../core/DiscPlacement.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomRippleGeometry {
    static growDuration = 0.65;
    static fadeDuration = 0.2;
    static growControlPoints = Object.freeze([0.22, 1, 0.36, 1]);

    static radius(point, bounds) {
        const corners = [
            new LoomPoint(bounds.minX, bounds.minY),
            new LoomPoint(bounds.maxX, bounds.minY),
            new LoomPoint(bounds.minX, bounds.maxY),
            new LoomPoint(bounds.maxX, bounds.maxY),
        ];
        let best = null;
        for (const c of corners) {
            const d = hypot(c.x - point.x, c.y - point.y);
            if (best === null || best < d) best = d;
        }
        return best ?? 0;
    }

    static waveFrame(point, bounds) {
        if (!(bounds.width > 0 && bounds.height > 0)) return null;
        const r = smax(1, LoomRippleGeometry.radius(point, bounds));
        return LoomRect.init$x$y$width$height(point.x - r, point.y - r, r * 2, r * 2);
    }
}
