import { CGPoint, CGRect } from './geometry.js';
import { K } from './Value.js';
import { eq } from './swift.js';

const fmod = (x, y) => x % y;

export class LoomTextPathSpec {
    constructor() {
        this.rect = null;
        this.radius = 0;
        this.offset = 0;
        this.speed = 0;
        this.inset = 0;
        this.centered = false;
        this.copies = 1;
        this.tracking = 0;
    }

    static init$_(value) {
        if (value == null || value.k !== K.record) return null;
        const r = value.v;
        const spec = new LoomTextPathSpec();
        const rect = r.get('rect');
        const l = rect !== null && rect.k === K.list ? rect.v : null;
        if (l !== null && l.length === 4) {
            const x = l[0].asDouble, y = l[1].asDouble, w = l[2].asDouble, h = l[3].asDouble;
            if (x !== null && y !== null && w !== null && h !== null && [x, y, w, h].every(v => Math.abs(v) <= 1_000_000) && w > 0 && h > 0) {
                spec.rect = new CGRect(x, y, w, h);
            }
        }
        const number = key => {
            const v = r.get(key)?.asDouble ?? null;
            return v === null || !Number.isFinite(v) ? 0 : v;
        };
        spec.radius = Math.max(0, number('radius'));
        spec.offset = number('offset');
        spec.speed = Math.max(0, Math.min(10_000, number('speed')));
        spec.inset = number('inset');
        spec.centered = r.get('anchor')?.asString === 'center';
        spec.copies = Math.max(1, Math.min(8, r.get('repeat')?.asInt ?? 1));
        spec.tracking = Math.max(-1000, Math.min(1000, number('tracking')));
        return spec;
    }

    clone() { return Object.assign(new LoomTextPathSpec(), this, { rect: this.rect?.clone() ?? null }); }

    equals(o) {
        return o instanceof LoomTextPathSpec && eq(this.rect, o.rect) && this.radius === o.radius && this.offset === o.offset && this.speed === o.speed
            && this.inset === o.inset && this.centered === o.centered && this.copies === o.copies && this.tracking === o.tracking;
    }
}

export class LoomRoundedRectPath {
    constructor(rect, radius) {
        const r = Math.max(0, Math.min(radius, rect.width / 2, rect.height / 2));
        this.rect = rect;
        this.radius = r;
        const w = rect.width - 2 * r, h = rect.height - 2 * r, arc = Math.PI * r / 2;
        this.segments = [w, arc, h, arc, w, arc, h, arc];
        this.length = this.segments.reduce((a, b) => a + b, 0);
    }

    point$at(distance) {
        const rect = this.rect, length = this.length;
        if (!(length > 0)) return { point: new CGPoint(rect.midX, rect.midY), angle: 0 };
        let d = fmod(distance, length);
        if (d < 0) d += length;
        const r = this.radius;
        const corners = [new CGPoint(rect.maxX - r, rect.minY + r), new CGPoint(rect.maxX - r, rect.maxY - r), new CGPoint(rect.minX + r, rect.maxY - r), new CGPoint(rect.minX + r, rect.minY + r)];
        const starts = [new CGPoint(rect.minX + r, rect.minY), new CGPoint(rect.maxX, rect.minY + r), new CGPoint(rect.maxX - r, rect.maxY), new CGPoint(rect.minX, rect.maxY - r)];
        const directions = [0, Math.PI / 2, Math.PI, Math.PI * 3 / 2];
        for (let side = 0; side < 4; side++) {
            const straight = this.segments[side * 2];
            if (d <= straight) {
                const a = directions[side];
                return { point: new CGPoint(starts[side].x + Math.cos(a) * d, starts[side].y + Math.sin(a) * d), angle: a };
            }
            d -= straight;
            const arc = this.segments[side * 2 + 1];
            if (d <= arc || side === 3) {
                const swept = r > 0 ? Math.min(d, arc) / r : 0;
                const a = directions[side] + swept;
                const c = corners[side];
                return { point: new CGPoint(c.x + r * Math.sin(a), c.y - r * Math.cos(a)), angle: a };
            }
            d -= arc;
        }
        return { point: starts[0], angle: 0 };
    }

    point$at$inset(distance, inset) {
        const at = this.point$at(distance);
        if (inset === 0) return at;
        return { point: new CGPoint(at.point.x - Math.sin(at.angle) * inset, at.point.y + Math.cos(at.angle) * inset), angle: at.angle };
    }

    unwrappedAngles(steps, inset) {
        let unwrapped = 0;
        let previous = null;
        const out = [];
        for (let step = 0; step <= steps; step++) {
            const at = this.point$at$inset(this.length * step / steps, inset);
            if (previous !== null) {
                let delta = at.angle - previous;
                while (delta > Math.PI) delta -= 2 * Math.PI;
                while (delta < -Math.PI) delta += 2 * Math.PI;
                unwrapped += delta;
            } else {
                unwrapped = at.angle;
            }
            previous = at.angle;
            out.push({ point: at.point, angle: unwrapped });
        }
        return out;
    }
}
