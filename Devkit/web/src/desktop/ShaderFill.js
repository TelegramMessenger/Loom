import { CGPoint } from '../core/geometry.js';
import { K, Value } from '../core/Value.js';
import { ClosedRange } from '../core/swift.js';
import { ColorRef } from '../core/Style.js';
import { Canvas, Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { ShaderEffect } from './ShaderEffect.js';
import { Ink, Log } from './Theme.js';
import { H, u32, bool, f32, boolResult } from './host.js';

const F = Math.fround;

export class ShaderFill {
    constructor(rawValue) {
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static gradient = new ShaderFill('gradient');
    static aurora = new ShaderFill('aurora');
    static meshGradient = new ShaderFill('meshGradient');
    static blob = new ShaderFill('blob');
    static allCases = [ShaderFill.gradient, ShaderFill.aurora, ShaderFill.meshGradient, ShaderFill.blob];

    static fromRaw(name) { return ShaderFill.allCases.find(c => c.rawValue === name) ?? null; }

    static init$_(shader) {
        if (shader.k !== K.record) return null;
        const fields = shader.v;
        if (fields.get('fill')?.isTruthy !== true || (fields.get('instances') ?? Value.null).k !== K.null) return null;
        const name = fields.get('value')?.asString ?? null;
        if (name === null) return null;
        return ShaderFill.fromRaw(name);
    }

    get raster() {
        switch (this) {
            case ShaderFill.gradient: return 0;
            case ShaderFill.aurora: return 1;
            case ShaderFill.meshGradient: return 2;
            case ShaderFill.blob: return null;
        }
        return null;
    }
}

export class ShaderArguments {
    constructor() {
        this.values = Array.from({ length: 8 }, () => [0, 0, 0, 0]);
    }

    static init$_$_$limit(list, palette, limit = 1e6) {
        const a = new ShaderArguments();
        const range = new ClosedRange(-limit, limit);
        const number = value => value.clampedFloat$in(range) ?? 0;
        list.slice(0, a.values.length).forEach((value, i) => {
            switch (value.k) {
                case K.int: case K.double: case K.bool: a.values[i][0] = number(value); break;
                case K.list: value.v.slice(0, 4).forEach((item, j) => { a.values[i][j] = number(item); }); break;
                case K.string: {
                    const ink = palette.ink$_$_(ColorRef.init$_(value), 'clear');
                    a.values[i] = [F(ink.r), F(ink.g), F(ink.b), F(ink.a)];
                    break;
                }
                default: break;
            }
        });
        return a;
    }

    static init$_$_(plan, ink) {
        const a = new ShaderArguments();
        a.values[0] = [F(plan.radius), F(plan.blur), F(plan.threshold?.gain ?? 1), F(plan.threshold?.bias ?? 0)];
        a.values[1] = [F(ink.r), F(ink.g), F(ink.b), F(ink.a)];
        a.values[2][0] = plan.invert ? 1 : 0;
        return a;
    }

    ink(index) {
        const v = this.values[index];
        return v[3] > 0 ? new Ink(v[0], v[1], v[2], v[3]) : null;
    }
}

export class ShaderTime {
    constructor() {
        this.last = null;
        this.seconds = 0.0;
    }

    static of(e) {
        const known = e.renderObject;
        if (known instanceof ShaderTime) return known;
        const made = new ShaderTime();
        e.renderObject = made;
        return made;
    }

    pause() { this.last = null; }

    advance(now) {
        this.seconds += Math.max(0, now - (this.last ?? now));
        this.last = now;
    }
}

function hold(radii, p, size) {
    const w = size.width / 2, h = size.height / 2, x = p.x - w, y = p.y - h;
    const far = Math.hypot(x, y);
    if (!(far > 0)) return p;
    const radius = y < 0 ? (x < 0 ? radii.tl : radii.tr) : (x < 0 ? radii.bl : radii.br), dx = Math.abs(x) / far, dy = Math.abs(y) / far, cx = w - radius, cy = h - radius;
    let edge = Math.min(w / dx, h / dy);
    if (edge * dx > cx && edge * dy > cy) {
        const along = dx * cx + dy * cy;
        edge = along + Math.sqrt(Math.max(0, along * along - cx * cx - cy * cy + radius * radius));
    }
    return edge < far ? new CGPoint(w + x / far * edge, h + y / far * edge) : p;
}

export class ShaderBlob {
    constructor(args) {
        const positive = (value, fallback) => (value > 0 ? value : fallback);
        const shape = args.values[1], stack = args.values[2];
        this.ink = args.ink(0) ?? new Ink(1, 1, 1);
        this.seed = shape[0];
        this.knots = Math.min(32, Math.max(3, Math.trunc(positive(shape[1], 12))));
        this.radius = positive(shape[2], F(0.45));
        this.wave = positive(shape[3], F(0.05));
        this.layers = Math.min(4, Math.max(1, Math.trunc(positive(stack[0], 2))));
        this.inset = positive(stack[1], F(0.1));
        this.alpha = Math.min(1, positive(stack[2], F(0.35)));
    }

    random(salt) {
        const x = F(F(Math.sin(F(F(this.seed * F(12.9898)) + F(salt * F(78.233))))) * F(43758.5453));
        return F(x - Math.floor(x));
    }

    reaches(layer, time) {
        const waves = [0, 1, 2].map(i => {
            const salt = F(layer * 16 + i);
            return {
                height: F(F(F(0.1) + F(F(0.2) * this.random(salt))) * F(0.3)),
                pace: F(2 / F(F(F(0.4) + F(F(0.1) * this.random(F(salt + 8)))) * F(0.3))),
            };
        });
        const out = [];
        for (let knot = 0; knot < this.knots; knot++) {
            let sum = 0;
            for (const w of waves) sum = F(sum + F(w.height * F(Math.sin(F(F(w.pace * knot) + F(F(F(0.3) * w.pace) * time))))));
            out.push(F(this.radius + F(this.wave * sum)));
        }
        return out;
    }

    lengths(layer, steps, time) {
        const scale = Math.max(0, F(1 - F(layer * this.inset))), reaches = this.reaches(layer, time);
        const knots = this.knots, out = [];
        for (let i = 0; i < knots * steps; i++) {
            const knot = Math.trunc(i / steps), t = F((i % steps) / steps);
            const reach = offset => reaches[(knot + offset + knots) % knots];
            const a = reach(-1), b = reach(0), c = reach(1), d = reach(2);
            const bend = F(F(F(F(2 * a) - F(5 * b)) + F(4 * c)) - d), twist = F(F(F(F(3 * b) - a) - F(3 * c)) + d);
            const inner = F(F(F(c - a) + F(t * F(bend + F(t * twist)))));
            const value = F(b + F(F(F(0.5) * t) * inner));
            out.push(F(Math.max(0, value) * scale));
        }
        return out;
    }

    outlines(size, radii = new Radii(), time) {
        const detail = radii.isZero ? 7 : 28;
        const knots = this.knots;
        const steps = Math.max(4, Math.trunc(Math.min(512, detail * Math.sqrt(Math.max(size.width, size.height))) / knots));
        const lengths = [];
        for (let layer = 0; layer < this.layers; layer++) lengths.push(this.lengths(layer, steps, time));
        for (let i = 0; i < knots * steps; i++) {
            const column = lengths.map(l => l[i]).sort((x, y) => y - x);
            column.forEach((length, depth) => { lengths[depth][i] = length; });
        }
        return lengths.filter(l => l.some(x => x > 0)).map(l => l.map((length, i) => {
            const angle = 2 * Math.PI * i / (knots * steps);
            const point = new CGPoint(size.width * (0.5 + length * Math.cos(angle)), size.height * (0.5 - length * Math.sin(angle)));
            return radii.isZero ? point : hold(radii, point, size);
        }));
    }

    opacity(depth, opacity) {
        const covered = layers => this.ink.a * opacity * (1 - Math.pow(1 - this.alpha, layers));
        const below = covered(depth);
        return below < 1 ? (covered(depth + 1) - below) / (1 - below) : 0;
    }

    paint(c, bounds, radii, time) {
        c.clipping(bounds, new Radii(), c => {
            this.outlines(bounds.size, radii, time).forEach((points, depth) => {
                H.loom_path_begin();
                c.move(points[0].x, points[0].y);
                for (const p of points.slice(1)) c.line(p.x, p.y);
                H.loom_path_close();
                H.loom_path_fill(u32(this.ink.opaque(this.opacity(depth, c.alpha)).packed), bool(false));
            });
        });
    }
}

const canvasMembers = {
    shader(kind, args, time, rect, radii) {
        const whole = this.t.area(rect), [shown, corners] = this.shaped(rect, radii);
        if (!(shown.width > 0 && shown.height > 0)) return true;
        for (const v of args.values) H.loom_shader_argument(f32(v[0]), f32(v[1]), f32(v[2]), f32(v[3]));
        return boolResult(H.loom_shader_paint(u32(kind), f32(time), f32(shown.left), f32(shown.top), f32(shown.width), f32(shown.height),
            f32(whole.left), f32(whole.top), f32(whole.width), f32(whole.height),
            f32(corners.tl), f32(corners.tr), f32(corners.br), f32(corners.bl), f32(this.alpha)));
    },
};

const painterMembers = {
    fill$_$_$_$_$_$in(shader, e, c, bounds, radii, visible) {
        const value = e.style.shader;
        if (value.k !== K.record) return false;
        const fields = value.v;
        if (shader === null) {
            const name = fields.get('value')?.text ?? '';
            if (name !== 'identity' && ShaderEffect.init$_(e) === null) Log.note(`no drawing for shader ${name}`);
            return false;
        }
        if (c.t.area(bounds).shared(visible).isEmpty) return false;
        const animated = shader !== ShaderFill.gradient && !this.reducesMotion && fields.get('animated')?.isTruthy === true, time = ShaderTime.of(e);
        if (animated) time.advance(this.time);
        else time.pause();
        const seconds = F(time.seconds % 3600);
        const args = ShaderArguments.init$_$_$limit(fields.get('args')?.asList ?? [], this.palette);
        const raster = shader.raster;
        if (raster === null) {
            new ShaderBlob(args).paint(c, bounds, radii, seconds);
            return animated;
        }
        return !c.shader(raster, args, seconds, bounds, radii) || animated;
    },
};

export function install() {
    Object.assign(Canvas.prototype, canvasMembers);
    Object.assign(Painter.prototype, painterMembers);
}
