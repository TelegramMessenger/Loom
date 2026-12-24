import { CGPoint, CGRect } from '../core/geometry.js';
import { RadialProgressModel, RadialSpin, RadialState, RadialProgressFlowCache } from '../core/RadialProgressModel.js';
import { RadialRequests } from '../core/RadialRequests.js';
import { RadialGlyphDrawing } from '../core/RadialGlyphDrawing.js';
import { RadialProgressGlyphGeometry } from '../geometry/RadialProgressGeometry.js';
import { RadialProgressPlayShape } from '../geometry/RadialProgressShapes.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { H, u32, bool, f32 } from './host.js';

class Shape {
    constructor(diameter, lineWidth, twist, clockwise, hasCancelIcon) {
        this.diameter = diameter;
        this.lineWidth = lineWidth;
        this.twist = twist;
        this.clockwise = clockwise;
        this.hasCancelIcon = hasCancelIcon;
    }
    equals(o) {
        return o != null && this.diameter === o.diameter && this.lineWidth === o.lineWidth && this.twist === o.twist && this.clockwise === o.clockwise && this.hasCancelIcon === o.hasCancelIcon;
    }
}

export class RadialRing {
    constructor() {
        this.model = new RadialProgressModel();
        this.requests = new RadialRequests();
        this.spin = null;
    }

    static of(e) {
        const ring = e.renderObject instanceof RadialRing ? e.renderObject : new RadialRing();
        e.renderObject = ring;
        return ring;
    }

    update(e, scale, time, reducesMotion) {
        const s = e.style;
        const shape = new Shape(e.frame.width, s.lineWidth ?? 2, s.twist, s.clockwise, s.cancelIcon.length > 0);
        const state = RadialState.init$_$icon$progress$force(s.text, s.image, s.progress ?? s.value, s.force);
        const change = this.requests.apply(state, [s.text, s.image], s.progressUpdateID, shape, s.animated);
        const model = this.model;
        model.finishRingFadeOnUpdate = s.finishRingFadeOnUpdate;
        model.scale = Math.max(1, scale);
        if (change.$ === 'none') return;
        model.diameter = shape.diameter;
        model.lineWidth = shape.lineWidth;
        model.twist = shape.twist;
        model.clockwise = shape.clockwise;
        model.hasCancelIcon = shape.hasCancelIcon;
        if (change.$ === 'show') {
            const animated = change.animated;
            model.set(state, animated, time, animated && reducesMotion);
        } else {
            model.advance(time);
        }
        this.spin = RadialSpin.init$_(model.frames(time));
    }

    get flowPath() {
        return RadialProgressFlowCache.path(this.model.diameter, this.model.ringCenter, this.model.ringRadius);
    }

    moves(time) { return time < this.model.horizon || (this.spin !== null && time < this.spin.begin + this.spin.duration); }

    angle(time) { return this.spin?.angle(time) ?? 0; }
}

export function install() {
    Object.assign(Painter.prototype, {
        radial(e, c, bounds) {
            const s = e.style, d = bounds.width, half = d / 2, ring = RadialRing.of(e);
            ring.update(e, this.scale, this.time, this.reducesMotion);
            const frame = ring.model.frame(this.time), body = frame.body, arc = frame.ring;
            const palette = this.palette;
            const ink = palette.ink$_$_(s.foreground ?? s.tint, 'white'), lineWidth = s.lineWidth ?? 2;
            const inner = RadialProgressGlyphGeometry.ringInnerRadius(d, lineWidth, s.twist);
            c.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(0, 0, d, d), Radii.init$_(half), palette.ink$_(s.background));

            const placed = (alpha, scale) => {
                const placed = c.clone();
                placed.alpha *= alpha;
                if (scale !== 1) placed.t = Affine.translation(-half, -half).then(Affine.scale(scale, scale)).then(Affine.translation(half, half)).then(c.t);
                return placed;
            };
            const stroke = (points, width, c) => {
                if (points.length === 0) return;
                const first = points[0];
                H.loom_path_begin();
                c.move(first.x, first.y);
                for (let i = 1; i < points.length; i++) c.line(points[i].x, points[i].y);
                H.loom_path_stroke(u32(ink.faded(c.alpha).packed), f32(width * c.t.magnitude), u32(1), u32(1));
            };
            const icon = (name, c) => {
                const size = this.images.size(name);
                if (size == null) return;
                this.image(e, this.face(e, name), c, RadialProgressGlyphGeometry.iconFrame(d, size, s.iconOffset), new Radii());
            };
            const play = (origin, scale, c) => {
                const size = RadialProgressPlayShape.size, x = size.width / 2, y = size.height / 2, start = RadialProgressPlayShape.start;
                const inner = c.clone();
                inner.t = Affine.translation(-x, -y).then(Affine.scale(scale, scale)).then(Affine.translation(origin.x + x, origin.y + y)).then(c.t);
                H.loom_path_begin();
                inner.move(start.x, start.y);
                for (const step of RadialProgressPlayShape.steps) {
                    switch (step.$) {
                        case 'line': inner.line(step.to.x, step.to.y); break;
                        case 'curve': inner.cubic(step.control1.x, step.control1.y, step.control2.x, step.control2.y, step.to.x, step.to.y); break;
                    }
                }
                H.loom_path_close();
                H.loom_path_fill(u32(ink.faded(c.alpha).packed), bool(false));
            };
            const show = (content, alpha, scale) => {
                if (!(alpha > 0.001)) return;
                const c = placed(alpha, scale);
                switch (content.$) {
                    case 'morph': {
                        const value = content._0, stem = content.stem;
                        const g = RadialProgressGlyphGeometry.morph(d, inner, value);
                        if (stem && g.stem.length > 0.01) stroke([g.stem.from, g.stem.to], g.lineWidth, c);
                        for (const line of [g.first, g.second]) stroke([line.from, line.to], g.lineWidth, c);
                        break;
                    }
                    case 'glyph': {
                        const drawing = RadialGlyphDrawing.init$_$diameter$ringInnerRadius$hasCancelIcon(content._0, d, inner, s.cancelIcon.length > 0);
                        switch (drawing.$) {
                            case 'none': break;
                            case 'strokes': for (const line of drawing._0) stroke(line, drawing.width, c); break;
                            case 'play': play(drawing.origin, drawing.scale, c); break;
                            case 'icon': icon(drawing._0, c); break;
                            case 'cancelIcon': icon(s.cancelIcon, c); break;
                        }
                        break;
                    }
                }
            };

            if (body.old != null) show(body.old, body.oldAlpha, body.oldScale);
            show(body.content, body.old == null ? 1 : body.alpha, body.old == null ? 1 : body.scale);
            if (body.flow != null) {
                const flow = body.flow;
                const path = ring.flowPath, back = path.travel(flow);
                stroke(path.segment(back, back + path.stemLength), path.arrowLineWidth + (lineWidth - path.arrowLineWidth) * flow, c);
            }
            if (arc.alpha > 0 && arc.progress > 0) {
                const radius = ring.model.ringRadius, center = ring.model.ringCenter, turn = ring.angle(this.time) - Math.PI / 2, end = arc.progress * 2 * Math.PI;
                c.arc(new CGPoint(center.x, center.y), radius, turn + (s.clockwise ? 0 : end), turn + (s.clockwise ? end : 2 * Math.PI), lineWidth, ink.faded(arc.alpha));
            }
            if (ring.moves(this.time)) this.again(1.0 / 60);
        },
    });
}
