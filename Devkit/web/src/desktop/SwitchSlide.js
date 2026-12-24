import { LoomCurve, LoomCurveKind } from '../core/Motion.js';
import { MetalGlassSpring, MetalGlassSpringValue } from '../core/MetalGlassControls.js';
import { Track } from './Animations.js';
import { Ink } from './Theme.js';

let spring = null, easing = null;

export class SwitchSlide {
    static get spring() { return spring ??= new MetalGlassSpring(0.47, 0.7); }
    static get easing() { return easing ??= new LoomCurve(LoomCurveKind.timing('easeInOut'), 0.2, 0); }

    constructor() {
        this.link = null;
        this.turn = 0;
        this.position = new MetalGlassSpringValue(0);
        this.growth = new Track(0.0);
        this.pull = new Track(0.0);
        this.place = 0.0;
        this.lift = 0.0;
        this.offset = 0.0;
        this.isMoving = false;
    }

    update(e, on, held, offset, turn, time, still) {
        const side = on ? 1.0 : 0, size = held && !still ? 1.0 : 0;
        if (still || this.link !== e.link || turn > this.turn + 1) {
            this.position = new MetalGlassSpringValue(side);
            this.growth = new Track(size);
            this.pull = new Track(offset);
        } else if (this.position.target !== side) {
            this.position.retarget(side, SwitchSlide.spring, time);
        }
        this.link = e.link;
        this.turn = turn;
        const settled = this.position.isSettled(time);
        this.place = settled ? side : this.position.value$at(time);
        this.lift = this.growth.aim(size, SwitchSlide.easing, time);
        this.offset = this.pull.aim(offset, held ? null : SwitchSlide.easing, time);
        this.isMoving = !settled || this.growth.running || this.pull.running;
    }
}

export function install() {
    Object.defineProperty(Ink.prototype, 'switchTrack', {
        configurable: true,
        get() { return 0.2126 * this.r + 0.7152 * this.g + 0.0722 * this.b > 0.8 && this.hsb.s < 0.1 ? Ink.init$rgb$_(0x8a8a8a, this.a) : this; },
    });
}
