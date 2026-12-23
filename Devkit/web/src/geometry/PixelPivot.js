import { CGPoint } from '../core/geometry.js';
import { LoomTransform3D } from './Transform3D.js';

export class PixelPivot {
    constructor() {
        this.point = CGPoint.zero;
    }

    static init() { return new PixelPivot(); }

    static init$size$scale(size, scale) {
        const p = new PixelPivot();
        p.point = new CGPoint(Math.floor(size.width / 2 * scale) / scale, Math.floor(size.height / 2 * scale) / scale);
        return p;
    }

    clone() {
        const p = new PixelPivot();
        p.point = this.point.clone();
        return p;
    }

    equals(o) { return o instanceof PixelPivot && this.point.equals(o.point); }

    scaled(s) { return LoomTransform3D.scale(s, this.point); }
}

export function install() {
    LoomTransform3D.scale = function scale(factor, pivot) {
        const scaled = LoomTransform3D.identity.translatedBy(pivot.x, pivot.y, 0).scaledBy(factor, factor, 1);
        return scaled.translatedBy(-pivot.x, -pivot.y, 0);
    };
}
