import { CGPoint } from './geometry.js';
import { LoomCurve, LoomCurveKind } from './Motion.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';

function smax(x, y) { return y >= x ? y : x; }

let fadeCurveCache = null;

export class LoomCheckboxMotionPlan {
    static get fadeDuration() { return 0.2; }
    static get scaleDuration() { return 0.3; }
    static get mass() { return 5; }
    static get stiffness() { return 900; }
    static get damping() { return 88; }
    static get hiddenScale() { return 0.2; }
    static get maxCachedPivots() { return 16; }
    static get fadeCurve() {
        return fadeCurveCache ??= new LoomCurve(LoomCurveKind.timing('easeOut'), LoomCheckboxMotionPlan.fadeDuration, 0);
    }

    static hiddenTransform(pivot) {
        return LoomTransform3D.scale(LoomCheckboxMotionPlan.hiddenScale, pivot);
    }

    static pivot(imageSize, scale) {
        if (!(Number.isFinite(scale) && scale > 0 && Number.isFinite(imageSize.width) && Number.isFinite(imageSize.height))) return CGPoint.zero;
        const halfW = imageSize.width / 2;
        const halfH = imageSize.height / 2;
        return new CGPoint(Math.floor(halfW * scale) / scale - halfW, Math.floor(halfH * scale) / scale - halfH);
    }

    static springSpeed(settlingDuration) {
        const scaleDuration = LoomCheckboxMotionPlan.scaleDuration;
        if (!(Number.isFinite(settlingDuration) && settlingDuration > 0 && scaleDuration > 0)) return 1;
        return Math.fround(settlingDuration / scaleDuration);
    }

    static shouldResetCache(currentCount) {
        return currentCount >= LoomCheckboxMotionPlan.maxCachedPivots;
    }

    static isMoving(isOn, elapsed) {
        return elapsed < (isOn ? LoomCheckboxMotionPlan.scaleDuration : LoomCheckboxMotionPlan.fadeDuration);
    }

    static pose(from, isOn, elapsed, spring) {
        const clamped = smax(0, elapsed);
        const targetOpacity = isOn ? 1.0 : 0.0;
        const targetScale = isOn ? 1.0 : LoomCheckboxMotionPlan.hiddenScale;
        const left = clamped < LoomCheckboxMotionPlan.scaleDuration ? spring.remaining(clamped) : 0;
        return {
            opacity: from.opacity + (targetOpacity - from.opacity) * LoomCheckboxMotionPlan.fadeCurve.progress(clamped),
            scale: targetScale + (from.scale - targetScale) * left,
        };
    }
}
