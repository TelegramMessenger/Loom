import { CGRect } from '../core/geometry.js';
import { ColorRef } from '../core/Style.js';
import { LoomPoint } from '../geometry/LoomGeometry.js';
import { FireTimerState, FireTimerBlend, FireTimerPace, FireTimerTiming, FireTimerEmitter } from '../core/FireTimerTiming.js';
import { FireTimerRingLayout, FireTimerRingBox } from '../core/FireTimerRingLayout.js';
import { Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { Painter } from './Painter.js';
import { LoomFireTimerSpark, LoomFireTimerSparksSimulation } from '../coreanimation/FireTimerSparksSimulation.js';

class Key {
    constructor(style, palette) { this.style = style; this.palette = palette; }
    equals(o) { return o instanceof Key && this.style === o.style && this.palette === o.palette; }
}

export class FireTimer {
    constructor() {
        this.state = new FireTimerState();
        this.inks = [];
        this.overlay = null;
        this.blend = new FireTimerBlend([]);
        this.key = null;
        this.held = false;
    }

    static of(e) {
        const timer = e.renderObject instanceof FireTimer ? e.renderObject : new FireTimer();
        e.renderObject = timer;
        return timer;
    }

    update(e, palette, generation, wall) {
        const key = new Key(e.styleStamp, generation);
        if (key.equals(this.key)) return;
        this.key = key;
        const s = e.style, listed = [];
        for (const v of s.steps.asList ?? []) {
            const ref = ColorRef.init$_(v);
            const ink = ref === null ? null : palette.ink$_(ref);
            if (ink !== null) listed.push(ink);
        }
        this.inks = listed.length === 0 ? [palette.ink$_$_(s.foreground ?? s.tint, 'accent')] : listed.slice(0, 16);
        this.blend = new FireTimerBlend(this.inks.map(i => [i.r, i.g, i.b, i.a]));
        this.state.set(s.value, s.maxValue, s.hold, false, wall);
    }

    ink(wall) {
        const progress = FireTimerBlend.progress(this.state.deadline, this.state.timeout, wall);
        if (progress === null) return this.inks[0];
        const { index, color } = this.blend.at(progress);
        return color != null ? new Ink(color[0], color[1], color[2], color[3]) : this.inks[index];
    }

    delay(geometry, scale, wall) {
        if (!this.state.counting || this.state.paused) return null;
        return FireTimerPace.delay(this.state.remaining(wall), this.state.timeout, geometry.radius, scale, wall, this.inks.length, this.blend.redrawStep);
    }

    advance(geometry, share, time) {
        const hold = share === 0.99, angle = FireTimerTiming.angle(share), head = geometry.head(angle);
        try {
            if (!(this.overlay === null || !hold || !this.held)) return;
            const sparks = this.overlay ?? new LoomFireTimerSparksSimulation();
            sparks.advance(time, new LoomPoint(head.x, head.y), angle, n => Math.floor(Math.random() * n), () => Math.floor(Math.random() * 4294967296));
            this.overlay = sparks;
        } finally {
            this.held = hold;
        }
    }

    stopOverlay() { this.overlay = null; }

    events(e, wall) { return this.state.events(wall, e.style.onChange != null); }
}

export function install() {
    Object.assign(Painter.prototype, {
        fireTimer(e, c, bounds) {
            const timer = FireTimer.of(e), s = e.style, now = this.wall();
            timer.update(e, this.palette, this.type.generation, now);
            this.fireTimers.push(e);
            const ink = timer.ink(now), disc = FireTimerRingLayout.normalizeDisc(s.inset), lineWidth = FireTimerRingLayout.normalizeLineWidth(s.lineWidth);
            if (disc > 0) {
                c.fill$_$_$_$gradient$border$borderInk$dash(FireTimerRingLayout.discFrame(bounds.size, disc), Radii.init$_(disc / 2), ink);
            }
            const layout = FireTimerRingBox.init$size$lineWidth$stateTimed(bounds.size, lineWidth, timer.state.timed);
            if (layout === null) return timer.stopOverlay();
            const geometry = layout.geometry;
            const left = timer.state.remaining(now), share = FireTimerTiming.share(left, timer.state.timeout);
            const ring = c.moved(geometry.origin.x, geometry.origin.y, 1);
            if (share > 0) ring.arc(geometry.center, geometry.radius, FireTimerTiming.angle(share), 1.5 * Math.PI, lineWidth, ink);
            const diameter = FireTimerEmitter.diameter(lineWidth);
            const spark = (x, y, opacity) => {
                ring.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(x - diameter / 2, y - diameter / 2, diameter, diameter), Radii.init$_(diameter / 2), ink.faded(opacity));
            };
            if (s.markers.isTruthy && this.trusted && timer.state.counting && left > 0) {
                timer.advance(geometry, share, this.time);
                for (const particle of timer.overlay?.particles ?? []) spark(particle.position.x, particle.position.y, particle.opacity(this.time));
                this.again(1.0 / 60);
            } else {
                timer.stopOverlay();
                if (timer.state.counting) {
                    const sparks = FireTimerEmitter.sparks(geometry, timer.state.timeout, left);
                    for (const particle of sparks) spark(particle.position.x, particle.position.y, particle.opacity);
                    if (!timer.state.paused && sparks.length > 0) this.again(1.0 / 60);
                }
            }
            const delay = timer.delay(geometry, this.scale * c.t.magnitude, now);
            if (delay !== null) this.again(delay);
            const due = timer.state.due(now, s.onChange != null);
            if (due !== null) this.again(Math.max(0, due - now));
        },
    });
}
