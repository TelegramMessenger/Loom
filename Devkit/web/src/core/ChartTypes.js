import { K } from './Value.js';
import { ClosedRange, eq } from './swift.js';
import { ChartData } from './ChartData.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class ChartType {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static line = new ChartType('line', 'line');
    static area = new ChartType('area', 'area');
    static stackedArea = new ChartType('stackedArea', 'stackedArea');
    static bars = new ChartType('bars', 'bars');
    static stackedBars = new ChartType('stackedBars', 'stackedBars');
    static percent = new ChartType('percent', 'percent');
    static step = new ChartType('step', 'step');
    static pie = new ChartType('pie', 'pie');
    static allCases = Object.freeze([ChartType.line, ChartType.area, ChartType.stackedArea, ChartType.bars, ChartType.stackedBars, ChartType.percent, ChartType.step, ChartType.pie]);
    static fromRaw(raw) { return ChartType.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }

    static parse(raw) {
        switch (raw) {
            case 'line': case 'lines': case 'twoAxis': case 'two_axis': return ChartType.line;
            case 'area': case 'filled': case 'lineArea': return ChartType.area;
            case 'stackedArea': case 'stacked_area': return ChartType.stackedArea;
            case 'bars': case 'groupedBars': case 'grouped_bars': return ChartType.bars;
            case 'stackedBars': case 'stacked_bars': case 'bar': return ChartType.stackedBars;
            case 'percent': case 'percentArea': case 'percent_area': return ChartType.percent;
            case 'step': case 'stepBars': case 'step_bars': case 'hourlyStep': case 'twoAxisStep': return ChartType.step;
            case 'pie': return ChartType.pie;
            default: return ChartType.line;
        }
    }

    get startsAtZero() {
        switch (this) {
            case ChartType.bars: case ChartType.stackedBars: case ChartType.stackedArea: case ChartType.percent: return true;
            default: return false;
        }
    }

    get usesTrailingBuckets() {
        return this === ChartType.bars || this === ChartType.stackedBars || this === ChartType.step;
    }
}

export class ChartXFormat {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static auto = new ChartXFormat('auto', 'auto');
    static day = new ChartXFormat('day', 'day');
    static hour = new ChartXFormat('hour', 'hour');
    static minutes5 = new ChartXFormat('minutes5', 'minutes5');
    static timeOfDay = new ChartXFormat('timeOfDay', 'timeOfDay');
    static allCases = Object.freeze([ChartXFormat.auto, ChartXFormat.day, ChartXFormat.hour, ChartXFormat.minutes5, ChartXFormat.timeOfDay]);
    static fromRaw(raw) { return ChartXFormat.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }

    static parse(raw) {
        switch (raw) {
            case 'day': case 'daily': case 'date': return ChartXFormat.day;
            case 'hour': case 'hourly': return ChartXFormat.hour;
            case 'minutes5': case 'min5': case '5min': return ChartXFormat.minutes5;
            case 'timeOfDay': case 'hourOfDay': case 'hours': return ChartXFormat.timeOfDay;
            default: return ChartXFormat.auto;
        }
    }
}

export class ChartVisualStyle {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static glass = new ChartVisualStyle('glass', 'glass');
    static classic = new ChartVisualStyle('classic', 'classic');
    static glassFill = new ChartVisualStyle('glassFill', 'glassFill');
    static allCases = Object.freeze([ChartVisualStyle.glass, ChartVisualStyle.classic, ChartVisualStyle.glassFill]);
    static fromRaw(raw) { return ChartVisualStyle.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }

    static parse(raw) {
        switch (raw) {
            case 'classic': return ChartVisualStyle.classic;
            case 'glassFill': case 'glass_fill': return ChartVisualStyle.glassFill;
            default: return ChartVisualStyle.glass;
        }
    }

    get isGlass() { return this !== ChartVisualStyle.classic; }
}

export class LoomChartStrings {
    constructor(zoomOut = 'Zoom Out', total = 'Total', all = 'All', revenueTon = 'Revenue (TON)', revenueXtr = 'Revenue') {
        this.zoomOut = zoomOut;
        this.total = total;
        this.all = all;
        this.revenueTon = revenueTon;
        this.revenueXtr = revenueXtr;
        this.revenueUsd = 'Revenue in USD';
    }

    clone() {
        const s = new LoomChartStrings(this.zoomOut, this.total, this.all, this.revenueTon, this.revenueXtr);
        s.revenueUsd = this.revenueUsd;
        return s;
    }

    equals(o) {
        return o instanceof LoomChartStrings && this.zoomOut === o.zoomOut && this.total === o.total && this.all === o.all &&
            this.revenueTon === o.revenueTon && this.revenueXtr === o.revenueXtr && this.revenueUsd === o.revenueUsd;
    }

    static parse(v) {
        if (v.k !== K.record) return new LoomChartStrings();
        const r = v.v;
        const out = new LoomChartStrings();
        const pick = key => { const s = r.get(key)?.asString ?? null; return s !== null && s.length !== 0 ? s : null; };
        let s;
        if ((s = pick('zoomOut')) !== null) out.zoomOut = s;
        if ((s = pick('total')) !== null) out.total = s;
        if ((s = pick('all')) !== null) out.all = s;
        if ((s = pick('revenueTon')) !== null) out.revenueTon = s;
        if ((s = pick('revenueXtr')) !== null) out.revenueXtr = s;
        if ((s = pick('revenueUsd')) !== null) out.revenueUsd = s;
        return out;
    }
}

export class ChartOptions {
    constructor() {
        this.dualAxis = false;
        this.xFormat = ChartXFormat.auto;
        this.currency = '';
        this.rate = 0;
        this.zoomable = false;
        this.zoomed = false;
        this.zoomToPie = false;
        this.header = true;
        this.title = '';
        this.style = ChartVisualStyle.glass;
        this.animated = true;
        this.loading = false;
        this.skeletonSeries = 0;
        this.error = '';
        this.minRange = 0.05;
        this.paged = false;
        this.strings = new LoomChartStrings();
    }

    clone() {
        const o = Object.create(ChartOptions.prototype);
        Object.assign(o, this);
        o.strings = this.strings.clone();
        return o;
    }

    equals(o) {
        if (!(o instanceof ChartOptions)) return false;
        for (const key of Object.keys(this)) {
            if (key === 'strings') continue;
            if (this[key] !== o[key]) return false;
        }
        return this.strings.equals(o.strings);
    }

    static parse(v) {
        if (v.k !== K.record) return new ChartOptions();
        const r = v.v;
        const base = r.get('_base');
        const out = base !== null ? ChartOptions.parse(base) : new ChartOptions();
        let x;
        if ((x = r.get('dualAxis')) !== null) out.dualAxis = x.isTruthy;
        if ((x = r.get('xFormat')?.asString ?? null) !== null) out.xFormat = ChartXFormat.parse(x);
        if ((x = r.get('currency')?.asString ?? null) !== null) out.currency = x;
        if ((x = r.get('rate')?.asDouble ?? null) !== null && Number.isFinite(x)) out.rate = x;
        if ((x = r.get('zoomable')) !== null) out.zoomable = x.isTruthy;
        if ((x = r.get('zoomed')) !== null) out.zoomed = x.isTruthy;
        if ((x = r.get('zoomToPie')) !== null) out.zoomToPie = x.isTruthy;
        if ((x = r.get('header')) !== null) out.header = x.isTruthy;
        if ((x = r.get('title')?.asString ?? null) !== null) out.title = x;
        if ((x = r.get('style')?.asString ?? null) !== null) out.style = ChartVisualStyle.parse(x);
        if ((x = r.get('animated')) !== null) out.animated = x.isTruthy;
        if ((x = r.get('loading')) !== null) out.loading = x.isTruthy;
        if ((x = r.get('skeletonSeries')?.asInt ?? null) !== null) out.skeletonSeries = smax(0, smin(ChartData.seriesLimit, x));
        if ((x = r.get('error')?.asString ?? null) !== null) out.error = x;
        if ((x = r.get('minRange')?.asDouble ?? null) !== null && Number.isFinite(x)) out.minRange = smax(0.005, smin(1, x));
        if ((x = r.get('paged')) !== null) out.paged = x.isTruthy;
        if ((x = r.get('strings')) !== null && x.k === K.record) out.strings = LoomChartStrings.parse(x);
        return out;
    }
}

export class ChartRange {
    static parse(v, minRange = 0.005) {
        let lo = 0;
        let hi = 1;
        if (v.k === K.list && v.v.length >= 2) {
            const items = v.v;
            lo = items[0].asDouble ?? 0;
            hi = items[1].asDouble ?? 1;
        } else if (v.k === K.record) {
            const r = v.v;
            lo = (r.get('lower') ?? r.get('min') ?? r.get('start'))?.asDouble ?? 0;
            hi = (r.get('upper') ?? r.get('max') ?? r.get('end'))?.asDouble ?? 1;
        } else {
            return new ClosedRange(0.0, 1.0);
        }
        if (!Number.isFinite(lo)) lo = 0;
        if (!Number.isFinite(hi)) hi = 1;
        lo = smax(0, smin(1, lo));
        hi = smax(0, smin(1, hi));
        if (hi < lo) [lo, hi] = [hi, lo];
        const minSpan = smax(0.001, smin(1, minRange));
        if (hi - lo < minSpan) {
            if (lo + minSpan <= 1) {
                hi = lo + minSpan;
            } else {
                lo = smax(0, 1 - minSpan);
                hi = 1;
            }
        }
        return new ClosedRange(lo, hi);
    }
}

export class ChartRangeSelection {
    constructor() {
        this.external = new ClosedRange(0.0, 1.0);
        this.interaction = null;
        this.savedOverview = null;
        this.wasZoomed = false;
    }

    clone() {
        const c = new ChartRangeSelection();
        c.external = this.external;
        c.interaction = this.interaction;
        c.savedOverview = this.savedOverview;
        c.wasZoomed = this.wasZoomed;
        return c;
    }

    equals(o) {
        const same = (a, b) => (a === null ? b === null : b !== null && a.equals(b));
        return o instanceof ChartRangeSelection && this.external.equals(o.external) && same(this.interaction, o.interaction)
            && same(this.savedOverview, o.savedOverview) && this.wasZoomed === o.wasZoomed;
    }

    get range() { return this.interaction ?? this.external; }

    configure(range, zoomed, changedData) {
        if (zoomed !== this.wasZoomed) {
            if (zoomed) {
                this.savedOverview = this.interaction;
                this.interaction = null;
            } else {
                this.interaction = this.savedOverview;
                this.savedOverview = null;
            }
        } else if (changedData || !range.equals(this.external)) {
            this.interaction = null;
        }
        this.wasZoomed = zoomed;
        this.external = range;
    }

    select(range) {
        this.interaction = range;
    }
}

function allTrue(n) { return new Array(n).fill(true); }

export class ChartVisibility {
    static parse(v, series) {
        if (series.length === 0) return [];
        switch (v.k) {
            case K.null:
                return allTrue(series.length);
            case K.list: {
                const items = v.v;
                if (items.length === 0) return allTrue(series.length);
                if (items[0].k === K.bool) {
                    return series.map((_, i) => (i < items.length ? items[i].isTruthy : true));
                }
                const ids = new Set();
                for (const item of items) {
                    const s = item.asString;
                    if (s !== null) ids.add(s);
                }
                if (ids.size === 0) return allTrue(series.length);
                const mask = series.map(s => ids.has(s.id));
                return mask.includes(true) ? mask : allTrue(series.length);
            }
            case K.record: {
                const rec = v.v;
                const mask = series.map(s => rec.get(s.id)?.isTruthy ?? true);
                return mask.includes(true) ? mask : allTrue(series.length);
            }
            default:
                return allTrue(series.length);
        }
    }

    static visibleIds(series, mask) {
        const ids = [];
        series.forEach((s, i) => {
            if (i < mask.length && mask[i]) ids.push(s.id);
        });
        return ids;
    }
}

export class ChartPoint {
    constructor(x, y) { this.x = x; this.y = y; }
    clone() { return new ChartPoint(this.x, this.y); }
    equals(o) { return o instanceof ChartPoint && this.x === o.x && this.y === o.y; }
}

export class ChartBarBucket {
    constructor(x, width, index, values) { this.x = x; this.width = width; this.index = index; this.values = values; }
    clone() { return new ChartBarBucket(this.x, this.width, this.index, this.values.slice()); }
    equals(o) { return o instanceof ChartBarBucket && this.x === o.x && this.width === o.width && this.index === o.index && eq(this.values, o.values); }
}

export class ChartVerticalScale {
    constructor(start = 0.0, step = 1.0, count = 0, intervals = 1, fractionDigits = 2) {
        this.start = start;
        this.step = step;
        this.count = count;
        this.intervals = intervals;
        this.fractionDigits = fractionDigits;
    }
    clone() { return new ChartVerticalScale(this.start, this.step, this.count, this.intervals, this.fractionDigits); }
    equals(o) {
        return o instanceof ChartVerticalScale && this.start === o.start && this.step === o.step && this.count === o.count &&
            this.intervals === o.intervals && this.fractionDigits === o.fractionDigits;
    }
    get range() { return new ClosedRange(this.start, this.start + this.step * this.intervals); }
}

export class ChartYTick {
    constructor(value, normalizedY, label) { this.value = value; this.normalizedY = normalizedY; this.label = label; }
    clone() { return new ChartYTick(this.value, this.normalizedY, this.label); }
    equals(o) { return o instanceof ChartYTick && this.value === o.value && this.normalizedY === o.normalizedY && this.label === o.label; }
}

export class ChartXTick {
    constructor(x, index, label) { this.x = x; this.index = index; this.label = label; }
    clone() { return new ChartXTick(this.x, this.index, this.label); }
    equals(o) { return o instanceof ChartXTick && this.x === o.x && this.index === o.index && this.label === o.label; }
}

export class ChartHitResult {
    constructor(index, x, normalizedX, pieSeriesIndex = null) {
        this.index = index;
        this.x = x;
        this.normalizedX = normalizedX;
        this.pieSeriesIndex = pieSeriesIndex;
    }
    clone() { return new ChartHitResult(this.index, this.x, this.normalizedX, this.pieSeriesIndex); }
    equals(o) {
        return o instanceof ChartHitResult && this.index === o.index && this.x === o.x && this.normalizedX === o.normalizedX &&
            this.pieSeriesIndex === o.pieSeriesIndex;
    }
}

export class ChartPieSlice {
    constructor(seriesIndex, sum, fraction, startAngle, endAngle, percentText) {
        this.seriesIndex = seriesIndex;
        this.sum = sum;
        this.fraction = fraction;
        this.startAngle = startAngle;
        this.endAngle = endAngle;
        this.percentText = percentText;
    }
    clone() { return new ChartPieSlice(this.seriesIndex, this.sum, this.fraction, this.startAngle, this.endAngle, this.percentText); }
    equals(o) {
        return o instanceof ChartPieSlice && this.seriesIndex === o.seriesIndex && this.sum === o.sum && this.fraction === o.fraction &&
            this.startAngle === o.startAngle && this.endAngle === o.endAngle && this.percentText === o.percentText;
    }
}
