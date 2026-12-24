import { LoomCurve, LoomCurveKind } from './Motion.js';
import { rounded } from './swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomScrollNavigationPlan {
    static settle = 9.23;
    static settleTolerance = 0.5;
    static trailPadding = 0.05;

    constructor(origin, far, settleMayNear, resetsResiduals, farFrom, nearFromPosition, trailFrom, trailUntil, isBottomTarget) {
        this.origin = origin;
        this.far = far;
        this.settleMayNear = settleMayNear;
        this.resetsResiduals = resetsResiduals;
        this.farFrom = farFrom;
        this.nearFromPosition = nearFromPosition;
        this.trailFrom = trailFrom;
        this.trailUntil = trailUntil;
        this.isBottomTarget = isBottomTarget;
    }

    clone() {
        return new LoomScrollNavigationPlan(this.origin, this.far, this.settleMayNear, this.resetsResiduals, this.farFrom,
            this.nearFromPosition, this.trailFrom, this.trailUntil, this.isBottomTarget);
    }

    equals(o) {
        return o instanceof LoomScrollNavigationPlan && this.origin === o.origin && this.far === o.far &&
            this.settleMayNear === o.settleMayNear && this.resetsResiduals === o.resetsResiduals && this.farFrom === o.farFrom &&
            this.nearFromPosition === o.nearFromPosition && this.trailFrom === o.trailFrom && this.trailUntil === o.trailUntil &&
            this.isBottomTarget === o.isBottomTarget;
    }

    static spring(duration) {
        const w = LoomScrollNavigationPlan.settle / smax(0.05, duration);
        return new LoomCurve(LoomCurveKind.spring(1, w * w, 2 * w), duration, 0);
    }

    static maxOffset(contentHeight, viewportHeight) {
        return smax(0, contentHeight - viewportHeight);
    }

    static clampedTarget(y, maxOffset) {
        return smin(smax(0, y), maxOffset);
    }

    static shouldIgnoreUnanimatedOverscroll(animated, overscrollY, currentOffset, target, maxOffset) {
        return !animated && overscrollY !== 0 &&
            Math.abs(target - smin(smax(0, currentOffset), maxOffset)) <= LoomScrollNavigationPlan.settleTolerance;
    }

    static isSettled(currentOffset, target) {
        return Math.abs(currentOffset - target) <= LoomScrollNavigationPlan.settleTolerance;
    }

    static plan(oldOffset, presentedOffset, target, viewportHeight, maxOffset, replacing, contentPositionY, duration, now) {
        const distance = Math.abs(presentedOffset - target);
        const origin = replacing ? presentedOffset : oldOffset;
        const far = distance > viewportHeight;
        const isBottomTarget = target >= maxOffset - LoomScrollNavigationPlan.settleTolerance;
        const settleMayNear = far && isBottomTarget && distance <= 2 * viewportHeight;
        const resetsResiduals = replacing || (far && !settleMayNear);
        const farFrom = smin(smax(0, presentedOffset < target ? target - viewportHeight : target + viewportHeight), maxOffset);
        const trailFrom = far && !settleMayNear ? farFrom : origin;
        const nearFromPosition = replacing ? -presentedOffset : contentPositionY;
        return new LoomScrollNavigationPlan(origin, far, settleMayNear, resetsResiduals, farFrom, nearFromPosition, trailFrom,
            now + duration + LoomScrollNavigationPlan.trailPadding, isBottomTarget);
    }

    resolvedAfterSettle(presentedOffset, settledOffset, viewportHeight) {
        if (!this.settleMayNear) return this.far;
        return Math.abs(presentedOffset - settledOffset) > viewportHeight;
    }

    startPosition(resolvedFar) {
        return resolvedFar ? -this.farFrom : this.nearFromPosition;
    }

    static displacement(from, to, contentsScale) {
        const scale = smax(1, contentsScale);
        return (rounded(from * scale) - rounded(to * scale)) / scale;
    }

    static remainingDuration(deadline, now, fallbackDuration) {
        return deadline !== null && deadline !== undefined ? deadline - now : fallbackDuration;
    }

    static flightRemaining(end, now) {
        return smax(0, end - now);
    }
}
