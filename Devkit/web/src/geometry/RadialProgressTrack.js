const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const CurveProto = {
    callAsFunction(t) {
        switch (this.$) {
            case 'linear': return t;
            case 'easeOut': return 1 - Math.pow(1 - t, 3);
            case 'easeInOut': return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
            case 'hermite': {
                const a = this._0, b = this._1;
                const t2 = t * t, t3 = t2 * t;
                return (t3 - 2 * t2 + t) * a + (-2 * t3 + 3 * t2) + (t3 - t2) * b;
            }
        }
        return t;
    },
    equals(o) { return o != null && o.$ === this.$ && o._0 === this._0 && o._1 === this._1; },
};
const curve = (fields) => Object.freeze(Object.assign(Object.create(CurveProto), fields));

export class RadialProgressCurve {
    static linear = curve({ $: 'linear' });
    static easeOut = curve({ $: 'easeOut' });
    static easeInOut = curve({ $: 'easeInOut' });
    static hermite(_0, _1) { return curve({ $: 'hermite', _0, _1 }); }
}

export class RadialProgressTrack {
    constructor(from, to, start, delay, duration, curve) {
        this.from = from;
        this.to = to;
        this.start = start;
        this.delay = delay;
        this.duration = duration;
        this.curve = curve;
    }

    clone() { return new RadialProgressTrack(this.from, this.to, this.start, this.delay, this.duration, this.curve); }

    value(time) {
        if (time < this.start + this.delay) return this.from;
        if (this.duration <= 0 || this.isFinished(time)) return this.to;
        const t = smin(1, smax(0, (time - this.start - this.delay) / this.duration));
        return this.from + (this.to - this.from) * this.curve.callAsFunction(t);
    }

    isFinished(time) { return time >= this.end; }
    get end() { return this.start + this.delay + this.duration; }
}
