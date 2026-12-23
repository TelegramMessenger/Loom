import { CGRect } from '../core/geometry.js';
import { LoomPoint, LoomRect, LoomTransform } from '../geometry/LoomGeometry.js';

import { LoomUniformScale } from '../geometry/UniformScale.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function zoomRect(r) { return LoomRect.init$x$y$width$height(r.minX, r.minY, r.width, r.height); }

export class LoomZoomMotion {
    constructor(transform, radius) {
        this.transform = transform;
        this.radius = radius;
    }

    static init$from$to$anchor$presentedAxis$presentedRadius$targetRadius(old, nw, anchor, presentedAxis, presentedRadius, targetRadius) {
        const flip = LoomUniformScale.flip(zoomRect(old), zoomRect(nw), new LoomPoint(anchor.x, anchor.y));
        if (flip === null) return null;
        let radius = null;
        if (targetRadius !== null) {
            const visual = presentedRadius * smax(Math.hypot(presentedAxis.x, presentedAxis.y), 0.0001);
            const start = LoomUniformScale.modelRadius(visual, smax(flip.a, 0.0001));
            const end = smin(targetRadius, smin(nw.width, nw.height) / 2);
            radius = { from: start, to: end, animated: Math.abs(visual - end) > 0.01 || Math.abs(start - end) > 0.01 };
        }
        return new LoomZoomMotion(flip, radius);
    }
}

export class LoomZoomGroup {
    constructor(oldFrame, newFrame) {
        this.oldFrame = zoomRect(oldFrame);
        this.newFrame = zoomRect(newFrame);
    }

    beforeMove(frame) {
        return frame.offsetBy(this.oldFrame.minX - this.newFrame.minX, this.oldFrame.minY - this.newFrame.minY);
    }

    descendantStart(old, nw) {
        const expected = LoomZoomGroup.map(nw, this.newFrame, this.oldFrame);
        if (LoomUniformScale.framesMatch(zoomRect(expected), zoomRect(old))) return null;
        return LoomZoomGroup.map(old, this.oldFrame, this.newFrame);
    }

    static map(frame, source, target) {
        const min = LoomUniformScale.maps(new LoomPoint(frame.minX, frame.minY), source, target);
        const max = LoomUniformScale.maps(new LoomPoint(frame.maxX, frame.maxY), source, target);
        if (min === null || max === null) return frame;
        return new CGRect(min.x, min.y, max.x - min.x, max.y - min.y);
    }
}
