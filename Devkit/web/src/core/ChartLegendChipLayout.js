import { LoomRect } from '../geometry/LoomGeometry.js';
import { ChartLegendChip } from './ChartLegendChip.js';

export class ChartLegendChipLayoutChipStyle {
    constructor(cornerRadius, borderWidth, showsSheen, sheenFrame, sheenCornerRadius) {
        this.cornerRadius = cornerRadius;
        this.borderWidth = borderWidth;
        this.showsSheen = showsSheen;
        this.sheenFrame = sheenFrame;
        this.sheenCornerRadius = sheenCornerRadius;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartLegendChipLayoutChipStyle && o.cornerRadius === this.cornerRadius && o.borderWidth === this.borderWidth
            && o.showsSheen === this.showsSheen && this.sheenFrame.equals(o.sheenFrame) && o.sheenCornerRadius === this.sheenCornerRadius;
    }
}

const SHAKE_VALUES = Object.freeze([0, -5, 5, -3.5, 3.5, -1.5, 0]);

export class ChartLegendChipLayout {
    static ChipStyle = ChartLegendChipLayoutChipStyle;
    static get shakeValues() { return SHAKE_VALUES; }
    static get shakeDuration() { return 0.28; }
    static get shakeKey() { return 'chartLegendShake'; }
    static get fontSize() { return 14; }
    static get glassBorderLightAlpha() { return ChartLegendChip.glassBorderLightAlpha; }
    static get glassBorderDarkAlpha() { return ChartLegendChip.glassBorderDarkAlpha; }
    static get inactiveGlassBorderAlpha() { return ChartLegendChip.inactiveGlassBorderAlpha; }

    static shouldRender(seriesCount, width) { return ChartLegendChip.shouldRender(seriesCount, width); }

    static displayTitle(fittedTitle, active) { return ChartLegendChip.displayTitle(fittedTitle, active); }

    static glassActiveBorderAlpha(isDark) { return ChartLegendChip.glassActiveBorderAlpha(isDark); }

    static chipStyle(width, height, isGlass, active) {
        const style = ChartLegendChip.geometry(width, height, isGlass, active);
        const frame = style.sheen.frame;
        return new ChartLegendChipLayoutChipStyle(style.cornerRadius, style.borderWidth, style.showsSheen,
            LoomRect.init$x$y$width$height(frame.origin.x, frame.origin.y, frame.size.width, frame.size.height),
            style.sheen.cornerRadius);
    }

    static labelFrame(chipWidth, chipHeight, labelWidth, labelHeight) {
        const lx = Math.floor((chipWidth - labelWidth) * 0.5);
        const ly = Math.floor((chipHeight - labelHeight) * 0.5);
        return LoomRect.init$x$y$width$height(lx, ly, labelWidth, labelHeight);
    }
}
