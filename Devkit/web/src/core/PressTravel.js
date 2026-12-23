import { hypot } from './DiscPlacement.js';

export class LoomPressTravel {
    static dragThreshold = 3;
    static longPressTolerance = 2;

    constructor(start) {
        this.start = start.clone();
        this.isDrag = false;
    }

    clone() { const t = new LoomPressTravel(this.start); t.isDrag = this.isDrag; return t; }
    equals(o) { return o instanceof LoomPressTravel && this.start.equals(o.start) && this.isDrag === o.isDrag; }

    static reaches(p, start, threshold) {
        return !p.equals(start) && hypot(p.x - start.x, p.y - start.y) >= threshold;
    }

    static isStill(p, start) {
        return Math.abs(p.x - start.x) <= LoomPressTravel.longPressTolerance && Math.abs(p.y - start.y) <= LoomPressTravel.longPressTolerance;
    }

    move(p, threshold) {
        this.isDrag = this.isDrag || LoomPressTravel.reaches(p, this.start, threshold);
    }

    allowsLongPress(p) {
        return !this.isDrag && LoomPressTravel.isStill(p, this.start);
    }
}
