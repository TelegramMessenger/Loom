import { LoomAnimationTiming, LoomAnimationTimingKind } from '../coreanimation/Timing.js';
import { LoomCardFlipCurve } from './CardFlipCurve.js';

export class LoomContainerSwapMove {
    constructor(name) { this.name = name; Object.freeze(this); }
    static fade = new LoomContainerSwapMove('fade');
    static pushFromLeft = new LoomContainerSwapMove('pushFromLeft');
    static pushFromRight = new LoomContainerSwapMove('pushFromRight');
    static moveInFromTop = new LoomContainerSwapMove('moveInFromTop');
    equals(o) { return this === o; }
}

export class LoomContainerSwap {
    static Move = LoomContainerSwapMove;

    constructor(transition, animation, rightToLeft) {
        const M = LoomContainerSwapMove;
        this.duration = transition === 'flipOrFade' ? 0.2 : (animation > 0 ? animation : 0.18);
        this.easesOut = transition !== 'fadeWithDefaultTiming';
        switch (transition) {
            case 'pushFromLeft': this.move = rightToLeft ? M.pushFromRight : M.pushFromLeft; break;
            case 'pushFromRight': this.move = rightToLeft ? M.pushFromLeft : M.pushFromRight; break;
            case 'moveInFromTop': this.move = M.moveInFromTop; break;
            default: this.move = M.fade;
        }
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomContainerSwap && this.move === o.move && this.duration === o.duration && this.easesOut === o.easesOut; }
}

export class LoomChildSwapPose {
    constructor(x, y, opacity) {
        this.x = x;
        this.y = y;
        this.opacity = opacity;
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomChildSwapPose && this.x === o.x && this.y === o.y && this.opacity === o.opacity; }
}

export class LoomChildSwapCard {
    constructor(showsOld, degrees, scale, shade) {
        this.showsOld = showsOld;
        this.degrees = degrees;
        this.scale = scale;
        this.shade = shade;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof LoomChildSwapCard && this.showsOld === o.showsOld && this.degrees === o.degrees && this.scale === o.scale && this.shade === o.shade;
    }
}

export class LoomChildSwap {
    static Pose = LoomChildSwapPose;
    static Card = LoomChildSwapCard;
    static perspective = 650.0;

    constructor(flips, move, timing, start) {
        this.flips = flips;
        this.move = move;
        this.timing = timing;
        this.start = start;
    }

    clone() { return this; }

    static init$_$animation$rightToLeft$interruptsFlip$at(transition, animation, rightToLeft, interruptsFlip, time) {
        if (transition.length === 0) return null;
        const swap = new LoomContainerSwap(transition, animation, rightToLeft);
        const flips = transition === 'flip' || (transition === 'flipOrFade' && !interruptsFlip);
        const timing = new LoomAnimationTiming(LoomAnimationTimingKind.timing(flips || swap.easesOut ? 'easeOut' : 'linear'),
            flips ? LoomCardFlipCurve.duration : swap.duration, 0);
        return new LoomChildSwap(flips, swap.move, timing, time);
    }

    get fades() { return !this.flips && this.move === LoomContainerSwapMove.fade; }

    isRunning(time) { return time < this.start + this.timing.duration; }

    card(time) {
        if (!this.flips) return null;
        const progress = this.timing.progress(time - this.start), showsOld = progress < 0.5;
        const angles = LoomCardFlipCurve.faceRotationAngles(showsOld);
        return new LoomChildSwapCard(showsOld, (angles.from + (angles.to - angles.from) * progress) * 180 / Math.PI,
            LoomCardFlipCurve.scale(progress), LoomCardFlipCurve.shade(progress));
    }

    poses(time) {
        const progress = this.timing.progress(time - this.start), left = 1 - progress;
        const P = LoomChildSwapPose;
        switch (this.move) {
            case LoomContainerSwapMove.fade: return { old: new P(0, 0, left), new: new P(0, 0, progress) };
            case LoomContainerSwapMove.pushFromLeft: return { old: new P(progress, 0, 1), new: new P(-left, 0, 1) };
            case LoomContainerSwapMove.pushFromRight: return { old: new P(-progress, 0, 1), new: new P(left, 0, 1) };
            case LoomContainerSwapMove.moveInFromTop: return { old: new P(0, 0, 1), new: new P(0, -left, 1) };
        }
        return null;
    }
}
