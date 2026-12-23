import { ClosedRange, rounded } from './swift.js';

export class ChartAccessibilityPeriod {
    constructor(caseName) { this.caseName = caseName; Object.freeze(this); }
    static shorter = new ChartAccessibilityPeriod('shorter');
    static longer = new ChartAccessibilityPeriod('longer');
    static whole = new ChartAccessibilityPeriod('whole');
    static allCases = Object.freeze([ChartAccessibilityPeriod.shorter, ChartAccessibilityPeriod.longer, ChartAccessibilityPeriod.whole]);
    toString() { return this.caseName; }

    get name() {
        switch (this) {
            case ChartAccessibilityPeriod.shorter: return 'Shorter Period';
            case ChartAccessibilityPeriod.longer: return 'Longer Period';
            default: return 'Reset Range';
        }
    }

    range(range, minRange) {
        let span;
        switch (this) {
            case ChartAccessibilityPeriod.shorter: span = Math.max(minRange, (range.upperBound - range.lowerBound) * 0.7); break;
            case ChartAccessibilityPeriod.longer: span = Math.min(1, (range.upperBound - range.lowerBound) / 0.7); break;
            default: return new ClosedRange(0, 1);
        }
        const middle = (range.lowerBound + range.upperBound) * 0.5;
        const lower = Math.max(0, Math.min(1 - span, middle - span * 0.5));
        return new ClosedRange(lower, lower + span);
    }
}

export class ChartAccessibility {
    static Period = ChartAccessibilityPeriod;

    constructor(label, value) {
        this.label = label;
        this.value = value;
    }

    clone() { return this; }
    equals(o) { return o instanceof ChartAccessibility && o.label === this.label && o.value === this.value; }

    static init$options$type$seriesCount(options, type, seriesCount) {
        const label = options.title.length === 0 ? 'Chart' : options.title;
        let value;
        if (options.error.length !== 0) value = options.error;
        else if (options.loading) value = 'Loading';
        else if (seriesCount != null) value = `${type.rawValue}, ${seriesCount} series`;
        else value = type.rawValue;
        return new ChartAccessibility(label, value);
    }

    static init$range(range) {
        const lower = rounded(range.lowerBound * 100);
        const upper = rounded(range.upperBound * 100);
        return new ChartAccessibility('Chart range', `${lower}%–${upper}%`);
    }

    static init$names(names) {
        return new ChartAccessibility('Chart series', names.join(', '));
    }

    static init$series$visible(series, visible) {
        const names = [];
        const n = Math.min(series.length, visible.length);
        for (let i = 0; i < n; i++) if (visible[i]) names.push(series[i].name);
        return ChartAccessibility.init$names(names);
    }
}
