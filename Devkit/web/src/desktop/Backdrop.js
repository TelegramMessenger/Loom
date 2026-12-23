import { K } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { LoomVariableBlurMask } from '../geometry/VariableBlurMask.js';
import { Canvas } from './Canvas.js';
import { Ink } from './Theme.js';
import { H, u32, f32, boolResult } from './host.js';

let levels = null;

export class Backdrop {
    static get levels() {
        if (levels !== null) return levels;
        levels = new Float32Array(32);
        const stops = LoomVariableBlurMask.gradientStops;
        for (let i = 0; i < 32; i++) {
            const at = i / 31;
            const next = stops.findIndex(s => s.location >= at);
            if (!(next >= 0 && next > 0)) {
                levels[i] = stops.length > 0 ? stops[0].alpha : 1;
                continue;
            }
            const low = stops[next - 1], high = stops[next];
            levels[i] = low.alpha + (high.alpha - low.alpha) * (at - low.location) / Math.max(high.location - low.location, 1e-6);
        }
        return levels;
    }

    constructor() {
        this.blur = 0;
        this.saturation = 1;
        this.brightness = 0;
        this.edge = null;
        this.fadesUp = false;
        this.tone = Ink.clear;
        this.darken = Ink.clear;
        this.tint = Ink.clear;
    }

    static init$_$_(value, palette) {
        if (!(value.k !== K.null && value.asString !== 'glass')) return null;
        const fields = value.k === K.record ? value.v : null;
        const get = name => (fields === null ? null : fields.get(name));
        const number = name => {
            const d = get(name)?.asDouble ?? null;
            return d !== null && Number.isFinite(d) ? d : null;
        };
        const b = new Backdrop();
        const material = get('material')?.text ?? null;
        if (material === null || material.length === 0) {
            b.blur = Math.min(200, Math.max(0, number('blur') ?? number('value') ?? value.asDouble ?? 20));
            b.saturation = number('saturation') ?? 1;
            b.brightness = number('brightness') ?? 0;
            return b;
        }
        if (material === 'variableBlur') {
            b.blur = Math.min(200, Math.max(0, number('blur') ?? 1));
            b.edge = number('edgeSize') ?? Infinity;
            b.fadesUp = get('fade')?.text === 'top';
            return b;
        }
        const look = get('appearance')?.text ?? null, dark = look === 'dark' || (look !== 'light' && palette.isDark);
        let plain;
        switch (material) {
            case 'window': case 'hudWindow': case 'titlebar': case 'popover': [b.tone, b.darken, plain] = [Ink.clear, Ink.clear, new Ink(0, 0, 0, 0.2)]; break;
            case 'light': [b.tone, b.darken, plain] = [new Ink(1, 1, 1, 0.3), Ink.init$rgb$_(0xf0f0f0), Ink.clear]; break;
            case 'dark': [b.tone, b.darken, plain] = [Ink.init$rgb$_(0x1e1e1e, 0.6), Ink.clear, Ink.clear]; break;
            case 'ultraDark': [b.tone, b.darken, plain] = [Ink.init$rgb$_(0x0d0d0d, 0.7), Ink.clear, Ink.clear]; break;
            case 'menu': case 'selection': [b.tone, b.darken, plain] = [dark ? Ink.init$rgb$_(0x282828, 0.6) : Ink.init$rgb$_(0xf6f6f6, 0.6), Ink.clear, Ink.clear]; break;
            default: return null;
        }
        b.blur = 30;
        b.saturation = dark || material === 'dark' || material === 'ultraDark' ? 2.4 : 2.2;
        const tint = get('tint');
        b.tint = (tint == null || tint.k === K.null ? null : palette.ink$_$_(ColorRef.init$_(tint), 'clear')) ?? plain;
        return b;
    }
}

const canvasMembers = {
    backdrop(look, rect, radii) {
        const t = this.t;
        if (!(t.isStraight && this.frame === null)) return false;
        const [r, c] = this.shaped(rect, radii), size = rect.height;
        if (!(r.width > 0 && r.height > 0 && this.alpha > 0)) return true;
        const edge = look.edge === null ? 0 : Math.min(size, Math.max(1, look.edge)) * t.magnitude * (look.fadesUp ? -1 : 1);
        const shape = {
            blur: f32(look.blur * t.magnitude), saturation: f32(look.saturation), brightness: f32(look.brightness), edge: f32(edge),
            opacity: f32(this.alpha), tone: u32(look.tone.packed), darken: u32(look.darken.packed), tint: u32(look.tint.packed),
        };
        const levels = Backdrop.levels;
        return boolResult(H.loom_backdrop(f32(r.left), f32(r.top), f32(r.width), f32(r.height), f32(c.tl), f32(c.tr), f32(c.br), f32(c.bl),
            shape, { data: levels, length: levels.length }));
    },
};

export function install() {
    Object.assign(Canvas.prototype, canvasMembers);
}
