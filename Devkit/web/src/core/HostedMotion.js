import { eq } from './swift.js';
import { CGPoint } from './geometry.js';
import { LoomTiming, LoomCurve } from './Motion.js';
import { LoomSideMotion } from './SideMotion.js';

function smax(x, y) { return y >= x ? y : x; }

export class LoomSlide {
    constructor(direction, fade) {
        this.direction = direction;
        this.fade = fade;
    }

    equals(o) { return o instanceof LoomSlide && this.direction.equals(o.direction) && this.fade === o.fade; }

    static init$_(name) {
        let base = name;
        let fade = false;
        if (base.endsWith('Fade')) {
            base = base.slice(0, -4);
            fade = true;
        }
        let direction;
        switch (base) {
            case 'slideRight': direction = new CGPoint(1, 0); break;
            case 'slideLeft': direction = new CGPoint(-1, 0); break;
            case 'slideBottom': direction = new CGPoint(0, 1); break;
            case 'slideTop': direction = new CGPoint(0, -1); break;
            default: return null;
        }
        return new LoomSlide(direction, fade);
    }

    offset(distance, size, flipped) {
        const along = this.direction.x !== 0 ? size.width : size.height;
        const length = smax(0, distance ?? along);
        return new CGPoint(this.direction.x * length, this.direction.y * length * (flipped ? 1 : -1));
    }
}

const PaceProto = {
    equals(o) { return o != null && o.$ === this.$ && (this.$ !== 'timing' || eq(this._0, o._0)); },
};
const Pace = Object.freeze({
    timing(_0) { return Object.freeze(Object.assign(Object.create(PaceProto), { $: 'timing', _0 })); },
    gentleSpring: Object.freeze(Object.assign(Object.create(PaceProto), { $: 'gentleSpring' })),
    bouncySpring: Object.freeze(Object.assign(Object.create(PaceProto), { $: 'bouncySpring' })),
});

class Slide {
    constructor(offset, pace) {
        this.offset = offset;
        this.pace = pace;
    }
    equals(o) { return o instanceof Slide && this.offset.equals(o.offset) && this.pace.equals(o.pace); }
}

class Scale {
    constructor(factor, pace, aroundPivot) {
        this.factor = factor;
        this.pace = pace;
        this.aroundPivot = aroundPivot;
    }
    equals(o) { return o instanceof Scale && this.factor === o.factor && this.pace.equals(o.pace) && this.aroundPivot === o.aroundPivot; }
}

class Fade {
    constructor(duration, timing) {
        this.duration = duration;
        this.timing = timing;
    }
    equals(o) { return o instanceof Fade && this.duration === o.duration && eq(this.timing, o.timing); }
}

let softFade = null;

function springs(side) { return side.curve != null && side.curve.rawValue === 'spring'; }

export class LoomHostedMotion {
    constructor(duration, slide, scale, fade) {
        this.duration = duration;
        this.slide = slide;
        this.scale = scale;
        this.fade = fade;
    }

    static get Pace() { return Pace; }
    static get Slide() { return Slide; }
    static get Scale() { return Scale; }
    static get Fade() { return Fade; }
    static get softFade() { return (softFade ??= new Fade(0.2, LoomTiming.named('easeOut'))); }

    equals(o) {
        return o instanceof LoomHostedMotion && this.duration === o.duration && eq(this.slide, o.slide) && eq(this.scale, o.scale) && eq(this.fade, o.fade);
    }

    static init$entering$of$size$flipped(side, owner, size, flipped) {
        const motion = new LoomSideMotion(side, owner.style.animation, owner.style.animationCurve);
        const duration = motion.duration;
        const slide = LoomSlide.init$_(side.name);
        if (slide !== null) {
            const [step, fade] = LoomHostedMotion.sliding(slide, side, motion, size, flipped);
            return new LoomHostedMotion(duration, step, null, fade);
        }
        switch (side.name) {
            case 'nativeSoftGrow':
                return new LoomHostedMotion(duration, null, new Scale(side.scale ?? 0.1, Pace.gentleSpring, false), LoomHostedMotion.softFade);
            case 'grow': case 'springGrow': {
                const spring = side.name === 'springGrow';
                return new LoomHostedMotion(duration, null, new Scale(side.scale ?? 0.2, spring ? Pace.bouncySpring : Pace.timing(motion.timing), spring),
                    new Fade(motion.duration, motion.timing));
            }
            case 'fade': case 'opacity':
                return new LoomHostedMotion(duration, null, null, new Fade(motion.duration, motion.timing));
            default: return null;
        }
    }

    static init$leaving$of$size$flipped(side, owner, size, flipped) {
        const motion = new LoomSideMotion(side, owner.style.animation, owner.style.animationCurve);
        const duration = motion.duration;
        const slide = LoomSlide.init$_(side.name);
        if (slide !== null) {
            const [step, fade] = LoomHostedMotion.sliding(slide, side, motion, size, flipped);
            return new LoomHostedMotion(duration, step, null, fade);
        }
        switch (side.name) {
            case 'nativeSoftShrink':
                return new LoomHostedMotion(duration, null, new Scale(side.scale ?? 0.1, Pace.gentleSpring, false), LoomHostedMotion.softFade);
            case 'shrink': case 'springShrink':
                return new LoomHostedMotion(duration, null,
                    new Scale(side.scale ?? 0.2, side.name === 'springShrink' ? Pace.bouncySpring : Pace.timing(motion.timing), false),
                    new Fade(motion.duration, motion.timing));
            default:
                return new LoomHostedMotion(duration, null, null, new Fade(motion.duration, motion.timing));
        }
    }

    static sliding(slide, side, motion, size, flipped) {
        const spring = springs(side);
        const step = new Slide(slide.offset(side.scale, size, flipped), spring ? Pace.gentleSpring : Pace.timing(motion.timing));
        return [step, slide.fade ? new Fade(motion.duration, spring ? LoomTiming.named('easeOut') : motion.timing) : null];
    }

    static center(size, anchor, pivot = null) {
        const p = pivot ?? new CGPoint(size.width * 0.5, size.height * 0.5);
        return new CGPoint(p.x - size.width * anchor.x, p.y - size.height * anchor.y);
    }

    static owner(element) {
        let current = element;
        while (current != null) {
            if (current.style.transition.includes('|')) return current;
            current = current.parent;
        }
        return null;
    }

    static moveCurve(owner) {
        const duration = owner.style.animation;
        if (!(duration > 0)) return null;
        return owner.style.animationCurve ?? new LoomCurve(LoomCurve.Kind.timing('easeInOut'), duration, 0);
    }
}
