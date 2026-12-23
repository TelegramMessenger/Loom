import { CGPoint } from '../core/geometry.js';
import { LoomTransform3D } from './Transform3D.js';

export function install() {
    LoomTransform3D.anchorPoint = function anchorPoint(anchor, bounds) {
        return new CGPoint(
            bounds.origin.x + anchor.x * bounds.size.width,
            bounds.origin.y + anchor.y * bounds.size.height,
        );
    };
    Object.assign(LoomTransform3D.prototype, {
        anchored(anchor, anchorZ = 0, bounds) {
            const pivot = LoomTransform3D.anchorPoint(anchor, bounds);
            const toPivot = LoomTransform3D.identity.translatedBy(-pivot.x, -pivot.y, -anchorZ);
            const fromPivot = LoomTransform3D.identity.translatedBy(pivot.x, pivot.y, anchorZ);
            return toPivot.concatenating(this).concatenating(fromPivot);
        },
    });
}
