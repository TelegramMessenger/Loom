import { MetalGlassForegroundPacker, MetalGlassScene, MetalGlassRimPacker } from './MetalGlassModel.js';

const f32 = Math.fround;

function basePack(f, scale, width, height) {
    const P = MetalGlassForegroundPacker;
    return (P.pack$_$scale$width$height ?? P.pack).call(P, f, scale, width, height);
}

function pack$_$scale$width$height$aspect(f, scale, width, height, aspect) {
    const v = basePack(f, scale, width, height);
    if (aspect !== null && aspect !== undefined && aspect > 0) {
        v[0] = f32(scale / (aspect * height));
        v[3] = f32(scale * aspect / width);
    }
    return v;
}

function pack$_$scale$width$height$content(f, scale, width, height, rect) {
    const v = basePack(f, scale, width, height);
    v[18] = f32(rect.minX);
    v[19] = f32(rect.minY);
    v[20] = f32(rect.width);
    v[21] = f32(rect.height);
    return v;
}

function rimValues(opacity = 1) {
    if (!this.renderOptions.drawRim || this.rim === null || !(this.rim.opacity > 0)) return null;
    const rim = this.rim.clone();
    rim.opacity *= opacity;
    return MetalGlassRimPacker.pack(rim, undefined, this.renderOptions.targetGamma);
}

export function install() {
    Object.assign(MetalGlassForegroundPacker, { pack$_$scale$width$height$aspect, pack$_$scale$width$height$content });
    Object.assign(MetalGlassScene.prototype, { rimValues });
}
