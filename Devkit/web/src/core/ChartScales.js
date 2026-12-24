import { ChartType, ChartYTick } from './ChartTypes.js';
import { ChartMath } from './ChartMath.js';
import { eq } from './swift.js';

export class ChartScales {
    constructor(data, type, options, visible, weights = null, range, plotHeight) {
        const window = ChartMath.verticalScaleWindow(data.x, range, type.usesTrailingBuckets ? data.stepInterval : 0);
        const limits = ChartMath.visibleYRange(data, type, visible, weights, window, options.dualAxis);
        const single = ChartMath.verticalScale(limits.left, plotHeight, type === ChartType.percent);
        if (limits.right !== null) {
            const limit = limits.right;
            const aligned = ChartMath.alignedVerticalScales(
                single,
                ChartMath.verticalScale(limit, plotHeight),
                visible.length > 0 ? visible[0] : true,
                visible.length > 1 ? visible[1] : true,
            );
            this.left = aligned.left;
            this.right = aligned.right;
        } else {
            this.left = single;
            this.right = null;
        }
        this.currency = options.currency;
        this.rate = options.rate;
    }

    clone() { return this; }

    equals(o) {
        return o instanceof ChartScales && this.left.equals(o.left) && eq(this.right, o.right) && this.currency === o.currency &&
            this.rate === o.rate;
    }

    get leftTicks() {
        return ChartMath.verticalTicks(this.left, this.left.range, this.currency);
    }

    get rightTicks() {
        if (!(this.currency.length !== 0 && this.rate > 0)) {
            return this.right !== null ? ChartMath.verticalTicks(this.right, this.right.range) : [];
        }
        const converted = ChartMath.verticalTicks(this.left, this.left.range, this.currency, this.rate);
        if (this.right === null) return converted;
        const range = this.right.range;
        const span = range.upperBound - range.lowerBound;
        return converted.map(t => new ChartYTick(range.lowerBound + t.normalizedY * span, t.normalizedY, t.label));
    }
}
