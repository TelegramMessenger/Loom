import { CGPoint, CGRect } from '../core/geometry.js';
import { eq } from '../core/swift.js';
import { LoomTransform3D } from './Transform3D.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomScrollBendStrip {
    constructor(bounds, position, transform, portalFrame) {
        this.bounds = bounds;
        this.position = position;
        this.transform = transform;
        this.portalFrame = portalFrame;
    }

    clone() { return new LoomScrollBendStrip(this.bounds.clone(), this.position.clone(), this.transform.clone(), this.portalFrame.clone()); }
    equals(o) {
        return o instanceof LoomScrollBendStrip && this.bounds.equals(o.bounds) && this.position.equals(o.position)
            && this.transform.equals(o.transform) && this.portalFrame.equals(o.portalFrame);
    }
}

const MASK_STEPS = 5;
const MASK_LOCATIONS = Object.freeze(Array.from({ length: MASK_STEPS + 1 }, (_, i) => i / MASK_STEPS));
const MASK_ALPHAS = Object.freeze(Array.from({ length: MASK_STEPS + 1 }, (_, i) => {
    const stop = i / MASK_STEPS;
    return 1 - stop * stop;
}));

export class LoomScrollBendLayout {
    static depth = 25;
    static lead = 4;
    static fade = 6;
    static stripCount = 8;
    static maskStepCount = MASK_STEPS;
    static perspective = 1 / 240;

    static maskLocations = MASK_LOCATIONS;
    static maskAlphas = MASK_ALPHAS;
    static get maskStartPoint() { return new CGPoint(0, 1 - LoomScrollBendLayout.fade / LoomScrollBendLayout.depth); }
    static get maskEndPoint() { return new CGPoint(0, 1); }

    constructor(size, depth = LoomScrollBendLayout.depth, lead = LoomScrollBendLayout.lead, stripCount = LoomScrollBendLayout.stripCount, perspective = LoomScrollBendLayout.perspective) {
        const start = smax(0, size.height - depth + lead);
        const full = new CGRect(0, 0, size.width, size.height);
        this.viewportFrame = full;
        this.clipFrame = new CGRect(0, 0, size.width, start);
        this.edgeFrame = new CGRect(0, size.height - depth, size.width, depth);
        this.edgeMaskFrame = new CGRect(0, 0, this.edgeFrame.size.width, this.edgeFrame.size.height);
        if (!(stripCount > 0)) {
            this.stripLength = 0;
            this.strips = [];
            return;
        }
        const step = Math.PI / 2 / stripCount;
        const length = 2 * Math.sin(step / 2) * depth;
        this.stripLength = length;
        this.strips = [];
        for (let index = 0; index < stripCount; index++) {
            const angle = index * step;
            let transform = LoomTransform3D.identity;
            transform.m34 = perspective;
            transform = transform.translatedBy(0, Math.sin(angle) * depth, (1 - Math.cos(angle)) * depth);
            transform = transform.rotatedBy(angle + step / 2, 1, 0, 0);
            this.strips.push(new LoomScrollBendStrip(
                new CGRect(0, 0, size.width, length),
                new CGPoint(size.width / 2, lead),
                transform,
                full.offsetBy(0, -start - index * length),
            ));
        }
    }

    equals(o) {
        return o instanceof LoomScrollBendLayout && this.viewportFrame.equals(o.viewportFrame) && this.clipFrame.equals(o.clipFrame)
            && this.edgeFrame.equals(o.edgeFrame) && this.edgeMaskFrame.equals(o.edgeMaskFrame) && this.stripLength === o.stripLength
            && eq(this.strips, o.strips);
    }
}
