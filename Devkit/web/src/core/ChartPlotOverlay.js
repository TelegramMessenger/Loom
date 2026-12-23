import { CGRect } from './geometry.js';
import { eq } from './swift.js';
import { ChartType } from './ChartTypes.js';

function smax(x, y) { return y >= x ? y : x; }

export class ChartPlotViewport {
    constructor(range, left, right, leftTicks, rightTicks) {
        this.range = range;
        this.left = left;
        this.right = right;
        this.leftTicks = leftTicks;
        this.rightTicks = rightTicks;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartPlotViewport && this.range.equals(o.range) && this.left.equals(o.left) && eq(this.right, o.right) &&
            eq(this.leftTicks, o.leftTicks) && eq(this.rightTicks, o.rightTicks);
    }

    yRange(index, dualAxis) {
        return dualAxis && index === 1 ? (this.right ?? this.left) : this.left;
    }
}

class Bullet {
    constructor(seriesIndex, frame) {
        this.seriesIndex = seriesIndex;
        this.frame = frame;
    }
    clone() { return this; }
    equals(o) { return o instanceof Bullet && this.seriesIndex === o.seriesIndex && this.frame.equals(o.frame); }
}

const BULLET_DIAMETER = 8;

export class ChartPlotOverlay {
    static Bullet = Bullet;
    static get bulletDiameter() { return BULLET_DIAMETER; }
    static get bulletLineWidth() { return 2; }

    constructor(hoveredIndex, x, crosshairFrame, bullets) {
        this.hoveredIndex = hoveredIndex;
        this.x = x;
        this.crosshairFrame = crosshairFrame;
        this.bullets = bullets;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartPlotOverlay && this.hoveredIndex === o.hoveredIndex && this.x === o.x &&
            eq(this.crosshairFrame, o.crosshairFrame) && eq(this.bullets, o.bullets);
    }

    static showsCrosshair(type) {
        return type !== ChartType.bars && type !== ChartType.stackedBars && type !== ChartType.pie;
    }

    static showsBullets(type) {
        return type === ChartType.line || type === ChartType.area || type === ChartType.step;
    }

    static init$data$type$dualAxis$visibleMask$hoveredIndex$plotRect$viewport(data, type, dualAxis, visibleMask, hoveredIndex, plotRect, viewport) {
        if (!(type !== ChartType.pie && hoveredIndex !== null && hoveredIndex >= 0 && hoveredIndex < data.count)) return null;
        const index = hoveredIndex;
        const leadingInterval = type.usesTrailingBuckets ? data.stepInterval : 0;
        const plotXMin = data.xMin - leadingInterval;
        const span = smax(1e-9, data.xMax - plotXMin);
        const visLo = plotXMin + viewport.range.lowerBound * span;
        const visHi = plotXMin + viewport.range.upperBound * span;
        const visSpan = smax(1e-9, visHi - visLo);
        const stepOffset = type === ChartType.step && dualAxis ? data.stepInterval * 0.5 : 0;
        const xValue = data.x[index] - stepOffset;
        const px = ((xValue - visLo) / visSpan) * plotRect.width;

        const crosshairFrame = ChartPlotOverlay.showsCrosshair(type) ? new CGRect(Math.floor(px), 0, 1, plotRect.height) : null;

        const bullets = [];
        if (ChartPlotOverlay.showsBullets(type)) {
            const radius = BULLET_DIAMETER * 0.5;
            data.series.forEach((series, seriesIndex) => {
                const visible = seriesIndex < visibleMask.length ? visibleMask[seriesIndex] : true;
                if (!(visible && index < series.values.length)) return;
                const yRange = viewport.yRange(seriesIndex, dualAxis);
                const denom = smax(1e-9, yRange.upperBound - yRange.lowerBound);
                const py = plotRect.height - ((series.values[index] - yRange.lowerBound) / denom) * plotRect.height;
                bullets.push(new Bullet(seriesIndex, new CGRect(px - radius, py - radius, BULLET_DIAMETER, BULLET_DIAMETER)));
            });
        }
        return new ChartPlotOverlay(index, px, crosshairFrame, bullets);
    }
}
