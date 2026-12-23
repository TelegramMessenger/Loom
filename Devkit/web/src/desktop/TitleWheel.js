import { CGPoint } from '../core/geometry.js';
import { LoomWheelAxis } from '../core/WheelAxis.js';

export class TitleWheel {
    constructor() {
        this.element = null;
        this.wheel = new LoomWheelAxis();
        this.point = new CGPoint(0, 0);
        this.time = 0.0;
    }

    clone() {
        const copy = new TitleWheel();
        copy.element = this.element;
        copy.wheel = this.wheel.clone();
        copy.point = this.point;
        copy.time = this.time;
        return copy;
    }

    move(e, dx, dy, p, now, timeout) {
        if (this.element !== e || now < this.time || now - this.time > timeout) {
            this.element = e;
            this.wheel = new LoomWheelAxis();
        }
        this.point = p;
        this.time = now;
        return this.wheel.move(dx, dy);
    }

    finish() {
        try {
            if (this.element == null || this.wheel.axis != null) return null;
            const move = this.wheel.move(0, 0, true);
            if (move == null || move.distance === 0) return null;
            return move.axis === LoomWheelAxis.Axis.horizontal ? { point: this.point, dx: move.distance, dy: 0 } : { point: this.point, dx: 0, dy: move.distance };
        } finally {
            Object.assign(this, new TitleWheel());
        }
    }
}
