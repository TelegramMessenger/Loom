import { RadialProgressTrack, RadialProgressCurve } from './RadialProgressTrack.js';

export class RadialProgressRingMotion {
    static progressDuration = 0.2;
    static alphaDuration = 0.22;
    static handoffDuration = 0.3;

    constructor() {
        this.targetProgress = 0;
        this.displayedProgress = 0;
        this.alpha = 0;
        this.progressTrack = null;
        this.alphaTrack = null;
    }

    clone() { return Object.assign(new RadialProgressRingMotion(), this); }

    get isAnimating() { return this.progressTrack !== null || this.alphaTrack !== null; }

    setFetching(progress, force, entering, clockwise, animated, preserveFadeIn, time) {
        const Self = RadialProgressRingMotion;
        if (force) {
            this.displayedProgress = progress;
        } else if (entering && !animated) {
            this.displayedProgress = 0;
        }
        const difference = progress - this.displayedProgress;
        if ((clockwise && difference > 0) || (!clockwise && difference !== 0)) {
            this.progressTrack = new RadialProgressTrack(this.displayedProgress, progress, time, 0, Self.progressDuration, RadialProgressCurve.linear);
        } else {
            this.progressTrack = null;
            this.displayedProgress = progress;
        }
        this.targetProgress = progress;
        if (animated && this.alpha < 1) {
            this.alphaTrack = new RadialProgressTrack(this.alpha, 1, time, 0, Self.alphaDuration, RadialProgressCurve.easeOut);
        } else if (!(preserveFadeIn && (this.alphaTrack?.to ?? 0) >= 1)) {
            this.alphaTrack = null;
            this.alpha = 1;
        }
    }

    setIdle(returningToRemote, animated, time) {
        const Self = RadialProgressRingMotion;
        this.targetProgress = 0;
        if (animated && this.alpha > 0) {
            const progressDuration = returningToRemote ? Self.handoffDuration : Self.progressDuration;
            const delay = returningToRemote ? 0.08 : Self.progressDuration * 0.6;
            this.progressTrack = new RadialProgressTrack(this.displayedProgress, returningToRemote ? 0 : 1, time, 0, progressDuration, RadialProgressCurve.easeOut);
            this.alphaTrack = new RadialProgressTrack(this.alpha, 0, time, delay, Self.alphaDuration, RadialProgressCurve.easeInOut);
            return false;
        }
        this.progressTrack = null;
        this.alphaTrack = null;
        this.displayedProgress = 0;
        this.alpha = 0;
        return true;
    }

    completeFlow(progress, time) {
        this.alphaTrack = null;
        this.alpha = 1;
        if (Math.abs(this.targetProgress - progress) > 0.001) {
            this.displayedProgress = progress;
            this.progressTrack = new RadialProgressTrack(progress, this.targetProgress, time, 0, RadialProgressRingMotion.handoffDuration, RadialProgressCurve.easeOut);
        } else {
            this.progressTrack = null;
            this.displayedProgress = this.targetProgress;
        }
    }

    advance(time) {
        const progressTrack = this.progressTrack;
        if (progressTrack !== null) {
            this.displayedProgress = progressTrack.value(time);
            if (progressTrack.isFinished(time)) this.progressTrack = null;
        }
        const alphaTrack = this.alphaTrack;
        if (alphaTrack !== null) {
            this.alpha = alphaTrack.value(time);
            if (alphaTrack.isFinished(time)) {
                this.alphaTrack = null;
                if (this.alpha <= 0) {
                    this.displayedProgress = 0;
                    this.progressTrack = null;
                    return alphaTrack.end;
                }
            }
        }
        return null;
    }
}
