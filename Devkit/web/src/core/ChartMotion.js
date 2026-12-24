import { ClosedRange, eq } from './swift.js';

export class ChartMotionPieHover {
    constructor(sliceCount, slice) {
        this.sliceCount = sliceCount;
        this.slice = slice ?? null;
    }
    clone() { return this; }
    equals(o) { return o instanceof ChartMotionPieHover && o.sliceCount === this.sliceCount && o.slice === this.slice; }

    pop(index) { return index === this.slice ? 1 : 0; }
    get pops() {
        const out = [];
        for (let i = 0; i < this.sliceCount; i++) out.push(this.pop(i));
        return out;
    }
}

function distance(a, b) {
    return Math.max(Math.abs(a.lowerBound - b.lowerBound), Math.abs(a.upperBound - b.upperBound));
}

function differs(current, target) {
    return distance(current, target) > Math.max(1e-6, target.upperBound - target.lowerBound) * 0.002;
}

function interpolate(a, b, t) {
    const lower = a.lowerBound + (b.lowerBound - a.lowerBound) * t;
    const upper = a.upperBound + (b.upperBound - a.upperBound) * t;
    return new ClosedRange(lower, Math.max(lower + 1e-9, upper));
}

export class ChartMotion {
    static PieHover = ChartMotionPieHover;

    constructor() {
        this.range = null;
        this.weights = [];
        this.targetWeights = [];
        this.left = new ClosedRange(0, 1);
        this.right = null;
        this.piePop = [];
        this.targetLeft = new ClosedRange(0, 1);
        this.targetRight = null;
    }

    clone() {
        const c = new ChartMotion();
        c.range = this.range;
        c.weights = this.weights.slice();
        c.targetWeights = this.targetWeights.slice();
        c.left = this.left;
        c.right = this.right;
        c.piePop = this.piePop.slice();
        c.targetLeft = this.targetLeft;
        c.targetRight = this.targetRight;
        return c;
    }

    equals(o) {
        return o instanceof ChartMotion && eq(this.range, o.range) && eq(this.weights, o.weights) && eq(this.targetWeights, o.targetWeights)
            && eq(this.left, o.left) && eq(this.right, o.right) && eq(this.piePop, o.piePop) && eq(this.targetLeft, o.targetLeft)
            && eq(this.targetRight, o.targetRight);
    }

    startRange(range) { this.range = range; }

    clearRange() { this.range = null; }

    aimWeights(visible) {
        this.targetWeights = visible.map(v => (v ? 1 : 0));
        if (this.weights.length !== this.targetWeights.length) this.weights = this.targetWeights.slice();
    }

    aimScales(left, right) {
        this.targetLeft = left;
        this.targetRight = right ?? null;
    }

    snapPie(hover) { this.piePop = hover.pops; }

    fitPie(hover) {
        if (this.piePop.length !== hover.sliceCount) this.snapPie(hover);
    }

    settle(pie = null) {
        this.range = null;
        this.weights = this.targetWeights.slice();
        this.left = this.targetLeft;
        this.right = this.targetRight;
        if (pie != null) this.snapPie(pie);
    }

    isMoving(targetRange, pie) {
        if (this.range !== null && distance(this.range, targetRange) > 0.0001) return true;
        if (this.weights.length === this.targetWeights.length) {
            for (let i = 0; i < this.weights.length; i++) if (Math.abs(this.weights[i] - this.targetWeights[i]) > 0.002) return true;
        }
        if (differs(this.left, this.targetLeft)) return true;
        if (this.right !== null && this.targetRight !== null && differs(this.right, this.targetRight)) return true;
        if (pie != null && this.piePop.length === pie.sliceCount) {
            for (let i = 0; i < this.piePop.length; i++) if (Math.abs(this.piePop[i] - pie.pop(i)) > 0.005) return true;
        }
        return false;
    }

    advance(elapsed, targetRange, pie) {
        const factor = 1 - Math.exp(-Math.min(0.05, Math.max(0.001, elapsed)) * 18);
        if (this.range !== null) this.range = interpolate(this.range, targetRange, factor);
        for (let i = 0; i < this.weights.length; i++) {
            if (!(i < this.targetWeights.length)) continue;
            this.weights[i] += (this.targetWeights[i] - this.weights[i]) * factor;
        }
        this.left = interpolate(this.left, this.targetLeft, factor);
        const targetRight = this.targetRight;
        this.right = targetRight !== null ? interpolate(this.right ?? targetRight, targetRight, factor) : null;
        if (pie != null && this.piePop.length === pie.sliceCount) {
            for (let i = 0; i < this.piePop.length; i++) this.piePop[i] += (pie.pop(i) - this.piePop[i]) * factor;
        }
        if (!this.isMoving(targetRange, pie)) this.settle(pie);
    }
}
