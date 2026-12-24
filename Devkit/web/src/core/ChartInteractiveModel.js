import { Value } from './Value.js';
import { NodeKind } from './Document.js';
import { eq } from './swift.js';
import { ChartType, ChartRange, ChartVisibility } from './ChartTypes.js';

function autoclosure(f) { return typeof f === 'function' ? f() : f; }

export class ChartInteractiveModelRangeChange {
    constructor(clearHover, dragPlot, animate) {
        this.clearHover = clearHover;
        this.dragPlot = dragPlot;
        this.animate = animate;
    }
}

export class ChartInteractiveModel {
    static RangeChange = ChartInteractiveModelRangeChange;

    constructor(data, type, options, nextData, nextType, nextOptions, rendered, reduceMotion, overrideIDs) {
        this.changedData = !eq(nextData, data) || nextType !== type;
        this.reveal = options.loading && !nextOptions.loading && nextOptions.error.length === 0;
        this.animate = ChartInteractiveModel.animates(nextOptions, rendered, reduceMotion);
        if (this.changedData && !eq(nextData.series.map(s => s.id), data.series.map(s => s.id))) {
            overrideIDs.value = null;
        }
    }

    static animates(options, rendered, reduceMotion) {
        return rendered && options.animated && !autoclosure(reduceMotion);
    }

    configureMotion(motion, previous, target, pie) {
        if (this.animate && !this.changedData && !pie && !previous.equals(target)) {
            motion.startRange(previous);
        } else if (this.changedData || !this.animate) {
            motion.clearRange();
        }
    }

    static updateRange(value, configured, previous, selection, options, pie) {
        if (value.equals(configured.value)) return false;
        configured.value = value;
        selection.configure(ChartRange.parse(value, options.minRange), options.zoomed, false);
        return !pie && !previous.equals(selection.range);
    }

    static applyInteractiveRange(range, target, motion, pieZoom, selection, dragging, type, rendered, options, reduceMotion) {
        if (!(!range.equals(target) || motion.range !== null)) return null;
        motion.clearRange();
        if (pieZoom != null) {
            pieZoom.range = range;
        } else {
            selection.select(range);
        }
        const dragPlot = dragging && type !== ChartType.pie && rendered && !options.loading && options.error.length === 0;
        return new ChartInteractiveModelRangeChange(pieZoom != null, dragPlot,
            !dragPlot && ChartInteractiveModel.animates(options, rendered, reduceMotion));
    }

    static applyInteractiveVisible(ids, overrideIDs, series) {
        overrideIDs.value = ids;
        return ChartInteractiveModel.visibility(Value.null, ids, series);
    }

    static visibility(value, overrideIDs, series) {
        if (overrideIDs != null && value === Value.null) {
            return ChartVisibility.parse(Value.list(overrideIDs.map(id => Value.string(id))), series);
        }
        return ChartVisibility.parse(value, series);
    }
}

export class ChartSiblings {
    static find(element, chartLayer, previewLayer, legendLayer) {
        const parent = element.layoutParent;
        if (parent == null) return { chart: null, preview: null, legend: null };
        let chart = null;
        let preview = null;
        let legend = null;
        const visit = (node) => {
            if (node.kind.isTransparent) {
                for (const c of node.children) visit(c);
                return;
            }
            switch (node.kind) {
                case NodeKind.chart: if (chart === null) chart = chartLayer(node) ?? null; break;
                case NodeKind.chartPreview: if (preview === null) preview = previewLayer(node) ?? null; break;
                case NodeKind.chartLegend: if (legend === null) legend = legendLayer(node) ?? null; break;
                default: break;
            }
        };
        for (const c of parent.children) visit(c);
        return { chart, preview, legend };
    }
}
