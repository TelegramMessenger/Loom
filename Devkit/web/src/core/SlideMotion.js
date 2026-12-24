import { LoomCurve, LoomCurveKind } from './Motion.js';
import { LoomPagingState } from './PagingState.js';

export class LoomSlideMotion {
    static mass = 3;
    static stiffness = 1000;
    static damping = 500;
    static springDuration = 0.5;
    static stripDuration = 0.35;

    static curve(duration) {
        const S = LoomSlideMotion;
        return new LoomCurve(LoomCurveKind.spring(S.mass, S.stiffness, S.damping, S.springDuration), duration, 0);
    }

    static duration(pages) {
        return pages ? LoomPagingState.settleDuration : LoomSlideMotion.stripDuration;
    }
}
