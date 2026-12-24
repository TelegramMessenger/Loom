import { CGRect } from '../core/geometry.js';
import { eq } from '../core/swift.js';
import { Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { ChartData, ChartDataCache } from '../core/ChartData.js';
import { ChartType, ChartOptions, ChartRangeSelection, ChartRange, ChartVisualStyle } from '../core/ChartTypes.js';
import { ChartPlotInput, ChartPlotLayout } from '../core/ChartPlotGeometry.js';
import { ChartHoverState, ChartHeaderLayout, ChartPreviewLayout } from '../core/ChartLayouts.js';
import { ChartPiePlot } from '../core/ChartPiePlot.js';
import { ChartMath } from '../core/ChartMath.js';
import { ChartPlotOverlay, ChartPlotViewport } from '../core/ChartPlotOverlay.js';
import { ChartMotion } from '../core/ChartMotion.js';
import { ChartScales } from '../core/ChartScales.js';
import { ChartFade } from '../core/ChartFade.js';
import { ChartPointerState } from '../core/ChartPointerState.js';
import { ChartPreviewPlotStep } from '../core/ChartPreviewPlotStep.js';
import { ChartPreviewInteraction } from '../core/ChartPreviewInteraction.js';
import { ChartInteractiveModel, ChartSiblings } from '../core/ChartInteractiveModel.js';
import { ChartLegendLayout } from '../core/ChartLegendLayout.js';
import { ChartLegendState } from '../core/ChartLegendState.js';
import { ChartLegendChipLayout } from '../core/ChartLegendChipLayout.js';
import { Face, Ink, Palette } from './Theme.js';
import { Typesetter } from './Typesetter.js';
import { H } from './host.js';

export { ChartSeriesPath as ChartShape } from '../core/ChartPlotGeometry.js';

export const ChartTrace = Object.freeze({
    line: points => ({ $: 'line', _0: points }),
    polygon: points => ({ $: 'polygon', _0: points }),
    bars: rects => ({ $: 'bars', _0: rects }),
    equals: (a, b) => a.$ === b.$ && eq(a._0, b._0),
});

export const ChartTraces = Object.freeze({
    polyline: (points, closed) => (closed ? ChartTrace.polygon(points) : ChartTrace.line(points)),
    outline: (line, _step) => line,
    underlay: (line, end, start) => (line.$ === 'line' ? ChartTrace.polygon(line._0.concat([end, start])) : null),
    rectangles: rects => ChartTrace.bars(rects),
    rectangle: rect => ChartTrace.bars([rect]),
});

export function ChartShapes() { return new ChartPlotLayout(ChartTraces); }

export class ChartPlane {
    constructor(input) {
        this.data = input.data;
        this.type = input.type;
        this.size = input.size;
        this.scale = input.scale;
        this.range = input.range;
        this.left = input.left;
        this.right = input.right;
        this.weights = input.weights;
        this.isPreview = input.preview;
    }

    static init$_$_$size$scale$range$left$right$weights(data, type, size, scale, range, left, right, weights) {
        return new ChartPlane(new ChartPlotInput(data, type, size, scale, range, left, right, weights));
    }

    clone() { return this; }

    static leading(data, type) { return type.usesTrailingBuckets ? data.stepInterval : 0; }

    shapes(layout, hovered = null) {
        return layout.makePaths(new ChartPlotInput(this.data, this.type, this.size, this.scale, this.range, this.left, this.right, this.weights, hovered, this.isPreview));
    }
}

class ChartPlotKey {
    constructor(size, scale, type, range, weights, left, right, mask, options) {
        this.size = size;
        this.scale = scale;
        this.type = type;
        this.range = range;
        this.weights = weights;
        this.left = left;
        this.right = right;
        this.mask = mask;
        this.options = options;
    }

    equals(o) {
        return o instanceof ChartPlotKey && this.size.equals(o.size) && this.scale === o.scale && this.type === o.type && eq(this.range, o.range)
            && eq(this.weights, o.weights) && eq(this.left, o.left) && eq(this.right, o.right) && eq(this.mask, o.mask) && this.options.equals(o.options);
    }
}

export class ChartPlot {
    static Key = ChartPlotKey;

    constructor(state, scales, size) {
        const options = state.options, data = state.data, type = state.shownType, range = state.shownRange, motion = state.motion;
        this.layout = new ChartShapes();
        this.slices = [];
        this.xTicks = [];
        this.area = ChartHoverState.plotRect(new CGRect(0, 0, size.width, size.height), options.header);
        const zoom = state.zoom;
        this.title = new ChartHeaderLayout(options).title(data, range, type, zoom === null ? null : zoom.data.x[zoom.selectedIndex]);
        this.leftTicks = scales.leftTicks;
        this.rightTicks = scales.rightTicks;
        this.plane = ChartPlane.init$_$_$size$scale$range$left$right$weights(data, type, this.area.size, state.scale, range, motion.left, motion.right, motion.weights);
        if (type === ChartType.pie) {
            this.slices = ChartPiePlot.slices(data, state.zoom, state.mask, motion.weights, range);
            this._shapes = [];
            return;
        }
        this.xTicks = ChartMath.horizontalTicks(data.x, this.area.width, this.area.minX, options.xFormat, data.stepInterval, range, type);
        this._shapes = data.isEmpty ? [] : this.plane.shapes(this.layout);
    }

    overlay(state, index) {
        const plane = this.plane;
        return ChartPlotOverlay.init$data$type$dualAxis$visibleMask$hoveredIndex$plotRect$viewport(plane.data, plane.type, state.options.dualAxis, state.mask, index, this.area,
            new ChartPlotViewport(plane.range, plane.left, plane.right, this.leftTicks, this.rightTicks));
    }

    shapes(hovered) {
        if (hovered == null || !(this.plane.type === ChartType.bars || this.plane.type === ChartType.stackedBars)) return this._shapes;
        return this.plane.shapes(this.layout, hovered);
    }
}

class Aim {
    constructor(height, type, range, mask, options) {
        this.height = height;
        this.type = type;
        this.range = range;
        this.mask = mask;
        this.options = options;
    }

    equals(o) {
        return o instanceof Aim && this.height === o.height && this.type === o.type && eq(this.range, o.range) && eq(this.mask, o.mask) && this.options.equals(o.options);
    }
}

export class ChartState {
    constructor() {
        this.data = ChartData.empty;
        this.type = ChartType.line;
        this.options = new ChartOptions();
        this.mask = [];
        this.zoom = null;
        this.motion = new ChartMotion();
        this.isMoving = false;
        this.tooltip = null;
        this.reducesMotion = false;
        this.scale = 2;
        this.zoomOut = CGRect.zero;
        this.cache = new ChartDataCache(true);
        this.selection = new ChartRangeSelection();
        this.givenRange = Value.null;
        this.givenSeries = Value.null;
        this.pickedSeries = null;
        this.drag = null;
        this.aim = null;
        this.height = null;
        this.smallKey = null;
        this.drawn = null;
        this.small = null;
        this.pointer = new ChartPointerState();
        this.rendered = false;
        this.jumps = false;
        this.stepped = 0.0;
        this.leaving = null;
    }

    static of(e) {
        const state = e.renderObject instanceof ChartState ? e.renderObject : new ChartState();
        e.renderObject = state;
        state.sync(e);
        return state;
    }

    static neighbours(e) { return ChartSiblings.find(e, x => x, x => x, x => x); }

    get shownType() {
        return this.zoom !== null ? ChartType.pie : this.options.style === ChartVisualStyle.glassFill && this.type === ChartType.line ? ChartType.area : this.type;
    }
    get isZoomed() { return this.options.zoomed || this.zoom !== null; }

    get range() { return this.zoom?.range ?? this.selection.range; }
    get shownRange() { return this.motion.range ?? this.range; }
    get animates() { return ChartInteractiveModel.animates(this.options, this.rendered, this.reducesMotion); }
    get pie() {
        return this.shownType === ChartType.pie ? new ChartMotion.PieHover(this.drawn?.plot.slices.length ?? 0, this.pointer.pieSlice) : null;
    }

    sync(e) {
        const s = e.style;
        const data = this.cache.resolve(s.axisX, s.series), type = ChartType.parse(s.chartType), options = ChartOptions.parse(s.chartOptions);
        if (!(!data.equals(this.data) || type !== this.type || !options.equals(this.options) || !s.chartRange.equals(this.givenRange) || !s.chartVisible.equals(this.givenSeries))) return;
        const previous = this.shownRange;
        const picked = { value: this.pickedSeries };
        const change = new ChartInteractiveModel(this.data, this.type, this.options, data, type, options, this.rendered, this.reducesMotion, picked);
        this.pickedSeries = picked.value;
        const previousPicture = change.reveal ? this.picture() : null;
        if (change.changedData) {
            this.pointer.clear();
            this.zoom = null;
            this.drag = null;
            this.aim = null;
            this.drawn = null;
        }
        if (change.changedData) this.smallKey = null;
        this.selection.configure(ChartRange.parse(s.chartRange, options.minRange), options.zoomed, change.changedData);
        this.data = data;
        this.type = type;
        this.options = options;
        this.givenRange = s.chartRange;
        this.givenSeries = s.chartVisible;
        this.mask = ChartInteractiveModel.visibility(this.givenSeries, this.pickedSeries, data.series);
        if (previousPicture !== null) this.leaving = { state: previousPicture, fade: new ChartFade() };
        change.configureMotion(this.motion, previous, this.range, this.zoom !== null);
    }

    select$_$dragging(range, dragging = false) {
        const change = ChartInteractiveModel.applyInteractiveRange(range, this.range, this.motion, this.zoom, this.selection, dragging,
            this.shownType, this.rendered, this.options, () => this.reducesMotion);
        if (change === null) return;
        this.jumps = !change.animate;
        this.aim = null;
    }

    select$_(series) {
        const box = { value: this.pickedSeries };
        this.mask = ChartInteractiveModel.applyInteractiveVisible(series, box, this.data.series);
        this.pickedSeries = box.value;
    }

    show(zoom) {
        this.pointer.clear();
        this.motion.clearRange();
        this.zoom = zoom;
        this.drawn = null;
        this.smallKey = null;
    }

    picture() {
        const picture = new ChartState();
        picture.data = this.data;
        picture.type = this.type;
        picture.options = this.options;
        picture.mask = this.mask;
        picture.zoom = this.zoom?.clone() ?? null;
        picture.motion = this.motion.clone();
        picture.selection = this.selection.clone();
        picture.aim = this.aim;
        picture.height = this.height;
        picture.drawn = this.drawn;
        picture.rendered = this.rendered;
        return picture;
    }

    leave() { this.leaving = { state: this.picture(), fade: new ChartFade() }; }

    fading(time, still) {
        const leaving = this.leaving;
        const progress = leaving !== null && ChartFade.runs(this.options, still) ? leaving.fade.progress(time) : null;
        if (leaving === null || progress == null) {
            this.leaving = null;
            return null;
        }
        return { picture: leaving.state, progress };
    }

    plot(size) {
        const scales = this.aim$_(ChartHoverState.plotRect(new CGRect(0, 0, size.width, size.height), this.options.header).height);
        const motion = this.motion;
        const key = new ChartPlotKey(size, this.scale, this.shownType, this.shownRange, motion.weights, motion.left, motion.right, this.mask, this.options);
        if (this.drawn !== null && this.drawn.key.equals(key)) return this.drawn.plot;
        const plot = new ChartPlot(this, scales, size);
        this.drawn = { key, plot };
        this.rendered = true;
        const pie = this.pie;
        if (pie !== null) this.motion.fitPie(pie);
        return plot;
    }

    aim$_(height) {
        const target = new Aim(height, this.shownType, this.range, this.mask, this.options);
        if (this.aim !== null && this.aim.target.equals(target)) return this.aim.scales;
        const motion = this.motion;
        motion.aimWeights(this.mask);
        const scales = new ChartScales(this.data, target.type, this.options, this.mask, motion.targetWeights, this.range, height);
        motion.aimScales(scales.left.range, scales.right?.range ?? null);
        if (this.jumps || !this.animates || this.height !== height) motion.settle();
        this.jumps = false;
        this.height = height;
        this.aim = { target, scales };
        return scales;
    }

    frame(size, time) {
        this.plot(size);
        if (this.isMoving) this.motion.advance(time - this.stepped, this.range, this.pie);
        this.stepped = time;
        return this.plot(size);
    }

    hover(point, plot) {
        this.pointer.move(point, plot.area, plot.plane.type, plot.plane.data, this.options, plot.slices, null, plot.plane.range);
        if (!this.animates) this.motion.settle(this.pie);
        this.isMoving = this.motion.isMoving(this.range, this.pie);
        return plot.plane.type === ChartType.pie ? this.pointer.pieSlice : this.pointer.index;
    }

    click(point, size) {
        return ChartPointerState.click(point, this.zoomOut, this.options, this.zoom !== null, () => this.tooltip, this.data, this.shownType, refreshes => {
            if (refreshes) this.hover(point, this.plot(size));
            return this.pointer.index;
        });
    }

    miniature(size) {
        const box = { value: this.smallKey };
        const step = ChartPreviewPlotStep.init$replacing$data$type$options$visibleMask$isPieZoomed$size$scale$space$themeIdentity(
            box, this.zoom?.data ?? this.data, this.type, this.options, this.mask, this.zoom !== null, size, this.scale, false, 0);
        this.smallKey = box.value;
        switch (step.$) {
            case 'keep': break;
            case 'clear': this.small = null; break;
            case 'draw': this.small = { plane: new ChartPlane(step._0), shapes: new ChartShapes().makePaths(step._0) }; break;
        }
        return this.small;
    }

    static preview(size) { return ChartPreviewLayout.previewRect(new CGRect(0, 0, size.width, size.height)); }

    cursor(p, size) {
        const area = ChartState.preview(size);
        if (!area.contains(p)) return '';
        return ChartPreviewInteraction.hit(p.x, area, this.range, this.zoom !== null || this.options.paged).cursor;
    }

    press(p, size, clicks) {
        this.drag = null;
        const start = ChartPreviewInteraction.begin(p.x, ChartState.preview(size), this.range, clicks, this.zoom !== null || this.options.paged, this.zoom?.data.count ?? null);
        if (start === null) return null;
        this.drag = start.drag;
        return start.range;
    }

    drag$to$in(p, size) {
        const drag = this.drag;
        if (drag === null) return null;
        return ChartPreviewInteraction.continueDrag(drag, p.x, ChartState.preview(size), this.range, this.options.minRange, this.zoom?.data.count ?? null);
    }
}

export class ChartLegendTarget {
    constructor(legend, frames) {
        this.legend = legend;
        this.frames = frames;
    }

    get series() { return this.legend.state.series; }

    hitChip(point) { return ChartLegendLayout.hit(point, this.frames); }
    toggle(index) { return this.legend.state.change(index, false, this.legend); }
    solo(index) { return this.legend.state.change(index, true, this.legend); }
}

export class ChartLegend {
    constructor() {
        this.state = new ChartLegendState();
        this.given = null;
        this.shaking = null;
    }

    static of(e) {
        const legend = e.renderObject instanceof ChartLegend ? e.renderObject : new ChartLegend();
        e.renderObject = legend;
        legend.sync(e.style);
        return legend;
    }

    sync(s) {
        const given = this.given;
        if (given !== null && given.series.equals(s.series) && given.visible.equals(s.chartVisible) && given.options.equals(s.chartOptions)) return;
        this.given = { series: s.series, visible: s.chartVisible, options: s.chartOptions };
        this.state.configure(s.series, s.chartVisible, s.chartOptions);
    }

    frames(type, width) {
        if (!(this.state.series.length > 1 && width > 1)) return [];
        return type.chips(this.state.series.map(s => s.name), width).frames;
    }

    renderLegend() { H.loom_host_redraw(); }

    shakeChip(index) {
        this.shaking = { index, start: null };
        H.loom_host_redraw();
    }

    get isShaking() { return this.shaking !== null; }

    shift(index, time) {
        const shaking = this.shaking;
        if (shaking === null || shaking.index !== index) return 0;
        const start = shaking.start ?? time, values = ChartLegendChipLayout.shakeValues;
        const place = (time - start) / ChartLegendChipLayout.shakeDuration * (values.length - 1), step = Math.trunc(place);
        if (!(step < values.length - 1)) {
            this.shaking = null;
            return 0;
        }
        this.shaking = { index, start };
        return values[step] + (values[step + 1] - values[step]) * (place - step);
    }
}

let chipFace = null;

export function install() {
    Object.defineProperty(Typesetter, 'chip', {
        configurable: true,
        get() { return chipFace ??= new Face(Palette.system, 14, Palette.weight('medium')); },
    });
    Object.assign(Typesetter.prototype, {
        chips(titles, width) {
            return ChartLegendLayout.frames(width, titles, title => this.line(title, Typesetter.chip, new Ink(0, 0, 0)).size.width);
        },

        measureChart(e, width) {
            const measure = title => this.line(title, Typesetter.chip, new Ink(0, 0, 0)).size.width;
            if (e.kind === NodeKind.chartLegend) return ChartLegendState.measure(e.style.series, width, measure);
            return ChartLegendState.measureChart(e.style.chartOptions, width, measure);
        },
    });
}
