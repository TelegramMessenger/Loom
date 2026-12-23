import { Value } from '../core/Value.js';
import { LoomDragSamples } from '../core/DragSamples.js';
import { LoomPressTravel } from '../core/PressTravel.js';

export class DragGesture {
    constructor(view, start, grab, time) {
        this.view = view;
        this.start = start;
        this.grab = grab;
        this.active = false;
        this.reported = false;
        this.samples = new LoomDragSamples();
        if (start !== undefined) this.samples.add(start, time);
    }

    clone() {
        const d = new DragGesture(this.view?.clone() ?? null, this.start, this.grab);
        d.active = this.active;
        d.reported = this.reported;
        d.samples = this.samples.clone();
        return d;
    }

    get element() { return this.view?.element ?? null; }
    get last() { return this.samples.last; }

    follow(runtime) { return this.view?.follow(runtime) ?? null; }

    sample(p, time) { this.samples.add(p, time); }

    moved(p, threshold) { return LoomPressTravel.reaches(p, this.start, threshold); }

    arguments(e, p, ended, time, modifiers) {
        const v = this.samples.velocity(time), side = e.rightToLeft ? -1 : 1, began = !this.reported;
        this.reported = true;
        return [Value.double(side * (p.x - this.start.x)), Value.double(p.y - this.start.y), Value.bool(ended),
            Value.double(e.rightToLeft ? e.frame.width - this.grab.x : this.grab.x), Value.double(this.grab.y),
            Value.double(side * v.x), Value.double(v.y), Value.bool(began), modifiers];
    }
}
