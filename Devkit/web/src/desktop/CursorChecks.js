export class CursorChecks {
    static interval = 0.05;

    constructor() {
        this.last = null;
    }

    clone() {
        const c = new CursorChecks();
        c.last = this.last;
        return c;
    }

    isDue(point, time, drawsAgainSoon) {
        const last = this.last;
        if (drawsAgainSoon && last !== null && last.point.equals(point) && time >= last.time && time - last.time < CursorChecks.interval) return false;
        this.last = { point, time };
        return true;
    }
}
