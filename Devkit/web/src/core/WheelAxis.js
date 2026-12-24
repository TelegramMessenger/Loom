import { CGPoint } from './geometry.js';

const smax = (x, y) => (y >= x ? y : x);

class Axis {
    constructor(name) { this.name = name; Object.freeze(this); }
    static horizontal = new Axis('horizontal');
    static vertical = new Axis('vertical');
}

class Move {
    constructor(axis, distance) {
        this.axis = axis;
        this.distance = distance;
    }
    clone() { return new Move(this.axis, this.distance); }
    equals(o) { return o instanceof Move && this.axis === o.axis && this.distance === o.distance; }
}

export class LoomWheelAxis {
    static Axis = Axis;
    static Move = Move;
    static decision = 4;

    constructor() {
        this.axis = null;
        this.travel = CGPoint.zero;
        this.held = CGPoint.zero;
    }

    clone() {
        const c = new LoomWheelAxis();
        c.axis = this.axis;
        c.travel = this.travel.clone();
        c.held = this.held.clone();
        return c;
    }

    move(dx, dy, ended = false) {
        if (this.axis !== null) return new Move(this.axis, this.axis === Axis.horizontal ? dx : dy);
        this.travel.x += Math.abs(dx);
        this.travel.y += Math.abs(dy);
        this.held.x += dx;
        this.held.y += dy;
        if (!(smax(this.travel.x, this.travel.y) >= LoomWheelAxis.decision || ended)) return null;
        const chosen = this.travel.x > this.travel.y ? Axis.horizontal : Axis.vertical;
        this.axis = chosen;
        return new Move(chosen, chosen === Axis.horizontal ? this.held.x : this.held.y);
    }
}
