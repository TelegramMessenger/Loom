import { CGPoint, CGRect, CGSize } from './geometry.js';
import { Int } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function flowLine(breaker, start, count) {
    return typeof breaker.line$at$count === 'function' ? breaker.line$at$count(start, count) : breaker.line(start, count);
}
function flowRest(breaker, start) {
    return typeof breaker.rest$at === 'function' ? breaker.rest$at(start) : breaker.rest(start);
}

export class TextQuoteMetrics {
    static gap = 20;
    static headerSpace = 20;
    static headerBar = 22;
    static headerInset = 8;
    static bar = 3;
    static radius = 3;

    static headerBaseline(ascent, height) { return Math.floor((TextQuoteMetrics.headerBar - height) / 2) - 1 + Math.ceil(ascent); }

    static icon(size, box, hasHeader) {
        const inset = hasHeader ? 3 : 4;
        return new CGRect(box.maxX - inset - size.width, box.minY + (hasHeader ? (TextQuoteMetrics.headerBar - size.height) / 2 : inset), size.width, size.height);
    }
}

export class TextQuoteStripes {
    static step = 18;
    static slant = 3;

    constructor(secondaryAlpha, hasTertiary) {
        this.isMonochrome = Math.abs(secondaryAlpha - 0.2) < 0.001;
        this.height = hasTertiary ? 6 : 9;
        this.first = hasTertiary ? (this.isMonochrome ? -2 : 0) : (this.isMonochrome ? -4 : 5);
    }

    tops(bar, isTertiary = false) {
        if (!(bar.height < 1_000_000)) return [];
        const out = [];
        for (let i = 0; ; i++) {
            const y = i * TextQuoteStripes.step;
            if (!(y < bar.height)) break;
            out.push(bar.minY + this.first + y + (isTertiary ? this.height : 0));
        }
        return out;
    }
}

function locationInRange(p, r) { return p >= r.location && p - r.location < r.length; }
function intersectionLength(a, b) {
    const lo = smax(a.location, b.location), hi = smin(a.location + a.length, b.location + b.length);
    return hi > lo ? hi - lo : 0;
}

export class TextQuoteLayout {
    constructor(breaker, length, width, limit, quotes, headerWidths, lineHeight, spacing, lift, clips, fit) {
        this.lines = [];
        this.origins = [];
        this.width = 0;
        this.height = 0;
        this.truncated = false;
        this.boxes = [];
        this.source = null;

        const header = qi => (quotes[qi].quote.header == null ? 0 : TextQuoteMetrics.headerSpace);
        const minimumWidth = qi => {
            if (!(quotes[qi].quote.header != null && qi < headerWidths.length)) return 0;
            return (headerWidths[qi] ?? 0) + quotes[qi].quote.space * 2 + TextQuoteMetrics.gap;
        };
        const quoteAt = index => {
            if (!(length > 0)) return null;
            const p = smin(index, length - 1);
            const i = quotes.findIndex(q => locationInRange(p, q.range));
            return i < 0 ? null : i;
        };
        const quoteIn = range => {
            for (let i = quotes.length - 1; i >= 0; i--) if (intersectionLength(quotes[i].range, range) > 0) return i;
            return null;
        };
        const rects = [];
        let maxW = 0;
        let first = true;
        let previousQuote = null;
        let start = 0;
        while (true) {
            let breakInset = 0;
            let offset = 0;
            let additional = 0;
            let quotedSpace = null;
            const currentQuote = quoteAt(start);
            const opens = currentQuote !== previousQuote;
            const isLastAllowed = limit !== Int.max && this.lines.length === limit - 1;
            if (currentQuote != null) {
                const qi = currentQuote;
                const space = quotes[qi].quote.space;
                breakInset = space * 2 + TextQuoteMetrics.gap;
                offset = space * 2;
                additional = breakInset;
                if (opens) {
                    this.height += space + spacing + (isLastAllowed && !clips ? 0 : header(qi));
                }
                quotedSpace = space;
            }
            previousQuote = currentQuote;
            let originY = Math.floor(this.height + lineHeight - spacing * 2) + lift;
            if (!first) originY += spacing;
            const breakWidth = width - breakInset;
            let count;
            if (isLastAllowed && !clips && start < length && breakWidth > 0 && Number.isFinite(breakWidth)) {
                count = 1;
            } else {
                count = breaker.suggestedCount(start, breakWidth);
            }
            if (isLastAllowed && !clips && count > 0) {
                if (first) first = false; else this.height += spacing;
                const original = flowRest(breaker, start);
                const fitted = fit(start, original, breakWidth > 0 ? breakWidth : width);
                const line = fitted.line;
                if (fitted.truncated) {
                    this.source = original;
                    this.truncated = true;
                }
                const lineWidth = Math.ceil(line.flowWidth);
                this.height += lineHeight + spacing;
                maxW = smax(maxW, lineWidth + additional);
                this.lines.push(line);
                this.origins.push(new CGPoint(offset, originY));
                break;
            }
            if (!(count > 0)) {
                if (this.lines.length !== 0) this.height += spacing;
                break;
            }
            if (first) first = false; else this.height += spacing;
            const line = flowLine(breaker, start, count);
            const lineWidth = Math.ceil(line.flowWidth);
            this.height += lineHeight;
            maxW = smax(maxW, lineWidth + additional);
            const qi = quoteIn({ location: start, length: count });
            if (qi != null) {
                const space = quotes[qi].quote.space * 2;
                const top = opens ? header(qi) : 0;
                const boxWidth = smax(lineWidth + smax(space + TextQuoteMetrics.gap, additional), minimumWidth(qi));
                maxW = smax(maxW, boxWidth);
                rects.push({ frame: new CGRect(0, originY - lineHeight - top, boxWidth, lineHeight + space + top), quote: qi });
            }
            this.lines.push(line);
            this.origins.push(new CGPoint(offset, originY));
            start += count;
            if (quotedSpace != null && (start >= length || quoteAt(start) !== currentQuote)) {
                const space = quotedSpace;
                this.height += space + space / 2;
            }
            if (isLastAllowed) {
                this.truncated = start < length;
                break;
            }
        }
        if (this.lines.length === 0) this.height = lineHeight + spacing;
        this.width = maxW;
        this.boxes = TextQuoteLayout.combine(rects);
    }

    static combine(rects) {
        if (!(rects.length > 1)) return rects;
        const result = [];
        let maxW = 0;
        for (const current of rects) {
            if (result.length > 0 && result[result.length - 1].quote === current.quote) {
                const index = result.length - 1;
                result[index] = { frame: result[index].frame.union(current.frame), quote: result[index].quote };
            } else {
                result.push(current);
            }
            maxW = smax(maxW, current.frame.width);
        }
        return result.map(r => ({ frame: new CGRect(r.frame.origin, new CGSize(maxW, r.frame.height)), quote: r.quote }));
    }
}
