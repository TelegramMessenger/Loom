export class ChartTint {
    constructor(rgb, alpha = 1) {
        this.rgb = rgb >>> 0;
        this.alpha = alpha;
    }
    clone() { return this; }
    equals(o) { return o instanceof ChartTint && o.rgb === this.rgb && o.alpha === this.alpha; }
}

const SERIES = Object.freeze([0x3497ED, 0xF34C44, 0x4BD964, 0xFAC737, 0xAF52DE, 0xFF9500, 0x30B0C7, 0xFF2D55]);

const FIELDS = ['gridLine', 'baseLine', 'barGridLine', 'tooltipBorder', 'tooltipOpacity', 'tooltipShadow', 'previewFrame',
    'previewHandle', 'zoomOutBackground', 'zoomOutBorder', 'skeletonBase', 'skeletonShine'];

export class ChartColors {
    constructor(dark) {
        const pick = (light, night) => (dark ? night : light);
        this.gridLine = pick(new ChartTint(0x182D3B, 0.10), new ChartTint(0x8596AB, 0.20));
        this.baseLine = pick(new ChartTint(0x182D3B, 0.35), new ChartTint(0xBACCE1, 0.45));
        this.barGridLine = pick(new ChartTint(0x252529, 0.20), new ChartTint(0xBACCE1, 0.45));
        this.tooltipBorder = pick(new ChartTint(0x000000, 0.08), new ChartTint(0xFFFFFF, 0.14));
        this.tooltipOpacity = dark ? 0.94 : 0.96;
        this.tooltipShadow = pick(new ChartTint(0x000000, 0.14), new ChartTint(0x000000, 0.35));
        this.previewFrame = pick(new ChartTint(0xCAD4DE), new ChartTint(0x354659));
        this.previewHandle = pick(new ChartTint(0xFFFFFF, 0.94), new ChartTint(0x000000, 0.34));
        this.zoomOutBackground = pick(new ChartTint(0x000000, 0.06), new ChartTint(0xFFFFFF, 0.12));
        this.zoomOutBorder = pick(new ChartTint(0x000000, 0.08), new ChartTint(0xFFFFFF, 0.16));
        this.skeletonBase = pick(new ChartTint(0x000000, 0.06), new ChartTint(0xFFFFFF, 0.07));
        this.skeletonShine = pick(new ChartTint(0x000000, 0.12), new ChartTint(0xFFFFFF, 0.16));
    }

    clone() { return this; }
    equals(o) {
        if (!(o instanceof ChartColors)) return false;
        for (const f of FIELDS) {
            const a = this[f], b = o[f];
            if (typeof a === 'number' ? a !== b : !a.equals(b)) return false;
        }
        return true;
    }

    static fallbackSeries(index) {
        return new ChartTint(SERIES[index % SERIES.length]);
    }

    static ink(series, index, dark, resolve, tint) {
        if (dark && series.darkColor != null) {
            const ink = resolve(series.darkColor);
            if (ink != null) return ink;
        }
        const ink = series.color != null ? resolve(series.color) : null;
        return ink ?? tint(ChartColors.fallbackSeries(index));
    }
}
