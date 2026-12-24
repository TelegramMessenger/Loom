import { H, u32, bool } from './host.js';

const suffix = 'BlendMode';
const animationNames = new Map([['plusL', 'linearDodge'], ['plusD', 'linearBurn']]);

export class Blend {
    static modes = ['multiply', 'screen', 'overlay', 'darken', 'lighten', 'colorDodge', 'colorBurn', 'softLight', 'hardLight', 'difference', 'exclusion', 'hue',
        'saturation', 'color', 'luminosity', 'linearBurn', 'linearDodge', 'subtract', 'divide'];

    constructor(mode, linear) {
        this.mode = mode;
        this.linear = linear;
    }

    static init$_(name) {
        const animation = animationNames.get(name) ?? (name.endsWith(suffix) ? name.slice(0, name.length - suffix.length) : null);
        const index = Blend.modes.indexOf(animation ?? name);
        if (index < 0) return null;
        return new Blend(index + 1, animation === null);
    }

    clone() { return this; }
    equals(o) { return o != null && this.mode === o.mode && this.linear === o.linear; }

    static cuts(name) { return name === 'sourceOut' || name === 'destinationOut' || name === 'copy'; }

    apply() { H.loom_blend(u32(this.mode), bool(this.linear)); }
}
