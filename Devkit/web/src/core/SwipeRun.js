import { CGPoint } from './geometry.js';
import { LoomSwipeMotion, LoomSwipeLayout } from './SwipeMotion.js';
import { LoomSwipeSamples } from './SwipeSamples.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

class Resume {
    constructor(name) { this.name = name; Object.freeze(this); }
    static refused = new Resume('refused');
    static ended = new Resume('ended');
    static continues = new Resume('continues');
}

class Rest {
    constructor(motion, time) {
        this.motion = motion;
        this.time = time;
    }
}

export class LoomSwipeRun {
    static Resume = Resume;
    static Rest = Rest;

    static frameRate = 120.0;
    static fillHold = 0.3;
    static updateTimeout = 0.5;
    static fillOverhang = 74.0;

    constructor(direction, time) {
        this.direction = direction > 0 ? 1 : -1;
        this.motion = new LoomSwipeMotion();
        this.time = time;
        this.awaitsUpdate = false;
        this.samples = new LoomSwipeSamples();
        this.rest = null;
    }

    get isFilling() { return this.motion.state === LoomSwipeMotion.State.filling; }

    get idleDelay() {
        return smin(1 / 30, smax(1.5 / LoomSwipeRun.frameRate, 1.5 * (this.samples.lastInterval ?? 1 / 60)));
    }

    configure(parameters, animated) {
        this.motion.configure(parameters);
        const state = this.motion.state;
        if (!(state === LoomSwipeMotion.State.open || (state.$ === 'settling' && state.open === true))) return;
        this.motion.settle(parameters.openDistance, this.motion.body.velocity, animated);
    }

    catchUp(now) {
        let reached = this.time;
        const rest = this.rest;
        if (rest != null && now >= rest.time) {
            this.motion = rest.motion.clone();
            reached = rest.time;
        }
        while (now - reached > 0.000001 && !this.motion.isAtRest) {
            const step = smin(1 / LoomSwipeRun.frameRate, now - reached);
            this.motion.advance(step);
            reached += step;
        }
        this.time = now;
        this.rest = null;
    }

    resume(direction, now) {
        if (!(!this.isFilling && !this.awaitsUpdate)) return Resume.refused;
        this.catchUp(now);
        const moves = Math.abs(this.motion.body.value) >= 0.1 || Math.abs(this.motion.body.velocity) >= 5;
        return moves || (direction > 0) === (this.direction > 0) ? Resume.continues : Resume.ended;
    }

    begin() {
        this.motion.begin();
        this.samples = new LoomSwipeSamples();
    }

    drag(translation, velocity = null, sampled, now, reduceMotion) {
        this.catchUp(now);
        this.samples.add(translation, sampled);
        const speed = velocity ?? this.samples.velocity(sampled), wasArmed = this.motion.isArmed;
        this.motion.change(translation * this.direction, speed * this.direction, Number.MAX_VALUE, reduceMotion);
        return wasArmed !== this.motion.isArmed;
    }

    lift(translation, velocity = null, sampled, now, cancelled, animated) {
        this.catchUp(now);
        const speed = velocity ?? this.samples.velocity(sampled);
        this.samples = new LoomSwipeSamples();
        return this.motion.end(translation * this.direction, speed * this.direction, cancelled, animated);
    }

    close(now, animated) {
        this.catchUp(now);
        this.awaitsUpdate = false;
        this.motion.settle(0, this.isFilling ? 0 : this.motion.body.velocity, animated);
    }

    fill(width, now, animated) {
        this.catchUp(now);
        this.motion.settle(width + LoomSwipeRun.fillOverhang, this.motion.body.velocity, animated, true);
    }

    awaitUpdate() { this.awaitsUpdate = true; }
}

export function install() {
    Object.defineProperty(LoomSwipeLayout.prototype, 'drawingOrder', {
        configurable: true,
        get() {
            const indices = this.buttons.map((_, i) => i);
            return this.direction > 0 ? indices.reverse() : indices;
        },
    });
    Object.assign(LoomSwipeLayout.prototype, {
        button$at$shown(point, shown) {
            const order = this.drawingOrder;
            for (let i = order.length - 1; i >= 0; i--) {
                const button = shown(order[i]);
                if (button.opacity > 0.1 && button.scale > 0.3 && button.frame.contains(point)) return order[i];
            }
            return null;
        },

        button$at$in(point, motion) {
            const header = this.header(motion);
            if (!header.strip.contains(point)) return null;
            return this.button$at$shown(new CGPoint(point.x - header.strip.minX, point.y), i => {
                const frame = this.buttonFrame(motion, i, header.distance);
                return { frame: frame.slot, opacity: frame.opacity, scale: frame.scale };
            });
        },
    });
}
