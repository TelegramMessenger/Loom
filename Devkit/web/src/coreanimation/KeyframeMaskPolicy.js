import { CGPoint } from '../core/geometry.js';

export class MaskAnimationBeginTimePlan {
    constructor(beginTime, fillModeBackwards) {
        this.beginTime = beginTime;
        this.fillModeBackwards = fillModeBackwards;
    }
    equals(o) { return o instanceof MaskAnimationBeginTimePlan && this.beginTime === o.beginTime && this.fillModeBackwards === o.fillModeBackwards; }
}

export class LoomKeyframeMaskPolicy {
    static matrixKey = 'loom.kf.matrix';
    static maskKey = 'loom.kf.maskRect';
    static maskName = 'loom.kf.mask';
    static marker = 'loom.kf.matrix';
    static serialKey = 'loom.kf.serial';
    static startKey = 'loom.kf.start';
    static vertices = 12;

    static anchorPoint(bounds, normalized) {
        return new CGPoint(bounds.minX + normalized.x * bounds.width, bounds.minY + normalized.y * bounds.height);
    }

    static usesPoseMatrices(poseCount, rectCount) {
        return poseCount === rectCount;
    }

    static translationOffset(xs, ys, index) {
        const dx = xs !== null ? xs[index] : 0;
        const dy = ys !== null ? ys[index] : 0;
        if (!(dx !== 0 || dy !== 0)) return null;
        return new CGPoint(dx, dy);
    }

    static zRowConjugation(m31, m32, m34, scale, pivot) {
        const sx = scale.width === 0 ? 1 : scale.width;
        const sy = scale.height === 0 ? 1 : scale.height;
        return { m31: m31 * sx + m34 * pivot.x, m32: m32 * sy + m34 * pivot.y };
    }

    static canReuseDetachedMask(sourceSerial, detachedSerial, detachedSize, targetSize) {
        return sourceSerial === detachedSerial && detachedSize.equals(targetSize);
    }

    static flipTransformParameters(flips, height) {
        return flips ? { a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height } : { a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0 };
    }

    static animationBeginTimePlan(beginTime, storedStart) {
        if (beginTime !== 0) return new MaskAnimationBeginTimePlan(beginTime, false);
        if (storedStart !== null) return new MaskAnimationBeginTimePlan(storedStart, true);
        return new MaskAnimationBeginTimePlan(null, false);
    }
}
