import { Value, K } from './Value.js';
import { LoomTrust } from './Library.js';

export class LoomReplicas {
    static init(value, limit) { return LoomReplicas.init$_$limit(value, limit); }

    static init$_$limit(value, limit) {
        if (value === Value.null || value.k === K.null) return null;
        const number = (names, fallback) => {
            if (value.k !== K.record) return fallback;
            const fields = value.v;
            for (const name of names) {
                const n = fields.get(name)?.asCoordinate ?? null;
                if (n !== null) return n;
            }
            return fallback;
        };
        const r = new LoomReplicas();
        const count = number(['count', 'value'], value.asDouble ?? 1);
        r.count = Number.isNaN(count) ? 1 : Math.trunc(Math.max(1, Math.min(count, limit)));
        r.x = number(['x'], 0);
        r.y = number(['y'], 0);
        r.rotation = number(['rotation'], 0) * Math.PI / 180;
        r.scale = number(['scale'], 1);
        r.delay = number(['delay'], 0);
        r.opacityStep = number(['opacity', 'alpha'], 0);
        return r;
    }

    equals(o) {
        return o instanceof LoomReplicas && this.count === o.count && this.x === o.x && this.y === o.y && this.rotation === o.rotation
            && this.scale === o.scale && this.delay === o.delay && this.opacityStep === o.opacityStep;
    }

    static limit(trust) { return trust === LoomTrust.untrusted ? 64 : 1000; }

    opacity(copy) { return Math.max(0, Math.min(1, 1 + copy * this.opacityStep)); }
}
