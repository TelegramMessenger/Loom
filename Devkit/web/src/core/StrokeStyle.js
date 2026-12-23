import { Value, K } from './Value.js';
import { StrokeTrim } from './StrokeTrim.js';
import { hashCombine, hashString } from './swift.js';

const hashNumber = x => hashString(String(x));

export class LoomStrokeDash {
    constructor(pattern, phase) {
        this.pattern = pattern;
        this.phase = phase;
    }

    static init$pattern$phase(pattern, phase) { return new LoomStrokeDash(pattern, phase); }

    static init$_(value) {
        let list, phase;
        switch (value.k) {
            case K.list:
                list = value.v;
                phase = 0;
                break;
            case K.record: {
                const fields = value.v;
                list = (fields.get('pattern') ?? fields.get('value'))?.asList ?? null;
                phase = fields.get('phase')?.asCoordinate ?? 0;
                break;
            }
            default: return null;
        }
        if (list === null || list.length === 0) return null;
        return new LoomStrokeDash(list.map(v => Math.max(0, v.asCoordinate ?? 0)), phase);
    }

    clone() { return new LoomStrokeDash(this.pattern.slice(), this.phase); }

    equals(o) {
        return o instanceof LoomStrokeDash && this.phase === o.phase && this.pattern.length === o.pattern.length
            && this.pattern.every((x, i) => x === o.pattern[i]);
    }

    hash() {
        let h = hashNumber(this.phase);
        for (const x of this.pattern) h = hashCombine(h, hashNumber(x));
        return h;
    }
}

export class LoomStrokeOverride {
    constructor(trim, dash, cap, join) {
        this.trim = trim;
        this.dash = dash;
        this.cap = cap;
        this.join = join;
    }

    equals(o) {
        return o instanceof LoomStrokeOverride && this.trim.equals(o.trim) && (this.dash === null ? o.dash === null : this.dash.equals(o.dash))
            && this.cap === o.cap && this.join === o.join;
    }

    static init$_(style) {
        if (!(style.stroke !== Value.null || style.dash !== Value.null || style.lineCap.length !== 0 || style.lineJoin.length !== 0)) return null;
        return new LoomStrokeOverride(StrokeTrim.init$_(style.stroke), LoomStrokeDash.init$_(style.dash), style.lineCap, style.lineJoin);
    }
}
