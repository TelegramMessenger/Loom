import { ColorRef } from './Style.js';

export class LoomColorLookup {
    missing(token) {}

    resolve(ref) {
        switch (ref.$) {
            case 'token': {
                const token = ref._0;
                const color = this.named(token);
                if (color != null) return color;
                const shade = ColorRef.shadedToken(token);
                if (shade == null) {
                    this.missing(token);
                    return null;
                }
                const base = this.named(shade.base);
                return base == null ? null : this.shaded(base, shade.factor);
            }
            case 'rgba': return this.literal(ref._0);
            case 'themed': return this.resolve(this.isDark ? ref._1 : ref._0);
            case 'alpha': { const base = this.resolve(ref._0); return base == null ? null : this.faded(base, ref._1); }
            case 'fixed': { const base = this.resolve(ref._0); return base == null ? null : this.opaque(base, ref._1); }
            case 'shade': { const base = this.resolve(ref._0); return base == null ? null : this.shaded(base, ref._1); }
            case 'mix': {
                const from = this.resolve(ref._0), to = this.resolve(ref._1);
                if (from == null || to == null) return null;
                return this.mixed(from, to, ref._2);
            }
            case 'mixColors': {
                const from = this.resolve(ref._0), to = this.resolve(ref._1);
                if (from == null || to == null) return null;
                return this.blended(from, to, ref._2);
            }
            case 'mixHSB': {
                const from = this.resolve(ref._0), to = this.resolve(ref._1);
                if (from == null || to == null) return null;
                return this.blendedHSB(from, to, ref._2);
            }
            default: return null;
        }
    }

    static adopt(Type) {
        const proto = Type.prototype;
        if (typeof proto.missing !== 'function') proto.missing = LoomColorLookup.prototype.missing;
        if (typeof proto.resolve !== 'function') proto.resolve = LoomColorLookup.prototype.resolve;
        return Type;
    }
}
