import { ClosedRange, Range, eq } from './swift.js';
import { ChartMath } from './ChartMath.js';
import { ChartPreviewChrome } from './ChartPreviewChrome.js';
import { ChartPreviewLayout } from './ChartLayouts.js';
import { ChartPlotInput } from './ChartPlotGeometry.js';

export class ChartPreviewPlotKey {
    constructor(size, scale, space, type, dualAxis, visibleMask, themeIdentity, dataCount, seriesCount) {
        this.size = size;
        this.scale = scale;
        this.space = space;
        this.type = type;
        this.dualAxis = dualAxis;
        this.visibleMask = visibleMask;
        this.themeIdentity = themeIdentity;
        this.dataCount = dataCount;
        this.seriesCount = seriesCount;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartPreviewPlotKey && this.size.equals(o.size) && o.scale === this.scale && eq(this.space, o.space)
            && o.type === this.type && o.dualAxis === this.dualAxis && eq(this.visibleMask, o.visibleMask)
            && o.themeIdentity === this.themeIdentity && o.dataCount === this.dataCount && o.seriesCount === this.seriesCount;
    }
}

export class ChartPreviewPlotStep {
    static keep = Object.freeze({ $: 'keep' });
    static clear = Object.freeze({ $: 'clear' });
    static draw(input) { return { $: 'draw', _0: input }; }

    static init$replacing$data$type$options$visibleMask$isPieZoomed$size$scale$space$themeIdentity(
        key, data, type, options, visibleMask, isPieZoomed, size, scale, space, themeIdentity) {
        if (!ChartPreviewChrome.shouldRenderMiniPlot(data.isEmpty, size.width, size.height)) {
            key.value = null;
            return ChartPreviewPlotStep.clear;
        }
        const next = new ChartPreviewPlotKey(size, scale, space, type, options.dualAxis, visibleMask, themeIdentity, data.count, data.series.length);
        if (key.value != null && next.equals(key.value)) return ChartPreviewPlotStep.keep;
        key.value = next;
        const { type: plotType, weights } = ChartPreviewLayout.miniPlotPlan(type, isPieZoomed, data.series.length, visibleMask);
        const yBounds = ChartMath.visibleYRange(data, plotType, visibleMask, weights, new Range(0, data.count), options.dualAxis);
        return ChartPreviewPlotStep.draw(new ChartPlotInput(data, plotType, size, scale, new ClosedRange(0, 1),
            yBounds.left, yBounds.right, weights, null, true));
    }
}
