import { CGRect } from './geometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export const LoomKeyframeSizes = Object.freeze({
    edgeOffset(value, model, anchor) {
        return (value - model) * anchor;
    },

    circleRadius(width, height) {
        return smax(0, smin(width, height)) / 2;
    },

    circleRadii(widths, heights, size) {
        if (widths == null && heights == null) return null;
        if (widths != null && heights != null && widths.length !== heights.length) return null;
        const count = widths?.length ?? heights?.length ?? 0;
        const out = [];
        for (let index = 0; index < count; index++) {
            out.push(LoomKeyframeSizes.circleRadius(widths != null ? widths[index] : size.width, heights != null ? heights[index] : size.height));
        }
        return out;
    },

    frame(model, width, height, anchor, movesAnchor) {
        const side = (value, origin, length, anchor) => {
            if (value == null) return { origin, length };
            const shown = smax(0, value);
            const shift = movesAnchor ? LoomKeyframeSizes.edgeOffset(shown, length, anchor) : 0;
            return { origin: origin + (length - shown) * anchor + shift, length: shown };
        };
        const x = side(width, model.minX, model.width, anchor.x), y = side(height, model.minY, model.height, anchor.y);
        return new CGRect(x.origin, y.origin, x.length, y.length);
    },
});
