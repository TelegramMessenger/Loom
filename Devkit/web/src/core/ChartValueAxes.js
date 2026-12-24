import { eq } from './swift.js';
import { ChartAxisLayout } from './ChartAxisLayout.js';
import { ChartAxisPaint } from './ChartPaint.js';

class Column {
    constructor(ticks, range, seriesIndex, currency, isTrailing, plotRect) {
        this.ticks = ticks;
        this.range = range;
        this.seriesIndex = seriesIndex;
        this.currency = currency;
        this.isTrailing = isTrailing;
        this.plotRect = plotRect;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof Column && eq(this.ticks, o.ticks) && this.range.equals(o.range) && this.seriesIndex === o.seriesIndex &&
            this.currency === o.currency && this.isTrailing === o.isTrailing && this.plotRect.equals(o.plotRect);
    }

    labelFrame(tick, size) {
        return ChartAxisLayout.yTickLabelFrame(tick.value, this.range, this.plotRect, size, this.isTrailing);
    }
}

export class ChartValueAxes {
    static Column = Column;

    constructor(type, dualAxis, seriesCount, leftVisible, left, right, leftTicks, rightTicks, currency, plotRect, scale) {
        const paint = new ChartAxisPaint(type, dualAxis, seriesCount);
        const active = ChartAxisLayout.activeGridTicks(leftTicks, left, rightTicks, right, dualAxis, leftVisible);
        const grid = ChartAxisLayout.gridFrames(active.ticks, active.range, plotRect, scale);
        this.lines = grid.lines;
        this.line = paint.grid;
        this.baseline = grid.baseline;
        this.baselineLine = paint.baseline;
        this.left = new Column(leftTicks, left, paint.leftSeries, currency, false, plotRect);
        this.right = new Column(rightTicks, right ?? left, paint.rightSeries, '', true, plotRect);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartValueAxes && eq(this.lines, o.lines) && this.line === o.line && this.baseline.equals(o.baseline) &&
            this.baselineLine === o.baselineLine && this.left.equals(o.left) && this.right.equals(o.right);
    }
}
