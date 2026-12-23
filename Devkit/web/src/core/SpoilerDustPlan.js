import { CGRect, CGSize } from './geometry.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);
const f32 = Math.fround;

const FreezeProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const k of Object.keys(this)) if (this[k] !== o[k]) return false;
        return true;
    },
};
export const SpoilerDustPlanFreezeStep = Object.freeze({
    pause(speed, timeOffset) { return Object.assign(Object.create(FreezeProto), { $: 'pause', speed, timeOffset }); },
    resetBeforeResume(pausedOffset, speed, timeOffset, beginTime) {
        return Object.assign(Object.create(FreezeProto), { $: 'resetBeforeResume', pausedOffset, speed, timeOffset, beginTime });
    },
});

export class SpoilerDustPlan {
    static FreezeStep = SpoilerDustPlanFreezeStep;

    static speckleAlpha = Object.freeze([
        73, 230, 230, 73,
        230, 255, 255, 230,
        230, 255, 255, 231,
        74, 231, 228, 74,
    ]);

    static speckleGray = Object.freeze([
        255, 254, 254, 255,
        254, 255, 255, 254,
        254, 255, 255, 254,
        255, 254, 255, 255,
    ]);

    static maxBirthRate = 100000;
    static wordDensity = f32(0.35);
    static wordInset = 2;
    static attractorFalloffFactor = -0.5;

    static shimmerInitialLocations = Object.freeze([0.0, 0.15, 0.3]);
    static shimmerFromLocations = Object.freeze([-0.6, -0.3, 0.0]);
    static shimmerToLocations = Object.freeze([1.0, 1.3, 1.6]);

    static specklePixels(gray = SpoilerDustPlan.speckleGray, alpha = SpoilerDustPlan.speckleAlpha) {
        const count = smin(gray.length, alpha.length);
        const data = new Array(count * 2).fill(0);
        for (let i = 0; i < count; i++) {
            data[i * 2] = gray[i];
            data[i * 2 + 1] = alpha[i];
        }
        return data;
    }

    static wordUpdate(rect) {
        const word = new CGRect(0, 0, rect.size.width, rect.size.height).insetBy(SpoilerDustPlan.wordInset, SpoilerDustPlan.wordInset);
        const area = word.isNull ? 0 : f32(word.width * word.height);
        return { wordRect: word.isNull ? CGRect.zero : word, birthRate: smin(SpoilerDustPlan.maxBirthRate, f32(area * SpoilerDustPlan.wordDensity)) };
    }

    static attractor(size) {
        const radius = smax(size.width, size.height);
        return { radius, falloff: radius * SpoilerDustPlan.attractorFalloffFactor };
    }

    static mediaBirthRate(size, density, cap, lifetime) {
        return smin(smin(SpoilerDustPlan.maxBirthRate, f32(f32(size.width * size.height) * density)), cap != null ? f32(cap / lifetime) : Infinity);
    }

    static freezeStep(frozen, currentlyFrozen, currentLocalTime, currentOffset) {
        if (frozen === currentlyFrozen) return null;
        if (frozen) return SpoilerDustPlanFreezeStep.pause(0, currentLocalTime());
        return SpoilerDustPlanFreezeStep.resetBeforeResume(currentOffset, 1, 0, 0);
    }

    static resumedBeginTime(localTimeAfterReset, pausedOffset) {
        return localTimeAfterReset - pausedOffset;
    }
}
