import { K } from './Value.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class StrokeTrim {
    static keyframe(track, value) {
        return track === 'lineDashPhase' ? value : track === 'lineWidth' ? smax(0, value) : smin(1, smax(0, value));
    }

    constructor(start, end) {
        this.start = smax(0, smin(1, start));
        this.end = smax(0, smin(1, end));
    }
    static init$start$end(start, end) { return new StrokeTrim(start, end); }
    static init$_(stroke) {
        if (stroke.k === K.record) {
            const fields = stroke.v;
            return new StrokeTrim(fields.get('start')?.asDouble ?? 0, fields.get('end')?.asDouble ?? fields.get('value')?.asDouble ?? 1);
        }
        return new StrokeTrim(0, stroke.asDouble ?? 1);
    }

    clone() { return new StrokeTrim(this.start, this.end); }
    equals(o) { return o instanceof StrokeTrim && this.start === o.start && this.end === o.end; }
}
