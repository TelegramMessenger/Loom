import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { rounded } from '../core/swift.js';
import { LoomCornerGeometry } from '../core/CornerGeometry.js';
import { LoomBlockCorner, LoomBackgroundFigure } from '../core/SpanBackground.js';
import { Affine, Area } from './Affine.js';
import { Ink } from './Theme.js';
import { RoundedClip } from './RoundedClip.js';
import { H, u32, bool, f32, boolResult, f32Result, u32Result } from './host.js';

export class Radii {
    constructor() {
        this.tl = 0.0;
        this.tr = 0.0;
        this.br = 0.0;
        this.bl = 0.0;
        this.isSmooth = false;
    }

    static init$_(all) {
        const r = new Radii();
        r.tl = all;
        r.tr = all;
        r.br = all;
        r.bl = all;
        return r;
    }

    static init$_$_(s, size) {
        const corners = LoomCornerGeometry.init$_$fallback(s.corners, s.cornerRadius);
        if (corners === null) return Radii.init$_(s.cornerRadius).clamped(size);
        const r = new Radii();
        r.isSmooth = s.corners.asRecord?.get('curve')?.asString === 'continuous';
        const fitted = corners.fitted(size);
        r.tl = fitted.topLeading;
        r.tr = fitted.topTrailing;
        r.bl = fitted.bottomLeading;
        r.br = fitted.bottomTrailing;
        return r;
    }

    clone() { return this.map(x => x); }
    equals(o) { return o != null && this.tl === o.tl && this.tr === o.tr && this.br === o.br && this.bl === o.bl && this.isSmooth === o.isSmooth; }

    clamped(size) {
        const limit = Math.max(0, Math.min(size.width, size.height)) / 2;
        return this.map(v => Math.min(Math.max(0, v), limit));
    }

    map(f) {
        const r = new Radii();
        r.tl = f(this.tl);
        r.tr = f(this.tr);
        r.br = f(this.br);
        r.bl = f(this.bl);
        r.isSmooth = this.isSmooth;
        return r;
    }

    turned(t) {
        const r = this.clone();
        if (t.a < 0) [r.tl, r.tr, r.br, r.bl] = [r.tr, r.tl, r.bl, r.br];
        if (t.d < 0) [r.tl, r.tr, r.br, r.bl] = [r.bl, r.br, r.tr, r.tl];
        return r;
    }

    get isZero() { return this.tl === 0 && this.tr === 0 && this.br === 0 && this.bl === 0; }
}

export class Gradient {
    constructor(stops, angle, radial = null, conic = null) {
        this.stops = stops;
        this.angle = angle;
        this.radial = radial;
        this.conic = conic;
    }

    clone() { return new Gradient(this.stops.slice(), this.angle, this.radial, this.conic); }

    moved(a, b) {
        if (a.equals(b)) return this;
        const turn = (this.angle - 90) * Math.PI / 180, x = Math.cos(turn), y = Math.sin(turn);
        const span = r => Math.max(0.001, Math.abs(x) * r.width + Math.abs(y) * r.height);
        const start = ((a.midX - b.midX) * x + (a.midY - b.midY) * y - span(a) / 2) / span(b) + 0.5, scale = span(a) / span(b);
        return new Gradient(this.stops.map(s => ({ at: start + s.at * scale, ink: s.ink })), this.angle);
    }
}

function ringsCase(name) {
    return inks => ({ $: name, _0: inks, get inks() { return this._0; } });
}
const Rings = Object.freeze({ inward: ringsCase('inward'), outward: ringsCase('outward'), apart: ringsCase('apart') });

const arc = 0.5522847498;

export class Canvas {
    static Rings = Rings;

    constructor(fields) {
        this.t = new Affine();
        this.alpha = 1.0;
        this.pressFactor = 1.0;
        this.scale = 1.0;
        this.clips = [];
        this.blend = null;
        this.frame = null;
        this.fade = 1.0;
        this.mixing = null;
        this.viewport = null;
        this.supportsBlendCapture = true;
        if (fields) Object.assign(this, fields);
    }

    clone() {
        return new Canvas({
            t: this.t, alpha: this.alpha, pressFactor: this.pressFactor, scale: this.scale, clips: this.clips.slice(), blend: this.blend,
            frame: this.frame, fade: this.fade, mixing: this.mixing, viewport: this.viewport, supportsBlendCapture: this.supportsBlendCapture,
        });
    }

    moved(x, y, opacity) {
        const canvas = this.clone();
        canvas.t = Affine.translation(x, y).then(this.t);
        canvas.alpha *= opacity;
        return canvas;
    }

    opaque(opacity) {
        const canvas = this.clone();
        canvas.alpha = opacity;
        return canvas;
    }

    shaped(rect, radii) {
        const t = this.t, scale = this.scale;
        const area = t.area(rect), r = radii.isZero ? radii : radii.map(v => v * t.magnitude);
        if (this.clips.length === 0) return [area, r];
        const whole = this.pixels$_(area);
        const shape = this.clips.reduce((shape, clip) => {
            const cut = clip.quad(shape.rect, shape.radii);
            return { rect: cut.rect, radii: cut.radii };
        }, { rect: whole, radii: r.map(v => v * scale) });
        return [shape.rect.equals(whole) ? area : this.points(shape.rect), shape.radii.map(v => v / scale)];
    }

    pixels$_(area) { return this.edges(area).rect; }

    edges(area) {
        const scale = this.scale;
        const round = v => Math.ceil(Math.abs(v) - 0.5) * (v < 0 ? -1 : 1);
        const edges = (lowIn, highIn) => {
            const low = Math.fround(Math.fround(lowIn) * Math.fround(scale)), high = Math.fround(Math.fround(highIn) * Math.fround(scale));
            const from = round(low), to = round(high), d = high - low;
            return from === to && d >= 0.49 && d < 1 ? [Math.floor(low), Math.floor(low) + 1] : [from, Math.max(from, to)];
        };
        const [left, right] = edges(area.left, area.right), [top, bottom] = edges(area.top, area.bottom);
        return new Area(left, top, right, bottom);
    }

    points(r) {
        const scale = this.scale;
        return new Area(r.minX / scale, r.minY / scale, r.maxX / scale, r.maxY / scale);
    }

    surround(rect, radii, ink) {
        if (!(rect.width > 0 && rect.height > 0 && this.alpha > 0 && ink.a > 0)) return;
        H.loom_path_begin();
        this.contour(rect, new Radii());
        this.contour(rect, radii);
        H.loom_path_fill(u32(ink.faded(this.alpha).packed), bool(true));
    }

    outline(r, radii) {
        H.loom_path_begin();
        this.contour(r, radii);
    }

    contour(r, radii) {
        const x0 = r.minX, y0 = r.minY, x1 = r.maxX, y1 = r.maxY;
        const k = arc;
        this.move(x0 + radii.tl, y0);
        this.line(x1 - radii.tr, y0);
        if (radii.tr > 0) this.cubic(x1 - radii.tr * (1 - k), y0, x1, y0 + radii.tr * (1 - k), x1, y0 + radii.tr);
        this.line(x1, y1 - radii.br);
        if (radii.br > 0) this.cubic(x1, y1 - radii.br * (1 - k), x1 - radii.br * (1 - k), y1, x1 - radii.br, y1);
        this.line(x0 + radii.bl, y1);
        if (radii.bl > 0) this.cubic(x0 + radii.bl * (1 - k), y1, x0, y1 - radii.bl * (1 - k), x0, y1 - radii.bl);
        this.line(x0, y0 + radii.tl);
        if (radii.tl > 0) this.cubic(x0, y0 + radii.tl * (1 - k), x0 + radii.tl * (1 - k), y0, x0 + radii.tl, y0);
        H.loom_path_close();
    }

    move(x, y) {
        const p = this.t.apply$_$_(x, y);
        H.loom_path_move(f32(p.x), f32(p.y));
    }

    line(x, y) {
        const p = this.t.apply$_$_(x, y);
        H.loom_path_line(f32(p.x), f32(p.y));
    }

    cubic(ax, ay, bx, by, x, y) {
        const t = this.t, a = t.apply$_$_(ax, ay), b = t.apply$_$_(bx, by), p = t.apply$_$_(x, y);
        H.loom_path_cubic(f32(a.x), f32(a.y), f32(b.x), f32(b.y), f32(p.x), f32(p.y));
    }

    gradient(g) {
        H.loom_gradient(f32(g.angle));
        for (const stop of g.stops) H.loom_gradient_stop(f32(stop.at), u32(stop.ink.faded(this.alpha).packed));
    }

    fill$_$_(shape, ink) {
        if (Array.isArray(shape)) return this.fillPolygon(shape, ink);
        this.fill$_$_$_$gradient$border$borderInk$dash(shape, new Radii(), ink);
    }

    fillPolygon(polygon, ink) {
        if (polygon.length === 0 || !(this.alpha > 0) || !(ink.a > 0)) return;
        const first = polygon[0];
        H.loom_path_begin();
        this.move(first.x, first.y);
        for (let i = 1; i < polygon.length; i++) this.line(polygon[i].x, polygon[i].y);
        H.loom_path_close();
        H.loom_path_fill(u32(ink.faded(this.alpha).packed), bool(false));
    }

    fill$_$_$_$gradient$border$borderInk$dash(rect, radii, ink, g = null, border = 0, borderInk = Ink.clear, dash = []) {
        if (!(rect.width > 0 && rect.height > 0 && this.alpha > 0 && (ink != null || g != null || border > 0))) return;
        if (!(this.blend === null || border === 0)) {
            const plain = this.clone();
            plain.blend = null;
            return plain.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, ink, g, border, borderInk, dash);
        }
        const t = this.t, alpha = this.alpha;
        if (g != null && g.conic != null) {
            const drawn = this.picture(rect, radii, g, g.conic, CGSize.zero);
            if (drawn === null) return;
            if (!drawn || border > 0) {
                const last = g.stops.length > 0 ? g.stops[g.stops.length - 1].ink : null;
                this.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, drawn ? null : last, null, border, borderInk, dash);
            }
            return;
        }
        if (g != null && g.radial != null && g.radial.radius.width > 0 && g.radial.radius.height > 0 && Canvas.leaves(rect, radii, g.radial, !t.isStraight)) {
            const radial = g.radial, w = rect.width, h = rect.height;
            const center = new CGPoint((radial.center.x - rect.minX) / w, (radial.center.y - rect.minY) / h);
            const drawn = this.picture(rect, radii, g, center, new CGSize(radial.radius.width / w, radial.radius.height / h));
            if (drawn === null) return;
            if (!drawn) this.rings(rect, radii, g, radial);
            if (border > 0) this.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, null, null, border, borderInk, dash);
            return;
        }
        if (g != null && g.radial != null) {
            this.rings(rect, radii, g, g.radial);
            if (border > 0) this.fill$_$_$_$gradient$border$borderInk$dash(rect, radii, null, null, border, borderInk, dash);
            return;
        }
        const faded = (ink ?? Ink.clear).faded(alpha);
        const dashed = border > 0 && dash.some(v => v > 0);
        if (!(t.isStraight && !dashed)) {
            this.outline(rect, radii);
            if (faded.a > 0 || g != null) {
                if (g != null) this.gradient(g);
                H.loom_path_fill(u32(faded.packed), bool(false));
            }
            if (border > 0) {
                this.outline(rect.insetBy(border / 2, border / 2), radii.map(v => Math.max(0, v - border / 2)));
                for (const length of dash) H.loom_path_dash(f32(length * t.magnitude));
                H.loom_path_stroke(u32(borderInk.faded(alpha).packed), f32(border * t.magnitude), u32(0), u32(0));
            }
            return;
        }
        const area = t.area(rect), corners = radii.isZero ? radii : radii.map(v => v * t.magnitude);
        if (!(area.width > 0 && area.height > 0)) return;
        if (this.clips.length === 0) return this.quad(area, corners, faded, g, border * t.magnitude, borderInk.faded(alpha));
        const scale = this.scale;
        const whole = this.pixels$_(area), line = border > 0 ? Math.max(1, Math.ceil(border * t.magnitude * scale - 0.5)) : 0;
        this.cut(whole, corners.map(v => v * scale).clamped(whole.size), faded, g, line, borderInk.faded(alpha), this.clips);
    }

    picture(rect, radii, g, center, radius) {
        const t = this.t, inverse = t.inverse;
        if (inverse === null) return null;
        const [area, corners] = this.shaped(rect, t.isStraight ? radii : new Radii());
        if (!(area.width > 0 && area.height > 0)) return null;
        const r = t.isStraight ? new Radii() : radii;
        const w = rect.width, h = rect.height;
        const local = Affine.scale(area.width, area.height).then(Affine.translation(area.left, area.top)).then(inverse)
            .then(Affine.translation(-rect.minX, -rect.minY)).then(Affine.scale(1 / w, 1 / h));
        const shape = {
            cx: f32(center.x), cy: f32(center.y), rx: f32(radius.width), ry: f32(radius.height),
            a: f32(local.a), b: f32(local.b), c: f32(local.c), d: f32(local.d), tx: f32(local.tx), ty: f32(local.ty),
            width: f32(w), height: f32(h), tl: f32(r.tl), tr: f32(r.tr), br: f32(r.br), bl: f32(r.bl),
            clip_tl: f32(corners.tl), clip_tr: f32(corners.tr), clip_br: f32(corners.br), clip_bl: f32(corners.bl),
            transformed: bool(!t.isStraight),
        };
        this.gradient(g);
        return boolResult(H.loom_conic(f32(area.left), f32(area.top), f32(area.width), f32(area.height), shape));
    }

    static leaves(rect, radii, radial, turned) {
        const reach = new CGRect(radial.center.x - radial.radius.width, radial.center.y - radial.radius.height, radial.radius.width * 2, radial.radius.height * 2);
        if (turned && !rect.insetBy(-0.01, -0.01).contains(reach)) return true;
        const r = radii.clamped(rect.size);
        const corners = [[r.tl, rect.minX, rect.minY, 1.0, 1.0], [r.tr, rect.maxX, rect.minY, -1.0, 1.0],
            [r.br, rect.maxX, rect.maxY, -1.0, -1.0], [r.bl, rect.minX, rect.maxY, 1.0, -1.0]];
        return corners.some(([radius, x, y, dx, dy]) => {
            if (!(radius > 0)) return false;
            const cx = (radial.center.x - x) * dx, cy = (radial.center.y - y) * dy;
            const w = radial.radius.width, h = radial.radius.height;
            const covers = (x, y) => Math.hypot((x - cx) / w, (y - cy) / h) < 0.999;
            if (cx < radius && cy < radius && cx > 0 && cy > 0 && Math.hypot(radius - cx, radius - cy) > radius) return true;
            if (covers(0, 0)) return true;
            for (let step = 0; step <= 8; step++) {
                const angle = step * Math.PI / 16;
                if (covers(radius * (1 - Math.cos(angle)), radius * (1 - Math.sin(angle)))) return true;
            }
            return false;
        });
    }

    quad(r, c, ink, g = null, border = 0, borderInk = Ink.clear) {
        if (r instanceof CGRect) {
            const scale = this.scale;
            return this.quad(this.points(r), c.map(v => v / scale), ink, g, border / scale, borderInk);
        }
        if (g != null) this.gradient(g);
        this.blend?.apply();
        if (c.isSmooth) H.loom_smooth_corners(bool(true));
        H.loom_quad(f32(r.left), f32(r.top), f32(r.width), f32(r.height), f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl), u32(ink.packed), f32(border), u32(borderInk.packed));
    }

    masked(r, draw) {
        if (!(r.width > 0 && r.height > 0)) return;
        const area = this.points(r);
        H.loom_clip_push(f32(area.left), f32(area.top), f32(area.width), f32(area.height));
        draw();
        H.loom_clip_pop();
    }

    cut(view, radii, ink, g, border, borderInk, clips) {
        if (clips.length === 0) return this.quad(view, radii, ink, g, border, borderInk);
        const clip = clips[clips.length - 1];
        const shape = clip.quad(view, radii), rest = clips.slice(0, clips.length - 1);
        if (!(shape.rect.width > 0 && shape.rect.height > 0)) return;
        if (shape.isExact && (border === 0 || shape.rect.equals(view))) {
            return this.cut(shape.rect, shape.radii, ink, g?.moved(view, shape.rect) ?? null, border, borderInk, rest);
        }
        const pieces = clip.pieces(view, radii);
        if (!pieces.some(p => !p.isOwn)) return this.cut(view, radii, ink, g, border, borderInk, rest);
        const line = border, inner = view.insetBy(line, line);
        const edges = border === 0 ? [] : [
            new CGRect(view.minX, view.minY, view.width, line), new CGRect(view.minX, inner.maxY, view.width, line),
            new CGRect(view.minX, inner.minY, line, inner.height), new CGRect(inner.maxX, inner.minY, line, inner.height),
        ];
        for (const { area, isOwn } of pieces) {
            if (isOwn) {
                this.masked(area, () => this.cut(view, radii, ink, g, border, borderInk, rest));
                continue;
            }
            this.masked(area, () => this.cut(clip.rect, clip.radii, ink, g?.moved(view, clip.rect) ?? null, 0, Ink.clear, rest));
            for (const edge of edges) this.masked(edge.intersection(area), () => this.cut(clip.rect, clip.radii, borderInk, null, 0, Ink.clear, rest));
        }
    }

    backgrounds(placed) {
        const canvas = this.moved(placed.origin.x, placed.origin.y, 1);
        for (const { figure, color: ink } of placed.backgrounds) {
            switch (figure.$) {
                case 'rounded': canvas.fill$_$_$_$gradient$border$borderInk$dash(figure._0, Radii.init$_(figure.radius), ink); break;
                case 'pill': canvas.fill$_$_$_$gradient$border$borderInk$dash(figure._0, Radii.init$_(figure._0.height / 2), ink); break;
                case 'block': canvas.fill$block$_(figure._0, ink); break;
            }
        }
    }

    fill$block$_(rects, ink) {
        if (!(rects.length > 1)) {
            for (const r of rects) this.fill$_$_$_$gradient$border$borderInk$dash(r, Radii.init$_(r.height / 2), ink);
            return;
        }
        if (!(ink.a * this.alpha > 0)) return;
        const corners = LoomBlockCorner.all(rects, LoomBackgroundFigure.blockOuterRadius(rects), LoomBackgroundFigure.blockInnerRadius);
        let bounds = rects[0];
        for (let i = 1; i < rects.length; i++) bounds = bounds.union(rects[i]);
        const radii = rects.map(() => new Radii());
        H.loom_path_begin();
        for (const corner of corners) {
            const radius = corner.radius;
            if (!corner.isInner) {
                const edge = corner.isTop ? (corner.isLeft ? 'tl' : 'tr') : (corner.isLeft ? 'bl' : 'br');
                radii[corner.line][edge] = radius;
                continue;
            }
            if (!(corner.center.x >= bounds.minX && corner.center.x <= bounds.maxX)) continue;
            const px = corner.point.x, py = corner.point.y, cx = corner.center.x, cy = corner.center.y;
            const bend = [[px, cy], [px, cy + (py - cy) * arc], [cx + (px - cx) * arc, py], [cx, py]];
            if (corner.isLeft !== corner.isTop) bend.reverse();
            this.move(px, py);
            this.line(bend[0][0], bend[0][1]);
            this.cubic(bend[1][0], bend[1][1], bend[2][0], bend[2][1], bend[3][0], bend[3][1]);
            H.loom_path_close();
        }
        for (let i = 0; i < rects.length; i++) this.contour(rects[i], radii[i]);
        H.loom_path_fill(u32(ink.faded(this.alpha).packed), bool(false));
    }

    static ringCount(radius, inks) {
        const smooth = Math.ceil(Math.max(16, Math.min(96, radius / 3)));
        if (!inks.some(ink => ink.a < 1)) return Math.trunc(smooth);
        const change = part => {
            let sum = 0;
            for (let i = 0; i + 1 < inks.length; i++) sum += Math.abs(part(inks[i]) - part(inks[i + 1]));
            return sum;
        };
        const most = Math.max(change(i => i.a), change(i => i.r * i.a), change(i => i.g * i.a), change(i => i.b * i.a));
        return Math.trunc(Math.min(smooth, Math.max(8, Math.ceil(most * 255 / 4))));
    }

    static rings(stops, radius) {
        if (stops.length === 0) return null;
        const first = stops[0], last = stops[stops.length - 1];
        const ink = at => {
            let low = first;
            for (const stop of stops) {
                if (stop.at >= at) return stop.at > low.at ? low.ink.mixed(stop.ink, Math.max(0, Math.min(1, (at - low.at) / (stop.at - low.at)))) : stop.ink;
                low = stop;
            }
            return last.ink;
        };
        const inks = count => {
            const out = [];
            for (let i = 0; i < count; i++) out.push(ink((i + 0.5) / count));
            out.push(last.ink);
            return out;
        };
        const count = Canvas.ringCount(radius, stops.map(s => s.ink)), layered = inks(count);
        let layers = Canvas.overlays(layered.slice().reverse());
        if (layers !== null) return Rings.inward(layers);
        layers = Canvas.overlays(layered);
        if (layers !== null) return Rings.outward(layers);
        return Rings.apart(count < 24 ? inks(24) : layered);
    }

    static overlays(inks) {
        const whole = v => rounded(Math.max(0, Math.min(1, v)) * 255) / 255;
        let below = Ink.clear;
        const layers = [];
        for (const ink of inks) {
            const goal = new Ink(ink.r * ink.a, ink.g * ink.a, ink.b * ink.a, ink.a);
            const a = below.a >= 1 || ink.a >= 1 ? whole(ink.a) : whole((ink.a - below.a) / (1 - below.a)), rest = 1 - a;
            const part = (goal, old) => (a > 0 ? whole((goal - old * rest) / a) : 0);
            const layer = new Ink(part(goal.r, below.r), part(goal.g, below.g), part(goal.b, below.b), a);
            below = new Ink(layer.r * a + below.r * rest, layer.g * a + below.g * rest, layer.b * a + below.b * rest, a + below.a * rest);
            if (!(Math.max(Math.abs(below.r - goal.r), Math.abs(below.g - goal.g), Math.abs(below.b - goal.b), Math.abs(below.a - goal.a)) < 0.012)) return null;
            layers.push(layer);
        }
        return layers;
    }

    rings(rect, radii, g, radial) {
        if (!(radial.radius.width > 0 && radial.radius.height > 0)) return;
        const rings = Canvas.rings(g.stops.map(s => ({ at: s.at, ink: s.ink.faded(this.alpha) })), Math.max(radial.radius.width, radial.radius.height) * this.t.magnitude);
        if (rings === null) return;
        const count = rings.inks.length - 1;
        const area = this.t.bounds(rect);
        H.loom_clip_push(f32(area.minX), f32(area.minY), f32(area.width), f32(area.height));
        const ellipse = step => {
            if (!(step > 0)) return;
            const k = step / count;
            const w = radial.radius.width * k, h = radial.radius.height * k, cx = radial.center.x, cy = radial.center.y, c = 0.5522847498;
            this.move(cx + w, cy);
            this.cubic(cx + w, cy + h * c, cx + w * c, cy + h, cx, cy + h);
            this.cubic(cx - w * c, cy + h, cx - w, cy + h * c, cx - w, cy);
            this.cubic(cx - w, cy - h * c, cx - w * c, cy - h, cx, cy - h);
            this.cubic(cx + w * c, cy - h, cx + w, cy - h * c, cx + w, cy);
            H.loom_path_close();
        };
        const paint = (ink, trace) => {
            if (!(ink.a > 0)) return;
            H.loom_path_begin();
            trace();
            H.loom_path_fill(u32(ink.packed), bool(true));
        };
        switch (rings.$) {
            case 'inward': {
                const layers = rings._0;
                paint(layers[0], () => this.outline(rect, radii));
                for (let step = 1; step <= count; step++) paint(layers[step], () => ellipse(count + 1 - step));
                break;
            }
            case 'outward': {
                const layers = rings._0;
                for (let step = 0; step <= count; step++) {
                    paint(layers[step], () => {
                        this.outline(rect, radii);
                        ellipse(step);
                    });
                }
                break;
            }
            case 'apart': {
                const inks = rings._0;
                for (let step = 0; step < count; step++) {
                    paint(inks[step], () => {
                        ellipse(step + 1);
                        ellipse(step);
                    });
                }
                paint(inks[count], () => {
                    this.outline(rect, radii);
                    ellipse(count);
                });
                break;
            }
        }
        H.loom_clip_pop();
    }

    rim(rect, radii, g, width) {
        if (!(rect.width > width && rect.height > width && this.alpha > 0)) return;
        this.outline(rect.insetBy(width / 2, width / 2), radii.map(v => Math.max(0, v - width / 2)));
        this.gradient(g);
        H.loom_path_stroke(u32(0), f32(width * this.t.magnitude), u32(0), u32(0));
    }

    shadow$_$radius$dx$dy$blur$_(rect, radius, dx, dy, blur, ink) {
        this.shadow$_$_$dx$dy$blur$_(rect, Radii.init$_(radius), dx, dy, blur, ink);
    }

    shadow$_$_$dx$dy$blur$_(rect, radii, dx, dy, blur, ink) {
        if (!(ink.a * this.alpha > 0 && rect.width > 0 && rect.height > 0)) return;
        const t = this.t, r = t.bounds(rect), k = t.magnitude, c = radii.turned(t).map(v => v * k);
        if (radii.isSmooth) H.loom_smooth_corners(bool(true));
        H.loom_shadow(f32(r.minX), f32(r.minY), f32(r.width), f32(r.height), f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl),
            f32(dx * k), f32(dy * k), f32(blur * k), f32(0), bool(false), u32(ink.faded(this.alpha).packed));
    }

    shaded(dx, dy, radius, ink, body) {
        const t = this.t;
        H.loom_shade_begin();
        body();
        boolResult(H.loom_shade_end(f32(dx * t.a + dy * t.c), f32(dx * t.b + dy * t.d), f32(radius * t.magnitude), u32(ink.packed)));
    }

    faded(body) {
        if (!boolResult(H.loom_fade_begin())) return false;
        const canvas = this.clone();
        canvas.alpha = 1;
        canvas.fade = this.fade * this.alpha;
        return boolResult(H.loom_fade_end(f32(body(canvas) ? this.alpha : 0)));
    }

    mixed(e, blend, body) {
        if (!(this.supportsBlendCapture && this.t.isStraight && this.frame === null)) return false;
        if (!boolResult(H.loom_fade_begin())) return false;
        const canvas = this.clone();
        canvas.alpha = 1;
        canvas.fade = this.fade * this.alpha;
        canvas.mixing = e;
        return boolResult(H.loom_mix_end(u32(blend.mode), bool(blend.linear), f32(body(canvas) ? this.alpha : 0)));
    }

    text(block, x, y, width, align, tint = null) {
        const ink = (tint ?? Ink.clear).packed, rise = (block.ascent - block.descent) / 2;
        for (let line = 0; line < block.lines; line++) {
            const p = this.t.line(x + block.lead(line, width, align), y + block.baselines[line], block.widths[line], rise);
            if (!(p.scale > 0)) continue;
            H.loom_text_paint(u32(block.id), u32(line), f32(p.x), f32(p.y), f32(p.scale), f32(this.alpha), bool(tint != null), u32(ink));
        }
    }

    textPiece(piece, placed) {
        const block = placed.block, tint = placed.content.tint;
        const ink = (tint ?? Ink.clear).packed;
        const t = this.t, scale = this.scale;
        const count = u32Result(piece.count);
        for (let index = 0; index < count; index++) {
            const raw = H.loom_text_pass(u32(piece.id), u32(index));
            const pass = { line: u32Result(raw?.line), left: f32Result(raw?.left), right: f32Result(raw?.right) };
            const line = pass.line;
            if (!(line >= 0 && line < block.baselines.length)) continue;
            const p = t.apply$_$_(placed.origin.x + block.lead(line, placed.width, placed.align), placed.origin.y + block.baselines[line]);
            const left = rounded((p.x + pass.left * t.magnitude) * scale), right = rounded((p.x + pass.right * t.magnitude) * scale);
            const clipped = pass.left < pass.right;
            if (clipped && !(left < right)) continue;
            if (clipped) H.loom_clip_push(f32((left + 0.25) / scale), f32(f32(p.y) - 100_000), f32((right - left - 0.5) / scale), f32(200_000));
            H.loom_text_paint(u32(piece.id), u32(index), f32(p.x), f32(p.y), f32(t.magnitude), f32(this.alpha), bool(tint != null), u32(ink));
            if (clipped) H.loom_clip_pop();
        }
    }

    image(id, rect, picture, radii, time, tint) {
        const whole = this.t.area(picture);
        const [r, c] = this.shaped(rect, radii);
        if (!(r.width > 0 && r.height > 0)) return true;
        const ink = tint?.packed ?? 0, unseen = tint != null && (ink & 0xff) === 0;
        if (c.isSmooth) H.loom_smooth_corners(bool(true));
        const drawn = boolResult(H.loom_image_paint(u32(id), time, f32(r.left), f32(r.top), f32(r.width), f32(r.height), f32(whole.left), f32(whole.top), f32(whole.width), f32(whole.height),
            f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl), u32(ink), f32(unseen ? 0 : this.alpha)));
        if (c.isSmooth) H.loom_smooth_corners(bool(false));
        return drawn || unseen;
    }

    pattern(id, blend, rect, tile, columns, radii, opacity) {
        if (!(this.t.isStraight && this.frame === null)) return;
        const first = this.t.area(tile), [r, c] = this.shaped(rect, radii);
        if (!(r.width > 0 && r.height > 0)) return;
        boolResult(H.loom_pattern_paint(u32(id), u32(blend.mode), bool(blend.linear), f32(r.left), f32(r.top), f32(r.width), f32(r.height),
            f32(first.left), f32(first.top), f32(first.width), f32(first.height), u32(columns),
            f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl), f32(opacity * this.alpha)));
    }

    pixels$_$width$_$picture$_(bgra, width, rect, picture, radii) {
        const whole = this.t.area(picture);
        const [r, c] = this.shaped(rect, radii);
        if (!(r.width > 0 && r.height > 0 && this.alpha > 0)) return;
        if (!(bgra.length > 0)) return;
        boolResult(H.loom_pixels_paint({ data: bgra, length: bgra.length }, u32(width), f32(r.left), f32(r.top), f32(r.width), f32(r.height),
            f32(whole.left), f32(whole.top), f32(whole.width), f32(whole.height),
            f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl), f32(this.alpha)));
    }

    blurred(id, rect, picture, radius, time, tint) {
        if (tint != null && (tint.packed & 0xff) === 0) return false;
        const t = this.t;
        const whole = t.area(picture), r = t.area(rect), reach = -3 * radius;
        const [seen, c] = this.shaped(rect.insetBy(reach, reach), new Radii());
        if (!(seen.width > 0 && seen.height > 0)) return true;
        return boolResult(H.loom_image_blur(u32(id), time, f32(r.left), f32(r.top), f32(r.width), f32(r.height), f32(whole.left), f32(whole.top), f32(whole.width), f32(whole.height),
            f32(seen.left), f32(seen.top), f32(seen.width), f32(seen.height), f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl),
            f32(radius * t.magnitude), u32(tint?.packed ?? 0), f32(this.alpha)));
    }

    clipped(area, body) {
        H.loom_clip_push(f32(area.left), f32(area.top), f32(area.width), f32(area.height));
        body(this);
        H.loom_clip_pop();
    }

    clipping(rect, radii, body) {
        const area = this.t.area(rect);
        if (!radii.isZero) {
            const round = this.pixels$_(area);
            const inner = this.clone();
            inner.clips = this.rounding(rect, radii);
            return this.masked(round, () => {
                H.loom_round_begin();
                body(inner);
                const scale = this.scale;
                const area = this.points(round), last = inner.clips.length > 0 ? inner.clips[inner.clips.length - 1].radii : new Radii();
                const corners = last.map(v => v / scale);
                H.loom_round_end(f32(area.left), f32(area.top), f32(area.width), f32(area.height), f32(corners.tl), f32(corners.tr), f32(corners.br), f32(corners.bl), bool(corners.isSmooth));
            });
        }
        H.loom_clip_push(f32(area.left), f32(area.top), f32(area.width), f32(area.height));
        body(this);
        H.loom_clip_pop();
    }

    rounding(rect, radii) {
        if (radii.isZero) return this.clips;
        const round = this.pixels$_(this.t.area(rect));
        const magnitude = this.t.magnitude, scale = this.scale;
        return this.clips.filter(c => c.reaches(round)).concat([new RoundedClip(round, radii.map(v => v * magnitude * scale).clamped(round.size))]);
    }
}
