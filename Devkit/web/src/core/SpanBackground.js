import { CGPoint, CGRect } from './geometry.js';
import { NSRange } from './Markdown.js';
import { Int, eq } from './swift.js';
import { LoomTextBaseline } from './TextBaseline.js';
import { orderedFirstIndex } from './ParagraphBlocks.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function maxRange(r) { return r.location + r.length; }

function intersectionRange(a, b) {
    const max1 = maxRange(a), max2 = maxRange(b);
    const maxend = max1 < max2 ? max1 : max2;
    const minloc = a.location > b.location ? a.location : b.location;
    return maxend > minloc ? new NSRange(minloc, maxend - minloc) : new NSRange(0, 0);
}

export class LoomBackgroundFigure {
    static rounded(_0, radius) { return { $: 'rounded', _0, radius }; }
    static pill(_0) { return { $: 'pill', _0 }; }
    static block(_0) { return { $: 'block', _0 }; }

    static equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'rounded': return a._0.equals(b._0) && a.radius === b.radius;
            case 'pill': return a._0.equals(b._0);
            case 'block': return a._0.length === b._0.length && a._0.every((r, i) => r.equals(b._0[i]));
        }
        return false;
    }

    static plainPadding = 4;
    static pillPadding = 10;
    static blockPadding = 5;
    static blockInnerRadius = 5;
    static blockMerge = 40;
    static badgeTrail = 3;
    static badgeGrow = 2;

    static blockOuterRadius(rects) { return rects.length === 1 ? rects[0].height / 2 : 10; }

    static blockRects(lines) {
        const F = LoomBackgroundFigure;
        const rects = lines.map(r => r.clone());
        const order = rects.map((_, i) => i);
        order.sort((a, b) => (rects[a].width > rects[b].width ? -1 : rects[b].width > rects[a].width ? 1 : 0));
        for (const index of order) {
            for (const other of [index - 1, index + 1]) {
                if (!(other >= 0 && other < rects.length && Math.abs(rects[other].width - rects[index].width) < F.blockMerge)) continue;
                rects[other].size.width = smax(rects[other].width, rects[index].width);
            }
        }
        return rects.map(rect => new CGRect(rect.minX - F.blockPadding, rect.minY + Math.floor(-F.blockPadding / 2),
            rect.width + F.blockPadding * 2, rect.height + F.blockPadding));
    }
}

export class LoomBlockCorner {
    constructor(line, isLeft, isTop, isInner, point, center) {
        this.line = line;
        this.isLeft = isLeft;
        this.isTop = isTop;
        this.isInner = isInner;
        this.point = point;
        this.center = center;
    }

    equals(o) {
        return o instanceof LoomBlockCorner && this.line === o.line && this.isLeft === o.isLeft && this.isTop === o.isTop &&
            this.isInner === o.isInner && this.point.equals(o.point) && this.center.equals(o.center);
    }

    get radius() { return Math.abs(this.center.x - this.point.x); }
    get square() {
        return new CGRect(this.point.x, this.point.y, this.center.x - this.point.x, this.center.y - this.point.y).standardized;
    }

    static all(rects, outerRadius, innerRadius) {
        const corners = [];
        rects.forEach((rect, index) => {
            const before = index > 0 ? rects[index - 1] : null;
            const after = index + 1 < rects.length ? rects[index + 1] : null;
            const gap = before !== null && after !== null ? smin(innerRadius, Math.floor((after.minY - before.maxY) / 2)) : innerRadius;
            for (let corner = 0; corner < 4; corner++) {
                const left = corner % 2 === 0, top = corner < 2;
                const x = left ? rect.minX : rect.maxX, y = top ? rect.minY : rect.maxY;
                const dx = left ? 1 : -1, dy = top ? 1 : -1;
                const neighbor = top ? before : after;
                if (neighbor !== null && neighbor.contains(new CGPoint(left ? x : x - 1, y))) {
                    const difference = left && top ? rect.minX - neighbor.minX : rect.maxX - neighbor.maxX;
                    if (!(Math.abs(difference) >= innerRadius && gap > 0)) continue;
                    const point = new CGPoint(x, top ? neighbor.maxY : neighbor.minY);
                    corners.push(new LoomBlockCorner(index, left, top, true, point, new CGPoint(x - dx * gap, point.y + dy * gap)));
                } else if (outerRadius > 0) {
                    corners.push(new LoomBlockCorner(index, left, top, false, new CGPoint(x, y), new CGPoint(x + dx * outerRadius, y + dy * outerRadius)));
                }
            }
        });
        return corners;
    }
}

class Shape {
    constructor(name) { this.name = name; Object.freeze(this); }
    static plain = new Shape('plain');
    static badge = new Shape('badge');
    static pill = new Shape('pill');
    static block = new Shape('block');
}

export class LoomSpanBackground {
    static Shape = Shape;

    constructor(shape, range, color, padding = null, ascent, descent) {
        this.shape = shape;
        this.range = range.clone();
        this.color = color;
        this.padding = padding ?? (shape === Shape.pill ? LoomBackgroundFigure.pillPadding : LoomBackgroundFigure.plainPadding);
        this.ascent = ascent;
        this.descent = descent;
    }

    static init$_$range$color$padding$ascent$descent(shape, range, color, padding, ascent, descent) {
        return new LoomSpanBackground(shape, range, color, padding, ascent, descent);
    }

    static init$_$range$color$ascent$descent(run, range, color, ascent, descent) {
        return new LoomSpanBackground(run.pill ? Shape.pill : run.block ? Shape.block : run.badge ? Shape.badge : Shape.plain,
            range, color, run.backgroundPadding ?? null, ascent, descent);
    }

    clone() { return new LoomSpanBackground(this.shape, this.range, this.color, this.padding, this.ascent, this.descent); }
    equals(o) {
        return o instanceof LoomSpanBackground && this.range.equals(o.range) && eq(this.color, o.color) && this.shape === o.shape &&
            this.padding === o.padding && this.ascent === o.ascent && this.descent === o.descent;
    }

    get textGap() { return this.shape === Shape.plain ? this.padding : 0; }

    static figures(backgrounds, lines, lineHeight, visible = null, metrics, extent) {
        if (backgrounds.length === 0) return [];
        const ends = backgrounds.length > 1 ? LoomSpanBackground.lineEnds(lines.map(l => l.range)) : null;
        const parts = range => {
            const out = [];
            const span = LoomSpanBackground.lines(range, lines.length, ends);
            for (let line = span.lowerBound; line < span.upperBound; line++) {
                const part = intersectionRange(range, lines[line].range);
                if (part.length > 0) out.push({ line, range: part });
            }
            return out;
        };
        const inkExtent = (line, range) => {
            const x = extent(line, range, false), origin = lines[line].origin.x;
            return { left: origin + smax(0, x.left), right: origin + smin(metrics(line).inkWidth, x.right) };
        };
        const figures = [];
        const blocks = [];
        for (const background of backgrounds) {
            if (background.shape === Shape.block) {
                const index = blocks.findIndex(b => eq(b.color, background.color) && maxRange(b.range) === background.range.location);
                if (index >= 0) {
                    const b = blocks[index];
                    b.range = new NSRange(b.range.location, b.range.length + background.range.length);
                    b.ascent = smax(b.ascent, background.ascent);
                    b.descent = smax(b.descent, background.descent);
                } else {
                    blocks.push(background.clone());
                }
                continue;
            }
            for (const { line, range } of parts(background.range)) {
                const origin = lines[line].origin;
                const starts = range.location === background.range.location, finishes = maxRange(range) === maxRange(background.range);
                if (background.shape === Shape.pill) {
                    const x = inkExtent(line, range), height = Math.floor(lineHeight);
                    if (!(x.right > x.left)) continue;
                    const width = Math.ceil(x.right - x.left) + background.padding * 2;
                    const top = origin.y - (height - LoomTextBaseline.spacing(height) * 2) - 2;
                    figures.push({ figure: LoomBackgroundFigure.pill(new CGRect((x.left + x.right) / 2 - width / 2, top, width, height + 5)), color: background.color });
                    continue;
                }
                if (visible !== null && background.shape === Shape.plain &&
                    (origin.y + background.descent + 1 < visible.lowerBound || origin.y - background.ascent - 1 > visible.upperBound)) continue;
                const x = extent(line, range, background.shape === Shape.plain && background.padding === 0);
                if (!(x.right > x.left)) continue;
                let rect, radius;
                if (background.shape === Shape.badge) {
                    const m = metrics(line), height = m.ascent + m.descent + m.leading + LoomBackgroundFigure.badgeGrow;
                    rect = new CGRect(origin.x + x.left, origin.y - (background.ascent - background.descent) / 2 - height / 2,
                        x.right - x.left + (finishes ? LoomBackgroundFigure.badgeTrail : 0), height);
                    radius = rect.height / 2;
                } else {
                    const left = smax(0, origin.x + x.left - (starts ? background.padding : 0)), right = origin.x + x.right + smin(x.gap, background.padding);
                    rect = new CGRect(left, origin.y - background.ascent - 1, right - left, background.ascent + background.descent + 2);
                    radius = smin(4, rect.height / 2);
                }
                figures.push({ figure: LoomBackgroundFigure.rounded(rect, radius), color: background.color });
            }
        }
        for (const block of blocks) {
            const rects = parts(block.range).map(({ line, range }) => {
                const x = inkExtent(line, range);
                return new CGRect(x.left, lines[line].origin.y - Math.floor(block.ascent) + 2, smax(0, x.right - x.left), Math.floor(block.ascent + block.descent));
            });
            figures.push({ figure: LoomBackgroundFigure.block(LoomBackgroundFigure.blockRects(rects)), color: block.color });
        }
        return figures;
    }

    static lineEnds(lines) {
        if (!(lines.length > 1)) return null;
        const ends = [];
        for (const range of lines) {
            if (!(range.location >= (ends.length > 0 ? ends[ends.length - 1] : 0) && range.length >= 0 && range.length <= Int.max - range.location)) return null;
            ends.push(range.location + range.length);
        }
        return ends;
    }

    static lines(range, count, ends) {
        if (ends === null) return { lowerBound: 0, upperBound: count };
        const low = orderedFirstIndex(ends, e => e > range.location);
        let upper = low;
        while (upper < ends.length) {
            upper += 1;
            if (ends[upper - 1] >= maxRange(range)) break;
        }
        return { lowerBound: low, upperBound: upper };
    }
}
