import { Value, K } from '../core/Value.js';
import { LoomRecord } from '../core/Record.js';
import { Node, NodeKind, Prop, PropKey, PropValue } from '../core/Document.js';
import { LoomTrust } from '../core/Library.js';
import { LoomGlyphScalars } from '../core/GlyphScalars.js';
import { LoomShaderCode } from '../core/ShaderCode.js';
import { ClosedRange, characters, characterCount, compareStrings } from '../core/swift.js';
import { characterIsWhitespace, characterKey } from '../game/PixelArt.js';
import { ExprAST } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

const sorted = set => [...set].sort(compareStrings);
const range = (a, b) => new ClosedRange(a, b);
function literalString(e) { return e.$ === 'literal' && e._0.k === K.string ? e._0.v : null; }
function isCase(e, name) { return e.$ === 'literal' && e._0.k === K.string && e._0.v === name; }
function droppingHash(s) {
    const chars = characters(s);
    return chars[0] === '#' ? chars.slice(1).join('') : s;
}

function setField(key, value, fields) {
    const i = fields.findIndex(f => f[0] === key);
    if (i >= 0) fields[i] = [key, value]; else fields.push([key, value]);
}

const codegen3D = {
    liveGlyphs(e, subject, loc) {
        if (e.$ !== 'record') return;
        for (const [key, value] of e._0) {
            if (!Codegen.liveGlyphLabels.has(key)) throw this.error(`${subject}(live:) is true, false or ["rate": 0.15, "motion": 1, "wind": 1]`, loc);
            if (value.$ === 'literal') {
                const d = value._0.asDouble;
                if (d !== null && !range(0, 20).contains(d)) throw this.error(`${subject}(live: ["${key}": …]) is 0…20 re-rolls a second`, loc);
            }
        }
    },

    particles3D(args, outerLoc) {
        const fields = [];
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            const label = a.label;
            if (!(a.value.$ === 'expr' && label != null && Codegen.particleLabels.has(label) && !fields.some(f => f[0] === label))) {
                throw this.error(`Particles3D takes ${sorted(Codegen.particleLabels).map(s => s + ':').join(', ')}`, loc);
            }
            const e = a.value._0;
            if (e.$ === 'literal') {
                const v = e._0;
                const d = v.asDouble;
                switch (label) {
                    case 'count': if (!(d !== null && range(0, 20000).contains(d))) throw this.error('Particles3D(count:) is 0…20000 (trust budgets cap the scene at 3000, 8000 or 20000)', loc); break;
                    case 'follow': { const f = v.asString; if (!(f !== null && ['camera', 'node'].includes(f))) throw this.error('Particles3D(follow:) is "camera" or "node"', loc); break; }
                    case 'glyphs': this.glyphString(v, 'Particles3D(glyphs:)', loc); break;
                    case 'stretch': if (!(d !== null && range(0, 1).contains(d))) throw this.error('Particles3D(stretch:) is 0…1 seconds of motion', loc); break;
                    case 'bounce': case 'rings': case 'farFade': if (!(d !== null && range(0, 1).contains(d))) throw this.error(`Particles3D(${label}:) is 0…1`, loc); break;
                    case 'wind': if (!(d !== null && range(0, 4).contains(d))) throw this.error('Particles3D(wind:) is 0…4 (share of the scene wind)', loc); break;
                    case 'drag': if (!(d !== null && range(0, 20).contains(d))) throw this.error('Particles3D(drag:) is 0…20', loc); break;
                    default: break;
                }
            }
            if (label === 'splash') this.splashGlyphs(e, loc);
            fields.push([label, e]);
        }
        return ExprAST.record(fields);
    },

    splashGlyphs(e, loc) {
        if (e.$ === 'literal' && e._0.asString !== null) {
            this.glyphString(e._0, 'Particles3D(splash:)', loc);
        } else if (e.$ === 'record') {
            for (const [key, value] of e._0) {
                if (key !== 'glyphs') continue;
                if (value.$ === 'literal') this.glyphString(value._0, 'Particles3D(splash: ["glyphs": …])', loc);
            }
        }
    },

    glyphString(v, subject, loc) {
        const s = v.asString;
        if (s === null) throw this.error(`${subject} is a string of up to ${LoomGlyphScalars.maxPerString} glyphs: ${LoomGlyphScalars.summary}`, loc);
        const problem = LoomGlyphScalars.rejection(s);
        if (problem !== null) throw this.error(`${subject} is up to ${LoomGlyphScalars.maxPerString} glyphs, ${LoomGlyphScalars.summary}: ${problem}`, loc);
    },

    emitter3D(args, outerLoc) {
        const fields = [];
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            const label = a.label;
            if (!(a.value.$ === 'expr' && label != null && Codegen.emitterLabels.has(label) && !fields.some(f => f[0] === label))) {
                throw this.error(`Emitter3D takes ${sorted(Codegen.emitterLabels).map(s => s + ':').join(', ')}`, loc);
            }
            let e = a.value._0;
            const choices = Codegen.emitterChoices.get(label);
            if (choices !== undefined) {
                if (e.$ === 'enumCase') e = ExprAST.literal(Value.string(e._0));
                if (e.$ === 'literal' && !choices.has(e._0.asString ?? '')) {
                    throw this.error(`Emitter3D(${label}:) is ${sorted(choices).map(c => '"' + c + '"').join(' or ')}`, loc);
                }
            }
            const r = Codegen.emitterRanges.get(label);
            if (r !== undefined && e.$ === 'literal') {
                const d = e._0.asDouble;
                if (!(d !== null && r.contains(d))) throw this.error(`Emitter3D(${label}:) is ${Math.trunc(r.lowerBound)}…${Math.trunc(r.upperBound)}`, loc);
            }
            if (label === 'direction' && e.$ === 'literal' && e._0.asString !== 'random') throw this.error('Emitter3D(direction:) is [x, y, z] or "random"', loc);
            if (label === 'fields' && e.$ === 'list') {
                const items = e._0;
                if (!(items.length <= 4)) throw this.error(`Emitter3D takes at most 4 fields, got ${items.length}`, loc);
                for (const item of items) {
                    if (item.$ !== 'record') continue;
                    for (const [key, value] of item._0) {
                        if (!Codegen.emitterFieldLabels.has(key)) throw this.error(`Emitter3D fields take ${sorted(Codegen.emitterFieldLabels).join(', ')}`, loc);
                        if (key === 'kind' && value.$ === 'literal' && !['radial', 'vortex'].includes(value._0.asString ?? '')) throw this.error('Emitter3D field kind is "radial" or "vortex"', loc);
                    }
                }
            }
            if (label.endsWith('Curve') && e.$ === 'list' && e._0.length > 16) throw this.error(`Emitter3D(${label}:) takes at most 16 [time, value] keys, got ${e._0.length}`, loc);
            fields.push([label, e]);
        }
        if (!fields.some(f => f[0] === 'image')) throw this.error('Emitter3D needs image: the name of a picture', outerLoc);
        return ExprAST.record(fields);
    },

    glossMaterial3D(fields, loc) {
        for (const [label, value] of fields) {
            if (!Codegen.glossLabels.has(label)) {
                throw this.error(`.gloss takes a color, then ${sorted([...Codegen.glossLabels].filter(x => x !== 'case' && x !== '_0')).map(s => s + ':').join(', ')}`, loc);
            }
            if ((label === 'texture' || label === 'emissive') && value.$ === 'record') {
                const map = value._0;
                for (const [key] of map) {
                    if (!Codegen.glossMapLabels.has(key)) throw this.error(`.gloss(${label}:) is a picture name or a record of ${sorted(Codegen.glossMapLabels).join(', ')}`, loc);
                }
                const slide = map.find(f => f[0] === 'slide')?.[1];
                if (slide !== undefined && slide.$ === 'record') {
                    const bad = slide._0.find(f => !Codegen.glossSlideLabels.has(f[0]));
                    if (bad !== undefined) throw this.error(`${bad[0]}: a slide in .gloss(${label}:) takes ${sorted(Codegen.glossSlideLabels).join(', ')}`, loc);
                }
                this.noteTextureSources(ExprAST.list([value]));
            }
            if (['metalness', 'roughness', 'clearcoat', 'coatRoughness'].includes(label) && value.$ === 'literal') {
                const d = value._0.asDouble;
                if (!(d !== null && range(0, 1).contains(d))) throw this.error(`.gloss(${label}:) is 0…1`, loc);
            }
        }
    },

    materialColors3D(m) {
        const shape = '.materialColors takes one record of glTF material names (or "prefix.*" and "*") to a colour or ["color": c, "texture": false, "tint": true]';
        if (!(m.args.length === 1 && m.args[0].label == null && m.args[0].value.$ === 'expr' && m.views == null)) throw this.error(shape, m.loc);
        const e = m.args[0].value._0;
        switch (e.$) {
            case 'record': {
                const entries = e._0;
                if (!(entries.length <= Codegen.maxMaterialColors)) {
                    throw this.error(`.materialColors takes at most ${Codegen.maxMaterialColors} materials, got ${entries.length}`, m.loc);
                }
                for (const [name, value] of entries) {
                    if (!(name.length !== 0 && characterCount(name) <= 200)) throw this.error('.materialColors material names are 1…200 characters', m.loc);
                    if (value.$ === 'literal') {
                        const v = value._0;
                        if (!(Codegen.hexColor(v) !== null || Codegen.hexColor8(v))) throw this.error(`.materialColors for "${name}" is a colour "#rrggbb"`, m.loc);
                    } else if (value.$ === 'record') {
                        const fields = value._0;
                        for (const [key, field] of fields) {
                            if (!Codegen.materialColorLabels.has(key)) throw this.error(`.materialColors for "${name}" takes ${sorted(Codegen.materialColorLabels).join(', ')}`, m.loc);
                            if (key === 'color' && field.$ === 'literal' && Codegen.hexColor(field._0) === null && !Codegen.hexColor8(field._0)) {
                                throw this.error(`.materialColors for "${name}" is a colour "#rrggbb"`, m.loc);
                            }
                        }
                        if (!fields.some(f => f[0] === 'color')) throw this.error(`.materialColors for "${name}" needs color:`, m.loc);
                    }
                }
                break;
            }
            case 'literal':
                if (e._0.k === K.null) break;
                throw this.error(shape, m.loc);
            default:
                break;
        }
        return e;
    },

    shaderMaterial3D(fields, loc) {
        if (this.trust !== LoomTrust.app) throw this.error(`.shader materials run custom Metal and need app trust; this document is ${this.trust.name}`, loc);
        let name = null;
        let positional = [];
        for (const [label, value] of fields) {
            switch (label) {
                case 'case': break;
                case '_0': case 'name': name = value; break;
                case 'args':
                    if (value.$ !== 'list') throw this.error('.shader(args:) takes a list', loc);
                    if (!(value._0.length <= 8)) throw this.error('.shader takes at most 8 arguments', loc);
                    positional = value._0;
                    break;
                case 'textures':
                    if (value.$ === 'list' && value._0.length > 2) throw this.error('.shader takes at most two textures', loc);
                    this.noteTextureSources(value);
                    break;
                default: throw this.error('.shader takes a shader name, then args: and textures:', loc);
            }
        }
        if (name === null) throw this.error('.shader needs a LOOM_MATERIAL shader name', loc);
        const n = literalString(name);
        if (n === null) return;
        const shader = this.file.shaders.find(s => s.name === n);
        if (shader === undefined) return;
        const info = LoomShaderCode.analyze(n, shader.source, shader.loc.line);
        if (info == null) return;
        if (info.kind !== 'material') throw this.error(`.shader materials need a LOOM_MATERIAL shader; ${n} is a ${info.kind} shader`, loc);
        this.checkShaderArguments(n, positional, info, true, loc);
    },

    material3D(expr, loc) {
        if (expr.$ === 'record') {
            const kind = expr._0.find(f => f[0] === 'case');
            if (kind !== undefined && isCase(kind[1], 'shader')) {
                this.shaderMaterial3D(expr._0, loc);
                return expr;
            }
            if (kind !== undefined && isCase(kind[1], 'gloss')) {
                this.glossMaterial3D(expr._0, loc);
                return expr;
            }
        }
        if (expr.$ !== 'record') return expr;
        const fields = expr._0;
        const kind = fields.find(f => f[0] === 'case');
        const name = kind === undefined ? null : literalString(kind[1]);
        if (!(name === 'glyphs' || name === 'water')) return expr;
        const out = [];
        for (const [label, original] of fields) {
            if (label === 'case') { out.push([label, original]); continue; }
            if (!(name === 'water' ? Codegen.waterMaterialLabels : Codegen.glyphMaterialLabels).has(label)) {
                throw this.error(name === 'water' ? '.water takes a color, then alphabet:, scale:, ink: and ripples: [ids]' : '.glyphs takes a color, then alphabet:, scale:, fill:, ink: and grain:', loc);
            }
            let value = original;
            if ((label === 'alphabet' || label === 'weight') && value.$ === 'enumCase') value = ExprAST.literal(Value.string(value._0));
            if (label === 'live') this.liveGlyphs(value, '.glyphs', loc);
            if (label === 'alphabets' && value.$ === 'record') {
                const entries = value._0;
                if (!(entries.length <= 32)) {
                    throw this.error(`.glyphs(alphabets:) takes at most 32 materials, got ${entries.length}: ${entries.map(x => x[0]).join(', ')}`, loc);
                }
                for (const [material, entry] of entries) {
                    const a = entry.$ === 'literal' ? entry._0.asString : null;
                    if (a !== null) {
                        if (!(Codegen.glyphAlphabets.has(a) || Codegen.printableGlyphs(a))) {
                            throw this.error(`.glyphs(alphabets:) for "${material}" is an alphabet name or up to ${LoomGlyphScalars.maxPerString} glyphs, ${LoomGlyphScalars.summary}: ${LoomGlyphScalars.rejection(a) ?? ''}`, loc);
                        }
                    } else if (entry.$ === 'record') {
                        for (const [key, field] of entry._0) {
                            if (!Codegen.glyphVariantLabels.has(key)) {
                                throw this.error(`.glyphs(alphabets:) for "${material}" takes ${sorted(Codegen.glyphVariantLabels).join(', ')}`, loc);
                            }
                            if (key === 'alphabet' && field.$ === 'literal') {
                                const fa = field._0.asString;
                                if (fa !== null && !Codegen.glyphAlphabets.has(fa)) this.glyphString(field._0, `.glyphs(alphabets:) for "${material}"`, loc);
                            }
                        }
                    }
                }
            }
            if (value.$ === 'literal') {
                const v = value._0;
                const d = v.asDouble;
                switch (label) {
                    case 'alphabet': {
                        const a = v.asString;
                        if (!(a !== null && (Codegen.glyphAlphabets.has(a) || Codegen.printableGlyphs(a)))) {
                            const why = (a === null ? null : LoomGlyphScalars.rejection(a)) ?? 'a string';
                            throw this.error(`.${name}(alphabet:) is ${sorted(Codegen.glyphAlphabets).map(s => '"' + s + '"').join(', ')} or up to ${LoomGlyphScalars.maxPerString} glyphs, ${LoomGlyphScalars.summary} (spaces leave cells blank): ${why}`, loc);
                        }
                        break;
                    }
                    case 'scale': if (!(d !== null && range(0.05, 20).contains(d))) throw this.error(`.${name}(scale:) is 0.05…20`, loc); break;
                    case 'fill': if (!(d !== null && range(0, 1).contains(d))) throw this.error('.glyphs(fill:) is 0…1', loc); break;
                    case 'grain': if (!(d !== null && range(0, 1).contains(d))) throw this.error('.glyphs(grain:) is 0…1', loc); break;
                    case 'ink': if (!(d !== null && range(0.5, 4).contains(d))) throw this.error(`.${name}(ink:) is 0.5…4`, loc); break;
                    case 'inkFloor': case 'cutout': if (!(d !== null && range(0, 1).contains(d))) throw this.error(`.${name}(${label}:) is 0…1`, loc); break;
                    case 'weight': { const w = v.asString; if (!(w !== null && Codegen.glyphWeights.has(w))) throw this.error(`.${name}(weight:) is "regular", "bold" or "heavy"`, loc); break; }
                    default: break;
                }
            }
            out.push([label, value]);
        }
        return ExprAST.record(out);
    },

    glyphGrass(args, outerLoc) {
        const fields = [];
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            const label = a.label;
            if (!(a.value.$ === 'expr' && label != null && Codegen.glyphGrassLabels.has(label) && !fields.some(f => f[0] === label))) {
                throw this.error(`GlyphGrass takes ${sorted(Codegen.glyphGrassLabels).map(s => s + ':').join(', ')}`, loc);
            }
            const e = a.value._0;
            if (e.$ === 'literal') {
                const v = e._0;
                const d = v.asDouble;
                switch (label) {
                    case 'density': if (!(d !== null && range(0, 400).contains(d))) throw this.error('GlyphGrass(density:) is 0…400 cards per square unit', loc); break;
                    case 'height': if (!(d !== null && range(0.02, 10).contains(d))) throw this.error('GlyphGrass(height:) is 0.02…10', loc); break;
                    case 'sway': if (!(d !== null && range(0, 4).contains(d))) throw this.error('GlyphGrass(sway:) is 0…4', loc); break;
                    case 'patches': if (!(d !== null && range(0, 0.95).contains(d))) throw this.error('GlyphGrass(patches:) is 0…0.95', loc); break;
                    case 'glyphs': this.glyphString(v, 'GlyphGrass(glyphs:)', loc); break;
                    case 'weight': { const w = v.asString; if (!(w !== null && Codegen.glyphWeights.has(w))) throw this.error('GlyphGrass(weight:) is "regular", "bold" or "heavy"', loc); break; }
                    default: break;
                }
            }
            if (label === 'live') this.liveGlyphs(e, 'GlyphGrass', loc);
            fields.push([label, e]);
        }
        return ExprAST.record(fields);
    },

    scene3DProps(args, scope, outerLoc) {
        const fields = [];
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            const label = a.label;
            if (!(a.value.$ === 'expr' && label != null)) throw this.error(`Scene3D(camera:) takes labelled values (${sorted(Codegen.scene3DLabels).join(', ')})`, loc);
            const e = a.value._0;
            if (!Codegen.scene3DLabels.has(label)) throw this.error(`unknown Scene3D argument ${label} (${sorted(Codegen.scene3DLabels).join(', ')})`, loc);
            if (label === 'camera' && e.$ === 'record') {
                const c = e._0.find(f => f[0] === 'case');
                const kind = c === undefined ? null : literalString(c[1]);
                if (kind !== null && !['perspective', 'ortho', 'follow'].includes(kind)) {
                    throw this.error('camera is .perspective(fov:), .ortho(size:) or .follow("id", offset:, smoothing:)', loc);
                }
            }
            if (label === 'camera' && e.$ === 'record' && e._0.some(f => f[0] === 'case' && isCase(f[1], 'follow'))) {
                for (const [k] of e._0) {
                    if (!Codegen.follow3DLabels.has(k)) {
                        throw this.error(`unknown follow camera argument ${k} (${sorted([...Codegen.follow3DLabels].filter(s => !s.startsWith('_') && s !== 'case')).join(', ')})`, loc);
                    }
                }
            }
            if (label === 'camera' && e.$ === 'enumCase' && !['perspective', 'ortho'].includes(e._0)) {
                throw this.error('camera is .perspective(fov:), .ortho(size:) or .follow("id", offset:, smoothing:)', loc);
            }
            if (label === 'camera') this.reportUnknownCameraOptions(e, loc, scope);
            if (label === 'fields') this.validateFields(e, loc);
            if (label === 'tiltShift') this.validateTiltShift(e, loc);
            fields.push([label, e]);
        }
        return new Prop(PropKey.scene3d, this.propValue(ExprAST.record(fields), scope));
    },

    validateTiltShift(e, loc) {
        const shape = 'tiltShift is [focus, band, blur]: the focus line as a share of the height from the top (0…1), the half-height of the sharp band (0…0.5) and the blur radius at the top and bottom edges in points (0…24)';
        switch (e.$) {
            case 'list': {
                const items = e._0;
                if (items.length !== 3) throw this.error(shape, loc);
                const ranges = [range(0.0, 1.0), range(0.0, 0.5), range(0.0, 24.0)];
                for (let i = 0; i < 3; i++) {
                    const item = items[i];
                    if (item.$ === 'literal') {
                        const d = item._0.asDouble;
                        if (!(d !== null && ranges[i].contains(d))) throw this.error(shape, loc);
                    }
                }
                return;
            }
            case 'literal':
                if (e._0.k === K.null) return;
                throw this.error(shape, loc);
            default:
                return;
        }
    },

    ascii3D(m) {
        const fields = [];
        for (let i = 0; i < m.args.length; i++) {
            const a = m.args[i];
            if (a.value.$ !== 'expr') throw this.error('.ascii takes values', m.loc);
            const e = a.value._0;
            const label = a.label;
            if (label == null) {
                if (i !== 0) throw this.error(`.ascii takes an optional on/off value first, then labelled options (${sorted(Codegen.ascii3DLabels).join(', ')})`, m.loc);
                fields.push(['enabled', e]);
                continue;
            }
            if (!(Codegen.ascii3DLabels.has(label) && !fields.some(f => f[0] === label))) {
                throw this.error(`unknown .ascii argument ${label} (${sorted(Codegen.ascii3DLabels).join(', ')})`, m.loc);
            }
            const text = literalString(e);
            if (label === 'cell' && e.$ === 'list') {
                const items = e._0;
                if (items.length !== 2) throw this.error('.ascii(cell:) is [width, height] in points', m.loc);
                const ranges = [range(4.0, 32.0), range(6.0, 48.0)];
                for (let k = 0; k < 2; k++) {
                    const item = items[k];
                    if (item.$ === 'literal') {
                        const n = item._0.asDouble;
                        if (n !== null && !ranges[k].contains(n)) throw this.error('.ascii(cell:) sides are 4…32 wide and 6…48 tall points', m.loc);
                    }
                }
            } else if ((label === 'ramp' || label === 'water' || label === 'grass') && text !== null) {
                const limit = label === 'ramp' ? 24 : 8;
                if (!(text.length !== 0 && characterCount(text) <= limit)) throw this.error(`.ascii(${label}:) is 1…${limit} glyphs from darkest to brightest`, m.loc);
            } else if (label === 'edgeGlyphs' && text !== null) {
                if (characterCount(text) !== 4) throw this.error('.ascii(edgeGlyphs:) is 4 glyphs: vertical, rising, horizontal, falling ("|/-\\\\")', m.loc);
            } else if (label === 'palette' && e.$ === 'list') {
                if (!(e._0.length <= 16)) throw this.error('.ascii(palette:) takes at most 16 colours', m.loc);
            } else if (label === 'fog' && e.$ === 'list') {
                if (e._0.length !== 2) throw this.error('.ascii(fog:) is [near, far] in world units', m.loc);
            } else if (label === 'aerialRange' && e.$ === 'list') {
                if (e._0.length !== 2) throw this.error('.ascii(aerialRange:) is [near, far] in world units', m.loc);
            }
            fields.push([label, e]);
        }
        return ExprAST.record(fields);
    },

    validatedEnumCase(expr, allowed, subject, loc) {
        if (!(expr.$ === 'enumCase' && allowed.has(expr._0))) {
            throw this.error(`${subject} is one of ${sorted(allowed).map(s => '.' + s).join(', ')}`, loc);
        }
        return expr._0;
    },

    parse3DModifierFields(m, name, allowed, positional, rejectDuplicates = false, transform = (_, expr) => expr) {
        const fields = [];
        for (let i = 0; i < m.args.length; i++) {
            const a = m.args[i];
            if (a.value.$ !== 'expr') throw this.error(`${name} takes values, not actions`, a.loc ?? m.loc);
            const e = a.value._0;
            const label = a.label ?? (i < positional.length ? positional[i] : '');
            if (!(allowed.has(label) && (!rejectDuplicates || !fields.some(f => f[0] === label)))) {
                throw this.error(`unknown ${name} argument ${label.length === 0 ? `#${i + 1}` : label} (${sorted(allowed).join(', ')})`, a.loc ?? m.loc);
            }
            fields.push([label, transform(label, e)]);
        }
        return fields;
    },

    node3D(name, args, children, trailing, modifiers, scope, loc) {
        const nodeLoc = loc;
        const fields = [];
        switch (name) {
            case 'Mesh': {
                setField('kind', ExprAST.literal(Value.string('mesh')), fields);
                for (let i = 0; i < args.length; i++) {
                    const a = args[i];
                    const loc = a.loc ?? nodeLoc;
                    if (a.value.$ !== 'expr') throw this.error('Mesh takes values', loc);
                    const e = a.value._0;
                    if (a.label == null && i === 0) {
                        const shape = this.validatedEnumCase(e, Codegen.meshShapes, 'Mesh shape', loc);
                        setField('shape', ExprAST.literal(Value.string(shape)), fields);
                    } else if (a.label != null && ['size', 'color', 'material'].includes(a.label)) {
                        setField(a.label, a.label === 'material' ? this.material3D(e, loc) : e, fields);
                    } else {
                        throw this.error('Mesh takes a shape, then size:, color: and material:', loc);
                    }
                }
                if (!fields.some(f => f[0] === 'shape')) setField('shape', ExprAST.literal(Value.string('box')), fields);
                break;
            }
            case 'Light': {
                setField('kind', ExprAST.literal(Value.string('light')), fields);
                for (let i = 0; i < args.length; i++) {
                    const a = args[i];
                    const loc = a.loc ?? nodeLoc;
                    if (a.value.$ !== 'expr') throw this.error('Light takes values', loc);
                    const e = a.value._0;
                    if (a.label == null && i === 0) {
                        const kind = this.validatedEnumCase(e, Codegen.lightKinds, 'Light', loc);
                        setField('light', ExprAST.literal(Value.string(kind)), fields);
                    } else if (a.label != null && Codegen.lightLabels.has(a.label)) {
                        setField(a.label, e, fields);
                    } else {
                        throw this.error(`Light takes a kind, then ${sorted(Codegen.lightLabels).map(s => s + ':').join(', ')}`, loc);
                    }
                }
                if (!fields.some(f => f[0] === 'light')) setField('light', ExprAST.literal(Value.string('directional')), fields);
                break;
            }
            case 'Terrain':
                setField('kind', ExprAST.literal(Value.string('terrain')), fields);
                setField('terrain', this.terrainArguments(args, scope, loc), fields);
                break;
            case 'Voxels': {
                setField('kind', ExprAST.literal(Value.string('voxels')), fields);
                if (args.length === 1 && args[0].label == null && args[0].value.$ === 'expr') {
                    const model = literalString(args[0].value._0);
                    if (model === null) throw this.error('Voxels("name") names a top-level voxels declaration', loc);
                    setField('model', ExprAST.literal(this.namedVoxelModel(model, loc)), fields);
                } else {
                    setField('model', ExprAST.literal(this.voxelModel(args, scope, loc)), fields);
                }
                break;
            }
            case 'Model': {
                setField('kind', ExprAST.literal(Value.string('model')), fields);
                let hasAsset = false;
                for (let i = 0; i < args.length; i++) {
                    const a = args[i];
                    const loc = a.loc ?? nodeLoc;
                    if (a.value.$ !== 'expr') throw this.error('Model takes values', loc);
                    const e = a.value._0;
                    if ((a.label == null && i === 0) || a.label === 'asset') {
                        setField('asset', e, fields);
                        hasAsset = true;
                    } else if (a.label != null && ['color', 'material'].includes(a.label)) {
                        setField(a.label, a.label === 'material' ? this.material3D(e, loc) : e, fields);
                    } else {
                        throw this.error('Model takes an asset name, then optional color: and material:', loc);
                    }
                }
                if (!hasAsset) throw this.error('Model("asset.usdz") needs an asset name', loc);
                break;
            }
            case 'Particles3D':
                setField('kind', ExprAST.literal(Value.string('particles')), fields);
                setField('particles', this.particles3D(args, loc), fields);
                break;
            case 'Emitter3D':
                setField('kind', ExprAST.literal(Value.string('emitter')), fields);
                setField('emitter', this.emitter3D(args, loc), fields);
                break;
            case 'GlyphGrass':
                setField('kind', ExprAST.literal(Value.string('grass')), fields);
                setField('grass', this.glyphGrass(args, loc), fields);
                break;
            case 'NavGrid':
                return this.navGridNode(args, children, trailing, modifiers, scope, loc);
            case 'Group':
                setField('kind', ExprAST.literal(Value.string('group')), fields);
                if (args.length !== 0) throw this.error('Group takes no arguments inside Scene3D', loc);
                break;
            case 'Panel3D': {
                setField('kind', ExprAST.literal(Value.string('panel')), fields);
                const panel = [['mode', ExprAST.literal(Value.string('layers'))]];
                for (let i = 0; i < args.length; i++) {
                    const a = args[i];
                    const loc = a.loc ?? nodeLoc;
                    if (a.value.$ !== 'expr') throw this.error('Panel3D takes values', loc);
                    const e = a.value._0;
                    if (a.label == null && i === 0) {
                        if (!(e.$ === 'enumCase' && Codegen.panelModes.has(e._0))) throw this.error('Panel3D mode is .layers or .texture', loc);
                        panel[0] = [panel[0][0], ExprAST.literal(Value.string(e._0))];
                    } else if (a.label === 'width') {
                        panel.push(['width', e]);
                    } else if (a.label === 'depth') {
                        if (!(e.$ === 'enumCase' && Codegen.panelDepths.has(e._0))) throw this.error('Panel3D depth: is .auto, .front or .back', loc);
                        panel.push(['depth', ExprAST.literal(Value.string(e._0))]);
                    } else if (a.label === 'bevel') {
                        panel.push(['bevel', e]);
                    } else if (a.label === 'shade') {
                        panel.push(['shade', e]);
                    } else {
                        throw this.error('Panel3D takes a mode (.layers or .texture), then width:, depth:, bevel: and shade:', loc);
                    }
                }
                if (children == null) throw this.error('Panel3D { … } needs its views', loc);
                this.panel3D = true;
                return this.panel3DNode(fields, panel, children, trailing, modifiers, scope, loc);
            }
            default:
                if (!this.in3D) return null;
                throw this.error(`only Mesh, Light, Voxels, Terrain, Model, GlyphGrass, NavGrid, Particles3D, Emitter3D, Group, Panel3D, for, if and components go inside Scene3D(camera:); ${name} is not a 3D node`, loc);
        }
        if (!(name === 'Group' || name === 'Model' || children == null)) throw this.error(`${name} takes no children`, loc);
        const [rest, all] = this.node3DModifiers(modifiers, fields, null, name === 'Terrain');
        if (name !== 'Model' && all.some(f => f[0] === 'materialColors')) throw this.error(`.materialColors colours the glTF materials of a Model, not a ${name}`, loc);
        const props = [new Prop(PropKey.node3d, this.propValue(ExprAST.record(all), scope))];
        let childIdx = [];
        if (children != null) {
            const was = this.in3D;
            this.in3D = true;
            try {
                childIdx = this.views(children, scope);
            } finally {
                this.in3D = was;
            }
        }
        for (const m of rest) this.modifier(m, props, scope);
        if (trailing != null) props.push(new Prop(PropKey.onTap, PropValue.action(this.action(trailing, scope))));
        return [this.add(new Node((name === 'Group' || name === 'Model') ? NodeKind.zstack : NodeKind.rect, Codegen.dedupe(props), childIdx))];
    },

    node3DModifiers(modifiers, input, only = null, terrain = false) {
        const fields = input.slice();
        const rest = [];
        const joints = [];
        const mixes = [];
        const springs = [];
        for (const m of modifiers) {
            if (only === null) {
                const rig = this.rig3D(m);
                if (rig !== null) {
                    if (m.name === 'springBones') {
                        springs.push(rig);
                        if (!(springs.length <= Codegen.maxSpringChains3D)) {
                            throw this.error(`at most ${Codegen.maxSpringChains3D} .springBones chains per model, got ${modifiers.filter(x => x.name === 'springBones').length}`, m.loc);
                        }
                        setField('springs', ExprAST.list(springs.slice()), fields);
                    } else {
                        setField(m.name, rig, fields);
                    }
                    continue;
                }
            }
            if (m.name === 'materialColors' && only === null) {
                setField('materialColors', this.materialColors3D(m), fields);
                continue;
            }
            if (m.name === 'meshes' && only === null) {
                const record = [];
                for (const a of m.args) {
                    const label = a.label;
                    if (!(a.value.$ === 'expr' && label != null && ['hide', 'show'].includes(label) && !record.some(f => f[0] === label))) {
                        throw this.error('.meshes takes hide: and show: lists of glTF mesh node names or "prefix.*"', m.loc);
                    }
                    record.push([label, a.value._0]);
                }
                setField('meshes', ExprAST.record(record), fields);
                continue;
            }
            if (m.name === 'sway' && only === null) {
                const record = [];
                for (const a of m.args) {
                    const label = a.label;
                    if (!(a.value.$ === 'expr' && label != null && Codegen.sway3DLabels.has(label) && !record.some(f => f[0] === label))) {
                        throw this.error(`.sway takes ${sorted(Codegen.sway3DLabels).map(s => s + ':').join(', ')}`, m.loc);
                    }
                    const e = a.value._0;
                    if (e.$ === 'literal') {
                        const d = e._0.asDouble;
                        if (d !== null) {
                            if (label === 'radius' && !range(0.05, 20).contains(d)) throw this.error('.sway(radius:) is 0.05…20', m.loc);
                            if (label === 'stiffness' && !range(0.5, 40).contains(d)) throw this.error('.sway(stiffness:) is 0.5…40', m.loc);
                            if (label === 'damping' && !range(0, 2).contains(d)) throw this.error('.sway(damping:) is 0…2', m.loc);
                            if (label === 'amount' && !range(0, 4).contains(d)) throw this.error('.sway(amount:) is 0…4', m.loc);
                        }
                    }
                    record.push([label, e]);
                }
                setField('sway', ExprAST.record(record), fields);
                continue;
            }
            if (m.name === 'mix' && only === null) {
                mixes.push(this.mix3D(m));
                if (!(mixes.length <= 4)) throw this.error('at most 4 .mix layers per model', m.loc);
                setField('mix', ExprAST.list(mixes.slice()), fields);
                continue;
            }
            if (m.name === 'body3d' && only === null) {
                setField('body', this.body3D(m, terrain), fields);
                continue;
            }
            if (m.name === 'joint3d' && only === null) {
                joints.push(this.joint3D(m));
                if (!(joints.length <= Codegen.maxJoints3DPerNode)) throw this.error(`at most ${Codegen.maxJoints3DPerNode} joints per node`, m.loc);
                setField('joints', ExprAST.list(joints.slice()), fields);
                continue;
            }
            if (m.name === 'play' && only === null) {
                setField('play', this.play3D(m), fields);
                continue;
            }
            if (m.name === 'stop' && only === null) {
                if (m.args.length === 0) {
                    setField('stop', ExprAST.literal(Value.bool(true)), fields);
                } else if (m.args.length === 1 && m.args[0].label == null && m.args[0].value.$ === 'expr') {
                    setField('stop', m.args[0].value._0, fields);
                } else {
                    throw this.error('.stop takes no arguments or one boolean', m.loc);
                }
                continue;
            }
            if (m.name === 'ascii' && (only === null || only.has('ascii'))) {
                const args = m.args.slice();
                for (;;) {
                    const last = args[args.length - 1];
                    if (last === undefined || last.label == null || !Codegen.ascii3DNodeLabels.has(last.label) || last.value.$ !== 'expr') break;
                    const label = last.label;
                    const value = last.value._0;
                    if (value.$ === 'literal') {
                        const d = value._0.asDouble;
                        if (d !== null) {
                            if (label === 'exposure' && !range(0.25, 2).contains(d)) throw this.error('.ascii(exposure:) on a 3D node is 0.25…2', m.loc);
                            if (label === 'detail' && ![1, 2, 3, 4].includes(d)) throw this.error('.ascii(detail:) on a 3D node is 1, 2, 3 or 4 (cells split 2, 3 or 4 ways)', m.loc);
                            if (label === 'tintMix' && !range(0, 1).contains(d)) throw this.error('.ascii(tintMix:) on a 3D node is 0…1', m.loc);
                            if (label === 'fill' && !range(0, 1).contains(d)) throw this.error('.ascii(fill:) on a 3D node is 0…1', m.loc);
                        }
                    }
                    setField(Codegen.ascii3DNodeLabels.get(label) ?? label, value, fields);
                    args.pop();
                }
                if (args.length === 0 && m.args.length > 0) continue;
                if (!(args.length === 1 && args[0].label == null && args[0].value.$ === 'expr')) {
                    throw this.error(`.ascii on a 3D node takes one style: ${sorted(Codegen.ascii3DStyles).map(s => '.' + s).join(', ')}, then an optional exposure:`, m.loc);
                }
                const e = args[0].value._0;
                if (e.$ === 'enumCase') {
                    if (!Codegen.ascii3DStyles.has(e._0)) throw this.error(`.ascii on a 3D node takes one style: ${sorted(Codegen.ascii3DStyles).map(s => '.' + s).join(', ')}`, m.loc);
                    setField('ascii', ExprAST.literal(Value.string(e._0)), fields);
                } else {
                    setField('ascii', e, fields);
                }
                continue;
            }
            if (m.name === 'attach' && (only === null || only.has('attach'))) {
                setField('attach', this.attach3D(m), fields);
                continue;
            }
            const key = Codegen.node3DModifiers.get(m.name);
            if (key === undefined || !(only === null || only.has(m.name))) {
                if (m.views != null) throw this.error(`.${m.name} { } doesn't apply to 3D nodes`, m.loc);
                rest.push(m);
                continue;
            }
            const values = [];
            for (const a of m.args) {
                if (a.value.$ !== 'expr') throw this.error(`.${m.name} takes values`, m.loc);
                const e = a.value._0;
                if (key === 'move' && a.label === 'wrap') { setField('wrap', e, fields); continue; }
                if (a.label != null) throw this.error(`.${m.name} takes unlabelled values${key === 'move' ? ' and wrap:' : ''}`, m.loc);
                values.push(e);
            }
            switch (values.length) {
                case 0: setField(key, ExprAST.literal(Value.bool(true)), fields); break;
                case 1: setField(key, key === 'material' ? this.material3D(values[0], m.loc) : values[0], fields); break;
                default: setField(key, ExprAST.list(values), fields);
            }
        }
        return [rest, fields];
    },

    panel3DNode(fields, panel, children, trailing, modifiers, scope, loc) {
        const [rest, all] = this.node3DModifiers(modifiers, fields, Codegen.panel3DModifiers);
        const props = [new Prop(PropKey.node3d, this.propValue(ExprAST.record(all), scope)), new Prop(PropKey.panel3d, this.propValue(ExprAST.record(panel), scope))];
        const was = this.in3D;
        this.in3D = false;
        let childIdx;
        try {
            childIdx = this.views(children, scope);
            for (const m of rest) this.modifier(m, props, scope);
            if (trailing != null) props.push(new Prop(PropKey.onTap, PropValue.action(this.action(trailing, scope))));
        } finally {
            this.in3D = was;
        }
        return [this.add(new Node(NodeKind.zstack, Codegen.dedupe(props), childIdx))];
    },

    body3D(m, terrain) {
        let terrainNonStatic = false;
        const fields = this.parse3DModifierFields(m, 'body3d', Codegen.body3DLabels, ['type'], false, (label, expr) => {
            if (!['type', 'shape', 'material'].includes(label)) return expr;
            const allowed = label === 'type' ? Codegen.body3DTypes : (label === 'material' ? Codegen.physicsMaterials : Codegen.body3DShapes);
            const choice = this.validatedEnumCase(expr, allowed, `body3d ${label}`, m.loc);
            if (terrain && label === 'type' && choice !== 'static') terrainNonStatic = true;
            return ExprAST.literal(Value.string(terrain && label === 'type' ? 'static' : choice));
        });
        if (terrainNonStatic) this.warnings.push(this.error('Terrain uses a static heightfield body', m.loc));
        if (!fields.some(f => f[0] === 'type')) fields.push(['type', ExprAST.literal(Value.string(terrain ? 'static' : 'dynamic'))]);
        return ExprAST.record(fields);
    },

    joint3D(m) {
        const fields = this.parse3DModifierFields(m, 'joint3d', Codegen.joint3DLabels, ['to'], false, (label, expr) => {
            if (label !== 'kind') return expr;
            return ExprAST.literal(Value.string(this.validatedEnumCase(expr, Codegen.joint3DKinds, 'joint3d kind', m.loc)));
        });
        if (!fields.some(f => f[0] === 'kind')) fields.push(['kind', ExprAST.literal(Value.string('ball'))]);
        return ExprAST.record(fields);
    },

    play3D(m) {
        const fields = this.parse3DModifierFields(m, '.play', Codegen.play3DLabels, ['clip']);
        if (!fields.some(f => f[0] === 'clip')) throw this.error('.play("clip", loop:, blend:) needs a clip name', m.loc);
        return ExprAST.record(fields);
    },

    mix3D(m) {
        const fields = this.parse3DModifierFields(m, '.mix', Codegen.mix3DLabels, ['clip', 'weight'], true);
        if (!fields.some(f => f[0] === 'clip')) throw this.error('.mix("clip", weight:) needs a clip name', m.loc);
        return ExprAST.record(fields);
    },

    rig3D(m) {
        let name, allowed, first;
        switch (m.name) {
            case 'footIK': [name, allowed, first] = ['.footIK', Codegen.footIK3DLabels, 'feet']; break;
            case 'lookAt': [name, allowed, first] = ['.lookAt', Codegen.lookAt3DLabels, 'target']; break;
            case 'springBones': [name, allowed, first] = ['.springBones', Codegen.springBones3DLabels, 'joints']; break;
            case 'locomotion': [name, allowed, first] = ['.locomotion', Codegen.locomotion3DLabels, 'walk']; break;
            default: return null;
        }
        if (m.views != null) throw this.error(`${name} { } takes no views`, m.loc);
        const fields = this.parse3DModifierFields(m, name, allowed, [first], true);
        if (!fields.some(f => f[0] === first)) {
            switch (m.name) {
                case 'footIK': throw this.error('.footIK(["foot_L", "foot_R"]) needs the foot joints', m.loc);
                case 'lookAt': throw this.error('.lookAt(target: [x, y, z] or "id") needs a target', m.loc);
                case 'springBones': throw this.error('.springBones(["joint_1", "joint_2", …]) needs a joint chain', m.loc);
                default: throw this.error('.locomotion(walk: "clip") needs a walk clip', m.loc);
            }
        }
        return ExprAST.record(fields);
    },

    attach3D(m) {
        const fields = this.parse3DModifierFields(m, '.attach', Codegen.attach3DLabels, ['joint']);
        if (!fields.some(f => f[0] === 'joint' || f[0] === 'to')) {
            throw this.error('.attach("joint"), .attach(to: "id") or .attach(to: "id", joint: "name") needs a joint or a node', m.loc);
        }
        return ExprAST.record(fields);
    },

    namedVoxelModel(name, loc) {
        const cached = this.voxelCache.get(name);
        if (cached !== undefined) return cached;
        const decl = this.file.voxels.find(v => v.name === name);
        if (decl === undefined) throw this.error(`unknown voxels ${name}`, loc);
        const v = this.voxelModel(decl.args, new Scope(null), decl.loc);
        this.voxelCache.set(name, v);
        return v;
    },

    voxelModel(args, scope, outerLoc) {
        const palette = [];
        let size = [];
        let data = '';
        let scale = 1.0 / 16;
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            const label = a.label;
            if (label == null || a.value.$ !== 'expr') throw this.error('voxels take palette:, size:, data: and scale:', loc);
            const e = a.value._0;
            const v = this.constant$_$_(e, scope) ?? null;
            if (v === null) throw this.error(`voxels ${label}: must be a constant`, loc);
            switch (label) {
                case 'palette': {
                    if (v.k !== K.record) throw this.error('voxels palette: is a record ["a": "#rrggbb", …]', loc);
                    const r = v.v;
                    for (const k of r.keys) {
                        const first = characters(k)[0];
                        const value = r.get(k);
                        if (!(characterCount(k) === 1 && k !== '.' && !(first === undefined || characterIsWhitespace(first)) && value !== null)) {
                            throw this.error('voxels palette keys are single characters (not "." or space)', loc);
                        }
                        const c = Codegen.hexColor(value);
                        if (c === null) throw this.error(`voxels palette colour for ${k} is "#rrggbb"`, loc);
                        palette.push([k, c]);
                    }
                    if (!(palette.length <= Codegen.maxVoxelColors)) throw this.error(`at most ${Codegen.maxVoxelColors} voxel colours`, loc);
                    break;
                }
                case 'size': {
                    if (!(v.k === K.list && v.v.length === 3)) throw this.error('voxels size: is [x, y, z]', loc);
                    size = v.v.map(x => x.asInt).filter(x => x !== null);
                    if (!(size.length === 3 && size.every(x => x >= 1 && x <= Codegen.maxVoxelSide))) throw this.error(`voxels size: is [x, y, z], each 1…${Codegen.maxVoxelSide}`, loc);
                    break;
                }
                case 'data':
                    if (v.k !== K.string) throw this.error('voxels data: is a string', loc);
                    data = v.v;
                    break;
                case 'scale': {
                    const d = v.asDouble;
                    if (!(d !== null && Number.isFinite(d) && d > 0 && d <= 100)) throw this.error('voxels scale: is a positive number', loc);
                    scale = d;
                    break;
                }
                default:
                    throw this.error(`unknown voxels argument ${label} (data, palette, scale, size)`, loc);
            }
        }
        if (size.length !== 3) throw this.error('voxels need size: [x, y, z]', outerLoc);
        if (palette.length === 0) throw this.error('voxels need a palette:', outerLoc);
        const index = new Map();
        palette.forEach((p, i) => index.set(characterKey(p[0]), i + 1));
        const total = size[0] * size[1] * size[2];
        const cells = [];
        for (const ch of characters(data)) {
            if (characterIsWhitespace(ch)) continue;
            if (ch === '.') { cells.push(0); continue; }
            const i = index.get(characterKey(ch));
            if (i === undefined) throw this.error(`voxels data uses "${ch}", which is not in the palette`, outerLoc);
            cells.push(i);
        }
        if (cells.length !== total) throw this.error(`voxels data has ${cells.length} cells, size [${size[0]}, ${size[1]}, ${size[2]}] needs ${total}`, outerLoc);
        let grid = '';
        let i = 0;
        while (i < cells.length) {
            let j = i + 1;
            while (j < cells.length && cells[j] === cells[i]) j += 1;
            if (j - i > 1) grid += String(j - i);
            grid += String.fromCharCode(65 + cells[i]);
            i = j;
        }
        return Value.record(new LoomRecord(new Map([
            ['size', Value.list(size.map(x => Value.int(x)))],
            ['palette', Value.list([Value.int(0), ...palette.map(p => Value.int(p[1]))])],
            ['grid', Value.string(grid)],
            ['scale', Value.double(scale)],
        ])));
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegen3D);

    Codegen.scene3DLabels = new Set(['camera', 'background', 'fog', 'fogColor', 'shadows', 'paused', 'idleFps', 'exposure', 'gravity', 'seed', 'fields', 'timeScale', 'tickHz', 'layers', 'tickBudget', 'ascii', 'vignette', 'tiltShift', 'shadowStrength', 'shadowAmbient', 'contactShadows', 'hoverPaused', 'frost', 'gust', 'wetness', 'mist', 'cloudShadows', 'linear', 'ticks']);
    Codegen.ascii3DLabels = new Set(['cell', 'ramp', 'edges', 'edgeGlyphs', 'water', 'grass', 'stars', 'palette', 'hueShift', 'fog', 'fogColor', 'background', 'horizon', 'shade', 'exposure', 'edgeThreshold', 'glow', 'vignette', 'animate', 'bold', 'quiet', 'outline', 'focus', 'groundDim', 'aerial', 'aerialRange', 'crisp', 'levels']);
    Codegen.ascii3DStyles = new Set(['standard', 'water', 'grass', 'foliage', 'glow', 'plain', 'hero']);
    Codegen.follow3DLabels = new Set(['case', '_0', 'id', 'offset', 'smoothing', 'size', 'fov', 'target', 'position', 'deadZone', 'lookAhead', 'lookAheadSmoothing', 'bounds', 'shake', 'shakeDecay']);
    Codegen.node3DModifiers = new Map([
        ['position', 'position'], ['rotation', 'rotation'], ['scale', 'scale'], ['size', 'size'], ['material', 'material'], ['color', 'color'],
        ['move', 'move'], ['tag', 'tag'], ['castShadow', 'castShadow'], ['shadow', 'castShadow'], ['receiveShadow', 'receiveShadow'], ['spin', 'spin'], ['visible', 'visible'],
        ['speed', 'speed'], ['time', 'time'], ['events', 'events'], ['navmesh', 'navmesh'], ['part', 'part'], ['hoverable', 'hoverable'],
    ]);
    Codegen.play3DLabels = new Set(['clip', 'loop', 'blend', 'speed', 'time']);
    Codegen.attach3DLabels = new Set(['to', 'joint']);
    Codegen.ascii3DNodeLabels = new Map([['exposure', 'asciiExposure'], ['detail', 'asciiDetail'], ['fill', 'asciiFill'], ['edges', 'asciiEdges'], ['tint', 'asciiTint'], ['tintMix', 'asciiTintMix']]);
    Codegen.mix3DLabels = new Set(['clip', 'weight', 'joint', 'sync', 'loop', 'additive']);
    Codegen.footIK3DLabels = new Set(['feet', 'weight', 'maxStep', 'align', 'events', 'tilt', 'dust']);
    Codegen.lookAt3DLabels = new Set(['target', 'joints', 'eyes', 'weight', 'limits', 'smoothing']);
    Codegen.springBones3DLabels = new Set(['joints', 'stiffness', 'damping', 'gravity', 'wind']);
    Codegen.locomotion3DLabels = new Set(['walk', 'run', 'idle', 'speeds', 'lean', 'face', 'turn', 'blend']);
    Codegen.maxSpringChains3D = 8;
    Object.defineProperty(Codegen, 'body3DLabels', {
        configurable: true,
        get() {
            const set = new Set(['type', 'shape', 'density', 'friction', 'restitution', 'bullet', 'sensor', 'events', 'linearDamping', 'angularDamping', 'gravityScale', 'fixedRotation', 'velocity', 'spin', 'collide', 'minVolume', 'step', 'slope', 'jump', 'vehicle', 'drive', 'engine', 'brake', 'steer', 'hertz', 'damping', 'travel', 'grip', 'layer', 'collidesWith', 'mass', 'inertia']);
            for (const x of Codegen.deformableLabels) set.add(x);
            return set;
        },
    });
    Object.defineProperty(Codegen, 'body3DTypes', {
        configurable: true,
        get() {
            const set = new Set([...Codegen.bodyTypes].filter(x => !['fluid', 'particles', 'platformer'].includes(x)));
            for (const x of ['character', 'vehicle', 'wheel', 'custom']) set.add(x);
            return set;
        },
    });
    Codegen.body3DShapes = new Set(['box', 'sphere', 'capsule', 'hull']);
    Codegen.joint3DLabels = new Set(['to', 'kind', 'at', 'anchor', 'axis', 'lower', 'upper', 'motor', 'force', 'hertz', 'damping', 'min', 'max', 'length', 'collide', 'breakImpulse', 'ratio', 'pulleyAnchor']);
    Codegen.joint3DKinds = new Set(['ball', 'hinge', 'fixed', 'slider', 'distance', 'spring', 'weld', 'prismatic', 'revolute', 'wheel', 'rope', 'motor', 'mouse', 'gear', 'pulley']);
    Codegen.maxJoints3DPerNode = 16;
    Codegen.meshShapes = new Set(['box', 'sphere', 'plane', 'cylinder']);
    Codegen.glyphAlphabets = new Set(['stone', 'foliage', 'cloth', 'metal', 'soil', 'wood', 'skin']);
    Codegen.glyphMaterialLabels = new Set(['_0', 'color', 'alphabet', 'alphabets', 'scale', 'fill', 'grain', 'ink', 'weight', 'inkFloor', 'live', 'cutout']);
    Codegen.glyphVariantLabels = new Set(['alphabet', 'scale', 'fill', 'grain', 'ink', 'weight', 'inkFloor', 'live', 'cutout']);
    Codegen.liveGlyphLabels = new Set(['rate', 'motion', 'wind', 'light']);
    Codegen.waterMaterialLabels = new Set(['_0', 'color', 'alphabet', 'scale', 'ink', 'ripples', 'weight', 'live']);
    Codegen.glyphWeights = new Set(['regular', 'bold', 'heavy']);
    Codegen.glyphGrassLabels = new Set(['area', 'density', 'glyphs', 'colors', 'height', 'sway', 'patches', 'seed', 'holes', 'paths', 'weight', 'push', 'pushRadius', 'live']);
    Codegen.particleLabels = new Set(['count', 'follow', 'at', 'area', 'velocity', 'gravity', 'wind', 'drag', 'wander', 'life', 'cycle', 'size', 'stretch', 'color', 'glyphs', 'spin', 'collide', 'bounce', 'splash', 'rings', 'farFade', 'lit', 'seed']);
    Codegen.emitterLabels = new Set(['image', 'frames', 'fps', 'rate', 'life', 'velocity', 'direction', 'across', 'spread', 'area', 'from', 'gravity', 'fields', 'size', 'sizeCurve', 'color', 'variation', 'colorCurve', 'opacityCurve', 'intensity', 'angle', 'stretch', 'facing', 'blend', 'warmUp', 'speed', 'seed']);
    Codegen.emitterRanges = new Map([['fps', range(0, 120)], ['rate', range(0, 10000)], ['spread', range(0, 180)], ['stretch', range(0, 10)], ['warmUp', range(0, 30)], ['speed', range(0, 20)]]);
    Codegen.emitterChoices = new Map([['blend', new Set(['alpha', 'additive'])], ['from', new Set(['surface', 'volume'])]]);
    Codegen.emitterFieldLabels = new Set(['kind', 'at', 'axis', 'strength', 'size']);
    Codegen.glossLabels = new Set(['case', '_0', 'color', 'texture', 'emissive', 'emission', 'metalness', 'roughness', 'clearcoat', 'coatRoughness', 'fill']);
    Codegen.glossMapLabels = new Set(['asset', 'wrap', 'filter', 'offset', 'scale', 'slide']);
    Codegen.glossSlideLabels = new Set(['by', 'wait', 'span', 'every', 'power', 'back', 'from']);
    Codegen.materialColorLabels = new Set(['color', 'texture', 'tint']);
    Codegen.maxMaterialColors = 32;
    Codegen.sway3DLabels = new Set(['wind', 'push', 'radius', 'stiffness', 'damping', 'amount', 'kick']);
    Codegen.lightKinds = new Set(['directional', 'ambient', 'point']);
    Codegen.panelModes = new Set(['layers', 'texture']);
    Codegen.panelDepths = new Set(['auto', 'front', 'back']);
    Codegen.lightLabels = new Set(['color', 'intensity', 'direction', 'shadow', 'range']);
    Codegen.maxVoxelSide = 64;
    Codegen.maxVoxelColors = 60;
    Codegen.panel3DModifiers = new Set(['position', 'rotation', 'scale', 'move', 'spin', 'tag', 'visible', 'castShadow', 'receiveShadow', 'material', 'attach', 'ascii', 'hoverable']);

    Codegen.hexColor8 = function hexColor8(v) {
        if (v.k !== K.string) return false;
        const s = droppingHash(v.v);
        return /^[0-9A-Fa-f]{8}$/.test(s);
    };

    Codegen.printableGlyphs = function printableGlyphs(s) {
        return LoomGlyphScalars.rejection(s) === null;
    };

    Codegen.isScene3D = function isScene3D(args) {
        return args.some(a => a.label != null && Codegen.scene3DLabels.has(a.label));
    };

    Codegen.hexColor = function hexColor(v) {
        if (v.k === K.int) {
            const i = v.v;
            if (i >= 0 && i <= 0xffffff) return i;
        }
        if (v.k !== K.string) return null;
        let s = droppingHash(v.v);
        if (characterCount(s) === 3) s = characters(s).map(c => c + c).join('');
        if (!/^[0-9A-Fa-f]{6}$/.test(s)) return null;
        return parseInt(s, 16);
    };
}
