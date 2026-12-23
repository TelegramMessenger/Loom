import { CGRect, CGSize } from '../core/geometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class ModalMotionSpring {
    constructor(omega, damping) {
        this.omega = omega;
        this.damping = damping;
    }

    remaining(time) {
        if (this.damping < 1) {
            const dampedOmega = this.omega * Math.sqrt(1 - this.damping * this.damping);
            return Math.exp(-this.damping * this.omega * time) * (Math.cos(dampedOmega * time) + this.damping * this.omega / dampedOmega * Math.sin(dampedOmega * time));
        }
        return (1 + this.omega * time) * Math.exp(-this.omega * time);
    }

    remainingVelocity(time) {
        if (this.damping < 1) {
            const dampedOmega = this.omega * Math.sqrt(1 - this.damping * this.damping);
            return -Math.exp(-this.damping * this.omega * time) * this.omega * this.omega / dampedOmega * Math.sin(dampedOmega * time);
        }
        return -this.omega * this.omega * time * Math.exp(-this.omega * time);
    }

    impulse(time) {
        if (this.damping < 1) {
            const dampedOmega = this.omega * Math.sqrt(1 - this.damping * this.damping);
            return Math.exp(-this.damping * this.omega * time) * Math.sin(dampedOmega * time) / dampedOmega;
        }
        return time * Math.exp(-this.omega * time);
    }

    impulseVelocity(time) {
        if (this.damping < 1) {
            const dampedOmega = this.omega * Math.sqrt(1 - this.damping * this.damping);
            return Math.exp(-this.damping * this.omega * time) * (Math.cos(dampedOmega * time) - this.damping * this.omega / dampedOmega * Math.sin(dampedOmega * time));
        }
        return (1 - this.omega * time) * Math.exp(-this.omega * time);
    }
}

export class ModalMotionChannel {
    constructor(from, to, spring, tolerance, initialVelocity = 0) {
        this.from = from;
        this.to = to;
        this.spring = spring;
        this.tolerance = tolerance;
        this.initialVelocity = initialVelocity;
    }

    value(time) {
        return this.to + (this.from - this.to) * this.spring.remaining(time) + this.initialVelocity * this.spring.impulse(time);
    }

    velocity(time) {
        return (this.from - this.to) * this.spring.remainingVelocity(time) + this.initialVelocity * this.spring.impulseVelocity(time);
    }

    get settlingTime() {
        const step = 1 / ModalMotion.sampleRate;
        let time = ModalMotion.maximumDuration;
        while (time > 0 && Math.abs(this.value(time) - this.to) <= this.tolerance) {
            time -= step;
        }
        return smin(ModalMotion.maximumDuration, smax(0, time + step));
    }
}

export class ModalMotion {
    static Spring = ModalMotionSpring;
    static Channel = ModalMotionChannel;

    static sampleRate = 120;
    static maximumDuration = 1.5;
    static geometryTolerance = 0.2;

    constructor(channels, modal, startSize, startFraction) {
        this.channels = channels;
        this.modal = modal;
        this.startSize = startSize;
        this.startFraction = startFraction;
        let duration = null;
        for (const channel of channels) {
            const t = channel.settlingTime;
            if (duration === null || duration < t) duration = t;
        }
        this.duration = duration ?? 0;
    }

    static init$control$modal$opening$startingFrame$springs(control, modal, opening, startingFrame = null, springs) {
        const start = opening ? control : (startingFrame ?? modal);
        const end = opening ? modal : control;
        const tolerance = ModalMotion.geometryTolerance;
        const channels = [
            new ModalMotionChannel(start.midX, end.midX, springs.position, tolerance),
            new ModalMotionChannel(start.midY, end.midY, springs.position, tolerance),
            new ModalMotionChannel(start.width, end.width, springs.width, tolerance),
            new ModalMotionChannel(start.height, end.height, springs.height, tolerance),
        ];
        return new ModalMotion(channels, modal, control.size.clone(), 0);
    }

    canRetarget(modal) {
        return !modal.equals(this.modal) && modal.width >= 1 && modal.height >= 1;
    }

    retargeted(modal, elapsed, springs) {
        const settled = elapsed >= this.duration;
        const values = this.channels.map(c => settled ? c.to : c.value(elapsed));
        const velocities = this.channels.map(c => settled ? 0 : c.velocity(elapsed));
        const width = smax(1, values[2]);
        const height = smax(1, values[3]);
        const targets = [modal.midX, modal.midY, modal.width, modal.height];
        const nextSprings = [springs.position, springs.position, springs.width, springs.height];
        const next = targets.map((target, i) =>
            new ModalMotionChannel(values[i], target, nextSprings[i], ModalMotion.geometryTolerance, velocities[i]));
        return new ModalMotion(next, modal, new CGSize(width, height), this.sizeFraction(width, height));
    }

    playback(durationScale) {
        const play = smax(0.0001, this.duration * durationScale);
        return { duration: play, count: smax(2, Math.ceil(play * ModalMotion.sampleRate) + 1) };
    }

    static elapsed(now, beginTime, durationScale) {
        return smax(0, (now - beginTime) / smax(0.0001, durationScale));
    }

    sample(fraction) {
        const values = fraction === 1 ? this.channels.map(c => c.to) : this.channels.map(c => c.value(fraction * this.duration));
        const width = smax(1, values[2]);
        const height = smax(1, values[3]);
        const rect = new CGRect(values[0] - width / 2, values[1] - height / 2, width, height);
        return { rect, sizeFraction: this.sizeFraction(width, height) };
    }

    sizeFraction(width, height) {
        const growth = [
            [width - this.startSize.width, this.modal.width - this.startSize.width],
            [height - this.startSize.height, this.modal.height - this.startSize.height],
        ].filter(g => Math.abs(g[1]) >= 1);
        const progress = growth.length === 0 ? 1 : smax(0, smin(1, growth.reduce((sum, g) => sum + g[0] / g[1], 0) / growth.length));
        return this.startFraction + (1 - this.startFraction) * progress;
    }

    static smoothstep(edge0, edge1, x) {
        if (!(edge1 > edge0)) {
            return x < edge0 ? 0 : 1;
        }
        const t = smax(0, smin(1, (x - edge0) / (edge1 - edge0)));
        return t * t * (3 - 2 * t);
    }
}
