export class ChartPreviewChromeHandleAppearance {
    constructor(cornerRadius, borderWidth, borderAlpha, shadowOpacity, usesLightBorder) {
        this.cornerRadius = cornerRadius;
        this.borderWidth = borderWidth;
        this.borderAlpha = borderAlpha;
        this.shadowOpacity = Math.fround(shadowOpacity);
        this.usesLightBorder = usesLightBorder;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartPreviewChromeHandleAppearance && o.cornerRadius === this.cornerRadius && o.borderWidth === this.borderWidth
            && o.borderAlpha === this.borderAlpha && o.shadowOpacity === this.shadowOpacity && o.usesLightBorder === this.usesLightBorder;
    }
}

export class ChartPreviewChrome {
    static HandleAppearance = ChartPreviewChromeHandleAppearance;
    static get glassTintAlpha() { return 0.64; }
    static get shadowOffsetY() { return -0.5; }
    static get shadowRadius() { return 1.5; }

    static handleAppearance(isGlass, isDark) {
        return new ChartPreviewChromeHandleAppearance(
            isGlass ? 4 : 1,
            isGlass ? 0.5 : 0,
            isDark ? 0.2 : 0.1,
            isGlass ? (isDark ? 0.35 : 0.18) : 0,
            isDark);
    }

    static handleBitmapSize(handleSize, padding, scale) {
        const width = Math.trunc(Math.ceil((handleSize.width + 2 * padding) * scale));
        const height = Math.trunc(Math.ceil((handleSize.height + 2 * padding) * scale));
        return { pixelWidth: width, pixelHeight: height, logicalWidth: width / scale, logicalHeight: height / scale };
    }

    static shouldRenderMiniPlot(isDataEmpty, width, height) {
        return !isDataEmpty && width > 1 && height > 1;
    }
}
