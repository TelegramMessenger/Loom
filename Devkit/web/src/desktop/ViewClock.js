function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class ViewClock {
    constructor(style, time) {
        if (style === undefined) return;
        [this.speed, this.offset, this.delay] = ViewClock.settings(style);
        this.local = time;
        this.anchor = time;
        this.hold = this.delay;
    }

    clone() { return Object.assign(new ViewClock(), this); }

    time(time) {
        const passed = time - this.anchor;
        return this.local + (passed <= 0 ? passed : Math.max(0, passed - this.hold)) * this.speed;
    }

    follow(style, time) {
        const [speed, offset, delay] = ViewClock.settings(style);
        if (!(speed !== this.speed || offset !== this.offset || delay !== this.delay)) return;
        this.local = this.time(time) + offset - this.offset;
        this.hold = delay === this.delay ? Math.max(0, this.hold - Math.max(0, time - this.anchor)) : delay;
        this.anchor = time;
        this.speed = speed;
        this.offset = offset;
        this.delay = delay;
    }

    static stands(style) { return style.speed <= 0; }

    static settings(style) {
        return [smin(100, smax(0, style.speed)), style.timeOffset, smax(0, style.beginTime)];
    }
}
