import { CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { FireTimerGeometry } from './FireTimerTiming.js';

export class FireTimerRingLayout {
    static normalizeDisc(inset) {
        return Number.isFinite(inset) ? Math.max(0, Math.min(inset, 4096)) : 0;
    }

    static normalizeLineWidth(lineWidth) {
        return Math.min(lineWidth ?? 2, 64);
    }

    static discFrame(size, disc) {
        const x = rounded((size.width - disc) / 2);
        const y = rounded((size.height - disc) / 2);
        return new CGRect(x, y, disc, disc);
    }
}

export class FireTimerRingBox {
    constructor(geometry, box) {
        this.geometry = geometry;
        this.box = box;
    }

    static init$size$lineWidth$stateTimed(size, lineWidth, stateTimed) {
        if (!(stateTimed && Number.isFinite(lineWidth) && lineWidth > 0)) return null;
        const geometry = FireTimerGeometry.make(size, lineWidth);
        if (!(geometry.side > lineWidth)) return null;
        return new FireTimerRingBox(geometry, new CGRect(geometry.origin.x, geometry.origin.y, geometry.side, geometry.side));
    }

    clone() { return new FireTimerRingBox(this.geometry.clone(), this.box.clone()); }
    equals(o) { return o instanceof FireTimerRingBox && this.geometry.equals(o.geometry) && this.box.equals(o.box); }
}
