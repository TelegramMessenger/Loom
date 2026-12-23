import { LoomPoint } from './LoomGeometry.js';

const smin = (x, y) => (y < x ? y : x);

class Geometry {
    constructor(center, finStart, finEnd, lineWidth) {
        this.center = center;
        this.finStart = finStart;
        this.finEnd = finEnd;
        this.lineWidth = lineWidth;
    }
}

export class SpinnerDrawing {
    static Geometry = Geometry;
    static finCount = 12;
    static stepInterval = 0.04;
    static stepAngle = 2 * Math.PI / 12;
    static stoppedAlpha = 0.15;

    static alpha(position, phase) {
        return Math.pow(0.85, (position + phase) % SpinnerDrawing.finCount);
    }

    static geometry(size) {
        const length = smin(size.width, size.height);
        return new Geometry(
            new LoomPoint(size.width / 2, size.height / 2),
            new LoomPoint(0, 0.234375 * length),
            new LoomPoint(0, 0.421875 * length),
            0.0859375 * length);
    }
}
