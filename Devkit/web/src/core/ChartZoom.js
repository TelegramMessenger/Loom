import { ChartData, ChartSeries } from './ChartData.js';
import { ChartType } from './ChartTypes.js';
import { ChartMath } from './ChartMath.js';

export class ChartPieZoom {
    constructor(data, range) {
        this.data = data;
        this.range = range;
    }

    clone() { return new ChartPieZoom(this.data, this.range); }
    equals(o) { return o instanceof ChartPieZoom && this.data.equals(o.data) && this.range.equals(o.range); }

    static init$around$in(index, source) {
        const window = ChartMath.pieZoomWindow(index, source.count);
        const lo = window.lowerBound, hi = window.upperBound;
        const data = new ChartData(source.x.slice(lo, hi), source.series.map(series =>
            new ChartSeries(series.id, series.name, series.color, series.darkColor, series.values.slice(lo, hi))));
        const range = ChartMath.pagedRange(index - lo, data.count);
        return new ChartPieZoom(data, range);
    }

    get selectedIndex() { return ChartMath.pagedIndex((this.range.lowerBound + this.range.upperBound) / 2, this.data.count); }
}

export class ChartClick {
    static none = Object.freeze({ $: 'none' });
    static closePie = Object.freeze({ $: 'closePie' });
    static zoomOut = Object.freeze({ $: 'zoomOut' });
    static openPie(zoom) { return { $: 'openPie', _0: zoom }; }
    static zoom(x, index) { return { $: 'zoom', x, index }; }

    static equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'openPie': return a._0.equals(b._0);
            case 'zoom': return a.x === b.x && a.index === b.index;
            default: return true;
        }
    }

    static onZoomOutButton(point, button, options, showsPie) {
        if (!((options.zoomed || showsPie) && button.insetBy(-6, -6).contains(point))) return ChartClick.none;
        return showsPie ? ChartClick.closePie : ChartClick.zoomOut;
    }

    static onPlot(index, data, type, options) {
        if (type === ChartType.pie || index == null || !(index < data.count)) return ChartClick.none;
        if (type === ChartType.percent && options.zoomToPie) return ChartClick.openPie(ChartPieZoom.init$around$in(index, data));
        if (!(options.zoomable && !options.zoomed)) return ChartClick.none;
        return ChartClick.zoom(data.x[index], index);
    }
}
