import { eq } from './swift.js';

const f32 = Math.fround;

export class GlassProgramShader {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static body = new GlassProgramShader('body', 1);
    static overlay = new GlassProgramShader('overlay', 2);
    static controls = new GlassProgramShader('controls', 3);
    static pyramid8 = new GlassProgramShader('pyramid8', 4);
    static pyramid16 = new GlassProgramShader('pyramid16', 5);
    static sdf = new GlassProgramShader('sdf', 6);
    static opacity = new GlassProgramShader('opacity', 7);
    static flood = new GlassProgramShader('flood', 8);
    static allCases = Object.freeze([GlassProgramShader.body, GlassProgramShader.overlay, GlassProgramShader.controls, GlassProgramShader.pyramid8,
        GlassProgramShader.pyramid16, GlassProgramShader.sdf, GlassProgramShader.opacity, GlassProgramShader.flood]);
    static fromRaw(n) { return GlassProgramShader.allCases.find(c => c.rawValue === n) ?? null; }
    toString() { return this.name; }
}

const ENTRY_NAMES = [
    ['glassFrag', 'glass_frag'], ['tintFrag', 'tint_frag'], ['rimFrag', 'rim_frag'],
    ['vibrantFrag', 'vibrant_frag'], ['groupFrag', 'group_frag'], ['overFrag', 'over_frag'], ['clipFrag', 'clip_frag'],
    ['displaceFrag', 'displace_frag'], ['foregroundFrag', 'foreground_frag'],
    ['capture', 'lg_capture'], ['copyBase', 'lg_copy_base'], ['copyBlur', 'lg_copy_blur'], ['downsample', 'lg_downsample'],
    ['pathCS', 'path_cs'], ['blurCS', 'blur_cs'], ['gradientsCS', 'gradients_cs'], ['roundedCS', 'rounded_cs'], ['clearCS', 'clear_cs'],
    ['unionCS', 'union_cs'], ['borderCS', 'border_cs'],
    ['keepFrag', 'keep_frag'], ['mixFrag', 'mix_frag'],
    ['floodInitCS', 'flood_init_cs'], ['floodJumpCS', 'flood_jump_cs'], ['floodFieldCS', 'flood_field_cs'],
];

export class GlassProgramEntry {
    constructor(caseName, rawValue, name) { this.caseName = caseName; this.rawValue = rawValue; this.shaderName = name; Object.freeze(this); }
    get name() { return this.shaderName; }
    static fromRaw(n) { return GlassProgramEntry.allCases[n - 1] ?? null; }
    toString() { return this.caseName; }
}
GlassProgramEntry.allCases = Object.freeze(ENTRY_NAMES.map(([c, n], i) => (GlassProgramEntry[c] = new GlassProgramEntry(c, i + 1, n))));

export class GlassProgramFormat {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static rgba8Unorm = new GlassProgramFormat('rgba8Unorm', 0);
    static rgba16Float = new GlassProgramFormat('rgba16Float', 1);
    static r32Float = new GlassProgramFormat('r32Float', 2);
    static r8Unorm = new GlassProgramFormat('r8Unorm', 3);
    static allCases = Object.freeze([GlassProgramFormat.rgba8Unorm, GlassProgramFormat.rgba16Float, GlassProgramFormat.r32Float, GlassProgramFormat.r8Unorm]);
    static fromRaw(n) { return GlassProgramFormat.allCases[n] ?? null; }
    toString() { return this.name; }

    get bytesPerTexel() {
        switch (this) {
            case GlassProgramFormat.rgba8Unorm: case GlassProgramFormat.r32Float: return 4;
            case GlassProgramFormat.rgba16Float: return 8;
            case GlassProgramFormat.r8Unorm: return 1;
        }
        return 0;
    }
}

export class GlassProgramTexture {
    constructor(width, height, format, mips = 1) {
        this.width = width;
        this.height = height;
        this.format = format;
        this.mips = mips;
    }
    clone() { return new GlassProgramTexture(this.width, this.height, this.format, this.mips); }
    equals(o) { return o instanceof GlassProgramTexture && this.width === o.width && this.height === o.height && this.format === o.format && this.mips === o.mips; }
}

export class GlassProgramTarget {
    static frame = Object.freeze({ $: 'frame' });
    static texture(index, mip) { return { $: 'texture', _0: index, mip }; }
    static image = Object.freeze({ $: 'image' });
    static equals(a, b) { return a.$ === b.$ && a._0 === b._0 && a.mip === b.mip; }
}

export class GlassProgramBinding {
    static frame = Object.freeze({ $: 'frame' });
    static texture(index) { return { $: 'texture', _0: index }; }
    static textureMip(index, mip) { return { $: 'textureMip', _0: index, mip }; }
    static image(index) { return { $: 'image', _0: index }; }
    static linearSampler = Object.freeze({ $: 'linearSampler' });
    static uniform(values) { return { $: 'uniform', _0: values }; }
    static storage(values) { return { $: 'storage', _0: values }; }
    static target = Object.freeze({ $: 'target' });
    static equals(a, b) {
        if (a.$ !== b.$ || a.mip !== b.mip) return false;
        return Array.isArray(a._0) ? eq(a._0, b._0) : a._0 === b._0;
    }
}

export class GlassProgramBlend {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static replace = new GlassProgramBlend('replace', 0);
    static sourceOver = new GlassProgramBlend('sourceOver', 1);
    static allCases = Object.freeze([GlassProgramBlend.replace, GlassProgramBlend.sourceOver]);
    static fromRaw(n) { return GlassProgramBlend.allCases[n] ?? null; }
    toString() { return this.name; }
}

export class GlassProgramAction {
    static compute(x, y) { return { $: 'compute', x, y }; }
    static draw(blend, first, count, area) { return { $: 'draw', blend, first, count, area }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ === 'compute') return a.x === b.x && a.y === b.y;
        return a.blend === b.blend && a.first === b.first && a.count === b.count && eq(a.area, b.area);
    }
}

export class GlassProgramStep {
    constructor(shader, entry, target, action, bindings) {
        this.shader = shader;
        this.entry = entry;
        this.target = target;
        this.action = action;
        this.bindings = bindings;
    }
    clone() { return new GlassProgramStep(this.shader, this.entry, this.target, this.action, this.bindings.slice()); }
    equals(o) {
        return o instanceof GlassProgramStep && this.shader === o.shader && this.entry === o.entry && GlassProgramTarget.equals(this.target, o.target)
            && GlassProgramAction.equals(this.action, o.action) && this.bindings.length === o.bindings.length
            && this.bindings.every((b, i) => GlassProgramBinding.equals(b, o.bindings[i]));
    }
}

function sameBytes(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}

class Content {
    static pixels(bytes) { return { $: 'pixels', _0: bytes }; }
    static steps(textures, steps) { return { $: 'steps', textures, steps }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ === 'pixels') return sameBytes(a._0, b._0);
        return a.textures.length === b.textures.length && a.textures.every((t, i) => t.equals(b.textures[i]))
            && a.steps.length === b.steps.length && a.steps.every((s, i) => s.equals(b.steps[i]));
    }
}

export class GlassProgramImage {
    static Content = Content;

    constructor(id, texture, content) {
        this.id = id;
        this.texture = texture;
        this.content = content;
    }
    clone() { return new GlassProgramImage(this.id.clone(), this.texture.clone(), this.content); }
    equals(o) { return o instanceof GlassProgramImage && this.id.equals(o.id) && this.texture.equals(o.texture) && Content.equals(this.content, o.content); }
}

const floatView = new DataView(new ArrayBuffer(4));

export class GlassProgramWriter {
    constructor() { this.bytes = []; }

    word(v) {
        const w = v >>> 0;
        for (let shift = 0; shift < 32; shift += 8) this.bytes.push((w >>> shift) & 0xff);
    }

    int(v) { this.word(v >>> 0); }

    float(v) {
        floatView.setFloat32(0, v);
        this.word(floatView.getUint32(0));
    }

    texture(t) {
        this.int(t.width);
        this.int(t.height);
        this.word(t.format.rawValue);
        this.int(t.mips);
    }

    step(s, imageName = null) {
        if (s.action.$ === 'compute') this.int(0); else this.int(1);
        this.word(s.shader.rawValue);
        this.word(s.entry.rawValue);
        switch (s.target.$) {
            case 'frame': this.int(0); this.int(0); this.int(0); break;
            case 'texture': this.int(1); this.int(s.target._0); this.int(s.target.mip); break;
            case 'image': this.int(2); this.int(0); this.int(0); break;
        }
        const a = s.action;
        switch (a.$) {
            case 'compute':
                this.int(a.x);
                this.int(a.y);
                break;
            case 'draw':
                this.word(a.blend.rawValue);
                this.int(a.first);
                this.int(a.count);
                this.int(a.area == null ? 0 : 1);
                for (const v of a.area ?? [0, 0, 0, 0]) this.float(v);
                break;
        }
        this.int(s.bindings.length);
        for (const b of s.bindings) {
            switch (b.$) {
                case 'frame': this.int(0); break;
                case 'texture': this.int(1); this.int(b._0); break;
                case 'textureMip': this.int(2); this.int(b._0); this.int(b.mip); break;
                case 'image':
                    this.int(3);
                    if (imageName !== null) {
                        const id = imageName(b._0);
                        this.word(id.lo);
                        this.word(id.hi);
                    } else {
                        this.int(b._0);
                    }
                    break;
                case 'linearSampler': this.int(4); break;
                case 'uniform': this.int(5); this.int(b._0.length); for (const v of b._0) this.float(v); break;
                case 'storage': this.int(6); this.int(b._0.length); for (const v of b._0) this.float(v); break;
                case 'target': this.int(7); break;
            }
        }
    }
}

const MAX_SIDE = 16384;

export class GlassProgram {
    static magic = 0x4c474c31;
    static maxSide = MAX_SIDE;
    static maxTextures = 64;
    static maxImages = 64;
    static maxSteps = 256;
    static maxBytes = 64 << 20;

    constructor(bounds, textures, images, steps) {
        this.bounds = bounds;
        this.textures = textures;
        this.images = images;
        this.steps = steps;
    }

    clone() { return new GlassProgram(this.bounds.slice(), this.textures.map(t => t.clone()), this.images.map(i => i.clone()), this.steps.map(s => s.clone())); }
    equals(o) {
        return o instanceof GlassProgram && eq(this.bounds, o.bounds) && this.textures.length === o.textures.length && this.textures.every((t, i) => t.equals(o.textures[i]))
            && this.images.length === o.images.length && this.images.every((m, i) => m.equals(o.images[i]))
            && this.steps.length === o.steps.length && this.steps.every((s, i) => s.equals(o.steps[i]));
    }

    get isValid() {
        if (!(this.bounds.length === 4 && this.bounds.every(v => Number.isFinite(v) && Math.abs(v) <= f32(1e6)) && this.textures.length <= GlassProgram.maxTextures
            && this.images.length <= GlassProgram.maxImages && this.steps.length <= GlassProgram.maxSteps && this.textures.every(GlassProgram.usable))) return false;
        for (let i = 0; i < this.images.length; i++) {
            const image = this.images[i];
            if (!(GlassProgram.usable(image.texture) && image.texture.mips === 1)) return false;
            const c = image.content;
            switch (c.$) {
                case 'pixels':
                    if (!(c._0.length === image.texture.width * image.texture.height * image.texture.format.bytesPerTexel)) return false;
                    break;
                case 'steps':
                    if (!(c.textures.length <= GlassProgram.maxTextures && c.steps.length <= GlassProgram.maxSteps && c.textures.every(GlassProgram.usable)
                        && c.steps.every(s => this.valid(s, c.textures, i, true)))) return false;
                    break;
            }
        }
        return this.steps.every(s => this.valid(s, this.textures, this.images.length, false)) && this.byteCount <= GlassProgram.maxBytes;
    }

    static usable(t) {
        return t.width >= 1 && t.height >= 1 && t.width <= MAX_SIDE && t.height <= MAX_SIDE && t.mips >= 1 && t.mips <= 15
            && (Math.max(t.width, t.height) >> (t.mips - 1)) >= 1;
    }

    valid(s, textures, limit, inImage) {
        const level = (i, mip) => i >= 0 && i < textures.length && mip >= 0 && mip < textures[i].mips;
        switch (s.target.$) {
            case 'frame':
                if (!(!inImage && s.action.$ === 'draw' && s.action.area != null)) return false;
                break;
            case 'texture':
                if (!(level(s.target._0, s.target.mip) && textures[s.target._0].format !== GlassProgramFormat.r8Unorm)) return false;
                break;
            case 'image':
                if (!inImage) return false;
                break;
        }
        const a = s.action;
        switch (a.$) {
            case 'compute':
                if (!(a.x >= 1 && a.y >= 1 && a.x <= MAX_SIDE && a.y <= MAX_SIDE)) return false;
                break;
            case 'draw':
                if (!(a.first >= 0 && a.count >= 1 && a.first <= 1024 && a.count <= 1024)) return false;
                if (a.area != null) {
                    if (!(a.area.length === 4 && a.area.every(v => Number.isFinite(v) && v >= 0 && v <= MAX_SIDE))) return false;
                }
                break;
        }
        if (!(s.bindings.length <= 16)) return false;
        return s.bindings.every(b => {
            switch (b.$) {
                case 'frame': return !inImage;
                case 'texture': return b._0 >= 0 && b._0 < textures.length;
                case 'textureMip': return level(b._0, b.mip);
                case 'image': return b._0 >= 0 && b._0 < limit;
                case 'linearSampler': case 'target': return true;
                case 'uniform': case 'storage': return b._0.length !== 0 && b._0.length <= 1 << 16;
            }
            return false;
        });
    }

    get byteCount() {
        let n = 32 + this.textures.length * 16;
        for (const image of this.images) {
            n += 28;
            const c = image.content;
            switch (c.$) {
                case 'pixels': n += 4 + Math.trunc((c._0.length + 3) / 4) * 4; break;
                case 'steps': n += 8 + c.textures.length * 16 + c.steps.reduce((sum, s) => sum + GlassProgram.byteCount(s), 0); break;
            }
        }
        return n + this.steps.reduce((sum, s) => sum + GlassProgram.byteCount(s), 0);
    }

    static byteCount(s) {
        let n = 24;
        if (s.action.$ === 'compute') n += 8; else n += 32;
        n += 4;
        for (const b of s.bindings) {
            switch (b.$) {
                case 'frame': case 'linearSampler': case 'target': n += 4; break;
                case 'texture': case 'image': n += 8; break;
                case 'textureMip': n += 12; break;
                case 'uniform': case 'storage': n += 8 + b._0.length * 4; break;
            }
        }
        return n;
    }

    encoded() {
        if (!this.isValid) return null;
        const w = new GlassProgramWriter();
        w.word(GlassProgram.magic);
        for (const v of this.bounds) w.float(v);
        w.int(this.textures.length);
        w.int(this.images.length);
        w.int(this.steps.length);
        for (const t of this.textures) w.texture(t);
        for (const image of this.images) {
            w.word(image.id.lo);
            w.word(image.id.hi);
            w.texture(image.texture);
            const c = image.content;
            switch (c.$) {
                case 'pixels':
                    w.int(0);
                    w.int(c._0.length);
                    for (const b of c._0) w.bytes.push(b);
                    while (w.bytes.length % 4 !== 0) w.bytes.push(0);
                    break;
                case 'steps':
                    w.int(1);
                    w.int(c.textures.length);
                    for (const t of c.textures) w.texture(t);
                    w.int(c.steps.length);
                    for (const s of c.steps) w.step(s);
                    break;
            }
        }
        for (const s of this.steps) w.step(s);
        return w.bytes;
    }
}
