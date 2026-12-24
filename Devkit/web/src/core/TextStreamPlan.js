import { CGRect } from './geometry.js';
import { LoomCurve, LoomCurveKind } from './Motion.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

let leaving = null;

export class LoomTextStreamPlan {
    static edgeWidth = 26;
    static fadeOut = 0.12;
    static fadeIn = 0.06;
    static get leaving() { return leaving ??= new LoomCurve(LoomCurveKind.timing('easeOut'), LoomTextStreamPlan.fadeOut, 0); }

    constructor(size, outset, start, interrupted) {
        this.start = start;
        this.outset = outset.width;
        this.interrupted = interrupted;
        this.end = size.width + outset.width + LoomTextStreamPlan.edgeWidth;
        this.wait = interrupted ? 0 : 0.13;
        this.duration = smin(0.5, smax(0.22, (this.end - start) / 420));
        this.cover = new CGRect(-outset.width, -outset.height, this.end + outset.width + LoomTextStreamPlan.edgeWidth, size.height + outset.height * 2);
    }

    clone() { return this; }

    get from() { return this.start + this.outset; }
    get to() { return this.end + this.outset; }
    get solid() { return new CGRect(0, 0, this.to, this.cover.height); }
    get edge() { return new CGRect(this.to, 0, LoomTextStreamPlan.edgeWidth, this.cover.height); }
    get curve() { return new LoomCurve(LoomCurveKind.bezier(0.3, 0.1, 0.4, 1), this.duration, this.wait); }

    static visiblePrefix(width, outset) { return width - outset.width; }

    static advance(origin, caret, width) { return smin(width, smax(0, origin + caret)); }

    static suffix(size, prefix, outset) {
        return new CGRect(prefix, -outset.height, size.width + outset.width - prefix, size.height + outset.height * 2);
    }

    static outgoing(elapsed) { return 1 - LoomTextStreamPlan.leaving.progress(elapsed); }

    isRunning(elapsed) { return elapsed < this.wait + this.duration; }

    visiblePrefix(elapsed) { return this.start + (this.end - this.start) * this.curve.progress(elapsed); }

    opacity(x, elapsed) {
        const passed = (x - this.visiblePrefix(elapsed)) / LoomTextStreamPlan.edgeWidth;
        if (!(passed > 0)) return 1;
        return smax(0, 1 - passed) * (this.interrupted ? 1 : smin(1, smax(0, (elapsed - this.wait) / LoomTextStreamPlan.fadeIn)));
    }
}
