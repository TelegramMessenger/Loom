import { CGPoint, CGRect } from './geometry.js';
import { ClosedRange, eq } from './swift.js';
import { ChartType } from './ChartTypes.js';
import { ChartMath } from './ChartMath.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class ChartPlotInput {
    constructor(data, type, size, scale, range, left, right, weights, hoveredIndex = null, preview = false) {
        this.data = data;
        this.type = type;
        this.size = size;
        this.scale = scale;
        this.range = range;
        this.left = left;
        this.right = right;
        this.weights = weights;
        this.hoveredIndex = hoveredIndex;
        this.preview = preview;
    }

    clone() {
        return new ChartPlotInput(this.data, this.type, this.size, this.scale, this.range, this.left, this.right, this.weights,
            this.hoveredIndex, this.preview);
    }
}

export class ChartSeriesPath {
    constructor(seriesIndex, path, stroke = false, underlay = null, highlight = null) {
        this.seriesIndex = seriesIndex;
        this.path = path;
        this.stroke = stroke;
        this.underlay = underlay;
        this.highlight = highlight;
    }

    clone() { return new ChartSeriesPath(this.seriesIndex, this.path, this.stroke, this.underlay, this.highlight); }
}

export const ChartPathBuilder = Object.freeze({
    requirements: Object.freeze(['polyline', 'outline', 'underlay', 'rectangles', 'rectangle']),
});

const MAXIMUM_OUTLINED_SAMPLES = 128;

class BarKey {
    constructor(data, type, size, columns, range, left, weights) {
        this.data = data;
        this.type = type;
        this.size = size;
        this.columns = columns;
        this.range = range;
        this.left = left;
        this.weights = weights;
    }
    equals(o) {
        return o instanceof BarKey && this.data.equals(o.data) && this.type === o.type && this.size.equals(o.size) &&
            this.columns === o.columns && this.range.equals(o.range) && this.left.equals(o.left) && eq(this.weights, o.weights);
    }
}

export class ChartPlotLayout {
    constructor(Builder) {
        this.Builder = Builder;
        this.points = [];
        this.sampleIndices = [];
        this.columnRuns = [];
        this.bars = [];
        this.barPlot = null;
    }

    static get maximumOutlinedSamples() { return MAXIMUM_OUTLINED_SAMPLES; }

    makePaths(input) {
        const Builder = this.Builder;
        const size = input.size;
        const paths = [];
        if (input.type !== ChartType.bars && input.type !== ChartType.stackedBars) {
            this.barPlot = null;
        }
        const data = input.data;
        const leading = input.type.usesTrailingBuckets ? data.stepInterval : 0;
        const xStart = data.xMin - leading;
        const span = smax(1e-9, data.xMax - xStart);
        const lo = xStart + input.range.lowerBound * span;
        const hi = xStart + input.range.upperBound * span;
        const xScale = size.width / smax(1e-9, hi - lo);
        const window = ChartMath.visibleIndexWindow(data.x, input.range, 1, leading);
        const columns = smax(1, Math.trunc(Math.ceil(size.width * input.scale)));

        const mapX = (x) => (x - lo) * xScale;
        const mapY = (y, range) => size.height - (y - range.lowerBound) * (size.height / smax(1e-9, range.upperBound - range.lowerBound));

        switch (input.type) {
            case ChartType.line: case ChartType.area: case ChartType.step: {
                const step = input.type === ChartType.step;
                const stroke = input.preview || window.count > smin(columns, MAXIMUM_OUTLINED_SAMPLES);
                const sharedColumns = data.series.length > 1 && window.count > columns
                    && input.weights.filter(w => w > 0.005).length >= 2;
                if (sharedColumns) {
                    ChartMath.pixelColumnRuns(data.x, window, lo, hi, columns, this.columnRuns);
                }
                for (let index = 0; index < data.series.length; index++) {
                    const series = data.series[index];
                    if (!(input.weights[index] > 0.005)) continue;
                    const range = index === 1 ? input.right ?? input.left : input.left;
                    if (sharedColumns && this.columnRuns.length !== 0 && series.values.length >= window.upperBound) {
                        ChartMath.pixelColumnSamples$y$runs$into(series.values, this.columnRuns, this.sampleIndices);
                    } else {
                        ChartMath.pixelColumnSamples$x$y$window$lowerX$upperX$columns$into(data.x, series.values, window, lo, hi, columns, this.sampleIndices);
                    }
                    const points = this.points;
                    points.length = 0;
                    let previous = this.sampleIndices.length !== 0 ? data.x[this.sampleIndices[0]] - data.stepInterval : 0;
                    for (const sample of this.sampleIndices) {
                        const x = data.x[sample];
                        const y = mapY(series.values[sample], range);
                        if (step) points.push(new CGPoint(mapX(previous), y));
                        points.push(new CGPoint(mapX(x), y));
                        previous = x;
                    }
                    if (!(points.length > 1)) continue;
                    const first = points[0], last = points[points.length - 1];
                    const line = Builder.polyline(points.slice(), false);
                    const path = stroke ? line : Builder.outline(line, step);
                    let underlay = null;
                    if (input.type === ChartType.area && !input.preview) {
                        underlay = Builder.underlay(line, new CGPoint(last.x, size.height), new CGPoint(first.x, size.height));
                    }
                    paths.push(new ChartSeriesPath(index, path, stroke, underlay));
                }
                break;
            }

            case ChartType.stackedArea: case ChartType.percent: {
                const normalized = input.type === ChartType.percent;
                const { xs, bands } = ChartMath.decimateStacked(data.x, data.series, input.weights, window, columns, normalized);
                const range = normalized ? new ClosedRange(0.0, 100.0) : input.left;
                if (xs.length >= 2) {
                    for (let index = 0; index < bands.length; index++) {
                        if (!(input.weights[index] > 0.005)) continue;
                        const points = this.points;
                        points.length = 0;
                        for (let col = 0; col < xs.length; col++) {
                            points.push(new CGPoint(mapX(xs[col]), mapY(bands[index][col], range)));
                        }
                        for (let col = xs.length - 1; col >= 0; col--) {
                            points.push(new CGPoint(mapX(xs[col]), mapY(index > 0 ? bands[index - 1][col] : 0, range)));
                        }
                        const path = Builder.polyline(points.slice(), true);
                        paths.push(new ChartSeriesPath(index, path));
                    }
                }
                break;
            }

            case ChartType.bars: case ChartType.stackedBars:
                return this.makeBarPaths(input, window, columns, mapX, mapY);

            case ChartType.pie:
                break;
        }
        return paths;
    }

    makeBarPaths(input, window, columns, mapX, mapY) {
        const data = input.data;
        const key = new BarKey(data, input.type, input.size, columns, input.range, input.left, input.weights);
        let plot;
        if (!input.preview && this.barPlot !== null && this.barPlot.key.equals(key)) {
            plot = this.barPlot;
        } else {
            plot = this.buildBarPlot(input, key, window, mapX, mapY);
            if (!input.preview) this.barPlot = plot;
        }
        const paths = plot.paths.slice();
        const index = input.hoveredIndex;
        if (index === null || !(index >= 0 && index < data.x.length)) return paths;
        const position = ChartPlotLayout.barPosition(data.x[index], index, plot.positions);
        if (position === null) return paths;
        this.addBarRects(input, position.x, position.width, plot.active, mapX, mapY,
            (s) => smax(0, data.series[s].values[position.index]) * input.weights[s],
            (slot, _, rect) => {
                const path = paths[slot].clone();
                path.highlight = this.Builder.rectangle(rect);
                paths[slot] = path;
            });
        return paths;
    }

    buildBarPlot(input, key, window, mapX, mapY) {
        const data = input.data;
        const buckets = ChartMath.decimateBars(data.x, data.series, input.weights, window, key.columns, data.stepInterval);
        const active = [];
        for (let i = 0; i < data.series.length; i++) if (input.weights[i] > 0.005) active.push(i);
        const bars = this.bars;
        while (bars.length < data.series.length) bars.push([]);
        for (const index of active) bars[index].length = 0;
        for (const bucket of buckets) {
            this.addBarRects(input, bucket.x, bucket.width, active, mapX, mapY,
                (s) => bucket.values[s],
                (_, index, rect) => { bars[index].push(rect); });
        }
        const paths = active.map(index => new ChartSeriesPath(index, this.Builder.rectangles(bars[index].slice())));
        const positions = !input.preview || input.hoveredIndex !== null
            ? buckets.map(b => ({ index: b.index, x: b.x, width: b.width })) : [];
        return { key, paths, positions, active };
    }

    addBarRects(input, x, width, active, mapX, mapY, value, append) {
        const left = mapX(x - width);
        const barSpan = smax(1, mapX(x) - left);
        const gap = barSpan > 4 ? 1 : 0;
        const barWidth = smax(1, (barSpan - gap * (active.length + 1)) / smax(1, active.length));
        const stacked = input.type === ChartType.stackedBars;
        let sum = 0.0;
        active.forEach((index, slot) => {
            const v = value(index);
            if (!(v > 0)) return;
            let rect;
            if (stacked) {
                const bottom = mapY(sum, input.left);
                sum += v;
                const top = mapY(sum, input.left);
                rect = new CGRect(left, top, barSpan + (input.preview ? 0.3 : 0.35), smax(0.5, bottom - top));
            } else {
                const top = mapY(v, input.left);
                const bx = left + gap + slot * (barWidth + gap);
                rect = new CGRect(bx, top, barWidth, smax(0.5, input.size.height - top));
            }
            append(slot, index, rect);
        });
    }

    static barPosition(x, index, positions) {
        let lower = 0;
        let upper = positions.length;
        while (lower < upper) {
            const middle = lower + ((upper - lower) >> 1);
            if (positions[middle].x < x) lower = middle + 1;
            else upper = middle;
        }
        if (!(lower < positions.length)) return null;
        const position = positions[lower];
        return position.index === index || x > position.x - position.width ? position : null;
    }
}
