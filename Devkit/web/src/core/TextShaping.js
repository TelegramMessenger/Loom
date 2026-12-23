import { LoomClusterLine } from './ClusterLine.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomLineMetrics {
    constructor(width, trailingWhitespace, ascent, descent, leading) {
        this.width = width;
        this.trailingWhitespace = trailingWhitespace;
        this.ascent = ascent;
        this.descent = descent;
        this.leading = leading;
    }
    clone() { return new LoomLineMetrics(this.width, this.trailingWhitespace, this.ascent, this.descent, this.leading); }
    equals(o) {
        return o instanceof LoomLineMetrics && this.width === o.width && this.trailingWhitespace === o.trailingWhitespace
            && this.ascent === o.ascent && this.descent === o.descent && this.leading === o.leading;
    }

    get inkWidth() { return this.width - this.trailingWhitespace; }
}

export class LoomLineCaret {
    constructor(primary, secondary) {
        this.primary = primary;
        this.secondary = secondary;
    }
    clone() { return new LoomLineCaret(this.primary, this.secondary); }
    equals(o) { return o instanceof LoomLineCaret && this.primary === o.primary && this.secondary === o.secondary; }
}

export class LoomLineExtent {
    constructor(minX, maxX) {
        this.minX = minX;
        this.maxX = maxX;
    }
    clone() { return new LoomLineExtent(this.minX, this.maxX); }
    equals(o) { return o instanceof LoomLineExtent && this.minX === o.minX && this.maxX === o.maxX; }

    union(other) { return new LoomLineExtent(smin(this.minX, other.minX), smax(this.maxX, other.maxX)); }
}

export class LoomLineCluster {
    constructor(location, extent) {
        this.location = location;
        this.extent = extent;
    }
    clone() { return new LoomLineCluster(this.location, this.extent.clone()); }
    equals(o) { return o instanceof LoomLineCluster && this.location === o.location && this.extent.equals(o.extent); }
}

export class LoomLineRun {
    constructor(range, extent, isRightToLeft, isToken = false) {
        this.range = range;
        this.extent = extent;
        this.isRightToLeft = isRightToLeft;
        this.isToken = isToken;
    }
    clone() { return new LoomLineRun(this.range, this.extent?.clone() ?? null, this.isRightToLeft, this.isToken); }
    equals(o) {
        return o instanceof LoomLineRun && this.range.location === o.range.location && this.range.length === o.range.length
            && (this.extent == null ? o.extent == null : this.extent.equals(o.extent))
            && this.isRightToLeft === o.isRightToLeft && this.isToken === o.isToken;
    }
}

export class LoomLineGeometry {
    offsets(range, text) {
        return { start: this.caret(range.location).primary, end: this.caret(range.location + range.length).primary };
    }

    static adopt(Type) {
        const proto = Type.prototype;
        if (typeof proto.offsets !== 'function') proto.offsets = LoomLineGeometry.prototype.offsets;
        return Type;
    }
}

export class LoomRunGlyph {
    constructor(index, x, advance) {
        this.index = index;
        this.x = x;
        this.advance = advance;
    }
    clone() { return new LoomRunGlyph(this.index, this.x, this.advance); }
    equals(o) { return o instanceof LoomRunGlyph && this.index === o.index && this.x === o.x && this.advance === o.advance; }
}

export const LoomClusteredRun = Object.freeze({ protocol: 'LoomClusteredRun', requirements: Object.freeze(['characterRange', 'stringIndices']) });
export const LoomGlyphRun = Object.freeze({ protocol: 'LoomGlyphRun', requirements: Object.freeze(['isRightToLeft', 'isToken', 'glyphs']) });
export const LoomLineBreaking = Object.freeze({ protocol: 'LoomLineBreaking', requirements: Object.freeze(['suggestedCount', 'clusterEnd', 'line', 'rest', 'truncated']) });
export const LoomParagraphText = Object.freeze({ protocol: 'LoomParagraphText', requirements: Object.freeze(['length', 'firstFont', 'lineBreaker', 'ellipsis', 'foregroundColor', 'forEachDecorationRun']) });

export class LoomDecorationRun {
    constructor(font, color, strikethrough, underline) {
        this.font = font;
        this.color = color;
        this.strikethrough = strikethrough;
        this.underline = underline;
    }
}

export function install() {
    LoomLineGeometry.adopt(LoomClusterLine);
}
