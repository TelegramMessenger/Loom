import { eq } from './swift.js';

export class ChartChoice {
    constructor(movesSiblings, isReported) {
        this.movesSiblings = movesSiblings;
        this.isReported = isReported;
    }

    clone() { return this; }
    equals(o) { return o instanceof ChartChoice && o.movesSiblings === this.movesSiblings && o.isReported === this.isReported; }

    static range(preview, chart, showsPie) {
        const binding = preview.style.chartRangeBinding ?? null;
        if (showsPie) return new ChartChoice(true, false);
        const chartBinding = chart != null ? (chart.style.chartRangeBinding ?? null) : null;
        return new ChartChoice(eq(chartBinding, binding), binding !== null || preview.style.onChange != null);
    }

    static series(legend) {
        const isBound = legend.style.chartVisibleBinding != null;
        return new ChartChoice(!isBound, isBound || legend.style.onChange != null);
    }
}
