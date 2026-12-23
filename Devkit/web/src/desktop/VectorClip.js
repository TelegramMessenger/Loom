import { CGRect } from '../core/geometry.js';
import { VectorContent, VectorVerb } from '../core/Vector.js';
import { Affine } from './Affine.js';
import { stepPoints } from './Stroke.js';

function coreSteps(c, node, visit) {
    return (c.steps$_$_ ?? c.steps).call(c, node, visit);
}

export class ClipExtent {
    constructor() {
        this.low = Infinity;
        this.high = -Infinity;
    }

    include(value) {
        this.low = Math.min(this.low, value);
        this.high = Math.max(this.high, value);
    }

    quad(p, q, r) {
        const a = p - 2 * q + r;
        if (a === 0) return;
        const t = (p - q) / a;
        if (t > 0 && t < 1) this.include(p + t * (2 * (q - p) + t * a));
    }

    cubic(p, q, r, s) {
        const a = s - p + 3 * (q - r), b = p - 2 * q + r, c = q - p;
        const value = t => p + t * (3 * c + t * (3 * b + t * a));
        if (a === 0) {
            if (b === 0) return;
            const t = -c / (2 * b);
            if (t > 0 && t < 1) this.include(value(t));
        } else {
            const d = b * b - a * c;
            if (!(d >= 0)) return;
            const root = Math.sqrt(d);
            const k = b < 0 ? -b + root : -b - root;
            if (k === 0) return;
            for (const t of [k / a, c / k]) {
                if (t > 0 && t < 1) this.include(value(t));
            }
        }
    }
}

const RECT = [VectorVerb.move, VectorVerb.line, VectorVerb.line, VectorVerb.line, VectorVerb.close];

const contentMembers = {
    fitsViewport(viewport, placement) {
        const fits = (from, to, parent) => {
            let i = from;
            while (i < to) {
                const node = this.nodes[i], at = this.affine(node.transform).then(parent);
                if (node.group) {
                    if (!fits(i + 1, node.end, at)) return false;
                    i = node.end;
                    continue;
                }
                if (!node.fill.isNone || node.isStroked) {
                    let bounds = this.pathBounds(node, at);
                    if (!bounds.isNull) {
                        if (node.isStroked) {
                            const reach = node.strokeWidth * Math.max(4, node.miter) / 2;
                            bounds = bounds.insetBy(-reach * Math.hypot(at.a, at.c), -reach * Math.hypot(at.b, at.d));
                        }
                        if (!viewport.contains(bounds)) return false;
                    }
                }
                i += 1;
            }
            return true;
        };
        return fits(0, this.nodes.length, placement);
    },

    pathBounds(n, transform, moves = false) {
        const x = new ClipExtent(), y = new ClipExtent();
        let last = { x: 0.0, y: 0.0 }, start = last;
        coreSteps(this, n, (verb, coordinates) => {
            const points = stepPoints(coordinates).map(p => transform.apply$_$_(p.x, p.y));
            switch (verb) {
                case VectorVerb.move:
                    start = points[0];
                    last = start;
                    if (moves) {
                        x.include(start.x);
                        y.include(start.y);
                    }
                    return;
                case VectorVerb.line: break;
                case VectorVerb.quad:
                    x.quad(last.x, points[0].x, points[1].x);
                    y.quad(last.y, points[0].y, points[1].y);
                    break;
                case VectorVerb.cubic:
                    x.cubic(last.x, points[0].x, points[1].x, points[2].x);
                    y.cubic(last.y, points[0].y, points[1].y, points[2].y);
                    break;
                case VectorVerb.close:
                    last = start;
                    return;
            }
            if (points.length === 0) return;
            const end = points[points.length - 1];
            x.include(last.x);
            y.include(last.y);
            x.include(end.x);
            y.include(end.y);
            last = end;
        });
        if (!(x.low <= x.high)) return CGRect.null;
        return new CGRect(x.low, y.low, x.high - x.low, y.high - y.low);
    },

    coversClip(n, transform, area) {
        if (!(transform.b === 0 && transform.c === 0 && n.verbCount === 5)) return false;
        const start = n.verbStart;
        for (let k = 0; k < 5; k++) if (this.verbs[start + k] !== RECT[k].rawValue) return false;
        const i = n.pointStart, points = this.points;
        const horizontal = points[i + 1] === points[i + 3] && points[i + 5] === points[i + 7]
            && points[i] === points[i + 6] && points[i + 2] === points[i + 4];
        const vertical = points[i] === points[i + 2] && points[i + 4] === points[i + 6]
            && points[i + 1] === points[i + 7] && points[i + 3] === points[i + 5];
        if (!(horizontal || vertical)) return false;
        const frame = this.box(n);
        if (frame === null) return false;
        return transform.bounds(frame).insetBy(-0.01, -0.01).contains(area);
    },

    clipContains(area, index, target) {
        if (!(this.nodes[index].clip >= 0)) return true;
        const clip = this.clips[this.nodes[index].clip];
        const placed = this.placedClip(clip, index, target);
        if (placed === null) return false;
        for (let k = clip.start; k < clip.end; k++) {
            const outline = this.clipNodes[k];
            if (this.coversClip(outline, this.affine(outline.transform).then(placed.transform), area)) return true;
        }
        return false;
    },

    cutout(clip, area, index, t, tinted) {
        if (clip.end - clip.start !== 1) return null;
        const outline = this.clipNodes[clip.start];
        if (!(outline.verbCount > 5)) return null;
        const n = this.nodes[index];
        let opacity = 1.0, painted = null;
        const stack = [];
        let hidden = index;
        const to = n.group ? n.end : index + 1;
        for (let i = index; i < to; i++) {
            const node = this.nodes[i];
            if (this.clipsAll(node)) hidden = Math.max(hidden, node.group ? node.end : i + 1);
            while (stack.length > 0 && stack[stack.length - 1].end <= i) stack.pop();
            const top = stack.length > 0 ? stack[stack.length - 1] : null;
            const at = i === index ? t : this.affine(node.transform).then(top?.at ?? t);
            if (i !== index && i >= hidden && !this.clipContains(area, i, at)) return null;
            const fade = i === index ? 1 : (top?.opacity ?? 1) * node.opacity;
            if (node.group) {
                stack.push({ end: node.end, at, opacity: fade });
                continue;
            }
            if (!(painted === null && i >= hidden && node.stroke.isNone && !node.fill.isNone)) return null;
            if (!this.coversClip(node, at, area)) return null;
            painted = node;
            opacity = fade;
        }
        if (painted === null) return null;
        if (painted.fill.$ === 'gradient' && (!tinted || this.gradients[painted.fill._0].colors.some(c => (c & 0xff) < 0xff))) return null;
        painted = painted.clone();
        painted.verbStart = outline.verbStart;
        painted.verbCount = outline.verbCount;
        painted.pointStart = outline.pointStart;
        painted.evenOdd = outline.evenOdd;
        painted.transform = outline.transform;
        return { shape: painted, opacity };
    },

    objectBounds(index, transform = new Affine()) {
        const n = this.nodes[index];
        if (!n.group) return this.pathBounds(n, transform);
        let bounds = CGRect.null;
        let child = index + 1;
        while (child < n.end) {
            const at = this.affine(this.nodes[child].transform).then(transform);
            bounds = bounds.union(this.objectBounds(child, at));
            child = this.nodes[child].end;
        }
        return bounds;
    },

    placedClip(clip, index, target) {
        let placement = this.affine(clip.transform);
        if (!clip.userSpace) {
            const bounds = this.objectBounds(index);
            if (bounds.isEmpty) return null;
            placement = placement.then(Affine.scale(bounds.width, bounds.height)).then(Affine.translation(bounds.minX, bounds.minY));
        }
        placement = placement.then(target);
        let area = CGRect.null;
        for (let k = clip.start; k < clip.end; k++) {
            const outline = this.clipNodes[k];
            const at = this.affine(outline.transform).then(placement);
            if (clip.userSpace) {
                const frame = this.box(outline);
                if (frame !== null) area = area.union(at.bounds(frame));
            } else {
                area = area.union(this.pathBounds(outline, at));
            }
        }
        return area.isEmpty ? null : { area, transform: placement };
    },
};

export function install() {
    Object.assign(VectorContent.prototype, contentMembers);
}
