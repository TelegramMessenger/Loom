import { Value, K } from './Value.js';
import { CGSize } from './geometry.js';
import { ColorRef } from './Style.js';
import { eq } from './swift.js';

export class LoomShadowPlan {
    constructor(color, radius, opacity, offset, usesPath) {
        this.color = color;
        this.radius = radius;
        this.opacity = opacity;
        this.offset = offset;
        this.usesPath = usesPath;
    }

    clone() { return new LoomShadowPlan(this.color, this.radius, this.opacity, this.offset.clone(), this.usesPath); }

    equals(o) {
        return o instanceof LoomShadowPlan && eq(this.color, o.color) && this.radius === o.radius && this.opacity === o.opacity
            && this.offset.equals(o.offset) && this.usesPath === o.usesPath;
    }

    static init$_$pathDataEmpty(shadowStyle, pathDataEmpty) {
        if (shadowStyle.k !== K.record) return null;
        const fields = shadowStyle.v;
        const radius = fields.get('radius')?.asCoordinate ?? 6;
        const color = ColorRef.init$_(fields.get('color') ?? Value.null);
        const opacity = Math.fround(fields.get('opacity')?.asCoordinate ?? 0.18);
        const offset = new CGSize(fields.get('x')?.asCoordinate ?? 0, fields.get('y')?.asCoordinate ?? radius / 3);
        const path = fields.get('path');
        const usesPath = pathDataEmpty() && !(path != null && path.equals(Value.bool(false)));
        return new LoomShadowPlan(color, radius, opacity, offset, usesPath);
    }

    static init$_(style) {
        const styled = LoomShadowPlan.init$_$pathDataEmpty(style.shadowStyle, () => style.pathData.length === 0);
        if (styled !== null) return styled;
        if (!(style.shadow > 0)) return null;
        return new LoomShadowPlan(ColorRef.rgba(0x000000ff), style.shadow, Math.fround(0.18), new CGSize(0, style.shadow / 3), true);
    }
}
