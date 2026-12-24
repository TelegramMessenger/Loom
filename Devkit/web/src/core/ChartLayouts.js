import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { ChartType } from './ChartTypes.js';
import { ChartLegendLayout } from './ChartLegendLayout.js';
import { ChartMath } from './ChartMath.js';

const PREVIEW_SIDE_INSET = 16;
const PREVIEW_VERTICAL_INSET = 1;
const HANDLE_PADDING = 5;

export class ChartPreviewLayoutSelectionChrome {
    constructor(leftTintFrame, rightTintFrame, frameRect, handleSize, leftHandleFrame, rightHandleFrame) {
        this.leftTintFrame = leftTintFrame;
        this.rightTintFrame = rightTintFrame;
        this.frameRect = frameRect;
        this.handleSize = handleSize;
        this.leftHandleFrame = leftHandleFrame;
        this.rightHandleFrame = rightHandleFrame;
    }
}

export class ChartPreviewLayout {
    static SelectionChrome = ChartPreviewLayoutSelectionChrome;
    static get handlePadding() { return HANDLE_PADDING; }

    static previewRect(bounds) {
        return new CGRect(PREVIEW_SIDE_INSET, PREVIEW_VERTICAL_INSET,
            Math.max(1, bounds.width - PREVIEW_SIDE_INSET * 2), Math.max(1, bounds.height - PREVIEW_VERTICAL_INSET * 2));
    }

    static cornerRadius(style) { return style.isGlass ? 9 : 6; }

    static selectionChrome(pr, range, style) {
        const selMin = range.lowerBound * pr.width;
        const selMax = range.upperBound * pr.width;
        const selW = Math.max(0, selMax - selMin);
        const tintInset = 10;
        const leftTintFrame = new CGRect(0, 0, selMin + tintInset, pr.height);
        const rightTintFrame = new CGRect(selMax - tintInset, 0, pr.width - selMax + tintInset, pr.height);
        const frameRect = new CGRect(pr.minX + selMin, pr.minY, selW, pr.height);

        const isGlass = style.isGlass;
        const handleWidth = isGlass ? 8 : 2;
        const handleHeight = isGlass ? Math.max(0, pr.height - 8) : 16;
        const handleY = Math.floor((pr.height - handleHeight) * 0.5);
        const size = new CGSize(handleWidth, handleHeight);
        const padding = HANDLE_PADDING;
        const leftHandleFrame = new CGRect(new CGPoint(4, handleY), size).insetBy(-padding, -padding);
        const rightHandleFrame = new CGRect(new CGPoint(selW - 4 - handleWidth, handleY), size).insetBy(-padding, -padding);
        return new ChartPreviewLayoutSelectionChrome(leftTintFrame, rightTintFrame, frameRect, size, leftHandleFrame, rightHandleFrame);
    }

    static miniPlotPlan(type, isPieZoomed, seriesCount, visibleMask) {
        const plotType = isPieZoomed || type === ChartType.bars ? ChartType.stackedBars : type === ChartType.pie ? ChartType.percent : type;
        const weights = [];
        for (let i = 0; i < seriesCount; i++) weights.push(i < visibleMask.length && !visibleMask[i] ? 0.0 : 1.0);
        return { type: plotType, weights };
    }
}

const SKELETON_HEIGHTS = [0.32, 0.52, 0.44, 0.72, 0.61, 0.85, 0.54, 0.68, 0.92, 0.64, 0.48, 0.77, 0.58, 0.83, 0.69, 0.45];

export class ChartSkeletonLayout {
    constructor(size, seriesCount, isDark, animated) {
        this.width = Math.trunc(rounded(size.width));
        this.height = Math.trunc(rounded(size.height));
        this.seriesCount = seriesCount;
        this.isDark = isDark;
        this.animated = animated;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartSkeletonLayout && o.width === this.width && o.height === this.height
            && o.seriesCount === this.seriesCount && o.isDark === this.isDark && o.animated === this.animated;
    }

    roundedRects(width, measureTextWidth, add) {
        const side = 16;
        const w = Math.max(40, width - side * 2);
        add(new CGRect(Math.floor((width - 140) * 0.5), 14, 140, 14), 7);

        const barCount = 16;
        const barGap = 6;
        const barW = Math.max(4, (w - barGap * (barCount - 1)) / barCount);
        const plotTop = 52;
        const plotH = 162;
        for (let i = 0; i < barCount; i++) {
            const bh = plotH * SKELETON_HEIGHTS[i % SKELETON_HEIGHTS.length];
            const bx = side + i * (barW + barGap);
            const by = plotTop + (plotH - bh);
            add(new CGRect(bx, by, barW, bh), 4);
        }
        add(new CGRect(side, 251, w, 46), 9);

        if (this.seriesCount > 1) {
            const titles = new Array(this.seriesCount).fill('Series');
            const layout = ChartLegendLayout.frames(width, titles, measureTextWidth);
            for (const f of layout.frames) {
                add(f.offsetBy(0, ChartLegendLayout.baseCardContentHeight), 15);
            }
        }
    }
}

const HEADER_HEIGHT = 40;
const BUTTON_HEIGHT = 26;

export class ChartHeaderLayout {
    static get height() { return HEADER_HEIGHT; }
    static get buttonHeight() { return BUTTON_HEIGHT; }

    constructor(options) {
        this.options = options;
    }

    title(data, range, type, pieDay) {
        if (this.options.title.length !== 0) return this.options.title;
        const day = typeof pieDay === 'function' ? pieDay() : pieDay;
        if (day != null) return ChartMath.formatDayTitle(day);
        return ChartMath.formatRangeTitle(data.x, range, this.options.xFormat, data.stepInterval, type, this.options.dualAxis);
    }

    static titleFrame(width, size) {
        const x = Math.floor((width - size.width) * 0.5);
        const y = Math.floor((HEADER_HEIGHT - size.height) * 0.5) - 1;
        return new CGRect(new CGPoint(x, y), size);
    }

    get zoomLabel() { return '‹ ' + this.options.strings.zoomOut; }
    get glass() { return this.options.style.isGlass; }
    get borderWidth() { return this.glass ? 1 : 0; }

    static zoomFrames(size) {
        const pad = 10;
        const button = new CGRect(12, Math.floor((HEADER_HEIGHT - BUTTON_HEIGHT) * 0.5), size.width + pad * 2, BUTTON_HEIGHT);
        const label = new CGRect(new CGPoint(pad, Math.floor((BUTTON_HEIGHT - size.height) * 0.5)), size);
        return { button, label };
    }
}

const HOVER_SIDE_INSET = 16;

export class ChartHoverState {
    static get sideInset() { return HOVER_SIDE_INSET; }

    constructor(normalizedX, redrawsBars) {
        this.normalizedX = normalizedX;
        this.redrawsBars = redrawsBars;
    }

    static plotRect(bounds, header) {
        const top = header ? HEADER_HEIGHT : 12;
        return new CGRect(HOVER_SIDE_INSET, top, Math.max(1, bounds.width - HOVER_SIDE_INSET * 2), Math.max(1, bounds.height - top - 35));
    }

    static canHover(options, data) {
        return !options.loading && options.error.length === 0 && !data.isEmpty;
    }

    static cartesian(point, pr, type) {
        if (!pr.insetBy(-8, 0).contains(point)) return null;
        const normX = pr.width > 0 ? (point.x - pr.minX) / pr.width : 0;
        return new ChartHoverState(normX, type === ChartType.bars || type === ChartType.stackedBars);
    }

    index(data, range, stepMidpointOffset, leadingInterval) {
        return ChartMath.hitTestCartesian(data.x, range, this.normalizedX, data.stepInterval, stepMidpointOffset, leadingInterval)?.index ?? null;
    }
}
