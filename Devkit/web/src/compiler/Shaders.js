import { Value, K } from '../core/Value.js';
import { compareStrings } from '../core/swift.js';
import { LoomTrust } from '../core/Library.js';
import { LoomShaderCode } from '../core/ShaderCode.js';
import { Codegen } from './Codegen.js';
import { ExprAST } from './Syntax.js';

const shaderModifiers = new Set(['shader', 'colorEffect', 'distortionEffect', 'layerEffect']);
const clockFields = ['speed', 'boost', 'boostDuration', 'boostCurve', 'key', 'name', 'since', 'from', 'to', 'duration', 'curve'];

function literalString(e) {
    return e.$ === 'literal' && e._0.k === K.string ? e._0.v : null;
}

const methods = {
    shaderInfo(index, name) {
        const cached = this.analyzedShaders.get(index);
        if (cached !== undefined && cached !== null && cached.name === name) return cached;
        const shader = this.file.shaders[index];
        const info = LoomShaderCode.analyze(name, shader.source, shader.loc.line);
        if (info === null) this.analyzedShaders.delete(index); else this.analyzedShaders.set(index, info);
        return info;
    },

    shaderTable() {
        const table = new Map();
        this.file.shaders.forEach((s, index) => {
            if (this.trust !== LoomTrust.app) throw this.error(`shader ${s.name}: custom Metal needs app trust; this document is ${this.trust.name}, which may only use the built-in shaders`, s.loc);
            const info = this.shaderInfo(index, s.name);
            if (info === null) {
                throw this.error(`shader ${s.name} must define LOOM_COLOR_EFFECT(${s.name}), LOOM_DISTORTION_EFFECT(${s.name}), LOOM_LAYER_EFFECT(${s.name}) or LOOM_FILL(${s.name})`, s.loc);
            }
            table.set(s.name, info.value);
        });
        return Value.record(table);
    },

    checkShaderCall(name, positional, via, fill, instanced = false, loc) {
        const n = literalString(name);
        if (n === null) return;
        const index = this.file.shaders.findIndex(s => s.name === n);
        if (index < 0) {
            if (LoomTrust.less(this.trust, LoomTrust.app) && !LoomShaderCode.curated.has(n)) {
                throw this.error(`shader ${n} is not one of the built-in shaders (${[...LoomShaderCode.curated].sort(compareStrings).join(', ')}) that a ${this.trust.name} document may use`, loc);
            }
            const builtIn = LoomShaderCode.curated.has(n);
            if (LoomShaderCode.instanced.has(n) !== instanced && (builtIn || !instanced)) {
                throw this.error(instanced ? `MetalView(instances:) needs a LOOM_INSTANCE shader such as atlas or quad; ${n} is not one` : `${n} is an instanced shader; use it with MetalView("${n}", instances: ...)`, loc);
            }
            return;
        }
        const info = this.shaderInfo(index, n);
        if (info === null) return;
        if (info.kind === 'material') throw this.error(`${n} is a LOOM_MATERIAL shader; use it on a Scene3D node with .material(.shader("${n}"))`, loc);
        if (instanced && info.kind !== 'instance') throw this.error(`MetalView(instances:) needs a LOOM_INSTANCE shader; ${n} is a ${info.kind} shader`, loc);
        if (!instanced && info.kind === 'instance') throw this.error(`${n} is a LOOM_INSTANCE shader; use it with MetalView("${n}", instances: ...)`, loc);
        if (fill && !instanced && info.kind !== 'fill') throw this.error(`MetalView needs a LOOM_FILL shader; ${n} is a ${info.kind} shader`, loc);
        if (!fill && info.kind === 'fill') throw this.error(`${n} is a LOOM_FILL shader; use it with MetalView("${n}")`, loc);
        const want = LoomShaderCode.modifierKinds.get(via);
        if (want !== undefined && want !== info.kind) throw this.error(`.${via} needs a ${want} shader; ${n} is a ${info.kind} shader`, loc);
        this.checkShaderArguments(n, positional, info, false, loc);
    },

    checkShaderArguments(n, positional, info, zeroMeansNoColor = false, loc) {
        if (positional.length > info.argCount) throw this.error(`shader ${n} reads ${info.argCount} argument${info.argCount === 1 ? '' : 's'} but gets ${positional.length}`, loc);
        positional.forEach((a, i) => {
            if (a.$ !== 'literal') return;
            const v = a._0;
            const isColor = info.colorArgs.includes(i);
            switch (v.k) {
                case K.int: case K.double: case K.bool:
                    if (isColor && !(zeroMeansNoColor && v.asDouble === 0)) throw this.error(`argument ${i + 1} of shader ${n} is a colour (loom_color(u.args[${i}])); got a number`, loc);
                    break;
                case K.string:
                    if (!isColor && !info.readsColorsByComputedIndex) throw this.error(`argument ${i + 1} of shader ${n} is a number; got a colour`, loc);
                    break;
                default: break;
            }
        });
    },

    noteTextureSources(expression) {
        switch (expression.$) {
            case 'list':
                for (const item of expression._0) this.noteTextureSources(item);
                break;
            case 'ternary':
                this.noteTextureSources(expression._1);
                this.noteTextureSources(expression._2);
                break;
            case 'record':
                for (const [key, value] of expression._0) {
                    if (key !== 'element') continue;
                    const id = literalString(value);
                    if (id !== null) this.textureSourceIDs.add(id);
                    else this.dynamicTextureSource = true;
                }
                break;
            default:
                this.dynamicTextureSource = true;
        }
    },

    checkShaderPasses(e, loc) {
        if (e.$ !== 'list') return;
        const items = e._0;
        if (!(items.length <= 8)) throw this.error('shader takes at most 8 passes', loc);
        for (const item of items) {
            if (item.$ !== 'record') continue;
            let hasBlur = false;
            let hasEdge = false;
            let shader = null;
            let args = null;
            let hasPointer = false;
            for (const [key, value] of item._0) {
                switch (key) {
                    case 'blur': case 'scale':
                        if (key === 'blur') hasBlur = true;
                        if (value.$ === 'list' && value._0.length !== 2) throw this.error(`a pass ${key} is one number or [x, y]`, loc);
                        break;
                    case 'shader':
                        shader = value;
                        break;
                    case 'edge': {
                        hasEdge = true;
                        const mode = literalString(value);
                        if (mode !== null && mode !== 'clear' && mode !== 'extend') throw this.error('a blur edge is "clear" or "extend"', loc);
                        break;
                    }
                    case 'within':
                        hasEdge = true;
                        if (value.$ === 'list' && value._0.length !== 4) throw this.error('a blur within is [x, y, width, height] in points', loc);
                        break;
                    case 'linear':
                        hasEdge = true;
                        if (value.$ === 'literal' && !value._0.equals(Value.bool(true)) && !value._0.equals(Value.bool(false))) throw this.error('a blur linear is true or false', loc);
                        break;
                    case 'args':
                        if (value.$ === 'list') args = value._0;
                        break;
                    case 'pointer': {
                        hasPointer = true;
                        if (value.$ === 'literal') {
                            const slot = value._0.asInt;
                            if (!(slot !== null && slot >= 0 && slot < 8)) throw this.error('a pass pointer is an argument slot from 0 to 7', loc);
                        }
                        break;
                    }
                    default:
                        throw this.error(`unknown shader pass field ${key}; a pass takes blur (with edge, within and linear) or shader (with args and pointer), and scale`, loc);
                }
            }
            if (hasBlur === (shader !== null)) throw this.error('a shader pass takes exactly one of blur: or shader:', loc);
            if (hasBlur && args !== null) throw this.error('a blur pass takes no args', loc);
            if (hasEdge && !hasBlur) throw this.error('edge:, within: and linear: apply to blur passes only', loc);
            if (hasPointer && hasBlur) throw this.error('pointer: applies to shader passes only', loc);
            if (shader === null) continue;
            if (this.trust !== LoomTrust.app) throw this.error(`custom shader passes need app trust; a ${this.trust.name} document may use blur passes only`, loc);
            const n = literalString(shader);
            if (n === null) continue;
            const index = this.file.shaders.findIndex(s => s.name === n);
            if (index < 0) continue;
            const info = this.shaderInfo(index, n);
            if (info === null) continue;
            if (info.kind === 'instance' || info.kind === 'material') throw this.error(`${n} is a LOOM_${info.kind.toUpperCase()} shader; a shader pass takes a colour, distortion, layer or fill shader`, loc);
            const positional = args ?? [];
            if (positional.length > info.argCount) throw this.error(`shader ${n} reads ${info.argCount} argument${info.argCount === 1 ? '' : 's'} but gets ${positional.length}`, loc);
        }
    },

    shaderValue(args, fill, via = 'shader', scope, outerLoc) {
        let name = null;
        let positional = [];
        const fields = [];
        let instanced = false;
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            if (a.value.$ !== 'expr') throw this.error('shader takes values, not actions', loc);
            const e = a.value._0;
            switch (a.label) {
                case null: case undefined:
                    if (name === null) name = e; else positional.push(e);
                    break;
                case 'shader': case 'name':
                    name = e;
                    break;
                case 'textures':
                    if (this.trust !== LoomTrust.app) throw this.error('independent shader textures require app trust', loc);
                    if (e.$ === 'list' && e._0.length > 2) throw this.error('shader takes at most two independent textures', loc);
                    this.noteTextureSources(e);
                    fields.push(['textures', e]);
                    break;
                case 'animated':
                    fields.push(['animated', e]);
                    break;
                case 'animatesArgs':
                    fields.push(['animatesArgs', e]);
                    break;
                case 'clock':
                    if (e.$ === 'record') {
                        for (const [key] of e._0) {
                            if (!clockFields.includes(key)) {
                                throw this.error(`unknown shader clock field ${key}; a clock takes speed, boost, boostDuration, boostCurve, key, name, since, from, to, duration and curve`, loc);
                            }
                        }
                    }
                    fields.push(['clock', e]);
                    break;
                case 'still':
                    if (!fill) throw this.error('still: belongs to MetalView', loc);
                    fields.push(['still', e]);
                    break;
                case 'passes':
                    this.checkShaderPasses(e, loc);
                    fields.push(['passes', e]);
                    break;
                case 'instances': {
                    if (!fill) throw this.error('instances: belongs to MetalView', loc);
                    const max = this.trust === LoomTrust.app ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances;
                    if (e.$ === 'list' && e._0.length > max) {
                        throw this.error(`MetalView takes at most ${max} instances in a ${this.trust.name} document`, loc);
                    }
                    instanced = true;
                    fields.push(['instances', e]);
                    break;
                }
                case 'args':
                    if (e.$ !== 'list') throw this.error('shader args: takes a list', loc);
                    positional = positional.concat(e._0);
                    break;
                default:
                    throw this.error(`unknown shader argument ${a.label}`, loc);
            }
        }
        const n = name;
        if (n === null) throw this.error('shader needs a function name', outerLoc);
        if (!(positional.length <= 8)) throw this.error('shader takes at most 8 arguments', outerLoc);
        this.checkShaderCall(n, positional, via, fill, instanced, outerLoc);
        fields.unshift(['value', n]);
        fields.push(['args', ExprAST.list(positional)]);
        if (fill) fields.push(['fill', ExprAST.literal(Value.bool(true))]);
        return this.propValue(ExprAST.record(fields), scope);
    },

    snapshotSourceValue(args, scope, outerLoc) {
        const fields = [];
        args.forEach((a, i) => {
            const loc = a.loc ?? outerLoc;
            if (a.value.$ !== 'expr') throw this.error('snapshotSource takes values, not actions', loc);
            const e = a.value._0;
            switch (a.label ?? (i === 0 ? 'ids' : '')) {
                case 'ids': {
                    if (e.$ === 'list') {
                        const items = e._0;
                        if (!(items.length <= 8)) throw this.error('snapshotSource takes at most 8 ids', loc);
                        for (const item of items) {
                            const id = literalString(item);
                            if (id !== null) this.textureSourceIDs.add(id); else this.dynamicTextureSource = true;
                        }
                    } else {
                        const id = literalString(e);
                        if (id !== null) this.textureSourceIDs.add(id);
                        else this.dynamicTextureSource = true;
                    }
                    fields.push(['ids', e]);
                    break;
                }
                case 'padding':
                    fields.push(['padding', e]);
                    break;
                default:
                    throw this.error('snapshotSource takes ids and padding:', loc);
            }
        });
        if (!fields.some(f => f[0] === 'ids')) throw this.error('snapshotSource needs the ids of the elements to capture', outerLoc);
        return this.propValue(ExprAST.record(fields), scope);
    },
};

export function install() {
    Codegen.shaderModifiers = shaderModifiers;
    Object.assign(Codegen.prototype, methods);
}
