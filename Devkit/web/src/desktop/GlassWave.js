import { CGPoint, CGRect } from '../core/geometry.js';
import { eq } from '../core/swift.js';
import { ColorRef } from '../core/Style.js';
import { LoomGlassWaveSpec, LoomGlassWaveModel } from '../core/GlassWave.js';
import { LoomGlassDiscModel } from '../core/GlassDisc.js';
import { Gradient, Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { Painter } from './Painter.js';
import { H, u32, bool, f32 } from './host.js';

const leastNormalMagnitude = 2.2250738585072014e-308;

class Arc {
    constructor(start, out, into, end) {
        this.start = start;
        this.out = out;
        this.into = into;
        this.end = end;
    }

    mixed(o, t) {
        const mix = (a, b) => new CGPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
        return new Arc(mix(this.start, o.start), mix(this.out, o.out), mix(this.into, o.into), mix(this.end, o.end));
    }
}

const recolor = 0.3;
const shade = 0.07;
const steps = [-1.593, -0.967, -0.589, -0.282, 0, 0.282, 0.589, 0.967, 1.593];

export class GlassWave {
    static Arc = Arc;
    static barAlphas = [0.35, 0.55, 1];
    static discAlphas = [0.15, 0.3, 1];

    constructor(spec) {
        this.spec = spec;
        this.model = new LoomGlassWaveModel(spec.crests, spec.seed);
        this.disc = new LoomGlassDiscModel(spec.seed);
        this.active = false;
        this.still = false;
        this.heard = null;
        this.drawn = null;
        this.inks = [];
        this.fade = null;
    }

    static of(e) {
        const spec = new LoomGlassWaveSpec(e.style.glassWave);
        const known = e.renderObject;
        if (known instanceof GlassWave && known.spec.seed === spec.seed && known.spec.crests === spec.crests && (known.spec.disc == null) === (spec.disc == null)) {
            known.spec = spec;
            return known;
        }
        const made = new GlassWave(spec);
        e.renderObject = made;
        return made;
    }

    get flows() { return !this.spec.flat && !this.still && (this.spec.disc == null ? this.spec.animated && this.active : !this.disc.settled); }
    get isMoving() { return this.flows || this.fade !== null; }

    update(level, ends, active, still, time) {
        this.active = active;
        this.still = still;
        if (level !== this.heard) {
            this.heard = level;
            this.model.setLevel(level / this.spec.maxLevel);
            this.disc.setLevel(level / this.spec.maxLevel);
        }
        this.disc.setActive(this.spec.animated);
        if (!eq(ends, this.inks)) {
            this.fade = this.inks.length === 0 || still ? null : { from: this.colors(time), since: time };
            this.inks = ends;
        }
        if (this.fade !== null && time - this.fade.since >= recolor) this.fade = null;
        const step = Math.max(0, Math.min(0.05, time - (this.drawn ?? time)));
        this.drawn = time;
        if (!(this.flows && step > 0)) return;
        if (this.spec.disc == null) this.model.advance(step);
        else this.disc.advance(step);
    }

    colors(time) {
        const fade = this.fade;
        if (fade === null) return this.inks;
        const n = Math.min(fade.from.length, this.inks.length), out = [];
        for (let i = 0; i < n; i++) out.push(fade.from[i].mixed(this.inks[i], Math.min(1, (time - fade.since) / recolor)));
        return out;
    }

    static arcs(values, shape, count, handle, closed, place) {
        const base = shape * (count * 4 + 2);
        const toward = (a, b, length) => {
            const k = length / Math.max(Math.hypot(b.x - a.x, b.y - a.y), leastNormalMagnitude);
            return new CGPoint((b.x - a.x) * k, (b.y - a.y) * k);
        };
        const outline = offset => {
            const points = [];
            for (let i = 0; i < count; i++) points.push(place(new CGPoint(values[base + offset + i * 2], values[base + offset + i * 2 + 1])));
            const point = i => points[closed ? (i + count) % count : Math.max(0, Math.min(count - 1, i))];
            const arcs = [];
            for (let i = 0; i < (closed ? count : count - 1); i++) {
                const a = point(i), b = point(i + 1), reach = handle * Math.hypot(b.x - a.x, b.y - a.y);
                const out = toward(point(i - 1), b, reach), into = toward(a, point(i + 2), reach);
                arcs.push(new Arc(a, new CGPoint(a.x + out.x, a.y + out.y), new CGPoint(b.x - into.x, b.y - into.y), b));
            }
            return arcs;
        };
        const first = outline(0), second = outline(count * 2), t = values[base + count * 4];
        const out = [];
        for (let i = 0; i < Math.min(first.length, second.length); i++) out.push(first[i].mixed(second[i], t));
        return out;
    }

    paint(c, bounds, time) {
        const ends = this.colors(time);
        const ink = x => ends[0].mixed(ends[1], Math.max(0, Math.min(1, x / bounds.width / 2))).opaque(1);
        const fill = (from, to, alpha) => {
            H.loom_gradient(f32(90));
            H.loom_gradient_stop(f32(0), u32(ink(from).faded(alpha * c.alpha).packed));
            H.loom_gradient_stop(f32(1), u32(ink(to).faded(alpha * c.alpha).packed));
            H.loom_path_fill(u32(0), bool(false));
        };
        if (this.spec.disc == null && this.spec.flat) {
            const bar = new CGRect(0, 0, bounds.width, Math.min(this.spec.rest, bounds.height));
            return c.fill$_$_$_$gradient$border$borderInk$dash(bar, Radii.init$_(this.spec.rest / 2).clamped(bar.size), null,
                new Gradient([{ at: 0, ink: ink(0) }, { at: 1, ink: ink(bounds.width) }], 90));
        }
        c.clipping(bounds, new Radii(), c => {
            const side = this.spec.disc;
            if (side != null) this.ring(c, bounds, side, fill);
            else this.bar(c, bounds, fill);
        });
    }

    ring(c, bounds, side, fill) {
        const values = this.disc.parameters(side, this.spec.flat), count = LoomGlassDiscModel.pointCount;
        const size = values[values.length - 2], handle = values[values.length - 1];
        for (let shape = this.spec.flat ? 2 : 0; shape < 3; shape++) {
            const scale = size * values[shape * (count * 4 + 2) + count * 4 + 1];
            const arcs = GlassWave.arcs(values, shape, count, handle, true, p => new CGPoint(bounds.midX + p.x * scale, bounds.midY + p.y * scale));
            H.loom_path_begin();
            c.move(arcs[0].start.x, arcs[0].start.y);
            for (const arc of arcs) c.cubic(arc.out.x, arc.out.y, arc.into.x, arc.into.y, arc.end.x, arc.end.y);
            H.loom_path_close();
            const xs = arcs.map(a => a.start.x);
            fill(xs.length === 0 ? 0 : Math.min(...xs), xs.length === 0 ? 0 : Math.max(...xs), GlassWave.discAlphas[shape]);
        }
    }

    bar(c, bounds, fill) {
        const spec = this.spec;
        const values = this.model.parameters(bounds.width, spec), count = LoomGlassWaveModel.pointCount, first = 3 - spec.crests;
        const edge = spec.edgeInset(bounds.width) * bounds.width;
        for (let shape = first; shape < 3; shape++) {
            const arcs = GlassWave.arcs(values, shape, count, 0.5, false, p => new CGPoint(p.x * bounds.width, spec.rest + p.y * spec.amplitude));
            if (shape === first) this.shadow(c, bounds.width, edge, arcs);
            this.outline(c, bounds.width, edge, arcs);
            fill(0, bounds.width, GlassWave.barAlphas[shape]);
        }
    }

    edge(c, arcs, dy = 0) {
        for (let i = arcs.length - 1; i >= 0; i--) {
            const arc = arcs[i];
            c.cubic(arc.into.x, arc.into.y + dy, arc.out.x, arc.out.y + dy, arc.start.x, arc.start.y + dy);
        }
    }

    outline(c, width, x, arcs) {
        const rest = this.spec.rest, y = Math.min(rest, width) / 2, k = 0.4477152501;
        H.loom_path_begin();
        c.move(x, 0);
        c.line(width - x, 0);
        c.cubic(width - x * k, 0, width, y * k, width, y);
        c.line(width, rest - y);
        c.cubic(width, rest - y * k, width - x * k, rest, width - x, rest);
        this.edge(c, arcs);
        c.cubic(x * k, rest, 0, rest - y * k, 0, rest - y);
        c.line(0, y);
        c.cubic(0, y * k, x * k, 0, x, 0);
        H.loom_path_close();
    }

    shadow(c, width, x, arcs) {
        const rest = this.spec.rest;
        steps.forEach((step, i) => {
            const dy = LoomGlassWaveSpec.shadowDrop + step * LoomGlassWaveSpec.shadowBlur, side = rest + Math.max(0, dy);
            const left = x * (1 - (i + 0.5) / steps.length / 2);
            H.loom_path_begin();
            c.move(x, rest / 2);
            c.line(width - x, rest / 2);
            c.line(width - x, rest);
            c.line(width - left, rest);
            c.line(width - left, side);
            c.line(width - x, side);
            c.line(width - x, rest + dy);
            this.edge(c, arcs, dy);
            c.line(x, side);
            c.line(left, side);
            c.line(left, rest);
            c.line(x, rest);
            H.loom_path_close();
            H.loom_path_fill(u32(new Ink(0, 0, 0, shade / steps.length * c.alpha).packed), bool(false));
        });
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        glassWave(e, c, bounds) {
            if (!(bounds.width > 0 && bounds.height > 0)) return false;
            const wave = GlassWave.of(e), colors = wave.spec.colors;
            const ends = [0, 1].map(i => {
                const value = i < colors.length ? colors[i] : colors[0] ?? null;
                const ref = value === null || value.isNull ? e.effectiveForeground : ColorRef.init$_(value);
                return this.palette.ink$_$_(ref, 'accent');
            });
            wave.update(e.style.value, ends, this.glass.keyWindow(), this.reducesMotion, this.time);
            wave.paint(c, bounds, this.time);
            return wave.isMoving;
        },
    });
}
