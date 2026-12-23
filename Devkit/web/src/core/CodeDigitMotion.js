import { CGPoint, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { LoomCurve, LoomCurveKind, LoomSpringCurve } from './Motion.js';
import { LoomCodeCells } from './CodeEntry.js';
import { PixelPivot } from '../geometry/PixelPivot.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomCodeDigitMotionPose {
    constructor(rise, scale, opacity) {
        this.rise = rise;
        this.scale = scale;
        this.opacity = opacity;
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomCodeDigitMotionPose && this.rise === o.rise && this.scale === o.scale && this.opacity === o.opacity; }
}

const top = 7, rise = 5, smallest = 0.1, least = 0.01;
let ease = null, spring = null, growth = null;

export class LoomCodeDigitMotion {
    static Pose = LoomCodeDigitMotionPose;

    static get ease() { return ease ??= new LoomCurve(LoomCurveKind.timing('easeOut'), 0.2, 0); }
    static get spring() { return spring ??= new LoomCurve(LoomCurveKind.spring(5, 900, 88), 0.2, 0); }
    static get growth() { return growth ??= LoomSpringCurve.init$mass$stiffness$damping$settlingIn(5, 900, 88, LoomCodeDigitMotion.spring.duration); }

    constructor(size, scale) {
        this.frame = new CGRect(rounded((LoomCodeCells.side - size.width) / 2), top, size.width, size.height);
        this.pivot = PixelPivot.init$size$scale(size, scale);
    }

    clone() { return this; }

    get start() { return new CGPoint(this.frame.minX, this.frame.minY + rise); }
    get small() { return this.pivot.scaled(smallest); }
    get full() { return this.pivot.scaled(1); }
    get gone() { return this.pivot.scaled(least); }

    static springSpeed(settling) { return Math.fround(settling / LoomCodeDigitMotion.spring.duration); }

    static entering(elapsed) {
        if (!(elapsed < LoomCodeDigitMotion.ease.duration)) return new LoomCodeDigitMotionPose(0, 1, 1);
        const shown = LoomCodeDigitMotion.ease.progress(elapsed), left = LoomCodeDigitMotion.growth.remaining(smax(0, elapsed));
        return new LoomCodeDigitMotionPose(rise * (1 - shown), 1 - (1 - smallest) * left, shown);
    }

    static leaving(elapsed, opacity = 1) {
        const gone = LoomCodeDigitMotion.ease.progress(elapsed);
        return new LoomCodeDigitMotionPose(0, 1 - (1 - least) * gone, opacity * (1 - gone));
    }
}
