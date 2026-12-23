import { K } from './Value.js';
import { CGRect } from './geometry.js';
import { characterCount, prefix } from './swift.js';
import { ChartData } from './ChartData.js';

const SIDE_PADDING = 16;
const ITEM_HEIGHT = 30;
const ITEM_SPACING = 8;
const ITEM_TEXT_PADDING = 40;
const BASE_CARD_CONTENT_HEIGHT = 308;

export class ChartLegendLayout {
    static get sidePadding() { return SIDE_PADDING; }
    static get itemHeight() { return ITEM_HEIGHT; }
    static get itemSpacing() { return ITEM_SPACING; }
    static get itemTextPadding() { return ITEM_TEXT_PADDING; }
    static get chartPlotHeight() { return 250; }
    static get previewHeight() { return 48; }
    static get baseCardContentHeight() { return BASE_CARD_CONTENT_HEIGHT; }

    static approxTextWidth(text) {
        return characterCount(text) * 8.2;
    }

    static titles(series) {
        if (series.k !== K.list) return [];
        const out = [];
        const plotted = series.v.slice(0, ChartData.seriesLimit);
        plotted.forEach((item, i) => {
            const r = item.asRecord;
            if (r === null) return;
            out.push(r.get('name')?.asString ?? r.get('title')?.asString ?? r.get('id')?.asString ?? `y${i}`);
        });
        return out;
    }

    static fittedTitle(title, width, measureTextWidth = ChartLegendLayout.approxTextWidth) {
        return measuredTitle(title, width, measureTextWidth).text;
    }

    static frames(width, titles, measureTextWidth = ChartLegendLayout.approxTextWidth) {
        const layout = ChartLegendLayout.arrange(titles, width, t => t, measureTextWidth, (_i, frame, _t) => frame);
        return { frames: layout.items, height: layout.height };
    }

    static arrange(sources, width, title, measureTextWidth, makeItem) {
        if (!(sources.length > 1)) return { items: [], height: 0 };
        const items = [];
        let x = SIDE_PADDING;
        let y = 0;
        const maxX = width - SIDE_PADDING;
        const rowWidth = Math.max(0, maxX - SIDE_PADDING);
        sources.forEach((source, index) => {
            const fitted = measuredTitle(title(source), width, measureTextWidth);
            const itemW = Math.min(Math.ceil(fitted.width + ITEM_TEXT_PADDING), rowWidth);
            if (x > SIDE_PADDING && x + itemW > maxX) {
                x = SIDE_PADDING;
                y += ITEM_HEIGHT + ITEM_SPACING;
            }
            const frame = new CGRect(x, y, itemW, ITEM_HEIGHT);
            items.push(makeItem(index, frame, fitted.text));
            x += itemW + ITEM_SPACING;
        });
        return { items, height: y + ITEM_HEIGHT };
    }

    static skeletonHeight(width, seriesCount, measureTextWidth = ChartLegendLayout.approxTextWidth) {
        if (!(seriesCount > 1)) return BASE_CARD_CONTENT_HEIGHT;
        const placeholder = new Array(Math.min(ChartData.seriesLimit, seriesCount)).fill('Series');
        const legendH = ChartLegendLayout.frames(width, placeholder, measureTextWidth).height;
        return BASE_CARD_CONTENT_HEIGHT + legendH;
    }
}

function measuredTitle(title, width, measureTextWidth) {
    const available = width - SIDE_PADDING * 2 - ITEM_TEXT_PADDING;
    const fullWidth = measureTextWidth(title);
    if (!(fullWidth > available)) return { text: title, width: fullWidth };
    const ellipsis = '\u2026';
    const ellipsisWidth = measureTextWidth(ellipsis);
    if (!(ellipsisWidth <= available)) return { text: '', width: 0 };
    let best = { text: ellipsis, width: ellipsisWidth };
    let low = 0;
    let high = characterCount(title);
    while (low < high) {
        const middle = Math.trunc((low + high + 1) / 2);
        const candidate = prefix(title, middle) + ellipsis;
        const measured = measureTextWidth(candidate);
        if (measured <= available) {
            best = { text: candidate, width: measured };
            low = middle;
        } else {
            high = middle - 1;
        }
    }
    return best;
}
