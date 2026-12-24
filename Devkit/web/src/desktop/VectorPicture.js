import { CGRect } from '../core/geometry.js';
import { Affine, Area } from './Affine.js';
import { Canvas, Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { VectorContent, VectorNode } from '../core/Vector.js';
import { hashString } from '../core/swift.js';
import { VectorPaintAreas } from './VectorOverlap.js';
import { H, u32, bool, f32, boolResult } from './host.js';

function matrixOf(t) {
    return { a: f32(t.a), b: f32(t.b), c: f32(t.c), d: f32(t.d), tx: f32(t.tx), ty: f32(t.ty) };
}

const affineMembers = {
    get isUniform() {
        const across = Math.hypot(this.a, this.b), down = Math.hypot(this.c, this.d);
        return across > 0 && Math.abs(across - down) <= across * 1e-4 && Math.abs(this.a * this.c + this.b * this.d) <= across * down * 1e-4;
    },
};

const nodeMembers = {
    get isStroked() { return !this.stroke.isNone && this.strokeWidth > 0; },
};

const contentMembers = {
    needsPicture$at$tinted$stroke(t, tinted, stroke = null) {
        return this.needsPicture$_$_$at$tinted$stroke(0, this.nodes.length, t, tinted, stroke);
    },

    needsPicture$_$_$at$tinted$stroke(from, to, t, tinted, stroke) {
        let i = from;
        while (i < to) {
            const n = this.nodes[i], index = i;
            i = n.group ? n.end : i + 1;
            if (this.clipsAll(n)) continue;
            const at = this.affine(n.transform).then(t);
            if (n.clip >= 0) {
                const clip = this.clips[n.clip];
                const placed = this.placedClip(clip, index, at);
                if (placed === null || this.cutout(clip, placed.area, index, at, tinted) !== null) continue;
                if (!this.clipContains(placed.area, index, at)) return true;
            }
            if (n.opacity < 1 && this.overlaps(index, at, stroke)) return true;
            if (n.group ? this.needsPicture$_$_$at$tinted$stroke(index + 1, i, at, tinted, stroke) : this.needsPicture$_$at$tinted(n, at, tinted)) return true;
        }
        return false;
    },

    needsPicture$_$at$tinted(n, t, tinted) {
        if (n.isStroked && !t.isUniform) return true;
        const paints = [n.fill, n.isStroked ? n.stroke : null];
        return paints.some(paint => {
            if (paint === null || paint.$ !== 'gradient') return false;
            const g = this.gradients[paint._0];
            if (tinted) return g.colors.some(c => (c & 0xff) < 0xff);
            if (g.radial || g.spread !== 0) return true;
            const own = this.placement(g, n);
            if (own === null) return false;
            const place = own.then(t);
            const dx = Math.fround(g.coords[2] - g.coords[0]), dy = Math.fround(g.coords[3] - g.coords[1]);
            const along = { x: place.a * dx + place.c * dy, y: place.b * dx + place.d * dy };
            const across = { x: place.c * dx - place.a * dy, y: place.d * dx - place.b * dy };
            return Math.abs(along.x * across.x + along.y * across.y) > 1e-4 * Math.hypot(along.x, along.y) * Math.hypot(across.x, across.y);
        });
    },

    overlaps(index, t, stroke = null) {
        const areas = new VectorPaintAreas();
        const visit = (index, t) => {
            const n = this.nodes[index];
            if (n.group) {
                let child = index + 1;
                while (child < n.end) {
                    if (visit(child, this.affine(this.nodes[child].transform).then(t))) return true;
                    child = this.nodes[child].end;
                }
                return false;
            }
            if (!(!n.fill.isNone || n.isStroked)) return false;
            if (!n.fill.isNone && n.isStroked) return true;
            const join = stroke?.join(n) ?? n.join;
            const reach = n.isStroked ? n.strokeWidth * t.magnitude * Math.max(join === 0 ? n.miter : 1, 1.5) / 2 : 0;
            const area = this.pathBounds(n, t).insetBy(-reach, -reach);
            return areas.intersectsPreviousOrAppend(area);
        };
        return visit(index, t);
    },

    placement(g, n) {
        const own = this.affine(g.transform);
        if (g.userSpace) return own;
        const box = this.box(n);
        if (box === null || box.isEmpty) return null;
        return own.then(Affine.scale(box.width, box.height)).then(Affine.translation(box.minX, box.minY));
    },
};

export class PictureFrame {
    static side = 4096.0;
    static pixels = 2 ** 23;
    static steps = 4.0;

    constructor(width, height, rect, place) {
        this.width = width;
        this.height = height;
        this.rect = rect;
        this.place = place;
    }

    static init$_$scale(area, scale) {
        if (!(area.width > 0 && area.height > 0 && Number.isFinite(area.width) && Number.isFinite(area.height))) return null;
        const S = PictureFrame;
        const k = Math.min(scale, (S.side - 1) / Math.max(area.width, area.height), Math.sqrt(S.pixels / (area.width * area.height)));
        const round = d => (d < 0 ? -Math.round(-d) : Math.round(d));
        const x = round(area.left * k * S.steps) / S.steps, y = round(area.top * k * S.steps) / S.steps;
        const left = Math.floor(x), top = Math.floor(y);
        const width = Math.max(1, Math.trunc(Math.ceil(x + area.width * k - left - 0.01)));
        const height = Math.max(1, Math.trunc(Math.ceil(y + area.height * k - top - 0.01)));
        const rect = new CGRect(left / k, top / k, width / k, height / k);
        const place = Affine.scale(k, k).then(Affine.translation(x - area.left * k - left, y - area.top * k - top));
        return new PictureFrame(width, height, rect, place);
    }
}

export class VectorPicture {
    constructor(c, current, stroke = null, unit = 1) {
        this.c = c;
        this.current = current;
        this.stroke = stroke;
        this.unit = unit;
    }

    nodes(from, to, t) {
        const c = this.c;
        let i = from;
        while (i < to) {
            const n = c.nodes[i], index = i;
            i = n.group ? n.end : i + 1;
            const at = c.affine(n.transform).then(t), clipped = n.clip >= 0;
            if (clipped && !this.clip(c.clips[n.clip], index, at)) continue;
            const fades = n.opacity < 1 && (n.group || (!n.fill.isNone && n.isStroked));
            if (fades || clipped) H.loom_drawing_open_group(f32(fades ? n.opacity : 1), bool(clipped));
            if (n.group) this.nodes(index + 1, i, at);
            else this.shape(n, at, fades ? 1 : n.opacity);
            if (fades || clipped) H.loom_drawing_close_group();
        }
    }

    clip(clip, index, t) {
        const c = this.c;
        const placed = c.placedClip(clip, index, t);
        if (placed === null) return false;
        for (let k = clip.start; k < clip.end; k++) {
            const outline = c.clipNodes[k];
            this.trace(outline, c.affine(outline.transform).then(placed.transform));
            H.loom_drawing_clip(bool(outline.evenOdd));
        }
        return true;
    }

    trace(n, t) {
        H.loom_drawing_place(matrixOf(t));
        H.loom_path_begin();
        new Canvas().trace(this.c, n);
    }

    shape(n, t, opacity) {
        const c = this.c;
        const fill = this.paint(n.fill, n, opacity * n.fillOpacity);
        if (fill !== null) {
            this.trace(n, t);
            H.loom_drawing_fill(u32(fill.packed), bool(n.evenOdd));
        }
        if (n.isStroked) {
            const ink = this.paint(n.stroke, n, opacity * n.strokeOpacity);
            if (ink !== null) {
                const stroke = this.stroke;
                H.loom_drawing_place(matrixOf(t));
                H.loom_path_begin();
                new Canvas().traceStroke$_$_$_$unit(c, n, stroke, this.unit / t.magnitude);
                H.loom_drawing_stroke(u32(ink.packed), { width: f32(n.strokeWidth), miter: f32(n.miter), offset: f32(stroke?.dash == null ? n.dashOffset : 0),
                    cap: u32(stroke?.cap(n) ?? n.cap), join: u32(stroke?.join(n) ?? n.join) });
            }
        }
    }

    paint(paint, n, opacity) {
        const c = this.c;
        switch (paint.$) {
            case 'none': return null;
            case 'color': return Ink.init$rgba(paint._0).faded(opacity);
            case 'current': return this.current.faded(opacity);
            case 'gradient': {
                const g = c.gradients[paint._0], k = g.coords;
                const place = c.placement(g, n);
                if (place === null) return null;
                H.loom_gradient(f32(0));
                const count = Math.min(g.offsets.length, g.colors.length);
                for (let j = 0; j < count; j++) H.loom_gradient_stop(f32(g.offsets[j]), u32(g.colors[j]));
                H.loom_drawing_shade(g.radial
                    ? { matrix: matrixOf(place), from_x: f32(k[3]), from_y: f32(k[4]), from_radius: f32(k[5]), to_x: f32(k[0]), to_y: f32(k[1]), to_radius: f32(k[2]), spread: u32(g.spread), radial: bool(true) }
                    : { matrix: matrixOf(place), from_x: f32(k[0]), from_y: f32(k[1]), from_radius: 0, to_x: f32(k[2]), to_y: f32(k[3]), to_radius: 0, spread: u32(g.spread), radial: bool(false) });
                return new Ink(0, 0, 0, opacity);
            }
        }
        return null;
    }
}

function pictureKey(digest, at, width, height, current, tint, stroke) {
    const text = [digest, ...[at.a, at.b, at.c, at.d, at.tx, at.ty].map(Math.fround), width >>> 0, height >>> 0, current >>> 0, tint >>> 0,
        stroke?.trim.start, stroke?.trim.end, stroke?.capOverride, stroke?.joinOverride,
        stroke?.dash == null ? '' : `${stroke.dash.pattern.join(' ')}/${stroke.dash.phase}`, stroke?.unit].join(',');
    return (hashString(text) & 0x1fffff) * 4294967296 + hashString(text, 0x9e3779b9);
}

const canvasMembers = {
    picture(v, rect, place, current, tint, stroke = null) {
        const frame = PictureFrame.init$_$scale(this.t.area(rect), this.scale);
        if (frame === null) return true;
        const at = place.then(frame.place);
        const id = pictureKey(v.digest, at, frame.width, frame.height, current.packed, tint?.packed ?? 0, stroke);
        const flat = this.clone();
        flat.t = new Affine();
        const whole = Area.init$_(frame.rect), [area, radii] = flat.shaped(frame.rect, new Radii());
        const paint = () => boolResult(H.loom_drawing_paint(id, f32(area.left), f32(area.top), f32(area.width), f32(area.height),
            f32(whole.left), f32(whole.top), f32(whole.width), f32(whole.height),
            f32(radii.tl), f32(radii.tr), f32(radii.br), f32(radii.bl), f32(this.alpha)));
        if (paint()) return true;
        if (!boolResult(H.loom_drawing_begin(u32(frame.width), u32(frame.height)))) return false;
        if (!this.t.isStraight) {
            H.loom_drawing_place(matrixOf(this.t.then(frame.place)));
            new Canvas().outline(rect, new Radii());
            H.loom_drawing_clip(bool(false));
            H.loom_drawing_open_group(f32(1), bool(true));
        }
        new VectorPicture(v.content, current, stroke, (stroke?.unit ?? 1) * frame.place.magnitude).nodes(0, v.content.nodes.length, at);
        return boolResult(H.loom_drawing_end(id, u32(tint?.packed ?? 0))) && paint();
    },
};

export function install() {
    Object.defineProperties(Affine.prototype, Object.getOwnPropertyDescriptors(affineMembers));
    Object.defineProperties(VectorNode.prototype, Object.getOwnPropertyDescriptors(nodeMembers));
    Object.assign(VectorContent.prototype, contentMembers);
    Object.assign(Canvas.prototype, canvasMembers);
}
