import { eq } from './swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class SliceRange {
    constructor(id, start, end) {
        this.id = id;
        this.start = start;
        this.end = end;
    }
    clone() { return new SliceRange(this.id, this.start, this.end); }
    equals(o) { return o instanceof SliceRange && this.id === o.id && this.start === o.start && this.end === o.end; }
}

const hoverRate = 120;

export const LoomPieChartSimulation = Object.freeze({
    SliceRange,
    hoverRate,
    hoverStep: 0.016 * 8 * 60 / hoverRate,
    maxFrames: 512,

    easeInOut(x) {
        const x1 = 0.42, y1 = 0.0, x2 = 0.58, y2 = 1.0;
        const a = (a1, a2) => 1 - 3 * a2 + 3 * a1;
        const b = (a1, a2) => 3 * a2 - 6 * a1;
        const c = a1 => 3 * a1;
        const bezier = (t, a1, a2) => ((a(a1, a2) * t + b(a1, a2)) * t + c(a1)) * t;
        const slope = (t, a1, a2) => 3 * a(a1, a2) * t * t + 2 * b(a1, a2) * t + c(a1);
        let t = x;
        for (let i = 0; i < 4; i++) {
            const s = slope(t, x1, x2);
            if (s === 0) break;
            t -= (bezier(t, x1, x2) - x) / s;
        }
        const value = bezier(t, y1, y2);
        return value >= 0.997 ? 1 : value;
    },

    simulate(sel0, rad0, selected, step = LoomPieChartSimulation.hoverStep) {
        const n = sel0.length;
        let sel = sel0.slice(), rad = rad0.slice();
        const outSel = sel0.slice(), outRad = rad0.slice();
        let count = 1;
        const nextSel = sel.slice(), nextRad = rad.slice();
        while (count < LoomPieChartSimulation.maxFrames) {
            let any = false;
            for (let i = 0; i < n; i++) {
                if (i === selected) {
                    nextSel[i] = smin(sel[i] + step, 1);
                } else {
                    nextSel[i] = sel[i] > 0 ? smax(0, sel[i] - step) : 0;
                }
                if (nextSel[i] > 0) any = true;
            }
            for (let i = 0; i < n; i++) {
                nextRad[i] = any && nextSel[i] === 0 ? smin(rad[i] + step, 1) : smax(rad[i] - step, 0);
            }
            if (eq(nextSel, sel) && eq(nextRad, rad)) break;
            outSel.push(...nextSel);
            outRad.push(...nextRad);
            sel = nextSel.slice();
            rad = nextRad.slice();
            count += 1;
        }
        return { selection: outSel, radius: outRad, count };
    },

    hitSliceId(point, size, strokeWidth, slices) {
        const centerX = size.width / 2;
        const centerY = size.height / 2;
        const side = smin(size.width, size.height);
        const radius = side / 2 - strokeWidth - 8;
        const innerRadius = side / 2.5 / 2;
        const dx = centerX - point.x;
        const dy = centerY - point.y;
        const distance = Math.hypot(dx, dy);
        if (distance > radius || distance < innerRadius) return null;
        const angle = Math.atan2(dy, dx) + Math.PI;
        for (const slice of slices) {
            if ((angle >= slice.start && angle <= slice.end) || (angle + Math.PI * 2 >= slice.start && angle + Math.PI * 2 <= slice.end)) {
                return slice.id;
            }
        }
        return null;
    },
});
