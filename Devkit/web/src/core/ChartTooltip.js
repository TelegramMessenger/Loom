import { CGPoint, CGSize } from './geometry.js';
import { rounded } from './swift.js';
import { ChartType, ChartXFormat } from './ChartTypes.js';
import { ChartMath } from './ChartMath.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function maxOf(values) {
    if (values.length === 0) return null;
    let best = values[0];
    for (let i = 1; i < values.length; i++) if (best < values[i]) best = values[i];
    return best;
}

const Tone = Object.freeze({
    series: (index) => ({ $: 'series', _0: index }),
    text: Object.freeze({ $: 'text' }),
    equals: (a, b) => a.$ === b.$ && (a.$ !== 'series' || a._0 === b._0),
});

class Row {
    constructor(share = '', label, value, tone, currency = '') {
        this.share = share;
        this.label = label;
        this.value = value;
        this.tone = tone;
        this.currency = currency;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof Row && this.share === o.share && this.label === o.label && this.value === o.value &&
            Tone.equals(this.tone, o.tone) && this.currency === o.currency;
    }
}

export class ChartTooltip {
    static Tone = Tone;
    static Row = Row;

    constructor(title, rows, showsArrow, showsShares) {
        this.title = title;
        this.rows = rows;
        this.showsArrow = showsArrow;
        this.showsShares = showsShares;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartTooltip && this.title === o.title && this.rows.length === o.rows.length &&
            this.rows.every((r, i) => r.equals(o.rows[i])) && this.showsArrow === o.showsArrow && this.showsShares === o.showsShares;
    }

    static init$data$type$options$visible$zoomed$index(data, type, options, visible, zoomed, index) {
        if (!(index >= 0 && index < data.x.length)) return null;
        const rows = ChartTooltip.rows(data, type, options, visible, index);
        if (rows.length === 0) return null;
        const format = type === ChartType.step && !options.dualAxis
            ? ChartMath.resolvedXFormat(options.xFormat, data.x, data.stepInterval)
            : options.xFormat;
        const title = format === ChartXFormat.timeOfDay
            ? ChartMath.formatXLabel(data.x[index], format)
            : ChartMath.formatDetailDate(data.x[index], zoomed);
        const showsArrow = !zoomed && (options.zoomable || (type === ChartType.percent && options.zoomToPie));
        const showsShares = type === ChartType.percent;
        return new ChartTooltip(title, rows, showsArrow, showsShares);
    }

    static init$data$options$zoomed$pieSeries$sum(data, options, zoomed, index, sum) {
        if (!(index >= 0 && index < data.series.length)) return null;
        const rows = [new Row('', data.series[index].name, ChartMath.formatCurrencyDetail(sum, options.currency),
            Tone.series(index), options.currency)];
        return new ChartTooltip('', rows, !zoomed && options.zoomable, false);
    }

    static rows(data, type, options, visible, index) {
        const strings = options.strings;
        const sample = (series) => (index < series.values.length ? series.values[index] : 0);
        if (options.currency.length !== 0 && data.series.length !== 0) {
            const first = data.series[0];
            const amount = sample(first);
            const rows = [new Row('', options.currency === 'TON' ? strings.revenueTon : strings.revenueXtr,
                ChartMath.formatCurrencyDetail(amount, options.currency), Tone.series(0), options.currency)];
            if (options.rate > 0) {
                rows.push(new Row('', strings.revenueUsd, ChartMath.formatUsd(amount, options.currency, options.rate), Tone.text));
            }
            return rows;
        }
        const shown = [];
        for (let i = 0; i < data.series.length; i++) if (i < visible.length && visible[i]) shown.push(i);
        const samples = shown.map(series => {
            const value = sample(data.series[series]);
            return { series, value, positive: Number.isFinite(value) && value > 0 ? value : 0 };
        });
        const sum = samples.reduce((acc, s) => acc + s.positive, 0.0);
        let peak;
        let percentTotal;
        if (type === ChartType.percent && !Number.isFinite(sum)) {
            peak = samples.reduce((acc, s) => smax(acc, s.positive), 0.0);
            percentTotal = samples.reduce((acc, s) => acc + s.positive / peak, 0.0);
        } else {
            peak = 1;
            percentTotal = sum;
        }
        const rows = samples.map(({ series, value, positive }) => {
            const share = type === ChartType.percent && percentTotal > 0
                ? `${rounded(positive / peak / percentTotal * 100) + 0}%` : '';
            return new Row(share, data.series[series].name, ChartMath.formatDetailNumber(value), Tone.series(series));
        });
        if (type === ChartType.stackedBars && shown.length > 1) {
            rows.push(new Row('', strings.total, ChartMath.formatDetailNumber(sum), Tone.text));
        }
        return rows;
    }
}

const ROW_HEIGHT = 18;
const BASELINE = 13;
const CURRENCY_ADVANCE = 11;
const COLUMN_GAP = 8;

export class ChartTooltipLayout {
    static get rowHeight() { return ROW_HEIGHT; }
    static get baseline() { return BASELINE; }
    static get currencyAdvance() { return CURRENCY_ADVANCE; }

    constructor(tooltip, glass, titleWidth, labelWidths, valueWidths) {
        const side = glass ? 16 : 12;
        const top = glass ? 10 : 8;
        const shareColumn = tooltip.showsShares ? 45 : 0;
        const header = tooltip.title.length === 0 && !tooltip.showsArrow ? 0 : ROW_HEIGHT;
        const pairs = smin(tooltip.rows.length, valueWidths.length);
        const valueColumns = [];
        for (let i = 0; i < pairs; i++) valueColumns.push(valueWidths[i] + (tooltip.rows[i].currency.length === 0 ? 0 : CURRENCY_ADVANCE));
        const valueColumn = maxOf(valueColumns) ?? 0;
        const labelColumn = (maxOf(labelWidths) ?? 0) + COLUMN_GAP;
        const width = Math.ceil(2 * side + shareColumn + smax(smax(60, labelColumn), titleWidth) + valueColumn);
        this.size = new CGSize(width, top * 2 + header + tooltip.rows.length * ROW_HEIGHT);
        this.cornerRadius = glass ? 14 : 5;
        this.titleX = side;
        this.titleY = top;
        this.arrowX = width - side - 4;
        this.labelX = side + shareColumn;
        this.shareTrailing = side + 31;
        this.valueTrailing = width - side;
        this.firstRowY = top + header;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartTooltipLayout && this.size.equals(o.size) && this.cornerRadius === o.cornerRadius &&
            this.titleX === o.titleX && this.titleY === o.titleY && this.arrowX === o.arrowX && this.labelX === o.labelX &&
            this.shareTrailing === o.shareTrailing && this.valueTrailing === o.valueTrailing && this.firstRowY === o.firstRowY;
    }

    rowY(index) { return this.firstRowY + index * ROW_HEIGHT; }

    static originX(anchor, width, containerWidth) {
        const margin = 8;
        return smax(0, anchor < width + margin ? smin(anchor + margin, containerWidth - width) : anchor - width - margin);
    }
}

const Ink = Object.freeze({
    text: Object.freeze({ $: 'text' }),
    softText: Object.freeze({ $: 'softText' }),
    secondary: Object.freeze({ $: 'secondary' }),
    series: (index) => ({ $: 'series', _0: index }),
    equals: (a, b) => a.$ === b.$ && (a.$ !== 'series' || a._0 === b._0),
});

const Mark = Object.freeze({
    text: (string, bold, ink, baseline) => ({ $: 'text', _0: string, bold, ink, baseline }),
    currency: (string, ink, origin) => ({ $: 'currency', _0: string, ink, origin }),
    equals: (a, b) => {
        if (a.$ !== b.$ || a._0 !== b._0 || !Ink.equals(a.ink, b.ink)) return false;
        return a.$ === 'text' ? a.bold === b.bold && a.baseline.equals(b.baseline) : a.origin.equals(b.origin);
    },
});

export class ChartTooltipDrawing {
    static Ink = Ink;
    static Mark = Mark;

    constructor(tooltip, glass, textWidth) {
        const valueWidths = tooltip.rows.map(r => textWidth(r.value, true));
        const layout = new ChartTooltipLayout(tooltip, glass, textWidth(tooltip.title, true),
            tooltip.rows.map(r => textWidth(r.label, false)), valueWidths);
        const rowInk = glass ? Ink.softText : Ink.secondary;
        const titleBaseline = layout.titleY + BASELINE;
        const marks = [];
        if (tooltip.title.length !== 0) {
            marks.push(Mark.text(tooltip.title, true, glass ? Ink.text : Ink.secondary, new CGPoint(layout.titleX, titleBaseline)));
        }
        if (tooltip.showsArrow) {
            marks.push(Mark.text('›', true, Ink.secondary, new CGPoint(layout.arrowX, titleBaseline)));
        }
        tooltip.rows.forEach((row, index) => {
            const top = layout.rowY(index);
            const baseline = top + BASELINE;
            let valueInk;
            switch (row.tone.$) {
                case 'series': valueInk = Ink.series(row.tone._0); break;
                case 'text': valueInk = Ink.text; break;
            }
            if (row.share.length !== 0) {
                marks.push(Mark.text(row.share, true, rowInk, new CGPoint(layout.shareTrailing - textWidth(row.share, true), baseline)));
            }
            marks.push(Mark.text(row.label, false, rowInk, new CGPoint(layout.labelX, baseline)));
            const valueX = layout.valueTrailing - valueWidths[index];
            if (row.currency.length !== 0) {
                marks.push(Mark.currency(row.currency, valueInk, new CGPoint(valueX - CURRENCY_ADVANCE, top + 4)));
            }
            marks.push(Mark.text(row.value, true, valueInk, new CGPoint(valueX, baseline)));
        });
        this.layout = layout;
        this.marks = marks;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartTooltipDrawing && this.layout.equals(o.layout) && this.marks.length === o.marks.length &&
            this.marks.every((m, i) => Mark.equals(m, o.marks[i]));
    }
}
