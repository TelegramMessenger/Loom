import { Range } from './swift.js';
import { NSRange } from './Markdown.js';
import { LoomTextTruncation } from './TextBackend.js';
import { LoomLineMetrics, LoomLineRun, LoomLineExtent, LoomLineCaret, LoomLineCluster, LoomDecorationRun } from './TextShaping.js';

export { LoomTextTruncation as LoomLineTruncation } from './TextBackend.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function seqMax(values) {
    let m = values[0];
    for (let i = 1; i < values.length; i++) if (m < values[i]) m = values[i];
    return m;
}

function NSMaxRange(r) { return r.location + r.length; }
function NSLocationInRange(location, r) { return location >= r.location && location - r.location < r.length; }
function NSUnionRange(a, b) {
    const location = Math.min(a.location, b.location);
    return new NSRange(location, Math.max(NSMaxRange(a), NSMaxRange(b)) - location);
}
function NSIntersectionRange(a, b) {
    if (NSMaxRange(a) < b.location || NSMaxRange(b) < a.location) return new NSRange(0, 0);
    const location = Math.max(a.location, b.location);
    return new NSRange(location, Math.min(NSMaxRange(a), NSMaxRange(b)) - location);
}
function rangeEquals(a, b) { return a.location === b.location && a.length === b.length; }

function orderedFirstIndex(array, matches) {
    let low = 0, high = array.length;
    while (low < high) {
        const middle = Math.trunc((low + high) / 2);
        if (matches(array[middle])) high = middle; else low = middle + 1;
    }
    return low;
}

const WHITE_SPACE = /^\p{White_Space}$/u;
const ALPHABETIC = /^\p{Alphabetic}$/u;
const NUMERIC = /^\p{N}$/u;
const CURRENCY = /^\p{Sc}$/u;
const OPEN_OR_INITIAL = /^[\p{Ps}\p{Pi}]$/u;
const CLOSE_OR_FINAL = /^[\p{Pe}\p{Pf}]$/u;
function decodedScalars(units) {
    return [...units.replace(/\p{Cs}/gu, '\uFFFD')];
}
function isScalarValue(cp) { return cp <= 0x10ffff && !(cp >= 0xd800 && cp <= 0xdfff); }

export class LoomGlyphCluster {
    constructor(range, advance, rightToLeft = false) {
        this.range = range;
        this.advance = advance;
        this.rightToLeft = rightToLeft;
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomGlyphCluster && rangeEquals(this.range, o.range) && this.advance === o.advance && this.rightToLeft === o.rightToLeft; }
}

export class LoomTextShaper {
    lineBreaks(text) { return null; }
}

function shaperLineBreaks(shaper, text) {
    return typeof shaper.lineBreaks === 'function' ? shaper.lineBreaks(text) : null;
}

export class LoomClusterStyle {
    constructor(font, color = null, kern = 0, strikethrough = false, underline = false) {
        this.font = font;
        this.color = color;
        this.kern = kern;
        this.strikethrough = strikethrough;
        this.underline = underline;
        this.face = 0;
        this.attachment = null;
        this.gap = 0;
    }

    clone() {
        const c = new LoomClusterStyle(this.font, this.color, this.kern, this.strikethrough, this.underline);
        c.face = this.face;
        c.attachment = this.attachment;
        c.gap = this.gap;
        return c;
    }

    shapes(other) {
        return this.font === other.font && this.kern === other.kern && this.face === other.face && this.attachment === null && other.attachment === null;
    }
}

export class LoomClusterLineDirection {
    constructor(name) { this.name = name; Object.freeze(this); }
    static leftToRight = new LoomClusterLineDirection('leftToRight');
    static rightToLeft = new LoomClusterLineDirection('rightToLeft');
    static number = new LoomClusterLineDirection('number');
    static numberSeparator = new LoomClusterLineDirection('numberSeparator');
    static numberSign = new LoomClusterLineDirection('numberSign');
    static neutral = new LoomClusterLineDirection('neutral');
    get isStrong() { return this === LoomClusterLineDirection.leftToRight || this === LoomClusterLineDirection.rightToLeft; }
    toString() { return this.name; }
}
const Direction = LoomClusterLineDirection;

export class LoomClusterLineCluster {
    constructor(range, advance, direction, isWhitespace, style, isToken = false) {
        this.range = range;
        this.advance = advance;
        this.direction = direction;
        this.isWhitespace = isWhitespace;
        this.style = style;
        this.isToken = isToken;
    }

    clone() { return new LoomClusterLineCluster(this.range, this.advance, this.direction, this.isWhitespace, this.style, this.isToken); }
}

export class LoomClusterLineGlyphs {
    constructor(range, x, advance, isRightToLeft, isToken, style) {
        this.range = range;
        this.x = x;
        this.advance = advance;
        this.isRightToLeft = isRightToLeft;
        this.isToken = isToken;
        this.style = style;
    }

    get leadingEdge() { return this.isRightToLeft ? this.x + this.advance : this.x; }
    get trailingEdge() { return this.isRightToLeft ? this.x : this.x + this.advance; }
}

export class LoomClusterLine {
    static get Direction() { return LoomClusterLineDirection; }
    static get Cluster() { return LoomClusterLineCluster; }
    static get Glyphs() { return LoomClusterLineGlyphs; }

    constructor(clusters, styles, range, isRightToLeft, cut, measuring) {
        this.clusters = clusters;
        this.styles = styles;
        this.isRightToLeft = isRightToLeft;
        this.cut = cut;
        this.characterRange = range;
        let simple = !isRightToLeft;
        const fonts = [];
        let style = -1;
        for (const cluster of clusters) {
            if (cluster.direction === Direction.rightToLeft) simple = false;
            if (cluster.style === style) continue;
            style = cluster.style;
            const font = styles[style].font;
            if (fonts.length === 0 || fonts[fonts.length - 1] !== font) fonts.push(font);
        }
        const levels = simple ? [] : LoomClusterLine.levels(clusters, isRightToLeft);
        const order = simple ? [] : LoomClusterLine.visualOrder(levels);
        let trailing = 0;
        for (let i = clusters.length - 1; i >= 0 && clusters[i].isWhitespace; i--) trailing = trailing + clusters[i].advance;
        const start = isRightToLeft ? -trailing : 0;
        let x = start;
        const placementCount = measuring && simple ? 0 : clusters.length;
        if (placementCount === 0) {
            for (let index = 0; index < clusters.length; index++) x += clusters[index].advance;
        }
        const placed = [];
        let positions = new Array(placementCount).fill(-1);
        let hasToken = false;
        for (let position = 0; position < placementCount; position++) {
            const index = simple ? position : order[position];
            const cluster = clusters[index];
            const rtl = !simple && levels[index] % 2 === 1;
            placed.push(new LoomClusterLineGlyphs(cluster.range, x, cluster.advance, rtl, cluster.isToken, styles[cluster.style]));
            if (cluster.isToken) {
                hasToken = true;
            } else {
                positions[index] = position;
            }
            x += cluster.advance;
        }
        this.glyphs = placed;
        if (hasToken) positions = positions.filter(p => !(p < 0));
        this.logical = positions;
        this.metrics = new LoomLineMetrics(x - start, trailing,
            fonts.length === 0 ? 0 : seqMax(fonts.map(f => f.ascender)),
            fonts.length === 0 ? 0 : seqMax(fonts.map(f => -f.descender)),
            fonts.length === 0 ? 0 : seqMax(fonts.map(f => f.leading)));
    }

    get startsRightToLeft() { return this.glyphs.length === 0 ? false : this.glyphs[0].isRightToLeft; }
    get containsRightToLeft() { return this.glyphs.some(g => g.isRightToLeft); }
    get mixesDirections() {
        if (this.glyphs.length === 0) return false;
        const first = this.glyphs[0].isRightToLeft;
        return this.glyphs.some(g => g.isRightToLeft !== first);
    }

    get runsLeftToRight() { return !this.containsRightToLeft; }
    get glyphCount() { return this.glyphs.length; }

    get directionRuns() {
        const result = [];
        for (const glyph of this.glyphs) {
            const extent = new LoomLineExtent(glyph.x, glyph.x + glyph.advance);
            const last = result.length === 0 ? null : result[result.length - 1];
            if (last !== null && last.isRightToLeft === glyph.isRightToLeft && last.isToken === glyph.isToken &&
                (NSMaxRange(last.range) === glyph.range.location || NSMaxRange(glyph.range) === last.range.location)) {
                result[result.length - 1] = new LoomLineRun(NSUnionRange(last.range, glyph.range), last.extent?.union(extent) ?? extent,
                    last.isRightToLeft, last.isToken);
            } else {
                result.push(new LoomLineRun(glyph.range, extent, glyph.isRightToLeft, glyph.isToken));
            }
        }
        return result;
    }

    get contextColorStart() {
        const glyph = this.glyphs.find(g => g.style.color == null);
        return glyph === undefined ? null : glyph.range.location;
    }

    caret(index) {
        const logical = this.logical, glyphs = this.glyphs;
        if (logical.length === 0) return new LoomLineCaret(0, 0);
        const first = logical[0], last = logical[logical.length - 1];
        if (index <= this.characterRange.location) {
            const edge = glyphs[first].range.location === this.characterRange.location ? glyphs[first].leadingEdge : 0;
            return new LoomLineCaret(edge, edge);
        }
        if (index >= NSMaxRange(glyphs[last].range)) {
            const edge = index === NSMaxRange(glyphs[last].range) || index >= NSMaxRange(this.characterRange) && NSMaxRange(glyphs[last].range) === NSMaxRange(this.characterRange)
                ? glyphs[last].trailingEdge : 0;
            return new LoomLineCaret(edge, edge);
        }
        const position = orderedFirstIndex(logical, i => NSMaxRange(glyphs[i].range) > index);
        const glyph = glyphs[logical[position]];
        if (!(glyph.range.location <= index)) return new LoomLineCaret(0, 0);
        const isBoundary = glyph.range.location === index && position > 0;
        return new LoomLineCaret(glyph.leadingEdge, isBoundary ? glyphs[logical[position - 1]].trailingEdge : glyph.leadingEdge);
    }

    character(point) {
        const visible = this.glyphs.filter(g => !g.isToken);
        const hit = visible.find(g => point.x < g.x + g.advance) ?? (visible.length === 0 ? null : visible[visible.length - 1]);
        if (hit == null) return this.characterRange.location;
        const isAfter = (point.x >= hit.x + hit.advance / 2) !== hit.isRightToLeft;
        return isAfter ? NSMaxRange(hit.range) : hit.range.location;
    }

    pen(flush, width) {
        return smax(0, (width - this.metrics.inkWidth) * flush);
    }

    glyphExtent(range) {
        let result = null;
        for (const g of this.glyphs) {
            if (g.isToken || !NSLocationInRange(g.range.location, range)) continue;
            const extent = new LoomLineExtent(g.x, g.x + g.advance);
            result = result?.union(extent) ?? extent;
        }
        return result;
    }

    glyphExtents(ranges) { return ranges.map(r => this.glyphExtent(r)); }

    clusters$in(text) {
        return this.glyphs.filter(g => !g.isToken).map(g => new LoomLineCluster(g.range.location, new LoomLineExtent(g.x, g.x + g.advance)));
    }

    truncated(maxWidth, reserve, truncation, token) {
        if (!(this.metrics.inkWidth >= maxWidth)) return { line: this, truncated: false };
        return { line: this.cut$to$truncation$mark(maxWidth - reserve, truncation, token()), truncated: true };
    }

    cut$to$truncation$mark(width, truncation, mark) {
        return this.cut$to$truncation$mark$measuring(width, truncation, mark, false);
    }

    cut$to$truncation$mark$measuring(width, truncation, mark, measuring) {
        const styleCount = this.styles.length;
        const token = mark.clusters.map(cluster => {
            const c = cluster.clone();
            c.isToken = true;
            c.style += styleCount;
            return c;
        });
        const clusters = this.clusters;
        const room = width - mark.metrics.width;
        const share = truncation === LoomTextTruncation.middle ? room / 2 : room;
        let head = clusters.slice(0, truncation === LoomTextTruncation.start ? 0 : LoomClusterLine.count(clusters, share));
        if (truncation === LoomTextTruncation.end) {
            let spaces = 0;
            for (let i = head.length - 1; i >= 0 && head[i].isWhitespace; i--) spaces++;
            head = head.slice(0, head.length - spaces);
        }
        const rest = clusters.slice(head.length);
        const suffixCount = truncation === LoomTextTruncation.end ? 0 : LoomClusterLine.count(clusters.slice().reverse(), share);
        let tail = rest.slice(Math.max(0, rest.length - suffixCount));
        if (truncation === LoomTextTruncation.start) {
            let drop = 0;
            while (drop < tail.length && tail[drop].isWhitespace) drop++;
            tail = tail.slice(drop);
        }
        const start = head.length === 0 ? this.characterRange.location : NSMaxRange(head[head.length - 1].range);
        const end = smax(start, tail.length === 0 ? NSMaxRange(this.characterRange) : tail[0].range.location);
        return new LoomClusterLine(head.concat(token, tail), this.styles.concat(mark.styles), this.characterRange, this.isRightToLeft,
            new Range(start, end), measuring);
    }

    static isRightToLeft(clusters) {
        const strong = clusters.find(c => c.direction.isStrong);
        return strong !== undefined && strong.direction === Direction.rightToLeft;
    }

    static count(clusters, width) {
        let left = width;
        let n = 0;
        for (const cluster of clusters) {
            left -= cluster.advance;
            if (!(left >= 0)) break;
            n++;
        }
        return n;
    }

    static levels(clusters, isRightToLeft) {
        const base = isRightToLeft ? 1 : 0;
        let trailingSpaces = 0;
        for (let i = clusters.length - 1; i >= 0 && clusters[i].isWhitespace; i--) trailingSpaces++;
        const end = clusters.length - trailingSpaces;
        const directions = LoomClusterLine.resolvedDirections(clusters, isRightToLeft);
        const side = direction => direction === Direction.leftToRight ? base * 2 : 1;
        const levels = new Array(clusters.length).fill(base);
        let index = 0;
        let previous = base;
        while (index < end) {
            if (directions[index] !== Direction.neutral) {
                previous = side(directions[index]);
                levels[index] = directions[index] === Direction.number ? 2 : previous;
                index += 1;
                continue;
            }
            let next = index;
            while (next < end && directions[next] === Direction.neutral) next++;
            const following = next < end ? side(directions[next]) : base;
            for (let neutral = index; neutral < next; neutral++) levels[neutral] = previous === following ? previous : base;
            index = next;
        }
        return levels;
    }

    static resolvedDirections(clusters, isRightToLeft) {
        const directions = clusters.map(c => c.direction);
        for (let index = 0; index < directions.length; index++) {
            if (directions[index] !== Direction.numberSeparator) continue;
            const joinsNumbers = index > 0 && directions[index - 1] === Direction.number && index + 1 < directions.length && directions[index + 1] === Direction.number;
            directions[index] = joinsNumbers ? Direction.number : Direction.neutral;
        }
        let index = 0;
        while (index < directions.length) {
            let end = index;
            while (end < directions.length && directions[end] === Direction.numberSign) end++;
            if (!(end > index)) { index += 1; continue; }
            const touchesNumber = index > 0 && directions[index - 1] === Direction.number || end < directions.length && directions[end] === Direction.number;
            for (let sign = index; sign < end; sign++) directions[sign] = touchesNumber ? Direction.number : Direction.neutral;
            index = end;
        }
        let strong = isRightToLeft ? Direction.rightToLeft : Direction.leftToRight;
        for (let index = 0; index < directions.length; index++) {
            if (directions[index].isStrong) strong = directions[index];
            if (directions[index] === Direction.number && strong === Direction.leftToRight) directions[index] = Direction.leftToRight;
        }
        return directions;
    }

    static visualOrder(levels) {
        const order = levels.map((_, i) => i);
        if (levels.length === 0) return order;
        const highest = seqMax(levels);
        if (!(highest > 0)) return order;
        for (let level = highest; level >= 1; level--) {
            let start = 0;
            while (start < order.length) {
                if (!(levels[order[start]] >= level)) { start += 1; continue; }
                let end = start;
                while (end < order.length && !(levels[order[end]] < level)) end++;
                const reversed = order.slice(start, end).reverse();
                for (let i = 0; i < reversed.length; i++) order[start + i] = reversed[i];
                start = end;
            }
        }
        return order;
    }
}

export class LoomClusterBreakerMeasurerLine {
    constructor(line) {
        this.characterRange = line.characterRange;
        this.metrics = line.metrics;
        this.cut = line.cut;
        this.flowsRightToLeft = line.containsRightToLeft;
    }

    get flowWidth() { return this.metrics.inkWidth; }
}

export class LoomClusterBreakerMeasurer {
    static get Line() { return LoomClusterBreakerMeasurerLine; }

    constructor(source) {
        const copy = source.clone();
        copy.measuring = true;
        this.breaker = copy;
    }

    get length() { return this.breaker.length; }

    suggestedCount(start, width) { return this.breaker.suggestedCount(start, width); }

    count(start, width) { return this.breaker.count(start, width); }

    line(start, count) { return new LoomClusterBreakerMeasurerLine(this.breaker.line(start, count, null)); }

    rest(start) { return new LoomClusterBreakerMeasurerLine(this.breaker.rest(start, null)); }

    lastLine(start, count, width, truncation, token) {
        const result = this.breaker.lastLine(start, count, width, truncation, token);
        return { line: new LoomClusterBreakerMeasurerLine(result.line), source: new LoomClusterBreakerMeasurerLine(result.source), isCut: result.line !== result.source };
    }
}

const JOINERS = new Set([0xA0, 0x202F, 0x2060, 0xFEFF]);
const NONSTARTERS = new Set([
    0x21, 0x2C, 0x2E, 0x3A, 0x3B, 0x3F, 0x2025, 0x2026, 0x3001, 0x3002, 0x3005, 0x309D, 0x309E, 0x30FB, 0x30FD, 0x30FE,
    0xFF01, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0xFF1F,
]);

function breakerLine(start, count, offset = null) {
    const range = new NSRange(start, smax(0, smin(count, this.length - start)));
    const first = this.index(start), end = this.index(NSMaxRange(range));
    const part = this.splitsRun(first) || this.splitsRun(end) ? this.text.clusters(range, this.source)
        : first === 0 && end === this.clusters.length ? this.clusters : this.clusters.slice(first, end);
    return new LoomClusterLine(part, this.text.styles, range, this.isRightToLeft(first), null, this.measuring);
}

function breakerRest(start, offset = null) {
    return this.line(start, this.length - start, offset);
}

export class LoomClusterBreaker {
    static get Measurer() { return LoomClusterBreakerMeasurer; }

    constructor(text, lineBreaks) {
        this.measuring = false;
        this.text = text;
        const source = text.string;
        this.source = source;
        const units = source;
        const clusters = text.clusters(new NSRange(0, source.length), source, units);
        this.clusters = clusters;
        this.length = source.length;
        const scalars = lineBreaks == null ? clusters.map(c => LoomClusterBreaker.scalar(units, NSMaxRange(c.range) - 1)) : [];
        const isHardBreak = lineBreaks == null ? scalars.map(s => LoomClusterBreaker.isHardBreak(s))
            : clusters.map(c => LoomClusterBreaker.isHardBreak(units.charCodeAt(NSMaxRange(c.range) - 1)));
        const paragraphs = [];
        let direction = Direction.neutral;
        for (let index = 0; index < clusters.length; index++) {
            if (!direction.isStrong) direction = clusters[index].direction;
            if (isHardBreak[index] || index === clusters.length - 1) {
                paragraphs.push({ end: index + 1, isRightToLeft: direction === Direction.rightToLeft });
                direction = Direction.neutral;
            }
        }
        this.isHardBreak = isHardBreak;
        this.paragraphs = paragraphs;
        if (lineBreaks != null) {
            let next = 0;
            this.breaks = clusters.map(cluster => {
                const end = NSMaxRange(cluster.range);
                while (next < lineBreaks.length && lineBreaks[next] < end) next += 1;
                return next < lineBreaks.length && lineBreaks[next] === end;
            });
            return;
        }
        this.breaks = scalars.map((scalar, index) => {
            if (clusters[index].isWhitespace) return !(scalar === 0xA0 || scalar === 0x2007 || scalar === 0x202F);
            if (scalar === 0x2D && index + 1 < scalars.length && scalars[index + 1] >= 0x30 && scalars[index + 1] <= 0x39) return false;
            if (scalar === 0x2D || scalar === 0xAD || scalar === 0x200B || scalar === 0x2010 || scalar === 0x2013 || scalar === 0x2014) return true;
            if (!(index + 1 < scalars.length)) return LoomClusterBreaker.isIdeograph(scalar);
            const next = scalars[index + 1];
            return (LoomClusterBreaker.isIdeograph(scalar) || LoomClusterBreaker.isIdeograph(next)) && !LoomClusterBreaker.staysWithNext(scalar) && !LoomClusterBreaker.staysWithPrevious(next);
        });
    }

    clone() {
        const c = Object.create(LoomClusterBreaker.prototype);
        Object.assign(c, this);
        return c;
    }

    suggestedCount(start, width) {
        if (!(width > 0 && start < this.length)) return 0;
        const clusters = this.clusters;
        const first = this.index(start);
        let used = 0;
        let lastBreak = first;
        let end = clusters.length;
        for (let index = first; index < clusters.length; index++) {
            if (this.isHardBreak[index]) { end = index + 1; break; }
            used += clusters[index].advance;
            if (used > width && !clusters[index].isWhitespace) {
                end = lastBreak > first ? lastBreak : smax(index, first + 1);
                break;
            }
            if (this.breaks[index]) lastBreak = index + 1;
        }
        if (!(end > first)) return this.length - start;
        const count = () => NSMaxRange(clusters[end - 1].range) - start;
        while (end > first + 1 && (this.splitsRun(first) || this.splitsRun(end))) {
            if (this.line(start, count(), null).metrics.inkWidth <= width) break;
            let found = -1;
            for (let i = end - 2; i >= first; i--) if (this.breaks[i] === true) { found = i; break; }
            end = found >= 0 ? found + 1 : end - 1;
        }
        return count();
    }

    splitsRun(index) {
        if (!(index > 0 && index < this.clusters.length && !this.breaks[index - 1])) return false;
        const before = this.clusters[index - 1], after = this.clusters[index];
        return !before.isWhitespace && !after.isWhitespace && this.text.shapesAlike(before.style, after.style);
    }

    clusterEnd(start, width) {
        const clusters = this.clusters;
        if (!(start < this.length) || clusters.length === 0 || !(start < NSMaxRange(clusters[clusters.length - 1].range))) return start;
        const first = this.index(start);
        let used = 0;
        let end = first;
        while (end < clusters.length && !this.isHardBreak[end]) {
            used += clusters[end].advance;
            if (used > width) break;
            end += 1;
        }
        return smax(start + 1, NSMaxRange(clusters[smax(first, end - 1)].range)) - 1;
    }

    index(location) {
        return orderedFirstIndex(this.clusters, c => NSMaxRange(c.range) > location);
    }

    isRightToLeft(cluster) {
        const paragraph = orderedFirstIndex(this.paragraphs, p => p.end > cluster);
        return paragraph < this.paragraphs.length && this.paragraphs[paragraph].isRightToLeft;
    }

    lastLine(start, count, width, truncation, token) {
        const source = this.rest(start, null);
        const first = this.index(start);
        let end = null;
        if (first < this.clusters.length) {
            const i = this.isHardBreak.indexOf(true, first);
            end = i < 0 ? null : i;
        }
        if (truncation === LoomTextTruncation.end && end !== null && NSMaxRange(this.clusters[end].range) < this.length) {
            const paragraph = this.line(start, this.clusters[end].range.location - start, null), mark = token();
            return {
                line: paragraph.cut$to$truncation$mark$measuring(smin(width, Math.ceil(paragraph.metrics.width + mark.metrics.width)), LoomTextTruncation.end, mark, this.measuring),
                source,
            };
        }
        if (!(source.metrics.inkWidth >= width)) return { line: source, source };
        const mark = token();
        return {
            line: mark.metrics.width > width ? this.line(start, count, null) : source.cut$to$truncation$mark$measuring(width, truncation, mark, this.measuring),
            source,
        };
    }

    truncated(line, maxWidth, reserve, truncation, token) {
        return line.truncated(maxWidth, reserve, truncation, token);
    }

    static isHardBreak(scalar) {
        return (scalar >= 0x0A && scalar <= 0x0D) || scalar === 0x85 || scalar === 0x2028 || scalar === 0x2029;
    }

    static scalar(units, index) {
        const unit = units.charCodeAt(index);
        if (!((unit & 0xFC00) === 0xDC00 && index > 0)) return unit;
        const lead = units.charCodeAt(index - 1);
        return (lead & 0xFC00) === 0xD800 ? 0x10000 + ((lead & 0x3FF) << 10) + (unit & 0x3FF) : unit;
    }

    static staysWithNext(scalar) {
        if (JOINERS.has(scalar)) return true;
        return isScalarValue(scalar) && OPEN_OR_INITIAL.test(String.fromCodePoint(scalar));
    }

    static staysWithPrevious(scalar) {
        if (JOINERS.has(scalar) || NONSTARTERS.has(scalar)) return true;
        return isScalarValue(scalar) && CLOSE_OR_FINAL.test(String.fromCodePoint(scalar));
    }

    static get joiners() { return JOINERS; }
    static get nonstarters() { return NONSTARTERS; }

    static isIdeograph(scalar) {
        return (scalar >= 0x3040 && scalar <= 0x30FF) || (scalar >= 0x3400 && scalar <= 0x4DBF) || (scalar >= 0x4E00 && scalar <= 0x9FFF)
            || (scalar >= 0xF900 && scalar <= 0xFAFF) || (scalar >= 0x20000 && scalar <= 0x3FFFF);
    }
}

Object.assign(LoomClusterBreaker.prototype, {
    line: breakerLine,
    line$at$count$offset: breakerLine,
    line$at$count: breakerLine,
    rest: breakerRest,
    rest$at$offset: breakerRest,
    rest$at: breakerRest,
});

export class LoomClusterTextRun {
    constructor(text, style) {
        this.text = text;
        this.style = style;
    }
}

export class LoomClusterText {
    static get Run() { return LoomClusterTextRun; }

    constructor(runs, shaper) {
        this.shaper = shaper;
        this.string = runs.length === 1 ? runs[0].text : runs.map(r => r.text).join('');
        const kept = runs.filter(r => r.text.length !== 0);
        let location = 0;
        this.runs = kept.map(run => {
            const range = new NSRange(location, run.text.length);
            location += range.length;
            return { range, text: run.text };
        });
        this.styles = kept.map(r => r.style);
        this.length = location;
    }

    get firstFont() { return this.styles.length === 0 ? null : this.styles[0].font; }

    breaker() {
        return new LoomClusterBreaker(this, shaperLineBreaks(this.shaper, this.string));
    }

    shapesAlike(first, second) {
        return first === second ? this.styles[first].attachment === null : this.styles[first].shapes(this.styles[second]);
    }

    textOf(lower, upper, range, source) {
        if (!(range.location === this.runs[lower].range.location && NSMaxRange(range) === NSMaxRange(this.runs[upper].range))) {
            return source.substring(range.location, NSMaxRange(range));
        }
        return lower === upper ? this.runs[lower].text : this.runs.slice(lower, upper + 1).map(r => r.text).join('');
    }

    clusters(selection, source, supplied = null) {
        const selected = selection.length === this.length ? this.string : source.substring(selection.location, NSMaxRange(selection));
        const units = supplied ?? selected;
        const runs = this.runs, styles = this.styles;
        const clusters = [];
        const append = (range, advance, isRightToLeft, style) => {
            const start = range.location - selection.location;
            const kind = LoomClusterText.kind(units, new Range(start, start + range.length), isRightToLeft);
            clusters.push(new LoomClusterLineCluster(range, advance, kind.direction, kind.isWhitespace, style));
        };
        let first = selection.location === 0 ? 0 : orderedFirstIndex(runs, r => NSMaxRange(r.range) > selection.location);
        while (first < runs.length && runs[first].range.location < NSMaxRange(selection)) {
            const style = styles[first];
            let last = first;
            const width = style.attachment;
            if (width !== null) {
                append(NSIntersectionRange(selection, runs[first].range), width + style.gap, false, first);
                first += 1;
                continue;
            }
            while (last + 1 < runs.length && runs[last + 1].range.location < NSMaxRange(selection) && styles[last + 1].shapes(style)) last += 1;
            const range = NSIntersectionRange(selection, NSUnionRange(runs[first].range, runs[last].range));
            let end = NSMaxRange(runs[first].range), gap = style.gap;
            const shaped = this.shaper.clusters(rangeEquals(range, selection) ? selected : this.textOf(first, last, range, source), style);
            for (const cluster of shaped) {
                const location = range.location + cluster.range.location;
                while (first < last && end <= location) {
                    first += 1;
                    end = NSMaxRange(runs[first].range);
                    gap = styles[first].gap;
                }
                append(new NSRange(location, cluster.range.length), cluster.advance + (location + cluster.range.length >= end ? gap : 0),
                    cluster.rightToLeft, first);
            }
            first = last + 1;
        }
        return clusters;
    }

    static kind(units, range, isRightToLeft) {
        const strong = isRightToLeft ? Direction.rightToLeft : Direction.leftToRight;
        if (range.count === 1) {
            const unit = units.charCodeAt(range.lowerBound);
            if (LoomClusterText.isLetter(unit)) return { isWhitespace: false, direction: strong };
            if (unit < 0x80) {
                if (unit === 0x20 || (unit >= 0x09 && unit <= 0x0D)) return { isWhitespace: true, direction: Direction.neutral };
                if (unit >= 0x30 && unit <= 0x39) return { isWhitespace: false, direction: Direction.number };
                if ((unit >= 0x2B && unit <= 0x2F) || unit === 0x3A) return { isWhitespace: false, direction: Direction.numberSeparator };
                if (unit >= 0x23 && unit <= 0x25) return { isWhitespace: false, direction: Direction.numberSign };
                return { isWhitespace: false, direction: Direction.neutral };
            }
            if (isScalarValue(unit)) {
                const scalar = String.fromCharCode(unit);
                const isWhitespace = WHITE_SPACE.test(scalar);
                if (ALPHABETIC.test(scalar)) return { isWhitespace, direction: strong };
                if (NUMERIC.test(scalar)) return { isWhitespace, direction: Direction.number };
                if (unit === 0xA0) return { isWhitespace, direction: Direction.numberSeparator };
                const isSign = unit === 0xB0 || CURRENCY.test(scalar);
                return { isWhitespace, direction: isSign ? Direction.numberSign : Direction.neutral };
            }
        }
        const slice = units.substring(range.lowerBound, range.upperBound);
        const scalars = decodedScalars(slice);
        const isWhitespace = scalars.every(s => WHITE_SPACE.test(s));
        if (scalars.some(s => ALPHABETIC.test(s))) return { isWhitespace, direction: strong };
        if (scalars.some(s => NUMERIC.test(s))) return { isWhitespace, direction: Direction.number };
        if (slice.length === 1 && slice.charCodeAt(0) === 0xA0) return { isWhitespace, direction: Direction.numberSeparator };
        const isSign = slice.length === 1 && slice.charCodeAt(0) === 0xB0 || (scalars.length !== 0 && CURRENCY.test(scalars[0]));
        return { isWhitespace, direction: isSign ? Direction.numberSign : Direction.neutral };
    }

    static isLetter(unit) {
        return (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) || (unit >= 0xC0 && unit <= 0xD6) || (unit >= 0xD8 && unit <= 0xF6)
            || (unit >= 0xF8 && unit <= 0x2C1) || (unit >= 0x400 && unit <= 0x481) || (unit >= 0x48A && unit <= 0x52F) || (unit >= 0x5D0 && unit <= 0x5EA)
            || (unit >= 0x620 && unit <= 0x657) || (unit >= 0x3041 && unit <= 0x3096) || (unit >= 0x30A1 && unit <= 0x30FA)
            || (unit >= 0x4E00 && unit <= 0x9FEF) || (unit >= 0xAC00 && unit <= 0xD7A3);
    }

    mark(text, font, color) {
        return new LoomClusterText([new LoomClusterTextRun(text, new LoomClusterStyle(font, color))], this.shaper).breaker().rest(0, null);
    }

    style(location, effectiveRange) {
        const run = this.runs.findIndex(r => NSLocationInRange(location, r.range));
        if (run < 0) return null;
        effectiveRange.value = this.runs[run].range;
        return this.styles[run];
    }

    forEachStyle(range, body) {
        const n = Math.min(this.runs.length, this.styles.length);
        for (let i = 0; i < n; i++) {
            const part = NSIntersectionRange(this.runs[i].range, range);
            if (part.length > 0) body(part, this.styles[i]);
        }
    }

    lineBreaker(offset) { return this.breaker(); }

    ellipsis(font, color) { return this.mark('\u2026', font, color); }

    foregroundColor(location, effectiveRange) {
        return this.style(location, effectiveRange)?.color ?? null;
    }

    forEachDecorationRun(range, body) {
        this.forEachStyle(range, (part, style) => {
            body(part, new LoomDecorationRun(style.font, style.color, style.strikethrough, style.underline));
        });
    }
}

export const LoomShapedLine = LoomClusterLine;
