import { LoomSlideMotion } from './SlideMotion.js';
import { LoomTiming } from './Motion.js';

let far = null;

export class LoomRevealMotion {
    static key = 'reveal';
    static get duration() { return LoomSlideMotion.stripDuration; }
    static get far() { return far ??= LoomTiming.bezier(0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0); }
    static flashName = 'loom.reveal.flash';
    static flashOpacity = 0.5;
}
