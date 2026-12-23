import { K } from './Value.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { LoomTransform } from '../geometry/LoomGeometry.js';

export function install() {
    LoomTransform3D.init$loom = function init$loom(v) {
        let list;
        switch (v.k) {
            case K.list: list = v.v; break;
            case K.record: {
                const r = v.v;
                const m = r.get('matrix') ?? r.get('value');
                if (m == null || m.k !== K.list) return null;
                list = m.v;
                break;
            }
            default: return null;
        }
        const n = list.map(x => x.asDouble ?? 0);
        if (n.length === 6) return LoomTransform3D.init$affine(new LoomTransform(n[0], n[1], n[2], n[3], n[4], n[5]));
        if (n.length !== 16) return null;
        return new LoomTransform3D(...n);
    };
}
