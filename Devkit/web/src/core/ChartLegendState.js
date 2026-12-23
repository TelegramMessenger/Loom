import { Value } from './Value.js';
import { CGSize } from './geometry.js';
import { ChartDataCache } from './ChartData.js';
import { ChartOptions, ChartVisibility } from './ChartTypes.js';
import { ChartLegendLayout } from './ChartLegendLayout.js';

export const ChartLegendDisplaying = Object.freeze({
    protocol: 'ChartLegendDisplaying',
    requirements: Object.freeze(['shakeChip', 'renderLegend']),
});

function sameIDs(a, b) {
    return a.length === b.length && a.every((s, i) => s.id === b[i].id);
}

export class ChartLegendState {
    constructor() {
        this.dataCache = new ChartDataCache(false);
        this.interactiveVisibleOverride = null;
        this.series = [];
        this.visibleMask = [];
        this.options = new ChartOptions();
    }

    reset() {
        this.dataCache.clear();
        this.series = [];
        this.visibleMask = [];
        this.options = new ChartOptions();
        this.interactiveVisibleOverride = null;
    }

    configure(value, visible, options) {
        const parsed = this.dataCache.resolve$x$series(Value.null, value);
        if (!sameIDs(parsed.series, this.series)) this.interactiveVisibleOverride = null;
        this.series = parsed.series;
        this.options = ChartOptions.parse(options);
        const ids = this.interactiveVisibleOverride;
        if (ids !== null && visible === Value.null) {
            this.visibleMask = ChartVisibility.parse(Value.list(ids.map(id => Value.string(id))), this.series);
        } else {
            this.visibleMask = ChartVisibility.parse(visible, this.series);
        }
    }

    change(index, solo, display) {
        const result = ChartVisibility.legendChange(index, solo, this.series, this.visibleMask);
        switch (result.$) {
            case 'invalidIndex':
                return null;
            case 'lastVisible':
                display.shakeChip(index);
                return null;
            default:
                this.visibleMask = result.mask;
                this.interactiveVisibleOverride = result.ids;
                display.renderLegend();
                return result.ids;
        }
    }

    static measure(series, maxWidth, textWidth) {
        const width = Number.isFinite(maxWidth) ? maxWidth : 320;
        const layout = ChartLegendLayout.frames(width, ChartLegendLayout.titles(series), textWidth);
        return new CGSize(width, layout.height);
    }

    static measureChart(options, maxWidth, textWidth) {
        if (options === Value.null) return null;
        const style = ChartOptions.parse(options);
        const width = Number.isFinite(maxWidth) ? maxWidth : 320;
        if (style.error.length !== 0) return new CGSize(width, 338);
        if (!style.loading) return null;
        return new CGSize(width, ChartLegendLayout.skeletonHeight(width, style.skeletonSeries, textWidth));
    }
}
