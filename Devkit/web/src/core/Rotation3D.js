import { K } from './Value.js';
import { LoomTransform3D } from '../geometry/Transform3D.js';
import { hypot } from './DiscPlacement.js';

const isNormal = (x) => Number.isFinite(x) && Math.abs(x) >= 2 ** -1022;

export class LoomRotation3D {
    constructor() {
        this.degrees = { x: 0, y: 0, z: 0 };
        this.depth = 0.0;
    }

    static init$_(value) {
        const self = new LoomRotation3D();
        const fields = value.k === K.record ? value.v : null;
        const angle = ((fields?.get('value') ?? fields?.get('angle')) ?? value).asDouble ?? 0;
        if (!(angle !== 0 && Number.isFinite(angle))) return null;
        const axis = fields?.get('axis')?.text.toLowerCase() ?? null;
        switch (axis) {
            case 'x': self.degrees.x = angle; break;
            case 'z': self.degrees.z = angle; break;
            default: self.degrees.y = angle;
        }
        const perspective = fields?.get('perspective')?.asDouble ?? 500;
        if (isNormal(perspective) && perspective > 0) self.depth = -1 / perspective;
        return self;
    }

    clone() { const r = new LoomRotation3D(); r.degrees = { ...this.degrees }; r.depth = this.depth; return r; }
    equals(o) {
        return o instanceof LoomRotation3D && this.degrees.x === o.degrees.x && this.degrees.y === o.degrees.y
            && this.degrees.z === o.degrees.z && this.depth === o.depth;
    }

    get isZero() { return this.degrees.x === 0 && this.degrees.y === 0 && this.degrees.z === 0; }

    get transform() {
        const transform = LoomTransform3D.identity;
        transform.m34 = this.depth;
        const d = this.degrees;
        const angle = hypot(hypot(d.x, d.y), d.z);
        return transform.rotatedBy(angle / 180 * Math.PI, d.x, d.y, d.z);
    }
}
