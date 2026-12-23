import { LoomTiming, LoomTimingCurve } from '../core/Motion.js';
import { Painter } from './Painter.js';
import { PressScales } from './PressScales.js';

let curve = null;

class Fade {
    constructor(element, from, to, start) {
        this.element = element;
        this.from = from;
        this.to = to;
        this.start = start;
    }

    get duration() { return this.to < 1 ? PressFades.pressing : PressFades.releasing; }

    opacity(time) { return !this.isRunning(time) ? this.to : this.from + (this.to - this.from) * PressFades.curve.value((time - this.start) / this.duration); }

    isRunning(time) { return !PressFades.areInstant && time - this.start < this.duration; }
}

export class PressFades {
    static pressing = 0.05;
    static releasing = 0.2;
    static areInstant = false;
    static get curve() { return curve ??= new LoomTimingCurve(LoomTiming.named('default')); }

    constructor() { this.fades = []; }

    clone() {
        const copy = new PressFades();
        copy.fades = this.fades.slice();
        return copy;
    }

    get isEmpty() { return this.fades.length === 0; }

    update(pressed, time) {
        for (let i = 0; i < this.fades.length; i++) {
            const fade = this.fades[i];
            if (fade.to < 1 && fade.element !== pressed) this.fades[i] = new Fade(fade.element, fade.opacity(time), 1, time);
        }
        this.fades = this.fades.filter(f => !(f.element == null || f.to === 1 && !f.isRunning(time)));
    }

    opacity(e, target, time) {
        const at = this.fades.findIndex(f => f.element === e);
        const index = at < 0 ? null : at;
        if (index === null && target === 1) return { value: 1, isRunning: false };
        let fade = index !== null ? this.fades[index] : new Fade(e, 1, 1, time);
        if (fade.to !== target) {
            fade = new Fade(e, fade.opacity(time), target, time);
            if (index !== null) this.fades[index] = fade;
            else this.fades.push(fade);
        }
        return { value: fade.opacity(time), isRunning: fade.isRunning(time) };
    }
}

export function install() {
    Object.defineProperty(Painter.prototype, 'pressLook', {
        configurable: true,
        get() {
            const pressed = this.pressed;
            if (pressed == null || pressed === this.leftPress) return null;
            return pressed;
        },
    });
    Object.assign(Painter.prototype, {
        dim(e, c) {
            if (!(this.pressed != null || !this.fades.isEmpty)) return;
            const dims = this.pressLook === e && PressScales.dims(e) && !this.answersWithGlass(e);
            if (!(dims || !this.fades.isEmpty)) return;
            const shown = this.fades.opacity(e, dims ? e.style.pressOpacity : 1, this.time);
            c.alpha *= shown.value;
            if (shown.isRunning) this.again(1.0 / 60);
        },
    });
}
