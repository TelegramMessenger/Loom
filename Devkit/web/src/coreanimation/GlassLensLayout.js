import { LoomPoint, LoomRect } from '../geometry/LoomGeometry.js';

export class LoomGlassLensLayout {
    constructor(frame, progress, canvasSize, scale, renderOutset) {
        const radius = frame.height / 2;
        const bounds = new LoomRect(LoomPoint.zero, frame.size);
        this.surfaceFrame = frame;
        this.backdropFrame = frame.insetBy(-renderOutset, -renderOutset);
        this.unlensedContentFrame = new LoomRect(LoomPoint.zero, canvasSize);
        this.contentBounds = bounds;
        this.fieldBounds = bounds.insetBy(-renderOutset, -renderOutset);
        this.scale = scale;
        this.opacity = Math.fround(progress);
        this.cornerRadius = radius;
        this.backdropDisplacement = 9 * progress;
        this.backdropEffectHeight = canvasSize.height * 0.75;
        this.innerRefractionAmount = -0.3 * radius;
        this.innerRefractionHeight = 0.2 * radius;
        this.shadowAmount = 0.5 * radius;
        this.contentDisplacement = -0.4 * radius * progress;
        this.contentEffectHeight = 0.32 * radius;
        this.aberrationAmount = frame.height / 19;
        this.aberrationOffset = radius / 0.9;
        this.edgeStart = -0.4 * radius;
    }
}
