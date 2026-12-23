import { K } from './Value.js';
import { CGRect } from './geometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomCubeState {
    constructor(v) {
        const r = v.v;
        this.progress = smax(0, smin(1, r.get('progress')?.asDouble ?? 0));
        this.direction = r.get('direction')?.text === 'left' ? -1 : 1;
        this.settle = r.get('settle')?.isTruthy ?? false;
        this.box = null;
        const b = r.get('box')?.asList;
        if (b != null && b.length === 4) {
            const x = b[0].asDouble, y = b[1].asDouble, w = b[2].asDouble, h = b[3].asDouble;
            if (x !== null && y !== null && w !== null && h !== null && w > 0 && h > 0) this.box = new CGRect(x, y, w, h);
        }
    }

    static init$_(v) { return v.k === K.record ? new LoomCubeState(v) : null; }

    clone() {
        const c = Object.create(LoomCubeState.prototype);
        c.progress = this.progress;
        c.direction = this.direction;
        c.settle = this.settle;
        c.box = this.box?.clone() ?? null;
        return c;
    }

    faceOpacity(index, progress) {
        return Math.fround(index === 0 ? 1 - progress : progress);
    }

    shouldSettle(previous) {
        return this.settle && previous !== null && previous !== this.progress && (this.progress === 0 || this.progress === 1);
    }
}
