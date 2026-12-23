const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSegmentCurves {
    constructor(frames, convert = t => t) {
        this.convert = convert;
        const curves = frames.curves !== null && frames.curves !== undefined && frames.curves.length !== 0 ? frames.curves : [frames.timing];
        this.shared = curves.map(convert);
        this.overrides = frames.trackCurves;
    }

    selected(track) {
        if (track !== null && track !== undefined) {
            const own = this.overrides.get(track);
            if (own !== undefined) return [this.convert(own)];
        }
        return this.shared;
    }

    expanded(track, values) {
        const count = smax(1, values - 1);
        const curves = this.selected(track);
        if (curves.length === count) return curves;
        if (curves.length === 1) return new Array(count).fill(curves[0]);
        const out = [];
        for (let i = 0; i < count; i++) out.push(curves[smin(i, curves.length - 1)]);
        return out;
    }
}
