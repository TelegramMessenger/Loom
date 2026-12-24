import { K } from './Value.js';
import { MetalGlassRecipe } from './MetalGlassModel.js';
import { MetalGlassTintRule } from './MetalGlassControls.js';

export class MetalGlassLook {
    constructor() {
        this.dark = false;
        this.clear = false;
        this.keyWindow = true;
        this.interacting = false;
        this.tint = null;
        this.radius = 16;
        this.clip = false;
        this.contentLensing = false;
    }

    static init$_$cornerRadius$dark$keyWindow$interacting$tint(backdrop, cornerRadius, dark, keyWindow, interacting, color) {
        const look = new MetalGlassLook();
        look.dark = dark;
        look.keyWindow = keyWindow;
        look.interacting = interacting;
        if (cornerRadius > 0) look.radius = cornerRadius;
        if (backdrop.k !== K.record) return look;
        const fields = backdrop.v;
        look.clear = fields.get('style')?.text === 'clear';
        const named = fields.get('tint') ?? null;
        if (named !== null && named.k !== K.null) look.tint = color(named, fields.get('tintAlpha')?.asDouble ?? null) ?? null;
        const own = fields.get('radius')?.asDouble ?? fields.get('cornerRadius')?.asDouble ?? null;
        if (own !== null) look.radius = own;
        look.clip = fields.get('clip')?.isTruthy ?? false;
        look.contentLensing = fields.get('contentLensing')?.isTruthy ?? false;
        return look;
    }

    clone() {
        const c = new MetalGlassLook();
        Object.assign(c, this);
        c.tint = this.tint === null ? null : this.tint.slice();
        return c;
    }

    equals(o) {
        if (!(o instanceof MetalGlassLook)) return false;
        const tints = this.tint === null || o.tint === null ? this.tint === o.tint
            : this.tint.length === o.tint.length && this.tint.every((v, i) => v === o.tint[i]);
        return this.dark === o.dark && this.clear === o.clear && this.keyWindow === o.keyWindow && this.interacting === o.interacting
            && tints && this.radius === o.radius && this.clip === o.clip && this.contentLensing === o.contentLensing;
    }

    static isDark(backdrop, darkTheme, backgroundLightness) {
        if (backdrop.k !== K.record) return darkTheme;
        switch (backdrop.v.get('appearance')?.text) {
            case 'dark': return true;
            case 'light': return false;
            case 'chrome': return backgroundLightness() < 0.5;
            default: return darkTheme;
        }
    }

    recipe(smoothness) {
        return new MetalGlassRecipe(this.dark, this.clear ? MetalGlassRecipe.Style.clear : MetalGlassRecipe.Style.regular, this.keyWindow, false,
            this.interacting, this.tint === null ? null : MetalGlassTintRule.tint(this.tint, this.dark, this.clear, this.keyWindow), smoothness);
    }
}
