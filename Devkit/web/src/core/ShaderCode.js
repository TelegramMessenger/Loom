import { utf8, compareStrings } from './swift.js';
import { Value } from './Value.js';

const utf8Decoder = new TextDecoder('utf-8', { ignoreBOM: true });
function fromUTF8(bytes) { return utf8Decoder.decode(bytes); }

export class LoomShaderInfo {
    constructor(name, kind, argCount, colorArgs, source, line) {
        this.name = name;
        this.kind = kind;
        this.argCount = argCount;
        this.colorArgs = colorArgs;
        this.source = source;
        this.line = line;
        this.readsColorsByComputedIndex = false;
    }

    static init$name$kind$argCount$colorArgs$source$line(name, kind, argCount, colorArgs, source, line) {
        return new LoomShaderInfo(name, kind, argCount, colorArgs, source, line);
    }

    static init$name$value(name, value) {
        const r = value.asRecord;
        if (r === null) return null;
        const source = r.get('source')?.text ?? null;
        const kind = r.get('kind')?.text ?? null;
        if (source === null || kind === null) return null;
        return new LoomShaderInfo(name, kind, r.get('args')?.asInt ?? 0, (r.get('colors')?.asList ?? []).map(v => v.asInt ?? 0), source, r.get('line')?.asInt ?? 1);
    }

    get value() {
        return Value.record({ source: Value.string(this.source), kind: Value.string(this.kind), args: Value.int(this.argCount), colors: Value.list(this.colorArgs.map(c => Value.int(c))), line: Value.int(this.line) });
    }

    clone() {
        const c = new LoomShaderInfo(this.name, this.kind, this.argCount, this.colorArgs.slice(), this.source, this.line);
        c.readsColorsByComputedIndex = this.readsColorsByComputedIndex;
        return c;
    }

    equals(o) {
        return o instanceof LoomShaderInfo && this.name === o.name && this.kind === o.kind && this.argCount === o.argCount
            && this.colorArgs.length === o.colorArgs.length && this.colorArgs.every((c, k) => c === o.colorArgs[k]) && this.source === o.source && this.line === o.line
            && this.readsColorsByComputedIndex === o.readsColorsByComputedIndex;
    }
}

const bytesOf = s => Array.from(s, ch => ch.charCodeAt(0));
const loomPrefix = bytesOf('LOOM_');
const colorEffect = bytesOf('COLOR_EFFECT');
const distortionEffect = bytesOf('DISTORTION_EFFECT');
const layerEffect = bytesOf('LAYER_EFFECT');
const fillKind = bytesOf('FILL');
const instanceKind = bytesOf('INSTANCE');
const materialKind = bytesOf('MATERIAL');
const argsWord = bytesOf('args');
const loomArgWord = bytesOf('loom_arg');
const loomColorWord = bytesOf('loom_color');
const errorMarker = bytesOf(': error: ');
const INT_MAX_DIGITS = '9223372036854775807';

class ShaderScanner {
    constructor(source) {
        this.utf8 = utf8(source);
        this.startIndex = 0;
        this.endIndex = this.utf8.length;
    }

    isWhitespace(b) { return b === 32 || (b >= 9 && b <= 13); }
    isIdentStart(b) { return (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b === 95; }
    isIdentContinue(b) { return this.isIdentStart(b) || (b >= 48 && b <= 57); }

    skipWhitespace(index) {
        let i = index;
        while (i < this.endIndex && this.isWhitespace(this.utf8[i])) i += 1;
        return i;
    }

    match(literal, index) {
        let i = index;
        for (let j = 0; j < literal.length; j++) {
            if (!(i < this.endIndex && this.utf8[i] === literal[j])) return null;
            i += 1;
        }
        return i;
    }

    matchByte(byte, index) {
        if (!(index < this.endIndex && this.utf8[index] === byte)) return null;
        return index + 1;
    }

    scanDigits(index) {
        let i = index;
        let digits = '';
        while (i < this.endIndex) {
            const b = this.utf8[i];
            if (!(b >= 48 && b <= 57)) break;
            if (!(digits.length === 0 && b === 48)) digits += String.fromCharCode(b);
            i += 1;
        }
        if (!(i > index)) return null;
        const overflow = digits.length > 19 || (digits.length === 19 && digits > INT_MAX_DIGITS);
        return { value: overflow || digits.length === 0 ? 0 : Number(digits), next: i };
    }

    matchDeclaration(index, name) {
        const afterPrefix = this.match(loomPrefix, index);
        if (afterPrefix === null) return null;
        let kind;
        let i;
        let next;
        if ((next = this.match(colorEffect, afterPrefix)) !== null) { kind = 'color'; i = next; }
        else if ((next = this.match(distortionEffect, afterPrefix)) !== null) { kind = 'distortion'; i = next; }
        else if ((next = this.match(layerEffect, afterPrefix)) !== null) { kind = 'layer'; i = next; }
        else if ((next = this.match(fillKind, afterPrefix)) !== null) { kind = 'fill'; i = next; }
        else if ((next = this.match(instanceKind, afterPrefix)) !== null) { kind = 'instance'; i = next; }
        else if ((next = this.match(materialKind, afterPrefix)) !== null) { kind = 'material'; i = next; }
        else return null;
        const afterOpen = this.matchByte(40, this.skipWhitespace(i));
        if (afterOpen === null) return null;
        const identStart = this.skipWhitespace(afterOpen);
        if (!(identStart < this.endIndex && this.isIdentStart(this.utf8[identStart]))) return null;
        let identEnd = identStart + 1;
        while (identEnd < this.endIndex && this.isIdentContinue(this.utf8[identEnd])) identEnd += 1;
        if (this.matchByte(41, this.skipWhitespace(identEnd)) === null) return null;
        if (identEnd - identStart !== name.length) return null;
        for (let k = 0; k < name.length; k++) if (this.utf8[identStart + k] !== name[k]) return null;
        return kind;
    }

    matchComment(index) {
        const afterSlash = this.matchByte(47, index);
        if (afterSlash === null) return null;
        let i = this.matchByte(47, afterSlash);
        if (i !== null) {
            while (i < this.endIndex && this.utf8[i] !== 10) i += 1;
            return i;
        }
        i = this.matchByte(42, afterSlash);
        if (i === null) return null;
        while (i < this.endIndex) {
            const afterStar = this.matchByte(42, i);
            if (afterStar !== null) {
                const end = this.matchByte(47, afterStar);
                if (end !== null) return end;
            }
            i += 1;
        }
        return i;
    }

    matchArgsSubscript(index) {
        const parsed = this.parseArgsSubscript(index);
        return parsed === null ? null : (parsed.value ?? 7);
    }

    parseArgsSubscript(index) {
        const afterU = this.matchByte(117, index);
        if (afterU === null) return null;
        const afterDot = this.matchByte(46, this.skipWhitespace(afterU));
        if (afterDot === null) return null;
        const afterArgs = this.match(argsWord, this.skipWhitespace(afterDot));
        if (afterArgs === null) return null;
        const afterOpen = this.matchByte(91, this.skipWhitespace(afterArgs));
        if (afterOpen === null) return null;
        const start = this.skipWhitespace(afterOpen);
        const digits = this.scanDigits(start);
        if (digits !== null) {
            const afterClose = this.matchByte(93, this.skipWhitespace(digits.next));
            if (afterClose !== null) return { next: afterClose, value: digits.value };
        }
        if (!(start < this.endIndex && this.utf8[start] !== 93)) return null;
        let depth = 1;
        let i = start;
        while (i < this.endIndex) {
            const b = this.utf8[i];
            i += 1;
            if (b === 91) {
                depth += 1;
            } else if (b === 93) {
                depth -= 1;
                if (depth === 0) return { next: i, value: null };
            } else if (b === 59 || b === 123 || b === 125) {
                return null;
            }
        }
        return null;
    }

    matchLoomArg(index) {
        const afterName = this.match(loomArgWord, index);
        if (afterName === null) return null;
        const afterOpen = this.matchByte(40, this.skipWhitespace(afterName));
        if (afterOpen === null) return null;
        const afterU = this.matchByte(117, this.skipWhitespace(afterOpen));
        if (afterU === null) return null;
        const afterComma = this.matchByte(44, this.skipWhitespace(afterU));
        if (afterComma === null) return null;
        const start = this.skipWhitespace(afterComma);
        const digits = this.scanDigits(start);
        if (digits !== null) return digits.value;
        if (!(start < this.endIndex && this.utf8[start] !== 41 && this.utf8[start] !== 44)) return null;
        return 7;
    }

    matchLoomColor(index) {
        const afterName = this.match(loomColorWord, index);
        if (afterName === null) return null;
        const afterOpen = this.matchByte(40, this.skipWhitespace(afterName));
        if (afterOpen === null) return null;
        const parsed = this.parseArgsSubscript(this.skipWhitespace(afterOpen));
        if (parsed === null) return null;
        const afterClose = this.matchByte(41, this.skipWhitespace(parsed.next));
        if (afterClose === null) return null;
        return { index: parsed.value, next: afterClose };
    }

    matchError(index, file) {
        const afterFile = this.match(file, index);
        if (afterFile === null) return null;
        const afterColon1 = this.matchByte(58, afterFile);
        if (afterColon1 === null) return null;
        const line = this.scanDigits(afterColon1);
        if (line === null) return null;
        const afterColon2 = this.matchByte(58, line.next);
        if (afterColon2 === null) return null;
        const column = this.scanDigits(afterColon2);
        if (column === null) return null;
        const msgStart = this.match(errorMarker, column.next);
        if (msgStart === null) return null;
        let msgEnd = msgStart;
        while (msgEnd < this.endIndex && this.utf8[msgEnd] !== 10) msgEnd += 1;
        return { line: line.value, column: column.value, message: fromUTF8(this.utf8.subarray(msgStart, msgEnd)) };
    }
}

const curated = new Set(['identity', 'grayscale', 'tint', 'shimmer', 'wave', 'pixellate', 'mosaic', 'ripple', 'aurora', 'meshGradient', 'blob', 'glow', 'noise', 'gradient', 'atlas', 'quad']);
const instanced = new Set(['atlas', 'quad']);
const kinds = new Map([['COLOR_EFFECT', 'color'], ['DISTORTION_EFFECT', 'distortion'], ['LAYER_EFFECT', 'layer'], ['FILL', 'fill'], ['INSTANCE', 'instance'], ['MATERIAL', 'material']]);
const modifierKinds = new Map([['colorEffect', 'color'], ['distortionEffect', 'distortion'], ['layerEffect', 'layer']]);

export class LoomShaderCode {
    static get curated() { return curated; }
    static get instanced() { return instanced; }
    static get kinds() { return kinds; }
    static get modifierKinds() { return modifierKinds; }
    static maxUntrustedArgument = 64;
    static maxInstances = 512;
    static maxAppInstances = 16384;

    static analyze(name, source, line) {
        const scanner = new ShaderScanner(source);
        const nameUTF8 = utf8(name);
        let kind = null;
        let count = 0;
        const colors = new Set();
        let anyColor = false;
        let i = scanner.startIndex;
        while (i < scanner.endIndex) {
            switch (scanner.utf8[i]) {
                case 47: {
                    const end = scanner.matchComment(i);
                    if (end !== null) {
                        i = end;
                        continue;
                    }
                    break;
                }
                case 76: {
                    const matched = scanner.matchDeclaration(i, nameUTF8);
                    if (matched !== null) kind = matched;
                    break;
                }
                case 117: {
                    const index = scanner.matchArgsSubscript(i);
                    if (index !== null) count = Math.max(count, Math.min(index, 7) + 1);
                    break;
                }
                case 108: {
                    const index = scanner.matchLoomArg(i);
                    if (index !== null) {
                        count = Math.max(count, Math.min(index, 7) + 1);
                    } else {
                        const read = scanner.matchLoomColor(i);
                        if (read !== null) {
                            if (read.index !== null) colors.add(read.index); else anyColor = true;
                        }
                    }
                    break;
                }
                default:
                    break;
            }
            i += 1;
        }
        if (kind === null) return null;
        const info = new LoomShaderInfo(name, kind, Math.min(count, 8), [...colors].sort((a, b) => a - b), source, line);
        info.readsColorsByComputedIndex = anyColor;
        return info;
    }

    static shaders(meta) {
        const r = meta.get('shaders')?.asRecord ?? null;
        if (r === null) return [];
        const out = [];
        for (const name of [...r.keys].sort(compareStrings)) {
            const v = r.get(name);
            const info = v === null || v === undefined ? null : LoomShaderInfo.init$name$value(name, v);
            if (info !== null) out.push(info);
        }
        return out;
    }

    static program(shaders, file = 'screen.loom') {
        let out = LoomShaderCode.header + '\n';
        for (const s of shaders) out += `#line ${s.line} "${file}"\n` + s.source + '\n';
        return out;
    }

    static firstError(log, file = 'screen.loom') {
        const scanner = new ShaderScanner(log);
        const fileUTF8 = utf8(file);
        const firstFileByte = fileUTF8.length > 0 ? fileUTF8[0] : null;
        let i = scanner.startIndex;
        while (true) {
            if (firstFileByte !== null) {
                if (!(i < scanner.endIndex)) return null;
                if (scanner.utf8[i] !== firstFileByte) {
                    i += 1;
                    continue;
                }
            }
            const parsed = scanner.matchError(i, fileUTF8);
            if (parsed !== null) return parsed;
            if (!(i < scanner.endIndex)) return null;
            i += 1;
        }
    }

    static header = `#ifndef LOOM_SHADER_HEADER
#define LOOM_SHADER_HEADER

#include <metal_stdlib>
using namespace metal;

struct LoomUniforms {
    float2 size;
    float time;
    float scale;
    float4 args[8];
    float contentScale;
    float sourceScale;
    float2 targetSize;
};

struct LoomContent {
    texture2d<half> texture;
    float scale;

    half4 sample(float2 position) const {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
        return texture.sample(s, position * scale);
    }
};

struct LoomShaderInputs {
    texture2d<half> first;
    texture2d<half> second;
    sampler firstSampler;
    sampler secondSampler;

    texture2d<half> sourceTexture;
    float sourceScale;

    half4 sample0(float2 uv) const { return first.sample(firstSampler, uv); }
    half4 sample1(float2 uv) const { return second.sample(secondSampler, uv); }
    half4 sample0(float2 uv, float lod) const { return first.sample(firstSampler, uv, level(lod)); }
    half4 sample1(float2 uv, float lod) const { return second.sample(secondSampler, uv, level(lod)); }
    half4 source(float2 position) const {
        constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_zero);
        return sourceTexture.sample(s, position * sourceScale);
    }
};

struct LoomInstanceData {
    float2 center;
    float2 size;
    float scale;
    float rotation;
    float opacity;
    float cell;
    float4 cellRect;
    float4 args;
    float4 cellBox;
};

struct LoomInstanceVertex {
    float4 position [[position]];
    float2 uv;
    float2 cellUV;
    float opacity [[flat]];
    float cell [[flat]];
    float index [[flat]];
    float4 args [[flat]];
    float4 cellRect [[flat]];
    float4 cellBox [[flat]];
};

struct LoomInstance {
    float2 uv;
    float2 cellUV;
    float opacity;
    float cell;
    float index;
    float4 args;
    float4 cellRect;
    float4 cellBox;
};

struct LoomSceneVertex {
    float4 position [[position]];
    float3 world;
    float3 normal;
    float4 color;
    float4 lightPos;
    uint params [[flat]];
};

struct LoomSceneUniforms {
    float4 camera;
    float4 light;
    float2 viewport;
    float time;
    float scale;
    float4 args[8];
};

struct LoomSurface {
    float3 world;
    float3 normal;
    float4 color;
    float3 view;
    float2 screen;
};

#define LOOM_INPUTS LoomShaderInputs{loom_first, loom_second, loom_sampler0, loom_sampler1, loom_source, u.sourceScale}

static inline __attribute__((unused)) half4 loom_color(float4 c) {
    return half4(half3(c.rgb * c.a), half(c.a));
}

static inline __attribute__((unused)) float loom_arg(constant LoomUniforms &u, int i, float fallback) {
    return u.args[i].x != 0 ? u.args[i].x : fallback;
}

static inline __attribute__((unused)) float loom_arg(constant LoomSceneUniforms &u, int i, float fallback) {
    return u.args[i].x != 0 ? u.args[i].x : fallback;
}

#define LOOM_FRAGMENT(NAME) \\
fragment half4 NAME(float4 loom_frag [[position]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_texture [[texture(0)]], texture2d<half> loom_first [[texture(1)]], texture2d<half> loom_second [[texture(2)]], texture2d<half> loom_source [[texture(3)]], sampler loom_sampler0 [[sampler(0)]], sampler loom_sampler1 [[sampler(1)]])

#define LOOM_COLOR_EFFECT(NAME) \\
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    float2 p = loom_frag.xy / u.scale; \\
    return NAME##_body(p, c.sample(p), u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, half4 color, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_DISTORTION_EFFECT(NAME) \\
static float2 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    return c.sample(NAME##_body(loom_frag.xy / u.scale, u, LOOM_INPUTS)); \\
} \\
static float2 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_LAYER_EFFECT(NAME) \\
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    LoomContent c = { loom_texture, u.contentScale }; \\
    return NAME##_body(loom_frag.xy / u.scale, c, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, LoomContent layer, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_FILL(NAME) \\
static half4 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs); \\
LOOM_FRAGMENT(NAME) { \\
    return NAME##_body(loom_frag.xy / u.scale, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, constant LoomUniforms &u, LoomShaderInputs inputs)


#define LOOM_INSTANCE(NAME) \\
static half4 NAME##_body(float2 position, LoomInstance instance, constant LoomUniforms &u, LoomShaderInputs inputs); \\
fragment half4 NAME(LoomInstanceVertex loom_in [[stage_in]], constant LoomUniforms &u [[buffer(0)]], texture2d<half> loom_first [[texture(1)]], texture2d<half> loom_second [[texture(2)]], texture2d<half> loom_source [[texture(3)]], sampler loom_sampler0 [[sampler(0)]], sampler loom_sampler1 [[sampler(1)]]) { \\
    LoomInstance i = { loom_in.uv, loom_in.cellUV, loom_in.opacity, loom_in.cell, loom_in.index, loom_in.args, loom_in.cellRect, loom_in.cellBox }; \\
    return NAME##_body(loom_in.position.xy / u.scale, i, u, LOOM_INPUTS); \\
} \\
static half4 NAME##_body(float2 position, LoomInstance instance, constant LoomUniforms &u, LoomShaderInputs inputs)

#define LOOM_MATERIAL(NAME) \\
static half4 NAME##_body(LoomSurface surface, constant LoomSceneUniforms &u, LoomShaderInputs inputs); \\
fragment half4 NAME(LoomSceneVertex loom_in [[stage_in]], constant LoomSceneUniforms &u [[buffer(4)]], texture2d<half> loom_first [[texture(5)]], texture2d<half> loom_second [[texture(6)]], texture2d<half> loom_source [[texture(7)]], sampler loom_sampler0 [[sampler(4)]], sampler loom_sampler1 [[sampler(5)]]) { \\
    LoomSurface s = { loom_in.world, normalize(loom_in.normal), loom_in.color, normalize(u.camera.xyz - loom_in.world), loom_in.position.xy / u.viewport }; \\
    return NAME##_body(s, u, LoomShaderInputs{loom_first, loom_second, loom_sampler0, loom_sampler1, loom_source, 1.0}); \\
} \\
static half4 NAME##_body(LoomSurface surface, constant LoomSceneUniforms &u, LoomShaderInputs inputs)
#endif`;
}
