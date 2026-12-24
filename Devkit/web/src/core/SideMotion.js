import { LoomTiming } from './Motion.js';
import { eq } from './swift.js';

export class LoomSideMotion {
    constructor(side, animation, curve) {
        const own = LoomSideMotion.timing$ofSide(side.curve);
        if (side.duration !== null && side.duration !== undefined) {
            this.duration = side.duration;
            this.timing = own ?? LoomTiming.named('easeInOut');
        } else {
            this.duration = LoomSideMotion.isSoft(side.name) ? 0.3 : LoomSideMotion.duration(animation);
            this.timing = own ?? LoomSideMotion.timing$ofView(curve);
        }
    }

    equals(o) { return o instanceof LoomSideMotion && this.duration === o.duration && eq(this.timing, o.timing); }

    static duration(animation) {
        return animation > 0 ? animation : 0.2;
    }

    static timing$ofView(curve) {
        const kind = curve?.kind ?? null;
        if (kind === null) return LoomTiming.named('easeInOut');
        switch (kind.$) {
            case 'timing': return LoomTiming.named(kind._0);
            case 'bezier': return LoomTiming.bezier(kind._0, kind._1, kind._2, kind._3);
            default: return LoomTiming.named('easeInOut');
        }
    }

    static isSoft(name) {
        return name === 'softGrow' || name === 'softGrowHold' || name === 'softShrink' || name === 'nativeSoftGrow' || name === 'nativeSoftShrink';
    }

    static timing$ofSide(curve) {
        switch (curve?.rawValue ?? null) {
            case 'linear': return LoomTiming.named('linear');
            case 'easeIn': return LoomTiming.named('easeIn');
            case 'easeOut': return LoomTiming.named('easeOut');
            case 'easeOutCirc': return LoomTiming.bezier(0, 0.55, 0.45, 1);
            case 'easeInOut': return LoomTiming.named('easeInOut');
            default: return null;
        }
    }
}
