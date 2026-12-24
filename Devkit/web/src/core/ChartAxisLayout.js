import { CGRect } from './geometry.js';
import { eq } from './swift.js';
import { ChartType } from './ChartTypes.js';

function smax(x, y) { return y >= x ? y : x; }

class GridFrames {
    constructor(lines, baseline) {
        this.lines = lines;
        this.baseline = baseline;
    }
    clone() { return new GridFrames(this.lines.map(r => r.clone()), this.baseline.clone()); }
    equals(o) { return o instanceof GridFrames && eq(this.lines, o.lines) && this.baseline.equals(o.baseline); }
}

export class ChartAxisLayout {
    static GridFrames = GridFrames;

    static usesBarGrid(type, dualAxis) {
        return type === ChartType.bars || type === ChartType.stackedBars || type === ChartType.percent ||
            (type === ChartType.step && !dualAxis);
    }

    static activeGridTicks(leftTicks, leftRange, rightTicks, rightRange, dualAxis, leftVisible) {
        if (dualAxis && !leftVisible) {
            return { ticks: rightTicks, range: rightRange ?? leftRange };
        }
        return { ticks: leftTicks, range: leftRange };
    }

    static gridFrames(ticks, range, plotRect, scale) {
        const pixel = 1 / scale;
        const span = smax(1e-9, range.upperBound - range.lowerBound);
        const lines = [];
        for (const tick of ticks) {
            const y = Math.ceil((plotRect.maxY - ((tick.value - range.lowerBound) / span) * plotRect.height) * scale) / scale;
            if (!(y < plotRect.maxY - 2 && y >= plotRect.minY - pixel)) continue;
            lines.push(new CGRect(plotRect.minX, y - pixel / 2, plotRect.width, pixel));
        }
        const baseline = new CGRect(plotRect.minX, plotRect.maxY - pixel / 2, plotRect.width, pixel);
        return new GridFrames(lines, baseline);
    }

    static yTickLabelFrame(value, range, plotRect, labelSize, rightAligned) {
        const span = smax(1e-9, range.upperBound - range.lowerBound);
        const y = plotRect.maxY - ((value - range.lowerBound) / span) * plotRect.height;
        if (!(y >= plotRect.minY && y <= plotRect.maxY)) return null;
        const x = rightAligned ? plotRect.maxX - labelSize.width : plotRect.minX;
        return new CGRect(x, y - 19, labelSize.width, labelSize.height);
    }

    static xTickLabelFrame(value, plotXMin, xMax, visibleRange, plotRect, labelSize) {
        const span = smax(1e-9, xMax - plotXMin);
        const visLo = plotXMin + visibleRange.lowerBound * span;
        const visHi = plotXMin + visibleRange.upperBound * span;
        const visSpan = smax(1e-9, visHi - visLo);
        const cx = plotRect.minX + ((value - visLo) / visSpan) * plotRect.width;
        return new CGRect(cx - labelSize.width + 1, plotRect.maxY + 6, labelSize.width, labelSize.height);
    }
}
