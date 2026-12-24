import { VectorContent, VectorVerb } from '../core/Vector.js';
import { LoomStrokeCap, LoomStrokeJoin } from '../core/VectorStroke.js';
import { Affine } from './Affine.js';
import { Canvas } from './Canvas.js';
import { Ink } from './Theme.js';
import { stepPoints, StrokeDash } from './Stroke.js';
import { StrokeTrim } from '../core/StrokeTrim.js';
import { H, u32, bool, f32 } from './host.js';

export class VectorStroke {
    constructor(trim, dash, capOverride, joinOverride, unit) {
        this.trim = trim;
        this.dash = dash;
        this.capOverride = capOverride;
        this.joinOverride = joinOverride;
        this.unit = unit;
    }

    static init$_$trim$unit(change, trim, unit) {
        if (change == null && trim == null) return null;
        return new VectorStroke(trim ?? change?.trim ?? new StrokeTrim(0, 1), change?.dash ?? null, change?.cap ?? '', change?.join ?? '', unit);
    }

    cap(node) { return LoomStrokeCap.init$stored$override(node.cap, this.capOverride).rawValue; }

    join(node) { return LoomStrokeJoin.init$stored$override(node.join, this.joinOverride).rawValue; }
}

function affineOf(t) {
    return new Affine({ a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty });
}

const contentMembers = {
    affine(index) { return affineOf(this.transform(index)); },

    clipsAll(n) {
        return n.clip >= 0 && this.clips[n.clip].start === this.clips[n.clip].end;
    },

    box(n) {
        const bounds = this.pathBounds(n, new Affine(), true);
        return bounds.isNull ? null : bounds;
    },
};

const canvasMembers = {
    trace(c, n, stroke = null, dash = null) {
        let last = { x: 0.0, y: 0.0 }, start = last;
        return c.steps$_$stroke$dash$_(n, stroke, dash, (verb, points) => {
            const p = stepPoints(points);
            switch (verb) {
                case VectorVerb.move:
                    this.move(p[0].x, p[0].y);
                    start = p[0];
                    break;
                case VectorVerb.line: this.line(p[0].x, p[0].y); break;
                case VectorVerb.quad:
                    this.cubic(last.x + (p[0].x - last.x) * 2 / 3, last.y + (p[0].y - last.y) * 2 / 3, p[1].x + (p[0].x - p[1].x) * 2 / 3, p[1].y + (p[0].y - p[1].y) * 2 / 3, p[1].x, p[1].y);
                    break;
                case VectorVerb.cubic: this.cubic(p[0].x, p[0].y, p[1].x, p[1].y, p[2].x, p[2].y); break;
                case VectorVerb.close: H.loom_path_close(); break;
            }
            last = p.length > 0 ? p[p.length - 1] : start;
        });
    },

    traceStroke$_$_$trim$dash$unit(c, n, trim, dash, unit) {
        const shifted = dash === null ? null : StrokeDash.init$_$phase$scale(dash.pattern, dash.phase, unit / this.t.magnitude);
        const complete = this.trace(c, n, trim, shifted);
        if (!complete) {
            H.loom_path_begin();
            this.trace(c, n, trim);
        }
        if (dash === null || !(shifted === null || !complete)) return;
        for (const length of dash.pattern) H.loom_path_dash(f32(length * unit));
    },

    traceStroke$_$_$_$unit(c, n, stroke, unit) {
        if (stroke != null && stroke.dash != null) return this.traceStroke$_$_$trim$dash$unit(c, n, stroke.trim, stroke.dash, unit);
        this.trace(c, n, stroke?.trim ?? null);
        for (let i = n.dashStart; i < n.dashStart + n.dashCount; i++) H.loom_path_dash(f32(c.dashes[i] * this.t.magnitude));
    },

    vector(v, rect, current, tint, stroke = null, clipToFrame = false) {
        if (!(rect.width > 0 && rect.height > 0)) return;
        if (tint !== null && (tint.packed & 0xff) === 0) return;
        const c = v.content, t = this.t;
        const inner = this.clone();
        const placement = affineOf(c.fit(rect.size)).then(Affine.translation(rect.minX, rect.minY));
        inner.t = placement.then(t);
        const draw = canvas => {
            const turned = clipToFrame && !t.isStraight;
            const rasterizes = c.needsPicture$at$tinted$stroke(inner.t, tint !== null, stroke) || (turned && !c.fitsViewport(rect, placement));
            if (rasterizes && canvas.picture(v, rect, inner.t, current, tint, stroke)) return;
            if (turned && rasterizes) canvas.clipped(t.area(rect), () => inner.nodes(c, 0, c.nodes.length, current, tint, stroke));
            else inner.nodes(c, 0, c.nodes.length, current, tint, stroke);
        };
        if (clipToFrame && t.isStraight) this.clipped(t.area(rect), draw);
        else draw(this);
    },

    nodes(c, from, to, current, tint, stroke = null) {
        let i = from;
        while (i < to) {
            const n = c.nodes[i];
            if (c.clipsAll(n)) {
                i = n.group ? n.end : i + 1;
                continue;
            }
            const inner = this.clone();
            inner.t = c.affine(n.transform).then(this.t);
            inner.alpha *= n.opacity;
            const at = i;
            const draw = canvas => {
                if (n.group) canvas.nodes(c, at + 1, n.end, current, tint, stroke);
                else canvas.shape(c, n, current, tint, stroke);
            };
            if (n.clip < 0) {
                draw(inner);
            } else {
                const clip = c.clips[n.clip];
                const placed = c.placedClip(clip, i, inner.t);
                if (placed !== null) {
                    const { area, transform: placement } = placed;
                    const cut = c.cutout(clip, area, i, inner.t, tint !== null);
                    if (cut !== null) {
                        inner.t = c.affine(cut.shape.transform).then(placement);
                        inner.alpha *= cut.opacity;
                        inner.shape(c, cut.shape, current, tint, stroke);
                    } else {
                        H.loom_clip_push(f32(area.minX), f32(area.minY), f32(area.width), f32(area.height));
                        draw(inner);
                        H.loom_clip_pop();
                    }
                }
            }
            i = n.group ? n.end : i + 1;
        }
    },

    shape(c, n, current, tint, stroke = null) {
        const t = this.t;
        const paint = (paint, opacity) => {
            const k = opacity * this.alpha;
            switch (paint.$) {
                case 'none': return null;
                case 'color': {
                    const v = paint._0;
                    return { ink: (tint !== null ? tint.faded((v & 0xff) / 255) : Ink.init$rgba(v)).faded(k), gradient: false };
                }
                case 'current': return { ink: (tint ?? current).faded(k), gradient: false };
                case 'gradient': {
                    const g = c.gradients[paint._0];
                    if (g.colors.length === 0) return null;
                    const last = g.colors[g.colors.length - 1];
                    const own = c.placement(g, n);
                    if (own === null) return null;
                    const place = own.then(t);
                    if (tint !== null) return { ink: tint.faded(k), gradient: false };
                    const box = g.radial || !(g.coords.length >= 4) ? null : c.box(n);
                    if (box === null) {
                        return { ink: Ink.init$rgba(g.colors[Math.trunc(g.colors.length / 2)]).faded(k), gradient: false };
                    }
                    const from = place.apply$_$_(g.coords[0], g.coords[1]), to = place.apply$_$_(g.coords[2], g.coords[3]);
                    const area = t.bounds(box);
                    const dx = to.x - from.x, dy = to.y - from.y, length = Math.hypot(dx, dy);
                    if (!(length > 0)) return { ink: Ink.init$rgba(last).faded(k), gradient: false };
                    const ux = dx / length, uy = dy / length;
                    const span = Math.abs(ux) * area.width + Math.abs(uy) * area.height;
                    const start = area.midX * ux + area.midY * uy - span / 2;
                    const offset = from.x * ux + from.y * uy - start;
                    H.loom_gradient(f32(Math.atan2(dy, dx) * 180 / Math.PI + 90));
                    const count = Math.min(g.offsets.length, g.colors.length);
                    for (let j = 0; j < count; j++) {
                        H.loom_gradient_stop(f32((offset + g.offsets[j] * length) / Math.max(span, 0.001)), u32(Ink.init$rgba(g.colors[j]).faded(k).packed));
                    }
                    return { ink: Ink.init$rgba(last).faded(k), gradient: true };
                }
            }
            return null;
        };
        if (!n.fill.isNone) {
            H.loom_path_begin();
            this.trace(c, n);
            const fill = paint(n.fill, n.fillOpacity);
            if (fill !== null) H.loom_path_fill(u32(fill.ink.packed), bool(n.evenOdd));
        }
        if (n.isStroked) {
            H.loom_path_begin();
            this.traceStroke$_$_$_$unit(c, n, stroke, stroke?.unit ?? 1);
            const painted = paint(n.stroke, n.strokeOpacity);
            if (painted !== null) {
                H.loom_path_stroke(u32(painted.ink.packed), f32(n.strokeWidth * t.magnitude), u32(stroke?.cap(n) ?? n.cap), u32(stroke?.join(n) ?? n.join));
            }
        }
    },

    arc(center, radius, from, to, width, ink, round = true) {
        if (!(Math.abs(to - from) > 0.001 && radius > 0)) return;
        H.loom_path_begin();
        this.addArc(center, radius, from, to);
        H.loom_path_stroke(u32(ink.faded(this.alpha).packed), f32(width * this.t.magnitude), u32(round ? 1 : 0), u32(1));
    },

    addArc(center, radius, from, to) {
        const count = Math.max(1, Math.trunc(Math.ceil(Math.abs(to - from) / (Math.PI / 4))));
        const step = (to - from) / count, k = 4.0 / 3 * Math.tan(step / 4) * radius;
        const cx = center.x, cy = center.y;
        this.move(cx + Math.cos(from) * radius, cy + Math.sin(from) * radius);
        for (let i = 0; i < count; i++) {
            const a = from + i * step, b = a + step;
            this.cubic(cx + Math.cos(a) * radius - Math.sin(a) * k, cy + Math.sin(a) * radius + Math.cos(a) * k, cx + Math.cos(b) * radius + Math.sin(b) * k, cy + Math.sin(b) * radius - Math.cos(b) * k, cx + Math.cos(b) * radius, cy + Math.sin(b) * radius);
        }
    },
};

export function install() {
    Affine.init$_ = affineOf;
    Object.assign(VectorContent.prototype, contentMembers);
    Object.assign(Canvas.prototype, canvasMembers);
}
