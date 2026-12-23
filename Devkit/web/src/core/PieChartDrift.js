function smax(x, y) { return y >= x ? y : x; }

export class PieChartDrift {
    constructor() {
        this.drifted = null;
        this.last = null;
    }

    clone() { const c = new PieChartDrift(); c.drifted = this.drifted; c.last = this.last; return c; }
    equals(o) { return o instanceof PieChartDrift && this.drifted === o.drifted && this.last === o.last; }

    time(now, runs) {
        const next = (this.drifted ?? now) + (runs ? (this.last !== null ? smax(0, now - this.last) : 0) : 0);
        this.drifted = next;
        this.last = runs ? now : null;
        return next;
    }
}
