import { CGPoint } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { LoomTiming, LoomTimingCurve } from '../core/Motion.js';
import { LoomPoint, LoomRect } from '../geometry/LoomGeometry.js';
import { LoomRippleGeometry } from '../geometry/RippleGeometry.js';
import { Affine } from './Affine.js';
import { Canvas } from './Canvas.js';

let curve = null;
function rippleCurve() {
    if (curve === null) {
        const points = LoomRippleGeometry.growControlPoints;
        curve = new LoomTimingCurve(LoomTiming.bezier(points[0], points[1], points[2], points[3]));
    }
    return curve;
}

class Wave {
    constructor(link, center, reach, start, end = null) {
        this.link = link;
        this.center = center;
        this.reach = reach;
        this.start = start;
        this.end = end;
    }

    radius(time) { return this.reach * rippleCurve().value((time - this.start) / LoomRippleGeometry.growDuration); }

    opacity(time) { return this.end !== null ? 1 - Math.min(1, Math.max(0, (time - this.end) / LoomRippleGeometry.fadeDuration)) : 1; }

    isMoving(time) { return this.end !== null || time - this.start < LoomRippleGeometry.growDuration; }
}

export class Ripples {
    static Wave = Wave;

    constructor() {
        this.waves = [];
    }

    get target() {
        const wave = this.waves.length > 0 ? this.waves[this.waves.length - 1] : null;
        if (wave === null || wave.end !== null) return null;
        return wave.link.element ?? null;
    }

    begin(e, p, time) {
        this.end(time);
        if (e.style.ripple == null || e.style.disabled || e.kind === NodeKind.toggle) return;
        const wave = LoomRippleGeometry.waveFrame(new LoomPoint(p.x, p.y), LoomRect.init$x$y$width$height(0, 0, e.frame.width, e.frame.height));
        if (wave === null) return;
        this.waves.push(new Wave(e.link, p, wave.width / 2, time));
    }

    end(time) {
        const i = this.waves.length - 1;
        if (i < 0 || this.waves[i].end !== null) return;
        this.waves[i].end = time;
    }

    removeSettled(time) {
        this.waves = this.waves.filter(w => !(w.link.element == null || w.opacity(time) === 0));
    }

    current(e) { return this.waves.length === 0 ? [] : this.waves.filter(w => w.link.element === e); }
}

export class ConvexShape {
    static turn(center, radius, start, angle) {
        if (!(Number.isFinite(radius) && radius > 0)) return [center];
        const step = 2 * Math.acos(Math.max(0, 1 - 0.05 / Math.max(radius, 0.1)));
        const steps = Math.max(3, Math.trunc(Math.min(512, Math.ceil(angle / step))));
        const out = [];
        for (let i = 0; i <= steps; i++) {
            const a = start + angle * i / steps;
            out.push(new CGPoint(center.x + radius * Math.cos(a), center.y + radius * Math.sin(a)));
        }
        return out;
    }

    static circle(center, radius) { return ConvexShape.turn(center, radius, 0, 2 * Math.PI).slice(0, -1); }

    static rectangle(r, radii) {
        const x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY;
        return ConvexShape.turn(new CGPoint(x0 + radii.tl, y0 + radii.tl), radii.tl, Math.PI, Math.PI / 2)
            .concat(ConvexShape.turn(new CGPoint(x1 - radii.tr, y0 + radii.tr), radii.tr, -Math.PI / 2, Math.PI / 2))
            .concat(ConvexShape.turn(new CGPoint(x1 - radii.br, y1 - radii.br), radii.br, 0, Math.PI / 2))
            .concat(ConvexShape.turn(new CGPoint(x0 + radii.bl, y1 - radii.bl), radii.bl, Math.PI / 2, Math.PI / 2));
    }

    static intersection(shape, clip) {
        let result = shape;
        for (let i = 0; i < clip.length; i++) {
            const a = clip[i], b = clip[(i + 1) % clip.length], old = result;
            if (a.equals(b) || old.length === 0) continue;
            const side = p => (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x);
            result = [];
            let last = old[old.length - 1], before = side(last);
            for (const p of old) {
                const now = side(p);
                if ((now >= 0) !== (before >= 0)) {
                    const k = before / (before - now);
                    result.push(new CGPoint(last.x + (p.x - last.x) * k, last.y + (p.y - last.y) * k));
                }
                if (now >= 0) result.push(p);
                last = p;
                before = now;
            }
        }
        return result;
    }
}

const canvasMembers = {
    circle(center, radius, rect, radii, ink) {
        if (!(radius > 0 && ink.a > 0 && this.alpha > 0 && rect.width > 0 && rect.height > 0)) return;
        const farthest = Math.hypot(Math.max(center.x - rect.minX, rect.maxX - center.x), Math.max(center.y - rect.minY, rect.maxY - center.y));
        if (radius >= farthest - 0.01) return this.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, ink);
        const flat = this.clone();
        const t = this.t;
        let shape;
        if (t.isStraight) {
            flat.t = new Affine();
            let clipped = ConvexShape.intersection(ConvexShape.circle(t.apply$_(center), radius * t.magnitude), ConvexShape.rectangle(t.area(rect).rect, radii.map(v => v * t.magnitude)));
            for (const clip of this.clips) clipped = ConvexShape.intersection(clipped, ConvexShape.rectangle(this.points(clip.rect).rect, clip.radii.map(v => v / this.scale)));
            shape = clipped;
        } else {
            shape = ConvexShape.intersection(ConvexShape.circle(center, radius), ConvexShape.rectangle(rect, radii));
        }
        if (shape.length > 2) flat.fill$_$_(shape, ink);
    },
};

export function install() {
    Object.assign(Canvas.prototype, canvasMembers);
}
