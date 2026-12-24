import { CGRect } from './geometry.js';
import { ChartLegendLayout } from './ChartLegendLayout.js';

export class ChartLegendChipInk {
    static white(a) { return { $: 'white', _0: a }; }
    static series(a) { return { $: 'series', _0: a }; }
    static equals(a, b) { return a.$ === b.$ && a._0 === b._0; }
}

export class ChartLegendChipSheen {
    static stops = Object.freeze([{ at: 0, alpha: 0.24 }, { at: 0.6, alpha: 0 }, { at: 1, alpha: 0 }]);

    constructor(frame, cornerRadius) {
        this.frame = frame;
        this.cornerRadius = cornerRadius;
    }
    clone() { return this; }
    equals(o) { return o instanceof ChartLegendChipSheen && this.frame.equals(o.frame) && this.cornerRadius === o.cornerRadius; }
}

const GLASS_BORDER_LIGHT_ALPHA = 0.38;
const GLASS_BORDER_DARK_ALPHA = 0.22;
const INACTIVE_GLASS_BORDER_ALPHA = 0.55;

export class ChartLegendChip {
    static Ink = ChartLegendChipInk;
    static Sheen = ChartLegendChipSheen;
    static get glassBorderLightAlpha() { return GLASS_BORDER_LIGHT_ALPHA; }
    static get glassBorderDarkAlpha() { return GLASS_BORDER_DARK_ALPHA; }
    static get inactiveGlassBorderAlpha() { return INACTIVE_GLASS_BORDER_ALPHA; }

    static shouldRender(seriesCount, width) { return seriesCount > 1 && width > 1; }

    static displayTitle(title, active) { return active ? '✓ ' + title : title; }

    static glassActiveBorderAlpha(isDark) { return isDark ? GLASS_BORDER_DARK_ALPHA : GLASS_BORDER_LIGHT_ALPHA; }

    static geometry(width, height, glass, active) {
        const frame = new CGRect(1, 1, Math.max(0, width - 2), Math.max(0, height - 2));
        return {
            cornerRadius: glass ? height * 0.5 : 6,
            borderWidth: glass || !active ? 1 : 0,
            showsSheen: glass && active,
            sheen: new ChartLegendChipSheen(frame, (height - 2) / 2),
        };
    }

    constructor(title, frame, isOn, glass, dark) {
        const geometry = ChartLegendChip.geometry(frame.width, frame.height, glass, isOn);
        this.title = ChartLegendChip.displayTitle(title, isOn);
        this.frame = frame;
        this.cornerRadius = geometry.cornerRadius;
        this.isFilled = isOn;
        this.borderWidth = geometry.borderWidth;
        if (glass) {
            this.border = isOn ? ChartLegendChipInk.white(ChartLegendChip.glassActiveBorderAlpha(dark)) : ChartLegendChipInk.series(INACTIVE_GLASS_BORDER_ALPHA);
        } else {
            this.border = ChartLegendChipInk.series(1);
        }
        this.text = isOn ? ChartLegendChipInk.white(1) : ChartLegendChipInk.series(1);
        this.sheen = geometry.showsSheen ? geometry.sheen : null;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartLegendChip && o.title === this.title && this.frame.equals(o.frame) && o.cornerRadius === this.cornerRadius
            && o.isFilled === this.isFilled && o.borderWidth === this.borderWidth && ChartLegendChipInk.equals(this.border, o.border)
            && ChartLegendChipInk.equals(this.text, o.text)
            && (this.sheen === null ? o.sheen === null : o.sheen !== null && this.sheen.equals(o.sheen));
    }

    static all(series, visible, width, glass, dark, measureTextWidth) {
        if (!ChartLegendChip.shouldRender(series.length, width)) return [];
        return ChartLegendLayout.arrange(series, width, s => s.name, measureTextWidth, (index, frame, title) =>
            new ChartLegendChip(title, frame, index < visible.length ? visible[index] : true, glass, dark)).items;
    }
}
