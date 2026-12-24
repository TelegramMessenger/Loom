import { LoomPoint, LoomTransform } from './LoomGeometry.js';

function smax(x, y) { return y >= x ? y : x; }

export const LoomUniformScale = {
    isUniform(old, nw, tolerance = 0.02) {
        if (!(old.width > 0.5 && old.height > 0.5 && nw.width > 0.5 && nw.height > 0.5)) return false;
        const sx = old.width / nw.width;
        const sy = old.height / nw.height;
        if (!(Number.isFinite(sx) && Number.isFinite(sy) && sx > 0 && sy > 0)) return false;
        return Math.abs(sx - sy) <= tolerance * smax(sx, sy);
    },

    flip(old, nw, anchor = new LoomPoint(0.5, 0.5)) {
        if (!(old.width > 0.5 && old.height > 0.5 && nw.width > 0.5 && nw.height > 0.5)) return null;
        const sx = old.width / nw.width;
        const sy = old.height / nw.height;
        if (!(Number.isFinite(sx) && Number.isFinite(sy) && sx > 0 && sy > 0)) return null;
        const oldAnchor = new LoomPoint(old.minX + old.width * anchor.x, old.minY + old.height * anchor.y);
        const newAnchor = new LoomPoint(nw.minX + nw.width * anchor.x, nw.minY + nw.height * anchor.y);
        return new LoomTransform(sx, 0, 0, sy, oldAnchor.x - newAnchor.x, oldAnchor.y - newAnchor.y);
    },

    maps(point, nw, old, anchor = new LoomPoint(0.5, 0.5)) {
        if (LoomUniformScale.flip(old, nw, anchor) === null) return null;
        const sx = old.width / nw.width;
        const sy = old.height / nw.height;
        const oldAnchor = new LoomPoint(old.minX + old.width * anchor.x, old.minY + old.height * anchor.y);
        const newAnchor = new LoomPoint(nw.minX + nw.width * anchor.x, nw.minY + nw.height * anchor.y);
        return new LoomPoint(oldAnchor.x + (point.x - newAnchor.x) * sx, oldAnchor.y + (point.y - newAnchor.y) * sy);
    },

    visualRadius(model, scale) { return model * smax(scale, 0); },

    modelRadius(visual, scale) {
        if (!(scale > 0.0001 && Number.isFinite(scale))) return visual;
        return visual / scale;
    },

    radiusSamples(fromVisual, toVisual, fromScale, toScale, count = 9) {
        const n = smax(2, count);
        const out = [];
        for (let i = 0; i < n; i++) {
            const t = i / (n - 1);
            const visual = fromVisual + (toVisual - fromVisual) * t;
            const scale = fromScale + (toScale - fromScale) * t;
            out.push(LoomUniformScale.modelRadius(visual, scale));
        }
        return out;
    },

    framesMatch(a, b, tolerance = 0.51) {
        return Math.abs(a.minX - b.minX) <= tolerance && Math.abs(a.minY - b.minY) <= tolerance
            && Math.abs(a.width - b.width) <= tolerance && Math.abs(a.height - b.height) <= tolerance;
    },
};
