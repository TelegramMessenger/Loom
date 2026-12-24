import { NodeKind } from '../core/Document.js';
import { LoomSpringCurve } from '../core/Motion.js';
import { LoomGlassTouchPlan } from '../core/GlassTouchPlan.js';
import { Field } from './Field.js';

let spring = null;

class Motion {
    constructor(element, from, to, start) {
        this.element = element;
        this.from = from;
        this.to = to;
        this.start = start;
    }

    scale(time) {
        return this.isMoving(time) ? this.to + (this.from - this.to) * PressScales.spring.remaining(Math.max(0, time - this.start)) : this.to;
    }

    isMoving(time) { return this.from !== this.to && time - this.start < PressScales.duration; }
}

export class PressScales {
    static duration = 0.3;
    static get spring() { return spring ??= LoomSpringCurve.init$mass$stiffness$damping$settlingIn(5, 900, 88, PressScales.duration); }

    constructor() {
        this.target = null;
        this.isDown = false;
        this.reducesMotion = false;
        this.motions = [];
    }

    get isEmpty() { return this.motions.length === 0; }

    clone() {
        const copy = new PressScales();
        copy.target = this.target;
        copy.isDown = this.isDown;
        copy.reducesMotion = this.reducesMotion;
        copy.motions = this.motions.slice();
        return copy;
    }

    static dims(e) {
        const s = e.style;
        if (!(s.pressOpacity < 1 && (s.pressScale === 1 || LoomGlassTouchPlan.target(e) !== null) && s.pressColor == null && s.hoverColor == null && s.ripple == null && !Field.takes(e))) return false;
        return ![NodeKind.toggle, NodeKind.slider, NodeKind.stepSlider, NodeKind.segments, NodeKind.chart, NodeKind.chartPreview, NodeKind.chartLegend].includes(e.kind);
    }

    static scales(e) {
        if ([NodeKind.toggle, NodeKind.segments, NodeKind.chart, NodeKind.chartLegend].includes(e.kind)) return false;
        return !e.style.disabled && e.style.pressScale !== 1 && LoomGlassTouchPlan.target(e) === null;
    }

    begin(e, time, reducesMotion) {
        this.end(time);
        if (!PressScales.scales(e)) return;
        this.target = e;
        this.reducesMotion = reducesMotion;
        this.track(true, time);
    }

    track(inside, time) {
        const e = this.target;
        if (e == null || inside === this.isDown) return;
        this.isDown = inside;
        const at = this.motions.findIndex(m => m.element === e);
        const old = at < 0 ? null : this.motions.splice(at, 1)[0];
        const to = inside ? e.style.pressScale : 1;
        const from = this.reducesMotion ? to : inside ? (old?.scale(time) ?? 1) : (old?.to ?? 1);
        this.motions.push(new Motion(e, from, to, time));
    }

    end(time) {
        this.track(false, time);
        this.target = null;
        this.isDown = false;
    }

    removeSettled(time) {
        if (this.motions.length === 0) return;
        this.motions = this.motions.filter(m => !(m.element == null || m.to === 1 && !m.isMoving(time)));
    }

    current(e, time) {
        if (this.motions.length === 0) return null;
        const motion = this.motions.find(m => m.element === e);
        if (motion === undefined) return null;
        return { scale: motion.scale(time), isMoving: motion.isMoving(time) };
    }
}
