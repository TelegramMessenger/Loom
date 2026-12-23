import { LoomRect, LoomPoint } from '../geometry/LoomGeometry.js';

export class LoomCardFlipCurve {
    static duration = 0.4;
    static minimumScale = 0.9;
    static maximumShade = 0.55;
    static defaultSteps = 60;

    static shade(fraction) {
        return Math.sin(fraction * Math.PI) * LoomCardFlipCurve.maximumShade;
    }

    static scale(fraction) {
        return 1 - Math.sin(fraction * Math.PI) * (1 - LoomCardFlipCurve.minimumScale);
    }

    static shadeValues(steps = LoomCardFlipCurve.defaultSteps) {
        if (!(steps > 0)) return [0];
        const out = [];
        for (let i = 0; i <= steps; i++) out.push(LoomCardFlipCurve.shade(i / steps));
        return out;
    }

    static scaleValues(steps = LoomCardFlipCurve.defaultSteps) {
        if (!(steps > 0)) return [1];
        const out = [];
        for (let i = 0; i <= steps; i++) out.push(LoomCardFlipCurve.scale(i / steps));
        return out;
    }

    static faceRotationAngles(isOutgoing) {
        return isOutgoing ? { from: 0, to: Math.PI } : { from: -Math.PI, to: 0 };
    }

    static restoredFrame(current, saved) {
        const moved = !current.equals(new LoomRect(LoomPoint.zero, saved.size));
        return moved ? current : saved;
    }
}
