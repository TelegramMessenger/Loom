import { K, Value } from './Value.js';
import { eq, idiv, sortBy } from './swift.js';
import { ColorRef } from './Style.js';
import { LazyEdit } from './LazyEdit.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const BLOCK_SIZE = 64;
const SERIES_LIMIT = 256;

export class ChartSeries {
    static get blockSize() { return BLOCK_SIZE; }

    constructor(id, name, color, darkColor, values) {
        this.id = id;
        this.name = name;
        this.color = color;
        this.darkColor = darkColor;
        this.values = values;
        if (values.length > 256) {
            const bs = BLOCK_SIZE;
            const count = idiv(values.length + bs - 1, bs);
            const mins = new Array(count).fill(Infinity);
            const maxs = new Array(count).fill(-Infinity);
            for (let b = 0; b < count; b++) {
                const lo = b * bs;
                const hi = Math.min(values.length, lo + bs);
                let mn = Infinity;
                let mx = -Infinity;
                for (let i = lo; i < hi; i++) {
                    const v = values[i];
                    if (v < mn) mn = v;
                    if (v > mx) mx = v;
                }
                mins[b] = mn;
                maxs[b] = mx;
            }
            this.blockMins = mins;
            this.blockMaxs = maxs;
        } else {
            this.blockMins = [];
            this.blockMaxs = [];
        }
    }

    clone() { return this; }

    equals(o) {
        return o instanceof ChartSeries && this.id === o.id && this.name === o.name && eq(this.color, o.color) &&
            eq(this.darkColor, o.darkColor) && eq(this.values, o.values) && eq(this.blockMins, o.blockMins) && eq(this.blockMaxs, o.blockMaxs);
    }

    minMax(window) {
        const values = this.values;
        const lo = smax(0, window.lowerBound);
        const hi = smin(values.length, window.upperBound);
        if (!(lo < hi)) return null;
        let mn = Infinity;
        let mx = -Infinity;
        const scan = (from, to) => {
            for (let i = from; i < to; i++) {
                const v = values[i];
                if (v < mn) mn = v;
                if (v > mx) mx = v;
            }
        };
        const bs = BLOCK_SIZE;
        if (this.blockMins.length !== 0 && hi - lo >= bs * 2) {
            const firstBlock = idiv(lo + bs - 1, bs);
            const lastBlock = idiv(hi, bs);
            scan(lo, firstBlock * bs);
            for (let b = firstBlock; b < lastBlock; b++) {
                if (this.blockMins[b] < mn) mn = this.blockMins[b];
                if (this.blockMaxs[b] > mx) mx = this.blockMaxs[b];
            }
            scan(lastBlock * bs, hi);
        } else {
            scan(lo, hi);
        }
        if (!(Number.isFinite(mn) && Number.isFinite(mx))) return null;
        return { min: mn, max: mx };
    }
}

function sampleValue(value) {
    const number = value.asDouble;
    if (number === null || !Number.isFinite(number)) return 0;
    return smax(-1e100, smin(1e100, number));
}

function alignedValues(raw, count, order) {
    if (order !== null) {
        if (raw.length >= count) return order.map(i => sampleValue(raw[i]));
        return order.map(i => (i < raw.length ? sampleValue(raw[i]) : 0));
    }
    const values = raw.slice(0, Math.max(0, count)).map(sampleValue);
    while (values.length < count) values.push(0);
    return values;
}

let emptyData = null;

export class ChartData {
    static get seriesLimit() { return SERIES_LIMIT; }

    constructor(x, series, isSyntheticX = false) {
        this.x = x;
        this.series = series;
        this.isSyntheticX = isSyntheticX;
        this.xMin = x.length > 0 ? x[0] : 0;
        this.xMax = x.length > 0 ? x[x.length - 1] : 0;
        if (x.length >= 2) {
            const first = x[0], last = x[x.length - 1];
            const d = x[1] - x[0];
            if (d > 0 && Number.isFinite(d)) {
                this.stepInterval = d;
            } else {
                const span = (last - first) / (x.length - 1);
                this.stepInterval = span > 0 && Number.isFinite(span) ? span : 1;
            }
        } else {
            this.stepInterval = 1;
        }
    }

    clone() { return this; }

    equals(o) {
        return o instanceof ChartData && eq(this.x, o.x) && eq(this.series, o.series) && this.xMin === o.xMin && this.xMax === o.xMax &&
            this.stepInterval === o.stepInterval && this.isSyntheticX === o.isSyntheticX;
    }

    get count() { return this.x.length; }
    get isEmpty() { return this.x.length === 0 || this.series.length === 0; }

    static get empty() { return (emptyData ??= new ChartData([], [], true)); }

    static parse$x$series$includeValues(xValue, seriesValue, includeValues = true) {
        return ChartData.parse$x$series$includeValues$reusing(xValue, seriesValue, includeValues, null);
    }

    static parse(xValue, seriesValue, includeValues = true) {
        return ChartData.parse$x$series$includeValues$reusing(xValue, seriesValue, includeValues, null);
    }

    static parse$x$series$includeValues$reusing(xValue, seriesValue, includeValues, previous) {
        const items = (seriesValue.asList ?? []).slice(0, SERIES_LIMIT);
        let xs = [];
        let order = null;
        let synthetic = !includeValues;
        if (includeValues) {
            if (xValue.k === K.list && xValue.v.length !== 0) {
                const rawX = xValue.v;
                xs = rawX.map(sampleValue);
                let unsorted = false;
                for (let i = 0; i + 1 < xs.length; i++) if (xs[i] > xs[i + 1]) { unsorted = true; break; }
                if (unsorted) {
                    const indices = xs.map((_, i) => i);
                    const sorted = sortBy(indices, (a, b) => xs[a] < xs[b]);
                    xs = sorted.map(i => xs[i]);
                    order = sorted;
                }
            } else {
                let largestSeries = 0;
                for (const item of items) {
                    const rec = item.asRecord;
                    if (rec === null) continue;
                    const values = rec.get('values')?.asList ?? null;
                    if (values === null) continue;
                    largestSeries = smax(largestSeries, values.length);
                }
                if (largestSeries > 0) {
                    synthetic = true;
                    xs = [];
                    for (let i = 0; i < largestSeries; i++) xs.push(i);
                }
            }
        }

        const parsedSeries = [];
        items.forEach((item, idx) => {
            const rec = item.asRecord;
            if (rec === null) return;
            if (previous !== null && previous.data.count === xs.length && idx < previous.data.series.length && idx < previous.items.length) {
                const old = previous.items[idx].asRecord;
                if (old !== null && rec.sameStorage(old)) {
                    parsedSeries.push(previous.data.series[idx]);
                    return;
                }
            }
            const id = rec.get('id')?.asString ?? `y${idx}`;
            const name = rec.get('name')?.asString ?? rec.get('title')?.asString ?? id;
            const colorValue = rec.get('color');
            const color = colorValue !== null ? ColorRef.init$_(colorValue) : null;
            const darkValue = rec.get('darkColor');
            const darkColor = darkValue !== null ? ColorRef.init$_(darkValue) : null;
            const values = includeValues ? alignedValues(rec.get('values')?.asList ?? [], xs.length, order) : [];
            parsedSeries.push(new ChartSeries(id, name, color, darkColor, values));
        });
        return new ChartData(xs, parsedSeries, synthetic);
    }
}

export class ChartDataCache {
    constructor(includeValues = true) {
        this.sourceX = Value.null;
        this.sourceSeries = Value.null;
        this.cached = null;
        this.includeValues = includeValues;
    }

    resolve$x$series(x, series) {
        return this.resolve$x$series$sharing(x, series, null);
    }

    resolve(x, series) {
        return this.resolve$x$series$sharing(x, series, null);
    }

    resolve$x$series$sharing(x, series, source) {
        if (this.cached !== null && this.matches(x, series)) {
            return this.cached;
        }
        let data;
        let items;
        if (source !== null && source.cached !== null && source.includeValues === this.includeValues && source.matches(x, series)) {
            data = source.cached;
        } else if (this.includeValues && this.cached !== null && ChartDataCache.sameInput(this.sourceX, x) &&
            (items = this.sourceSeries.asList) !== null && this.cached.series.length === smin(items.length, SERIES_LIMIT)) {
            data = ChartData.parse$x$series$includeValues$reusing(x, series, true, { items, data: this.cached });
        } else {
            data = ChartData.parse$x$series$includeValues$reusing(x, series, this.includeValues, null);
        }
        this.cached = data;
        this.sourceX = x;
        this.sourceSeries = series;
        return data;
    }

    matches(x, series) {
        return ChartDataCache.sameInput(this.sourceX, x) && ChartDataCache.sameInput(this.sourceSeries, series);
    }

    static sameInput(previous, current) {
        if (previous.k === K.list && current.k === K.list) return LazyEdit.sameListStorage(previous.v, current.v);
        if (previous.k === K.list || current.k === K.list) return false;
        return true;
    }

    clear() {
        this.sourceX = Value.null;
        this.sourceSeries = Value.null;
        this.cached = null;
    }
}
