import { K, Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { ColorRef } from '../core/Style.js';
import { ClosedRange, intExactly } from '../core/swift.js';
import { AlphaMorphologyPlan } from '../core/AlphaMorphologyPlan.js';
import { LoomShaderCode } from '../core/ShaderCode.js';
import { LoomShaderPass } from '../core/ShaderPass.js';
import { Area } from './Affine.js';
import { Painter } from './Painter.js';
import { ShaderArguments, ShaderTime } from './ShaderFill.js';
import { H, u32, f32 } from './host.js';

export class ShaderEffect {
    constructor(rawValue) {
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static grayscale = new ShaderEffect('grayscale');
    static tint = new ShaderEffect('tint');
    static shimmer = new ShaderEffect('shimmer');
    static noise = new ShaderEffect('noise');
    static wave = new ShaderEffect('wave');
    static ripple = new ShaderEffect('ripple');
    static pixellate = new ShaderEffect('pixellate');
    static mosaic = new ShaderEffect('mosaic');
    static glow = new ShaderEffect('glow');
    static identity = new ShaderEffect('identity');
    static allCases = [ShaderEffect.grayscale, ShaderEffect.tint, ShaderEffect.shimmer, ShaderEffect.noise, ShaderEffect.wave,
        ShaderEffect.ripple, ShaderEffect.pixellate, ShaderEffect.mosaic, ShaderEffect.glow, ShaderEffect.identity];

    static fromRaw(name) { return ShaderEffect.allCases.find(c => c.rawValue === name) ?? null; }

    static init$_(e) {
        const shader = e.style.shader, fields = shader.fields;
        if (!ShaderEffect.covers(e) || fields?.get('fill')?.isTruthy === true) return null;
        if ((fields?.get('instances') ?? Value.null).k !== K.null) return null;
        const passes = ShaderEffect.passes(shader);
        if (passes === null) return null;
        const name = shader.asString ?? fields?.get('value')?.asString ?? null;
        if (name === null || !(name !== 'identity' || passes.length > 0)) return null;
        return ShaderEffect.fromRaw(name);
    }

    static passes(shader) {
        const value = shader.fields?.get('passes') ?? Value.null;
        return value.k === K.null ? [] : LoomShaderPass.list(value, false, () => []);
    }

    static covers(e) {
        switch (e.kind) {
            case NodeKind.scroll: case NodeKind.hscroll: case NodeKind.textField: case NodeKind.searchField: case NodeKind.tokenField: case NodeKind.media:
                return false;
            default: return true;
        }
    }

    get code() { return this === ShaderEffect.identity ? 10 : ShaderEffect.allCases.indexOf(this); }

    get moves() {
        switch (this) {
            case ShaderEffect.shimmer: case ShaderEffect.noise: case ShaderEffect.wave: case ShaderEffect.ripple: case ShaderEffect.mosaic: return true;
            default: return false;
        }
    }

    reach(args, size) {
        const number = (index, fallback) => {
            const value = Math.abs(args.values[index][0]);
            return value > 0 ? value : fallback;
        };
        switch (this) {
            case ShaderEffect.wave: return number(0, 4);
            case ShaderEffect.ripple: return number(1, 12);
            case ShaderEffect.pixellate: return number(0, 6);
            case ShaderEffect.mosaic: return Math.max(size.width, size.height);
            case ShaderEffect.glow: return 24;
            case ShaderEffect.identity: return 0;
            default: return 0;
        }
    }
}

const silhouette = 9;

function grown(area, visible, reach) {
    return area.shared(new Area(visible.left - reach, visible.top - reach, visible.right + reach, visible.bottom + reach));
}

export class EffectShade {
    constructor(fields) { Object.assign(this, fields); }

    static layers(e, look, c, bounds, visible, painter) {
        if (!(look.isShaded && c.t.isStraight && bounds.width > 0 && bounds.height > 0)) return [];
        const shape = EffectShade.silhouetteOf(e, c, bounds, visible, painter);
        const effect = look.effect != null ? EffectShade.effect(look.effect, e, c, bounds, shape?.visible ?? visible, painter) : null;
        return [shape, effect].filter(x => x !== null);
    }

    static silhouetteOf(e, c, bounds, visible, painter) {
        const value = e.style.alphaMorphology;
        const plan = AlphaMorphologyPlan.init$value$limit(value, painter.silhouetteLimit);
        if (plan === null) return null;
        const colorValue = value.fields?.get('color');
        const area = c.t.area(bounds);
        const reach = (Math.abs(plan.radius) + 3 * plan.blur) * Math.max(c.t.a, c.t.d);
        return new EffectShade({
            code: silhouette,
            moves: false,
            animated: false,
            size: bounds.size,
            args: ShaderArguments.init$_$_(plan, painter.palette.ink$_$_(colorValue == null ? null : ColorRef.init$_(colorValue), 'white')),
            area,
            reach,
            visible: grown(area, visible, reach),
            starts: [],
            columns: 0,
            end: Infinity,
            passes: [],
        });
    }

    static effect(effect, e, c, bounds, visible, painter) {
        const fields = e.style.shader.fields, moves = effect.moves && fields?.get('animated')?.isTruthy === true;
        if (effect === ShaderEffect.mosaic && moves && painter.reducesMotion) return null;
        const size = bounds.size;
        const args = ShaderArguments.init$_$_$limit(fields?.get('args')?.asList ?? [], painter.palette, painter.trusted ? 1e6 : LoomShaderCode.maxUntrustedArgument);
        const passes = ShaderEffect.passes(e.style.shader) ?? [];
        if (effect === ShaderEffect.grayscale && passes.length === 0 && args.values[0][0] <= 0) return null;
        const area = c.t.area(bounds);
        const spread = passes.some(p => p.within != null) ? Math.max(size.width, size.height) : passes.reduce((sum, p) => sum + 3 * Math.max(p.radius, p.radiusY), 0);
        const reach = (effect.reach(args, size) + spread) * Math.max(c.t.a, c.t.d);
        let starts = [], columns = 0;
        if (effect === ShaderEffect.mosaic && painter.trusted) {
            const input = fields?.get('textures')?.asList?.[0]?.fields ?? null;
            const values = input?.get('values')?.asList ?? null;
            const widthValue = input?.get('width')?.asDouble, heightValue = input?.get('height')?.asDouble;
            const width = widthValue == null ? null : intExactly(widthValue);
            const height = heightValue == null ? null : intExactly(heightValue);
            if (input != null && values !== null && width !== null && height !== null
                && width >= 1 && width <= 256 && height >= 1 && height <= 256 && values.length === width * height) {
                const range = new ClosedRange(-1e6, 1e6);
                starts = values.map(v => v.clampedFloat$in(range) ?? 0);
                columns = width;
            }
        }
        const step = args.values[1][0];
        const end = effect === ShaderEffect.mosaic ? (starts.length > 0 ? Math.max(...starts) : 0) + 2 * (step === 0 ? 0.08 : step) : Infinity;
        return new EffectShade({
            code: effect.code,
            moves: effect.moves,
            size,
            animated: moves && !painter.reducesMotion,
            args,
            area,
            reach,
            visible: grown(area, visible, reach),
            starts,
            columns,
            end,
            passes,
        });
    }

    begin() {
        const area = this.area;
        H.loom_effect_begin(f32(area.left), f32(area.top), f32(area.width), f32(area.height), f32(this.reach));
    }

    finish(e, painter) {
        const seconds = this.moves ? painter.effectSeconds(e, this.animated) : 0;
        for (const v of this.args.values) H.loom_shader_argument(f32(v[0]), f32(v[1]), f32(v[2]), f32(v[3]));
        for (const pass of this.passes) {
            const band = pass.within ?? { x: 0, y: 0, z: 0, w: 0 };
            H.loom_effect_pass(f32(pass.radius), f32(pass.radiusY), u32((pass.extendsEdges ? 1 : 0) | (pass.linearLight ? 2 : 0) | (pass.within == null ? 0 : 4)),
                f32(band.x), f32(band.y), f32(band.z), f32(band.w));
        }
        const area = this.area, size = this.size;
        H.loom_effect_end(
            u32(this.code), f32(Math.min(seconds, this.end) % 3600),
            f32(area.left), f32(area.top), f32(area.width), f32(area.height), f32(size.width), f32(size.height),
            { data: Float32Array.from(this.starts), length: this.starts.length }, u32(this.columns),
        );
        return this.animated && seconds < this.end;
    }
}

export class EffectClock {
    constructor(owner) {
        this.owner = owner;
        this.time = new ShaderTime();
    }

    get isNeeded() { return this.owner != null ? ShaderEffect.init$_(this.owner) !== null : false; }
}

const painterMembers = {
    effectSeconds(e, running) {
        const found = this.effectClocks.get(e);
        const known = found !== undefined && found.owner === e ? found : null;
        if (!(running || known !== null)) return 0;
        const clock = known ?? new EffectClock(e);
        this.effectClocks.set(e, clock);
        if (running) clock.time.advance(this.time);
        else clock.time.pause();
        return clock.time.seconds;
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
