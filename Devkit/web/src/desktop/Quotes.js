import { CGPoint, CGRect } from '../core/geometry.js';
import { rounded } from '../core/swift.js';
import { Align } from '../core/Style.js';
import { LoomRun } from '../core/Spans.js';
import { TextQuoteMetrics, TextQuoteStripes } from '../core/TextQuoteLayout.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Span, TextBlock, Typesetter } from './Typesetter.js';
import { Placed } from './TextSelection.js';

export class Quoted {
    constructor(range, quote, title) {
        this.range = range;
        this.quote = quote;
        this.title = title;
    }
    equals(o) {
        return o != null && this.range.equals(o.range) && this.quote.equals(o.quote) && (this.title === null ? o.title === null : this.title.equals(o.title));
    }
}

export class QuoteBox {
    constructor(frame, quote, title) {
        this.frame = frame;
        this.quote = quote;
        this.title = title;
    }

    get header() {
        return this.title === null ? null : new CGRect(this.frame.minX, this.frame.minY, this.frame.width, TextQuoteMetrics.headerBar);
    }
}

export function install() {
    Object.defineProperty(LoomRun.prototype, 'opensHeader', {
        configurable: true,
        get() {
            const quote = this.quote;
            return quote == null ? false : quote.link != null && quote.header != null && quote.header.length !== 0;
        },
    });

    Object.assign(TextBlock.prototype, {
        shift(width, align) {
            const free = Math.max(0, width - this.size.width);
            switch (align) {
                case Align.center: return rounded(free / 2);
                case Align.end: return free;
                default: return 0;
            }
        },
    });

    Object.defineProperty(Typesetter.Content.prototype, 'hasLinks', {
        configurable: true,
        get() { return this.marks.some(m => m.link !== null) || this.quotes.some(q => q.title !== null && q.quote.link != null); },
    });

    Object.defineProperty(Placed.prototype, 'corner', {
        configurable: true,
        get() { return new CGPoint(this.origin.x + this.block.shift(this.width, this.align), this.origin.y); },
    });
    Object.assign(Placed.prototype, {
        isHeader(p) {
            const corner = this.corner;
            return this.block.quotes.some(q => q.header?.offsetBy(corner.x, corner.y).contains(p) ?? false);
        },
    });
    Object.defineProperty(Placed.prototype, 'headers', {
        configurable: true,
        get() {
            const out = [];
            for (const box of this.block.quotes) {
                const target = box.quote.link, frame = box.header;
                if (target == null || frame === null) continue;
                const corner = this.corner;
                out.push({ text: box.quote.header ?? '', target, frame: frame.offsetBy(corner.x, corner.y) });
            }
            return out;
        },
    });

    Object.assign(Typesetter.prototype, {
        quoted(rich, font) {
            const medium = font.clone();
            medium.weight = 'medium';
            return rich.quotes.map(({ range, quote }) =>
                new Quoted(range, quote, quote.header == null || quote.header.length === 0 ? null : new Span(quote.header, this.palette.face(medium))));
        },
    });

    TextQuoteStripes.radius = bar => Math.min(TextQuoteMetrics.radius, bar.height / 2);
    Object.assign(TextQuoteStripes.prototype, {
        shape(top, bar) {
            const slant = TextQuoteStripes.slant, height = this.height;
            const left = top + slant, radius = TextQuoteStripes.radius(bar);
            if (!(top < bar.minY + radius || left + height > bar.maxY - radius)) {
                return [new CGPoint(bar.minX, left), new CGPoint(bar.maxX, top), new CGPoint(bar.maxX, top + height), new CGPoint(bar.minX, left + height)];
            }
            const columns = [0, 1, 2, 3, 4].map(step => {
                const angle = step * Math.PI / 8;
                return { x: radius * (1 - Math.cos(angle)), corner: radius * (1 - Math.sin(angle)) };
            });
            if (radius < bar.width) columns.push({ x: bar.width, corner: 0 });
            const upper = [], lower = [];
            let last = null;
            for (const { x, corner } of columns) {
                const edge = left - slant * x / bar.width, point = new CGPoint(bar.minX + x, Math.max(edge, bar.minY + corner));
                const room = Math.min(edge + height, bar.maxY - corner) - point.y;
                if (last !== null && (last.room > 0) !== (room > 0)) {
                    const part = last.room / (last.room - room);
                    upper.push(new CGPoint(last.point.x + (point.x - last.point.x) * part, last.point.y + (point.y - last.point.y) * part));
                }
                if (room > 0) {
                    upper.push(point);
                    lower.push(new CGPoint(point.x, point.y + room));
                }
                last = { point, room };
            }
            return upper.concat(lower.reverse());
        },
    });

    Object.assign(Painter.prototype, {
        bar(quote, frame, color, tertiary, c) {
            const bar = new CGRect(frame.minX, frame.minY, TextQuoteMetrics.bar, frame.height), radius = TextQuoteStripes.radius(bar);
            const whole = ink => {
                if (c.t.isStraight) return c.clipping(bar, new Radii(), clipped => clipped.fill$_$_$_$gradient$border$borderInk$dash(frame, Radii.init$_(radius), ink));
                const corners = new Radii();
                corners.tl = radius;
                corners.bl = radius;
                c.fill$_$_$_$gradient$border$borderInk$dash(bar, corners, ink);
            };
            const secondary = quote.secondary == null ? null : this.palette.ink$_$_(quote.secondary, 'accent');
            if (secondary === null) return whole(color);
            const stripes = new TextQuoteStripes(secondary.a, tertiary !== null);
            whole(stripes.isMonochrome ? color.faded(0.2) : color);
            const fill = (ink, isTertiary) => {
                for (const top of stripes.tops(bar, isTertiary)) c.fill$_$_(stripes.shape(top, bar), ink);
            };
            fill(stripes.isMonochrome ? color : secondary, false);
            if (tertiary !== null) fill(stripes.isMonochrome ? color.opaque(0.4) : tertiary, true);
        },

        quotes(placed, c) {
            const radii = Radii.init$_(TextQuoteMetrics.radius);
            for (const box of placed.block.quotes) {
                const corner = placed.corner;
                const frame = box.frame.offsetBy(corner.x, corner.y), color = this.palette.ink$_$_(box.quote.color, 'accent');
                const tertiary = box.quote.tertiary == null ? null : this.palette.ink$_$_(box.quote.tertiary, 'accent');
                const fill = box.quote.code ? tertiary ?? color : color;
                c.fill$_$_$_$gradient$border$borderInk$dash(frame, radii, fill.faded(box.quote.code ? 0.25 : 0.1));
                const title = box.title, header = box.header;
                if (title !== null && header !== null) {
                    const corners = radii.clone();
                    corners.bl = 0;
                    corners.br = 0;
                    c.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(frame.origin.x, frame.origin.y, header.size.width, header.size.height), corners, color.faded(0.2));
                    const baseline = TextQuoteMetrics.headerBaseline(title.ascent, Math.ceil(title.ascent + title.descent));
                    c.text(title, frame.minX + TextQuoteMetrics.headerInset, frame.minY + baseline - (title.baselines.length > 0 ? title.baselines[0] : 0),
                        title.size.width, Align.start, color);
                }
                const icon = box.quote.icon;
                const size = icon == null ? null : this.images.size(icon);
                if (size !== null) {
                    this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(icon, c, TextQuoteMetrics.icon(size, frame, box.title !== null), new Radii(), 'stretch', color, color);
                }
                this.bar(box.quote, frame, color, tertiary, c);
            }
        },
    });
}
