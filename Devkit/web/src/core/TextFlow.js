import { CGPoint, CGSize } from './geometry.js';
import { Int, rounded } from './swift.js';
import { Align } from './Style.js';
import { LoomTextBaseline } from './TextBaseline.js';
import { LoomClusterLine, LoomClusterBreaker } from './ClusterLine.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export const LoomFlowLine = Object.freeze({ protocol: 'LoomFlowLine', requirements: Object.freeze(['flowWidth', 'flowsRightToLeft']) });

function flowLine(breaker, start, count) {
    return typeof breaker.line$at$count === 'function' ? breaker.line$at$count(start, count) : breaker.line(start, count);
}

export class LoomFlowBreaking {
    balancedWidth(width) {
        const lines = (width, limit) => {
            let start = 0, count = 0;
            while (start < this.length && count <= limit) {
                start += this.count(start, width);
                count += 1;
            }
            return count;
        };
        const target = lines(width, Int.max);
        if (!(target > 1 && width < Number.MAX_VALUE)) return width;
        let low = 1;
        let high = width;
        while (high - low > 1) {
            const middle = Math.floor((low + high) / 2);
            if (!(middle > low)) break;
            if (lines(middle, target) > target) low = middle; else high = middle;
        }
        return high;
    }

    static adopt(Type) {
        const proto = Type.prototype;
        if (typeof proto.balancedWidth !== 'function') proto.balancedWidth = LoomFlowBreaking.prototype.balancedWidth;
        return Type;
    }
}

export class LoomLineGrid {
    constructor(lineHeight = 0, spacing = 0, lift = 0, fixedBaseline = null) {
        this.lineHeight = lineHeight;
        this.spacing = spacing;
        this.lift = lift;
        this.fixedBaseline = fixedBaseline;
    }

    static init$font$height$spacing$fixedHeight(font, height, spacing, fixedHeight) {
        if (fixedHeight != null) return LoomLineGrid.init$ascent$descent$fixedHeight(font.lineAscent, font.lineDescent, fixedHeight);
        return LoomLineGrid.init$height$spacing$lift(height, spacing, LoomTextBaseline.lift(font, height, spacing));
    }

    static init$height$spacing$lift(height, spacing, lift = 0) {
        return new LoomLineGrid(height, spacing, lift, null);
    }

    static init$ascent$descent$fixedHeight(ascent, descent, fixedHeight) {
        return new LoomLineGrid(fixedHeight, 0, 0, (fixedHeight - (ascent + descent)) / 2 + ascent);
    }

    clone() { return new LoomLineGrid(this.lineHeight, this.spacing, this.lift, this.fixedBaseline); }
    equals(o) {
        return o instanceof LoomLineGrid && this.lineHeight === o.lineHeight && this.spacing === o.spacing && this.lift === o.lift
            && this.fixedBaseline === o.fixedBaseline;
    }

    get advance() { return this.lineHeight + this.spacing; }

    baseline(line) {
        if (this.fixedBaseline != null) return rounded((line * this.lineHeight + this.fixedBaseline) * 2) / 2;
        const before = line === 0 ? 0 : line * this.lineHeight + (line - 1) * this.spacing;
        return Math.floor(before + this.lineHeight - this.spacing * 2) + (line > 0 ? this.spacing : 0) + this.lift;
    }
}

export class LoomTextFlow {
    constructor(grid, width) {
        this.lines = [];
        this.origins = [];
        this.truncated = false;
        this.truncationSource = null;
        this.start = 0;
        this.grid = grid;
        this.width = width;
        this.widest = 0;
        this.height = 0;
    }

    clone() {
        const f = Object.assign(Object.create(LoomTextFlow.prototype), this);
        f.lines = this.lines.slice();
        f.origins = this.origins.slice();
        return f;
    }

    get size() {
        return new CGSize(Math.ceil(this.widest), this.lines.length === 0 ? this.grid.advance : this.height);
    }

    reuse(known, next) {
        for (const line of known) this.append(line, 0);
        this.start = next;
    }

    wrap(breaker, breakWidth, firstIndent = 0, limit = Int.max, clips = false, fit) {
        while (this.start < breaker.length) {
            const indent = this.lines.length === 0 ? firstIndent : 0;
            const lineWidth = breakWidth - indent;
            const count = breaker.count(this.start, lineWidth);
            const isLast = this.lines.length + 1 === limit && this.start + count < breaker.length;
            if (isLast) this.truncated = true;
            if (isLast && !clips) {
                const fitted = fit(this.start, count, lineWidth);
                this.truncationSource = fitted.source;
                this.append(fitted.line, indent);
            } else {
                this.append(flowLine(breaker, this.start, count), indent);
            }
            this.start += count;
            if (this.lines.length >= limit) break;
        }
    }

    align(align, natural = false) {
        this.origins = LoomTextFlow.aligned(this.lines, this.origins, this.size.width, align, natural);
    }

    static aligned(lines, origins, width, align, natural) {
        if (!(align !== Align.start || natural)) return origins;
        const n = smin(lines.length, origins.length);
        const out = [];
        for (let i = 0; i < n; i++) {
            const line = lines[i], origin = origins[i];
            if (!(!natural || line.flowsRightToLeft)) { out.push(origin); continue; }
            const free = width - line.flowWidth - origin.x;
            out.push(new CGPoint(origin.x + (align === Align.center ? free / 2 : free), origin.y));
        }
        return out;
    }

    append(line, indent) {
        this.widest = smax(this.widest, smin(this.width, smin(this.width, line.flowWidth) + indent));
        this.origins.push(new CGPoint(indent, this.grid.baseline(this.lines.length)));
        this.lines.push(line);
        this.height += this.grid.advance;
    }
}

export function install() {
    Object.defineProperties(LoomClusterLine.prototype, {
        flowWidth: { configurable: true, get() { return this.metrics.inkWidth; } },
        flowsRightToLeft: { configurable: true, get() { return this.containsRightToLeft; } },
    });

    const breaker = LoomClusterBreaker.prototype;
    const lineWithOffset = breaker.line$at$count$offset ?? breaker.line;
    const restWithOffset = breaker.rest$at$offset ?? breaker.rest;
    Object.assign(breaker, {
        count(start, width) {
            const count = this.suggestedCount(start, width);
            return count > 0 ? count : this.clusterEnd(start, width) - start + 1;
        },
        line$at$count(start, count) { return lineWithOffset.call(this, start, count, null); },
        rest$at(start) { return restWithOffset.call(this, start, null); },
    });
    LoomFlowBreaking.adopt(LoomClusterBreaker);
    if (LoomClusterBreaker.Measurer) LoomFlowBreaking.adopt(LoomClusterBreaker.Measurer);
}
