import { LoomTransform3D } from '../geometry/Transform3D.js';

let perspectiveCache = null;

export class LoomCubeGeometry {
    static get settleDuration() { return 0.25; }

    static get perspective() {
        if (perspectiveCache === null) {
            const t = LoomTransform3D.identity;
            t.m34 = 1.0 / -3500;
            perspectiveCache = t;
        }
        return perspectiveCache.clone();
    }

    static faceTransform(index, width, direction) {
        if (index !== 1) return LoomTransform3D.identity;
        let t = LoomTransform3D.identity;
        if (direction > 0) {
            t = t.translatedBy(-width, 0, 0);
            t = t.rotatedBy(-Math.PI / 2, 0, 1, 0);
        } else {
            t = t.rotatedBy(Math.PI / 2, 0, 1, 0);
            t = t.translatedBy(width, 0, 0);
        }
        const d = width / 2;
        return LoomTransform3D.identity
            .translatedBy(-d, 0, 0)
            .concatenating(t)
            .concatenating(LoomTransform3D.identity.translatedBy(d, 0, 0));
    }

    static sublayerTransform(progress, direction, half) {
        const rotation = LoomTransform3D.init$rotationAngle$x$y$z(direction * (Math.PI / 2) * progress, 0, 1, 0);
        const translation = LoomTransform3D.identity.translatedBy(direction * half * progress, 0, -half * progress);
        return rotation.concatenating(translation).concatenating(LoomCubeGeometry.perspective);
    }

    static pivoted(t, dx, dy) {
        if (!(dx !== 0 || dy !== 0)) return t;
        return LoomTransform3D.identity
            .translatedBy(-dx, -dy, 0)
            .concatenating(t)
            .concatenating(LoomTransform3D.identity.translatedBy(dx, dy, 0));
    }

    static transform$state$face$at$in(state, index, progress, box) {
        return LoomCubeGeometry.transform$state$face$at$around$in(state, index, progress, box, box);
    }

    static transform$state$face$at$around$in(state, index, progress, face, cube) {
        return LoomCubeGeometry.pivoted(LoomCubeGeometry.faceTransform(index, face.width, state.direction), face.midX, face.midY)
            .concatenating(LoomCubeGeometry.pivoted(LoomCubeGeometry.sublayerTransform(progress, state.direction, cube.width / 2), cube.midX, cube.midY));
    }

    static boxOffset(state, center) {
        const box = state.box;
        if (box == null) return { dx: 0, dy: 0 };
        return { dx: box.midX - center.x, dy: box.midY - center.y };
    }
}
