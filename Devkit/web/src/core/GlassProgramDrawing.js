import { GlassProgramBuilder, GlassProgramOutline, GlassProgramContent, GlassProgramShape, GlassProgramMember } from './GlassProgramBuilder.js';

class EncodeResult {
    static empty = Object.freeze({ $: 'empty' });
    static encoded(bytes) { return { $: 'encoded', _0: bytes }; }
    static noProgram = Object.freeze({ $: 'noProgram' });
    static invalid = Object.freeze({ $: 'invalid' });

    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ !== 'encoded') return true;
        return a._0.length === b._0.length && a._0.every((x, i) => x === b._0[i]);
    }
}

function toData(bytes) { return bytes instanceof Uint8Array ? bytes : Uint8Array.from(bytes); }

export class GlassProgramDrawing {
    static EncodeResult = EncodeResult;

    static encodeResult(frame, build) {
        const builder = new GlassProgramBuilder(frame);
        if (!build(builder)) return EncodeResult.noProgram;
        if (builder.steps.length === 0) return EncodeResult.empty;
        const program = builder.finish();
        const bytes = program === null ? null : program.encoded();
        if (bytes === null) return EncodeResult.invalid;
        return EncodeResult.encoded(bytes);
    }

    static encode(frame, build) {
        const r = GlassProgramDrawing.encodeResult(frame, build);
        switch (r.$) {
            case 'empty': return [];
            case 'encoded': return r._0;
            default: return null;
        }
    }

    static draw(frame, build, encode, missed) {
        const r = GlassProgramDrawing.encodeResult(frame, build);
        switch (r.$) {
            case 'empty': return true;
            case 'noProgram': return missed('the glass has no program');
            case 'invalid': return missed('the program is not valid');
            case 'encoded': return encode(toData(r._0)) || missed('the renderer refused the program');
        }
        return false;
    }

    static shape(path, rect, dark, group, smoothness, clamp, outline) {
        if (path !== null && path !== undefined) {
            const shape = outline(path, rect);
            if (shape === null) return null;
            return GlassProgramShape.path(shape, dark);
        }
        if (group.length === 0) return GlassProgramShape.analytic;
        const members = [];
        for (const member of group) {
            const element = member.rounded;
            if (element !== null && element !== undefined) {
                members.push(GlassProgramMember.rounded(element, member.rect.glassBox));
            } else {
                const shape = outline(member.path, member.rect);
                if (shape === null) return null;
                members.push(GlassProgramMember.path(shape));
            }
        }
        return GlassProgramShape.group(members, rect.glassBox, smoothness, clamp);
    }
}

function list(r) { return r.glassBox; }

function init$bgra$width$height$bytesPerRow$rect(bgra, width, height, bytesPerRow, rect) {
    if (!(width > 0 && height > 0 && width <= Math.trunc(bytesPerRow / 4))) return null;
    const row = width * 4;
    if (!(bgra.length >= row && height - 1 <= Math.trunc((bgra.length - row) / bytesPerRow))) return null;
    let bytes;
    if (bytesPerRow === row) {
        bytes = Array.from(bgra.subarray ? bgra.subarray(0, row * height) : bgra.slice(0, row * height));
    } else {
        bytes = [];
        for (let y = 0; y < height; y++) {
            const start = y * bytesPerRow;
            for (let i = start; i < start + row; i++) bytes.push(bgra[i]);
        }
    }
    for (let i = 0; i < bytes.length; i += 4) {
        const t = bytes[i];
        bytes[i] = bytes[i + 2];
        bytes[i + 2] = t;
    }
    return new GlassProgramContent(bytes, width, height, rect.glassBox);
}

export function install() {
    Object.assign(GlassProgramOutline, { list });
    Object.assign(GlassProgramContent, { init$bgra$width$height$bytesPerRow$rect });
}
