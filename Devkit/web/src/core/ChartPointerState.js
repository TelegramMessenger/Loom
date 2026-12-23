import { CGPoint } from './geometry.js';
import { ChartType } from './ChartTypes.js';
import { ChartMath } from './ChartMath.js';
import { ChartMotion } from './ChartMotion.js';
import { ChartPieLayout } from './ChartPieLayout.js';
import { ChartHoverState } from './ChartLayouts.js';
import { ChartClick } from './ChartZoom.js';

export class ChartPointerStateHoverUpdate {
    static unchanged = Object.freeze({ $: 'unchanged' });
    static cleared = Object.freeze({ $: 'cleared' });
    static cartesian(redrawsBars) { return { $: 'cartesian', redrawsBars }; }
    static pie(hover) { return { $: 'pie', _0: hover }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'cartesian': return a.redrawsBars === b.redrawsBars;
            case 'pie': return a._0.equals(b._0);
            default: return true;
        }
    }
}

const HoverUpdate = ChartPointerStateHoverUpdate;

export class ChartPointerState {
    static HoverUpdate = ChartPointerStateHoverUpdate;

    constructor() {
        this.index = null;
        this.pieSlice = null;
    }

    clone() { const c = new ChartPointerState(); c.index = this.index; c.pieSlice = this.pieSlice; return c; }

    clear() {
        const hadHover = this.index !== null || this.pieSlice !== null;
        this.index = null;
        this.pieSlice = null;
        return hadHover;
    }

    move(point, plotRect, type, data, options, pieSlices, presentedRange, effectiveRange) {
        if (point == null || !ChartHoverState.canHover(options, data)) {
            return this.clear() ? HoverUpdate.cleared : HoverUpdate.unchanged;
        }
        if (type === ChartType.pie) {
            const hover = ChartPointerState.pieHover(point, plotRect, pieSlices, this.pieSlice);
            if (hover === null) return HoverUpdate.unchanged;
            this.pieSlice = hover.slice;
            this.index = null;
            return HoverUpdate.pie(hover);
        }
        const hit = ChartHoverState.cartesian(point, plotRect, type);
        if (hit === null) return this.clear() ? HoverUpdate.cleared : HoverUpdate.unchanged;
        const displayed = hit.redrawsBars ? null : (presentedRange ?? null);
        const range = displayed ?? (typeof effectiveRange === 'function' ? effectiveRange() : effectiveRange);
        const next = hit.index(data, range, hit.redrawsBars || (type === ChartType.step && options.dualAxis),
            type.usesTrailingBuckets ? data.stepInterval : 0);
        if (next === this.index) return HoverUpdate.unchanged;
        this.index = next;
        this.pieSlice = null;
        return HoverUpdate.cartesian(hit.redrawsBars);
    }

    static click(point, zoomOutButton, options, showsPie, tooltipFrame, data, type, hoverIndex) {
        if (!ChartHoverState.canHover(options, data)) return ChartClick.none;
        const buttonAction = ChartClick.onZoomOutButton(point, zoomOutButton, options, showsPie);
        if (buttonAction.$ !== 'none') return buttonAction;
        const frame = typeof tooltipFrame === 'function' ? tooltipFrame() : tooltipFrame;
        const overTooltip = frame != null ? frame.contains(point) : false;
        return ChartClick.onPlot(hoverIndex(!overTooltip) ?? null, data, type, options);
    }

    static pieHover(point, plotRect, slices, current) {
        const pie = new ChartPieLayout(plotRect.size);
        const local = new CGPoint(point.x - plotRect.minX, point.y - plotRect.minY);
        const slice = ChartMath.hitTestPie(local, pie.center, pie.radius, slices) ?? null;
        return slice === current ? null : new ChartMotion.PieHover(slices.length, slice);
    }
}
