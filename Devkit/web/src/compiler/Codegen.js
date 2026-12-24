import {
    Int, Range, compareStrings, characterCount, utf8Count,
} from '../core/swift.js';
import { Value, K } from '../core/Value.js';
import { LoomRecord } from '../core/Record.js';
import {
    Node, NodeKind, NodeChildren, Prop, PropKey, PropValue, StateSlot, Handler, Source, Action, ActionOp, Document,
} from '../core/Document.js';
import { Expr, Instr, VM, Builtin, EachOp, BinaryOp } from '../core/Expr.js';
import { LoomRuntimeLimits } from '../core/Limits.js';
import { LoomLibraries, LoomTrust, LoomFunction } from '../core/Library.js';
import { LoomDebugSymbols, LoomSymbol, LoomSourceSite, LoomDocumentFunction } from '../core/Profiler.js';
import { LoomSpans, LoomRichMarkdown } from '../core/Spans.js';
import { VectorLimits } from '../core/Vector.js';
import { LoomPreludeBundle } from '../core/PreludeBundle.js';
import { CompileError, Lexer, ExprAST, StmtAST, ArgValue, Arg, Modifier, Location } from './Syntax.js';
import { Parser } from './Parser.js';
import { LoomType } from './Types.js';
import { ModuleGraph } from './Modules.js';
import { LoomBuiltinModules } from './BuiltinModules.js';
import { PreludeSectionCache, PreludeFamilyIndex } from './PreludeFamilies.js';
import { LoomSourceIndex } from './DeveloperSyntax.js';
import { ComponentSlots } from './ComponentSlots.js';
import { InlineBody } from './Inlining.js';
import { LoomSVG, SVGError } from './SVG.js';
import { LoomDocs } from './Docs.js';
import { LoomDocCatalog } from './DocCatalog.js';
import { LoomTimerTarget } from '../core/ActionTimers.js';

const cInt = i => PropValue.constant(Value.int(i));
const cDouble = d => PropValue.constant(Value.double(d));
const cStr = s => PropValue.constant(Value.string(s));
const cBool = b => PropValue.constant(Value.bool(b));
const lit = v => ExprAST.literal(v);
const sortedStrings = set => [...set].sort(compareStrings);
const swiftMin = (x, y) => (y < x ? y : x);
const swiftMax = (x, y) => (y >= x ? y : x);
const clampU8 = n => (n < 0 ? 0 : n > 255 ? 255 : n);
const clampU16 = n => (n < 0 ? 0 : n > 65535 ? 65535 : n);
const belowApp = trust => trust.rawValue < LoomTrust.app.rawValue;

function setOpt(map, key, value) {
    if (value === null || value === undefined) map.delete(key);
    else map.set(key, value);
}

function findLastIndex(array, predicate) {
    for (let i = array.length - 1; i >= 0; i--) if (predicate(array[i])) return i;
    return -1;
}

function firstIndexOr(array, predicate, fallback) {
    const i = array.findIndex(predicate);
    return i < 0 ? fallback : i;
}

function withArgs(m, args) { return new Modifier(m.name, args, m.loc, m.views ?? null); }

function cloneError(error) {
    if (typeof error.clone === 'function') return error.clone();
    const copy = Object.create(Object.getPrototypeOf(error));
    Object.assign(copy, error);
    copy.message = error.message;
    if (error.stack !== undefined) copy.stack = error.stack;
    return copy;
}

function typeUnwrapped(t) { return t.$ === 'optional' ? t._0 : t; }
function typeElement(t) {
    const u = typeUnwrapped(t);
    if (u.$ === 'list') return u._0;
    if (u.$ === 'dictionary') return u._1;
    return null;
}
function typeIterated(t) {
    const u = typeUnwrapped(t);
    return u.$ === 'list' ? u._0 : null;
}
function typeEq(a, b) {
    if (a === b) return true;
    if (a == null || b == null || a.$ !== b.$) return false;
    switch (a.$) {
        case 'named': return a._0 === b._0;
        case 'list': case 'optional': return typeEq(a._0, b._0);
        case 'dictionary': return typeEq(a._0, b._0) && typeEq(a._1, b._1);
        default: return true;
    }
}
function typeText(t) {
    switch (t.$) {
        case 'named': return Codegen.displayName(t._0);
        case 'list': return `[${typeText(t._0)}]`;
        case 'dictionary': return `[${typeText(t._0)}: ${typeText(t._1)}]`;
        case 'optional': return `${typeText(t._0)}?`;
        case 'unknown': return 'unknown';
        case 'null': return 'nil';
    }
    return String(t);
}

function bareCases(decl) { return decl.orderedCases.filter(c => !decl.payloads.has(c)); }

function valueKey(v) {
    switch (v.k) {
        case K.null: return 'n';
        case K.bool: return v.v ? 't' : 'f';
        case K.int: return 'i' + v.v;
        case K.double: return 'd' + (v.v === 0 ? '0' : String(v.v));
        case K.string: return 's' + JSON.stringify(v.v);
        case K.list: return 'l[' + v.v.map(valueKey).join(',') + ']';
        case K.record: return 'r{' + v.v.shape.keys.map((k, i) => JSON.stringify(k) + ':' + valueKey(v.v.values[i])).join(',') + '}';
        case K.spans: return 'p' + v.key;
    }
    return '?';
}

function instrKey(i) {
    switch (i.$) {
        case 'push': return 'P' + valueKey(i._0);
        case 'field': return 'F' + JSON.stringify(i._0.name);
        case 'makeRecord': return 'R' + JSON.stringify(i._0.keys);
        case 'index': return 'X';
        case 'unary': case 'binary': return i.$ + i._0.rawValue;
        case 'shortCircuit': return 'S' + i._0.rawValue + ':' + i._1;
        case 'call': return 'C' + i._0.rawValue + ':' + i._1;
        case 'each': return 'E' + i._0.rawValue + ':' + i._1 + ':' + i._2;
        case 'localField': return 'LF' + i._0 + ':' + JSON.stringify(i._1.name);
        case 'localIndex': return 'LI' + i._0 + ':' + i._1;
        default: return i.$ + ':' + (i._0 ?? '') + ':' + (i._1 ?? '');
    }
}
function codeKey(code) { return code.map(instrKey).join('|'); }

function sameLiteral(a, b) {
    if (a.k === K.string && b.k === K.string) return LoomCompiler.identicalSource(a.v, b.v);
    if (a.k === K.list && b.k === K.list) {
        if (a.v.length !== b.v.length) return false;
        for (let i = 0; i < a.v.length; i++) if (!sameLiteral(a.v[i], b.v[i])) return false;
        return true;
    }
    if (a.k === K.record && b.k === K.record) {
        const x = a.v, y = b.v;
        if (x.keys.length !== y.keys.length) return false;
        for (let i = 0; i < x.keys.length; i++) if (x.keys[i] !== y.keys[i]) return false;
        for (let i = 0; i < x.values.length; i++) if (!sameLiteral(x.values[i], y.values[i])) return false;
        return true;
    }
    return a.equals(b);
}

function sameCode(lhs, rhs) {
    if (lhs.length !== rhs.length) return false;
    for (let i = 0; i < lhs.length; i++) {
        const x = lhs[i], y = rhs[i];
        if (x.$ === 'push' && y.$ === 'push') {
            if (!sameLiteral(x._0, y._0)) return false;
        } else if (!Instr.equals(x, y)) {
            return false;
        }
    }
    return true;
}

function structKey(x) {
    if (x === null || x === undefined) return 'n';
    switch (typeof x) {
        case 'number': return 'N' + (x === 0 ? '0' : String(x));
        case 'string': return JSON.stringify(x);
        case 'boolean': return x ? 'T' : 'F';
    }
    if (Array.isArray(x)) return '[' + x.map(structKey).join(',') + ']';
    if (x instanceof Value) return 'V' + valueKey(x);
    if (x instanceof Action) return 'A' + (x.exclusive ? 'x' : '-') + (x.isAsync ? 'a' : '-') + structKey(x.ops);
    if (typeof x.$ !== 'string' && typeof x.rawValue !== 'undefined' && typeof x.name === 'string') return 'E' + x.name;
    if (typeof x.$ === 'string') {
        let out = '{' + x.$;
        for (const k of Object.keys(x).sort()) if (k !== '$') out += ';' + k + '=' + structKey(x[k]);
        return out + '}';
    }
    let out = '{';
    for (const k of Object.keys(x).sort()) out += k + '=' + structKey(x[k]) + ';';
    return out + '}';
}

const LEADING_WHITESPACE = /^[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]*/;

export class PreparedPrelude {
    constructor(source) {
        this.appended = null;
        this.appendedFamilies = new Set();
        if (source === undefined) {
            this.core = null;
            this.families = null;
            return;
        }
        const bundle = LoomPreludeBundle.init$_(source);
        if (bundle === null) {
            this.core = LoomCompiler.PreludeParts.parse(source, 0);
            this.families = null;
            return;
        }
        const cache = PreludeSectionCache.shared;
        const coreSection = cache.section('', 0, bundle.core);
        this.core = coreSection.parts();
        this.families = new PreludeFamilyIndex(coreSection, bundle.families.map((element, offset) => cache.section(element.name, offset + 1, element.text)));
    }

    clone() {
        const copy = new PreparedPrelude();
        copy.core = clonePreludeParts(this.core);
        copy.families = this.families;
        copy.appended = this.appended === null ? null : clonePreludeParts(this.appended);
        copy.appendedFamilies = new Set(this.appendedFamilies);
        return copy;
    }

    appending(source) {
        const parts = LoomCompiler.PreludeParts.parse(source, 0);
        for (const duplicate of parts.types.keys()) {
            if (this.declaresType(duplicate)) throw new CompileError(`duplicate type ${duplicate}`, 1, 1);
        }
        const result = this.clone();
        const families = this.families;
        if (families === null) {
            result.core.add(parts);
            return result;
        }
        if (result.appended !== null) {
            result.appended.add(parts);
        } else {
            result.appended = parts;
        }
        families.collect(source, result.appendedFamilies);
        return result;
    }

    declaresType(name) {
        if (this.core.types.has(name) || (this.appended !== null && this.appended.types.has(name))) return true;
        const families = this.families;
        if (families === null) return false;
        const index = families.owner.get(name);
        if (index === undefined) return false;
        try {
            return families.families[index].parts().types.has(name);
        } catch {
            return false;
        }
    }

    get familyNames() { return this.families?.names ?? []; }

    families$referencing(texts) {
        const families = this.families;
        if (families === null) return [];
        return families.needed(texts, this.appendedFamilies).map(i => ({ name: families.families[i].name, text: families.families[i].text }));
    }

    resolved(texts) {
        const families = this.families;
        if (families === null) return this.core;
        const parts = clonePreludeParts(this.core);
        for (const index of families.needed(texts, this.appendedFamilies)) parts.add(families.families[index].parts());
        if (this.appended !== null) parts.add(this.appended);
        return parts;
    }
}

function clonePreludeParts(p) {
    return p.clone();
}

export class PreludeCache {
    constructor(capacity = 1) {
        this.capacity = Math.max(1, capacity);
        this.entries = [];
    }

    prepare(source) {
        const index = this.entries.findIndex(e => LoomCompiler.identicalSource(e.source, source));
        if (index >= 0) {
            const [entry] = this.entries.splice(index, 1);
            this.entries.unshift(entry);
            return entry.prelude;
        }
        const prelude = new PreparedPrelude(source);
        this.entries.unshift({ source, prelude });
        if (this.entries.length > this.capacity) this.entries.length = this.capacity;
        return prelude;
    }
}

export class LoomCompiler {
    static preludeBase = 2 ** 40;
    static PreparedPrelude = PreparedPrelude;
    static PreludeCache = PreludeCache;

    static compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings(source, prelude = null, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, theme = null, warnings = null) {
        if (prelude instanceof PreparedPrelude) {
            return LoomCompiler.compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings$PreparedPrelude(source, prelude, libraries, trust, resources, modules, sourceID, theme, warnings);
        }
        return LoomCompiler.compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings$String(source, prelude, libraries, trust, resources, modules, sourceID, theme, warnings);
    }

    static compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings$String(source, prelude = null, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, theme = null, warnings = null) {
        return LoomCompiler.compileDocument(source, () => (prelude === null || prelude === undefined ? null : new PreparedPrelude(prelude)), libraries, trust,
            resources, modules, sourceID, theme, warnings, false).document;
    }

    static compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings$PreparedPrelude(source, prelude, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, theme = null, warnings = null) {
        return LoomCompiler.compileDocument(source, () => prelude, libraries, trust, resources, modules, sourceID, theme, warnings, false).document;
    }

    static compile(source, prelude = null, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, theme = null, warnings = null) {
        return LoomCompiler.compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings(source, prelude, libraries, trust, resources, modules, sourceID, theme, warnings);
    }

    static compile$_$prelude$libraries$resources$modules$sourceID$moduleParseCache(source, prelude, libraries, resources, modules, sourceID, moduleParseCache) {
        return LoomCompiler.compileDocument(source, () => prelude, libraries, LoomTrust.app, resources, modules, sourceID, null, null, false, moduleParseCache).document;
    }

    static compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings$localizationReferences(source, prelude, libraries, trust, resources, modules, sourceID = null, theme, warnings, localizationReferences) {
        return LoomCompiler.compileDocument(source, () => prelude, libraries, trust,
            resources, modules, sourceID, theme, warnings,
            false, null, localizationReferences).document;
    }

    static compileWithSourceMap$_$prelude$libraries$trust$resources$modules$sourceID$warnings(source, prelude = null, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, warnings = null) {
        return LoomCompiler.compileDocument(source, () => (prelude === null || prelude === undefined ? null : new PreparedPrelude(prelude)), libraries, trust,
            resources, modules, sourceID, null, warnings, true);
    }

    static compileWithSourceMap$_$prelude$preludeCache$libraries$trust$resources$modules$sourceID$warnings(source, prelude, preludeCache, libraries = null, trust = LoomTrust.app, resources = null, modules = null, sourceID = null, warnings = null) {
        return LoomCompiler.compileWithSourceMap$_$prelude$preludeCache$libraries$trust$resources$modules$sourceID$moduleParseCache$warnings(source, prelude, preludeCache, libraries, trust,
            resources, modules, sourceID, null, warnings);
    }

    static compileWithSourceMap$_$prelude$preludeCache$libraries$trust$resources$modules$sourceID$moduleParseCache$warnings(source, prelude, preludeCache, libraries, trust, resources = null, modules, sourceID, moduleParseCache, warnings) {
        return LoomCompiler.compileDocument(source, () => (prelude === null || prelude === undefined ? null : preludeCache.prepare(prelude)), libraries, trust,
            resources, modules, sourceID, null, warnings, true,
            moduleParseCache);
    }

    static compileDocument(source, preparePrelude, libraries, trust, resources, modules = null, sourceID = null, theme = null, warnings, includesSourceMap, moduleParseCache = null, localizationReferences = null) {
        if (!(trust === LoomTrust.app || utf8Count(source) <= LoomRuntimeLimits.sourceBytes)) {
            throw new CompileError('source is larger than 1 MiB', 1, 1);
        }
        const lexer = new Lexer(source);
        const tokens = lexer.documentTokens();
        const parser = new Parser(tokens, includesSourceMap);
        let file = parser.file();
        const sourceIsModule = file.isModule;
        let graph = null;
        let referencing = [source];
        if (file.moduleImports.length !== 0) {
            const first = file.moduleImports[0];
            const builtinOnly = file.moduleImports.every(m => LoomBuiltinModules.isBuiltin(m.path));
            const resolver = modules ?? (builtinOnly ? LoomBuiltinModules.noFiles : null);
            if (resolver === null || resolver === undefined) throw new CompileError('module imports require a resolver', first.loc.line, first.loc.column);
            const linker = ModuleGraph.Linker.init$resolver$entry(resolver, file);
            if (trust === LoomTrust.app && moduleParseCache != null) {
                linker.parseModule = input => moduleParseCache.parse(input);
            }
            const [linked, linkedGraph] = linker.link(sourceID);
            file = linked;
            graph = linkedGraph;
            referencing = referencing.concat(linker.texts);
        }
        let opaquePreludeScreens = new Set();
        let preludeTypesOnly = false;
        let preludeFamilies = [];
        const prepared = preparePrelude();
        if (prepared !== null && prepared !== undefined) {
            const prelude = prepared.resolved(referencing);
            preludeFamilies = prepared.familyNames;
            if (graph !== null) graph.prelude = prelude.components;
            if (prelude.components.size !== 0) {
                opaquePreludeScreens = new Set([...Codegen.opaqueScreens].filter(n => prelude.components.has(n) && !file.components.has(n)));
                const merged = new Map(prelude.components);
                for (const [name, component] of file.components) merged.set(name, component);
                file.components = merged;
            }
            if (prelude.types.size !== 0) {
                preludeTypesOnly = file.types.size === 0;
                const merged = new Map(file.types);
                for (const [name, type] of prelude.types) if (!merged.has(name)) merged.set(name, type);
                file.types = merged;
            }
            const declared = new Set([...file.functions.map(f => f.name), ...file.actionFunctions.keys()]);
            const preludeFunctions = prelude.functions$reachableFrom(referencing);
            if (preludeFunctions.length !== 0) {
                file.functions = file.functions.slice();
                file.functionTypes = new Map(file.functionTypes);
                file.funcBindings = new Map(file.funcBindings);
            }
            for (const fn of preludeFunctions) {
                if (declared.has(fn.name)) {
                    const local = file.functions.find(f => f.name === fn.name)?.loc ?? file.actionFunctions.get(fn.name)?.loc ?? null;
                    throw new CompileError(`func ${fn.name} has the name of a prelude func; rename it`, local?.line ?? 1, local?.column ?? 1);
                }
                file.functions.push(fn);
                const types = prelude.functionTypes.get(fn.name);
                if (types !== undefined) file.functionTypes.set(fn.name, types);
                const bindings = prelude.funcBindings.get(fn.name);
                if (bindings !== undefined) file.funcBindings.set(fn.name, bindings);
                if (graph !== null) {
                    for (const module of graph.sources.keys()) {
                        let visible = graph.visible.get(module);
                        if (visible?.get(fn.name) !== undefined) continue;
                        if (visible === undefined) graph.visible.set(module, visible = new Map());
                        visible.set(fn.name, fn.name);
                    }
                }
            }
            if (prelude.constants.length !== 0) {
                const linked = graph ?? new ModuleGraph();
                linked.prelude = prelude.components;
                linked.addPreludeConstants(prelude.constants);
                graph = linked;
            }
        }
        const gen = new Codegen(file, includesSourceMap);
        gen.opaquePreludeScreens = opaquePreludeScreens;
        gen.preludeFamilies = preludeFamilies;
        gen.preludeTypesOnly = preludeTypesOnly;
        gen.modules = graph;
        gen.libraries = libraries ?? LoomLibraries.standard;
        gen.trust = trust;
        gen.resources = resources ?? null;
        gen.moduleResolver = modules ?? null;
        gen.sourceID = sourceID ?? null;
        gen.collectsWarnings = warnings != null;
        gen.lintsUnscrolledLists = warnings != null && belowApp(trust);
        gen.themeVocabulary = theme ?? null;
        if (localizationReferences != null) localizationReferences(LoomSourceIndex.scan(tokens).strings);
        let document;
        try {
            document = gen.run(sourceIsModule);
        } catch (error) {
            if (error instanceof CompileError && error.isViewlessModule && warnings != null) {
                lexer.warnings.concat(parser.warnings).forEach(w => warnings(w));
            }
            throw error;
        }
        gen.recorder.symbols.documentFunctions = gen.documentFunctionTable();
        document.symbols = gen.recorder.symbols;
        if (belowApp(trust)) {
            if (!(document.sources.length <= LoomRuntimeLimits.sourceSubscriptions)) {
                throw new CompileError('too many source subscriptions', 1, 1);
            }
        }
        if (warnings != null) {
            lexer.warnings.forEach(w => warnings(w));
            parser.warnings.forEach(w => warnings(w));
            gen.warnings.forEach(w => warnings(w));
        }
        const map = new Map();
        if (gen.sourceMap !== null) {
            for (const [node, start] of gen.sourceMap) {
                const end = file.spans.get(start);
                if (end !== undefined && end !== null && end > start) map.set(node, new Range(start, end));
            }
        }
        return { document, sourceMap: map };
    }

    static compileToData(source) {
        return LoomCompiler.compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings(source).encoded();
    }

    static identicalSource(cached, source) {
        return cached === source;
    }
}

export class SymbolRecorder {
    constructor() {
        this.symbols = new LoomDebugSymbols();
        this.function = null;
        this.call = -1;
        this.callSites = [];
    }

    enter(name, site) {
        const outer = this.call;
        this.symbols.calls.push(new LoomSymbol(name, LoomSymbol.Kind.component, site, outer));
        this.call = this.symbols.calls.length - 1;
        return outer;
    }
}

let constantScope = null;

export class Scope {
    static Reference = Object.freeze({
        local: index => ({ $: 'local', _0: index }),
        parameter: (expression, scope) => ({ $: 'parameter', _0: expression, _1: scope }),
    });

    static get constantScope() { return (constantScope ??= new Scope(null)); }

    constructor(parent, module = 0, inComponent = false) {
        this.parent = parent ?? null;
        this.locals = new Map();
        this.localTypes = new Map();
        this.params = new Map();
        this.componentSlots = null;
        this.componentCall = null;
        this.caller = null;
        this.mutables = new Set();
        this.lets = new Set();
        this.module = this.parent !== null ? this.parent.module : module;
        this.inComponent = this.parent !== null ? this.parent.inComponent : inComponent;
        this.localCount = this.parent !== null ? this.parent.localCount : 0;
        this.depth = (this.parent !== null ? this.parent.depth : 0) + 1;
    }

    lookupType(name) {
        const type = this.localTypes.get(name);
        if (type !== undefined && type !== null) return type;
        if (this.locals.has(name)) return LoomType.unknown;
        if (this.params.has(name)) return null;
        return this.parent !== null ? this.parent.lookupType(name) : null;
    }

    lookupReference(name) {
        const local = this.locals.get(name);
        if (local !== undefined) return Scope.Reference.local(local);
        const parameter = this.params.get(name);
        if (parameter !== undefined) return Scope.Reference.parameter(parameter[0], parameter[1]);
        if (this.parent !== null) return this.parent.lookupReference(name);
        if (this.caller === null) return null;
        const index = this.caller.lookupLocal(name);
        return index === null ? null : Scope.Reference.local(index);
    }

    lookupLocal(name) {
        const reference = this.lookupReference(name);
        if (reference === null || reference.$ !== 'local') return null;
        return reference._0;
    }

    declaresOwn(name) {
        if (this.locals.has(name) || this.params.has(name)) return true;
        return this.parent !== null ? this.parent.declaresOwn(name) : false;
    }

    declaresLet(name) {
        if (this.lets.has(name)) return true;
        if (this.locals.has(name) || this.params.has(name)) return false;
        return this.parent !== null ? this.parent.declaresLet(name) : false;
    }

    lookupParam(name) {
        if (this.locals.has(name)) return null;
        const p = this.params.get(name);
        if (p !== undefined) return p;
        return this.parent !== null ? this.parent.lookupParam(name) : null;
    }

    get slotsInScope() { return this.componentSlots ?? (this.parent !== null ? this.parent.slotsInScope : null); }

    get callInScope() { return this.componentCall ?? (this.parent !== null ? this.parent.callInScope : null); }

    lookupMutable(name) {
        const l = this.locals.get(name);
        if (l !== undefined) return this.mutables.has(name) ? l : null;
        if (this.params.has(name)) return null;
        return this.parent !== null ? this.parent.lookupMutable(name) : null;
    }

    bindLocal(name, mutable = false, isLet = false) {
        if (isLet) this.lets.add(name); else this.lets.delete(name);
        this.params.delete(name);
        this.locals.set(name, this.localCount);
        this.localCount += 1;
        if (mutable) this.mutables.add(name); else this.mutables.delete(name);
    }

    defaultArgumentScope(expression) {
        switch (expression.$) {
            case 'literal': case 'enumCase':
                return Scope.constantScope;
            case 'list':
                if (expression._0.length === 0) return Scope.constantScope;
            default: {
                const scope = new Scope(null, this.module);
                scope.localCount = this.localCount;
                scope.params = new Map(this.params);
                scope.localTypes = new Map(this.localTypes);
                return scope;
            }
        }
    }

    bindConstant(name, value) {
        this.locals.delete(name);
        this.mutables.delete(name);
        this.params.set(name, [ExprAST.literal(value), Scope.constantScope]);
    }
}

let paddingLabelsCache = null;
let marginLabelsCache = null;
let inputKindsCache = null;
let keptOnTransparentCache = null;
let accessibilityLabelsCache = null;
let counterLabelsCache = null;
let noFocusedFieldCache = null;

const platformerLabels = new Set(['speed', 'acceleration', 'airControl', 'jumpHeight', 'coyote', 'buffer', 'slope', 'airJumps', 'keys', 'snap', 'fallGravity', 'lowJumpGravity', 'maxFall']);
const deformableLabels = new Set(['pressure', 'compressibility', 'stiffness', 'particles', 'tear', 'pinned', 'material', 'category', 'mask', 'breakImpulse', 'drag']);

export class Codegen {
    constructor(file, includesSourceMap) {
        this.file = file;
        const indices = new Map();
        file.functions.forEach((f, offset) => { if (!indices.has(f.name)) indices.set(f.name, offset); });
        this.pureDeclarationIndices = indices;
        this.textureSourceIDs = new Set();
        this.dynamicTextureSource = false;
        this.analyzedShaders = new Map();
        this.nodes = [];
        this.exprs = [];
        this.exprIndex = new Map();
        this.actions = [];
        this.actionIndices = new Map();
        this.indexedActionCount = 0;
        this.slots = new Map();
        this.focusSlot = null;
        this.expansionDepth = 0;
        this.sourceMap = includesSourceMap ? new Map() : null;
        this.libraries = LoomLibraries.standard;
        this.trust = LoomTrust.app;
        this.functions = [];
        this.modules = null;
        this.constantStack = new Set();
        this.moduleValues = new Map();
        this.userFunctions = new Map();
        this.inlineBodies = new Map();
        this.inlining = new Set();
        this.inlineDepth = 0;
        this.inlineEnabled = true;
        this.emittedModuleConstant = false;
        this.preludeTypesOnly = false;
        this.unrolling = 0;
        this.resolvedActionFunctions = new Map();
        this.pendingCPSActions = [];
        this.generatedActionCount = 0;
        this.asyncTempCounter = 0;
        this.loweredExpressions = new Map();
        this.foldable = new Map();
        this.jsonSchemas = new Map();
        this.resources = null;
        this.vectors = [];
        this.vectorIndex = new Map();
        this.warnings = [];
        this.collectsWarnings = false;
        this.dynamicRepeatWarnings = new Map();
        this.lintsUnscrolledLists = false;
        this.unscrolledLists = new Map();
        this.constantRepeatSlots = new Map();
        this.lintedPadding = new Set();
        this.lintedTransparent = new Set();
        this.opaquePreludeScreens = new Set();
        this.jointSources = new Map();
        this.in3D = false;
        this.panel3D = false;
        this.voxelCache = new Map();
        this.gameAssetCache = new Map();
        this.order = new Map();
        this.moduleResolver = null;
        this.sourceID = null;
        this.foldExceeded = false;
        this.themeVocabulary = null;
        this.lintedTheme = new Set();
        this.recorder = new SymbolRecorder();
        this.preludeFamilies = [];
    }

    site(l, module) {
        let file;
        const source = module !== 0 ? this.modules?.sources.get(module) : undefined;
        if (module !== 0 && source !== undefined && source !== null) {
            file = source;
        } else if (l.offset >= LoomCompiler.preludeBase) {
            file = LoomCompiler.preludeFile(l.offset, this.preludeFamilies);
        } else {
            file = this.sourceID;
        }
        return new LoomSourceSite(file ?? null, l.line, l.column);
    }

    static displayName(name) {
        if (!name.startsWith('@')) return name;
        const dot = name.indexOf('.');
        if (dot < 0) return name;
        return name.slice(dot + 1);
    }

    documentFunctionTable() {
        const table = new Map();
        const add = (name, fn) => {
            const shown = Codegen.displayName(name);
            if (shown === name || !table.has(shown)) table.set(shown, fn);
        };
        for (const [name, types] of this.file.functionTypes) if (types.isHigherOrder) add(name, LoomDocumentFunction.higherOrder);
        for (const [name, action] of this.resolvedActionFunctions) add(name, LoomDocumentFunction.action(action.isAsync));
        for (const [name, fn] of this.userFunctions) add(name, LoomDocumentFunction.pure(fn.index, fn.arity));
        return table;
    }

    noteFunction(name, index, l) {
        this.recorder.function = name;
        this.recorder.symbols.exprs.set(index, new LoomSymbol(Codegen.displayName(name), LoomSymbol.Kind.function, this.site(l, this.modules?.origins.get(name) ?? 0)));
    }

    noteLambda(ref, what, l, module) {
        if (this.recorder.symbols.exprs.has(ref)) return;
        const owner = this.recorder.function !== null ? Codegen.displayName(this.recorder.function) : 'view';
        this.recorder.symbols.exprs.set(ref, new LoomSymbol(`${what} in ${owner}`, LoomSymbol.Kind.lambda, this.site(l, module)));
    }

    hostFunction(name, argc, kind, l, module = 0) {
        const dot = name.indexOf('.');
        const library = dot < 0 ? name : name.slice(0, dot);
        const visible = this.modules?.visible.get(module);
        if (visible !== undefined && visible !== null && [...visible.keys()].some(k => k.startsWith(library + '.'))) {
            throw this.error(`${name} is not a function ${library} exports: a module exports pure functions only, whose body is an expression or lets and ifs where every path returns`, l);
        }
        const imports = this.modules?.imports.get(module) ?? this.file.imports;
        if (!imports.has(library)) throw this.error(`add \`import ${library}\` to use ${name}`, l);
        if (!this.libraries.libraries.has(library)) throw this.error(`unknown library ${library}`, l);
        const f = this.libraries.function$_$kind(name, kind);
        if (f === null) {
            const other = this.libraries.function$_(name);
            if (other === null) throw this.error(`unknown function ${name}`, l);
            const Kind = LoomFunction.Kind;
            if (kind === Kind.source) throw this.error(`${name} is not a source; only sources go after \`from\``, l);
            if (other.kind === Kind.source) throw this.error(`${name} is a source; use it as \`state x = initial from ${name}(…)\``, l);
            if (kind === Kind.async) throw this.error(`${name} is not async; remove \`await\``, l);
            if (kind === Kind.action && other.kind === Kind.async) throw this.error(`${name} is async; call it with \`await\``, l);
            if (kind === Kind.pure && other.kind === Kind.async) throw this.error(`${name} is async; call it with \`await\` inside an action`, l);
            if (kind === Kind.pure) throw this.error(`${name} is an action; call it in an action block`, l);
            throw this.error(`${name} returns a value; use it in an expression`, l);
        }
        if (!this.trust.allows(f.access)) throw this.error(`${name} needs ${f.access.name} access; this document is ${this.trust.name}`, l);
        const refused = this.libraries.refusal(name, f);
        if (refused !== null && refused !== undefined) throw this.error(refused, l);
        const arity = f.arity;
        if (!arity.contains(argc)) {
            throw this.error(`${f.signature} takes ${arity.lowerBound === arity.upperBound ? `${arity.lowerBound}` : `${arity.lowerBound}…${arity.upperBound}`} arguments`, l);
        }
        const i = this.functions.indexOf(name);
        if (i >= 0) return i;
        this.functions.push(name);
        return this.functions.length - 1;
    }

    pureDeclaration(name) {
        const index = this.pureDeclarationIndices.get(name);
        return index === undefined ? null : this.file.functions[index];
    }

    static literalChunk = 64;

    error(m, l) {
        return Codegen.compileError(m, l);
    }

    static compileError(m, l) {
        return new CompileError(m, l?.line ?? 0, l?.column ?? 0);
    }

    static located(error, module, modules) {
        if (error.isLocated) return error;
        const copy = cloneError(error);
        copy.isLocated = true;
        if (module !== 0 && (copy.file === null || copy.file === undefined)) copy.file = modules?.sources.get(module) ?? null;
        return copy;
    }

    static isLiteralData(expression, budget) {
        switch (expression.$) {
            case 'literal': case 'enumCase': return true;
            case 'list': {
                const items = expression._0;
                budget.value -= items.length;
                return budget.value >= 0 && items.every(i => Codegen.isLiteralData(i, budget));
            }
            case 'record': {
                const fields = expression._0;
                budget.value -= fields.length;
                return budget.value >= 0 && fields.every(f => Codegen.isLiteralData(f[1], budget));
            }
            default: return false;
        }
    }

    run(sourceIsModule) {
        const state = [];
        const global = new Scope(null);
        this.file.state.forEach((s, i) => {
            if (this.slots.has(s[0])) throw this.error(`duplicate state ${s[0]}`, s[2]);
            this.slots.set(s[0], i);
        });
        this.validateDeclarations();
        this.compileFunctions();
        const modules = this.modules;
        if (modules !== null && modules.orderedConstants.length !== 0) {
            const functionsUseConstants = this.emittedModuleConstant;
            const dataBudget = { value: functionsUseConstants ? 0 : this.exprs.reduce((n, e) => n + e.code.length, 0) };
            let recompileFunctions = false;
            for (const name of modules.orderedConstants) {
                const entry = modules.constants.get(name);
                if (entry === undefined || entry === null) continue;
                const [expression, loc] = entry;
                const module = modules.origins.get(name) ?? 0;
                const type = modules.constantTypes.get(name);
                if (type !== undefined && type !== null) {
                    try {
                        this.validateType(type, loc);
                        this.requireType(expression, type, new Scope(null, module), loc);
                    } catch (error) {
                        if (error instanceof CompileError) throw Codegen.located(error, module, modules);
                        throw error;
                    }
                }
                const value = this.constant$_$_(expression, new Scope(null, module));
                if (value === null) {
                    throw Codegen.located(this.error(this.foldExceeded ? Codegen.foldBudgetMessage(`module let ${name}`) : 'module let needs a constant initial value', loc), module, this.modules);
                }
                this.moduleValues.set(name, value);
                if (recompileFunctions) continue;
                if (expression.$ === 'literal') continue;
                recompileFunctions = functionsUseConstants || !Codegen.isLiteralData(expression, dataBudget);
            }
            if (recompileFunctions) {
                this.exprs.length = 0;
                this.exprIndex.clear();
                this.userFunctions.clear();
                this.foldable.clear();
                this.recorder.symbols.exprs.clear();
                this.compileFunctions();
            }
        }
        for (const [name, e, l] of this.file.state) {
            const type = this.file.stateTypes.get(name);
            if (type !== undefined && type !== null) this.requireType(e, type, global, l);
            const v = this.constant$_$_(e, global);
            if (v === null) {
                throw this.error(this.foldExceeded ? Codegen.foldBudgetMessage(`state ${name}`) : `state ${name} needs a constant initial value` + (this.file.constantNames.has(name) ? '. A top-level let is a state slot; to compute a value from state, move the let inside the root view, where it is a local' : ''), l);
            }
            state.push(new StateSlot(name, v));
        }
        if (this.file.roots.length === 0) {
            throw new CompileError('no views', 0, 0, null, false, false, sourceIsModule);
        }
        const rootViews = this.views(this.file.roots, global);
        let root;
        if (rootViews.length === 1) {
            root = rootViews[0];
        } else {
            root = this.add(new Node(NodeKind.vstack, [], rootViews));
        }
        const sources = [];
        for (const s of this.file.sources) {
            const slot = this.slots.get(s.slot);
            if (slot === undefined) throw this.error(`unknown state ${s.slot}`, s.loc);
            if (sources.some(x => x.slot === slot)) throw this.error(`state ${s.slot} already has a source`, s.loc);
            const index = this.hostFunction(s.call, s.args.length, LoomFunction.Kind.source, s.loc);
            sources.push(new Source(slot, index, s.args.map(a => this.exprRef(a, global))));
        }
        const meta = new LoomRecord();
        if (this.file.shaders.length !== 0) meta.set('shaders', this.shaderTable());
        const opening = [];
        for (const m of this.file.meta) {
            const v = this.constant$_$_(m.value, global);
            if (v !== null) { meta.set(m.key, v); continue; }
            if (this.foldExceeded) throw this.error(Codegen.foldBudgetMessage(`meta ${m.key}`), m.loc);
            const index = this.exprRef(m.value, global);
            meta.set(m.key, VM.eval$_$slots$locals$env$program(this.exprs[index], state.map(s => s.initial), [], null, this.exprs));
            opening.push(ActionOp.emit(m.key, [index]));
        }
        this.writeHeader(meta);
        const handlers = [];
        if (opening.length !== 0) {
            handlers.push(new Handler(Document.openingMetaHandler, 0, this.actions.length));
            this.actions.push(new Action(opening));
        }
        for (const h of this.file.handlers) {
            if (!(h.params.length <= 16)) throw this.error(`handler ${h.name} takes at most 16 parameters`, h.loc);
            const limit = Codegen.engineHandlerParameters.get(h.name);
            if (limit !== undefined && h.params.length > limit.length) {
                throw this.error(`on ${h.name} receives at most ${limit.length} arguments: ${limit.join(', ')}`, h.loc);
            }
            const scope = new Scope(null);
            h.params.forEach((p, i) => scope.locals.set(p, i));
            scope.localCount = h.params.length;
            handlers.push(new Handler(h.name, h.params.length, this.action(h.body, scope, h.exclusive)));
        }
        if (this.dynamicRepeatWarnings.size !== 0) this.warnAboutEagerRepeats(root, Codegen.writtenSlots(this.actions));
        if (this.unscrolledLists.size !== 0) this.warnAboutUnscrolledLists(root);
        if (this.dynamicTextureSource || this.textureSourceIDs.size !== 0) {
            const indices = [];
            for (let index = 0; index < this.nodes.length; index++) {
                const hit = this.nodes[index].props.some(prop => {
                    if (prop.key !== PropKey.id) return false;
                    if (this.dynamicTextureSource) return true;
                    if (prop.value.$ === 'constant' && prop.value._0.k === K.string) return this.textureSourceIDs.has(prop.value._0.v);
                    return true;
                });
                if (hit) indices.push(index);
            }
            meta.set('shaderTextureLayers', Value.list(indices.map(i => Value.int(i))));
        }
        if (this.nodes.some(n => n.props.some(p => p.key === PropKey.pixelSnap))) meta.set('pixelSnap', Value.true);
        if (this.focusSlot !== null) state.push(new StateSlot(Codegen.focusedFieldSlotName, Codegen.noFocusedField));
        return new Document(this.file.title, state, this.exprs, this.actions, this.nodes, root, this.functions, handlers, sources, meta, this.vectors);
    }

    static headerMeta = new Set(['requires', 'libraries']);

    writeHeader(meta) {
        for (const requirement of this.file.requirements) {
            if (requirement.name !== 'account' && !this.slots.has(requirement.name)) {
                throw this.error(`requires ${requirement.name} needs \`state ${requirement.name} = …\`: a document requires \`account\` or its own state slots`, requirement.loc);
            }
        }
        if (this.file.requirements.length !== 0) meta.set('requires', Value.list(this.file.requirements.map(r => Value.string(r.name))));
        const imported = new Set(this.file.imports);
        if (this.modules != null) for (const set of this.modules.imports.values()) for (const name of set) imported.add(name);
        const bound = [...imported].filter(name => this.libraries.libraries.get(name)?.binding != null).sort(compareStrings);
        if (bound.length !== 0) meta.set('libraries', Value.list(bound.map(Value.string)));
    }

    compileFunctions() {
        let pureFunctions = this.file.functions.slice();
        this.resolvedActionFunctions = new Map(this.file.actionFunctions);
        for (const [name, action] of this.file.actionReadings) if (this.callsAction(name)) this.resolvedActionFunctions.set(name, action);
        pureFunctions = pureFunctions.filter(f => !this.resolvedActionFunctions.has(f.name));
        if (this.resolvedActionFunctions.size !== 0) {
            const knownPure = new Set(pureFunctions.map(f => f.name));
            const waiting = new Map();
            const ready = [];
            for (const [name, action] of this.file.actionFunctions) {
                if (action.isAsync || action.body.length !== 1) continue;
                const statement = action.body[0];
                switch (statement.$) {
                    case 'host': {
                        const callee = statement._0;
                        if (this.libraries.function$_$kind(callee, LoomFunction.Kind.pure) !== null && this.libraries.function$_$kind(callee, LoomFunction.Kind.action) === null) {
                            ready.push(name);
                        }
                        break;
                    }
                    case 'callAction': {
                        const callee = statement.name;
                        const linked = this.modules !== null ? this.modules.symbol(callee, this.modules.origins.get(name) ?? 0) : callee;
                        if (Builtin.named(callee) !== null || EachOp.named(callee) !== null || knownPure.has(linked)) {
                            ready.push(name);
                        } else if (this.file.actionFunctions.has(linked)) {
                            if (!waiting.has(linked)) waiting.set(linked, []);
                            waiting.get(linked).push(name);
                        }
                        break;
                    }
                    default:
                        break;
                }
            }
            while (ready.length !== 0) {
                const name = ready.pop();
                const action = this.resolvedActionFunctions.get(name);
                if (action === undefined) break;
                this.resolvedActionFunctions.delete(name);
                const statement = action.body[0];
                switch (statement.$) {
                    case 'host':
                        pureFunctions.push({ name, params: action.params, body: ExprAST.call(statement._0, statement._1, statement._2), loc: action.loc });
                        break;
                    case 'callAction':
                        pureFunctions.push({ name, params: action.params, body: ExprAST.call(statement.name, statement.args, statement.loc), loc: action.loc });
                        break;
                    default:
                        break;
                }
                const callers = waiting.get(name);
                if (callers !== undefined) {
                    waiting.delete(name);
                    ready.push(...callers);
                }
            }
        }
        pureFunctions.sort((a, b) => (a.loc.offset < b.loc.offset ? -1 : b.loc.offset < a.loc.offset ? 1 : 0));
        for (const name of [...this.resolvedActionFunctions.keys()]) {
            if ((this.modules?.origins.get(name) ?? 0) !== 0) this.resolvedActionFunctions.delete(name);
        }
        for (const [, af] of this.resolvedActionFunctions) {
            if (!(Builtin.named(af.name) === null && EachOp.named(af.name) === null)) throw this.error(`func ${af.name} has the name of a built-in function`, af.loc);
        }
        const notHigherOrder = f => this.file.functionTypes.get(f.name)?.isHigherOrder !== true;
        for (const f of pureFunctions) {
            if (!notHigherOrder(f)) continue;
            const builtin = Builtin.named(f.name);
            const each = EachOp.named(f.name);
            if (!(!(builtin !== null && builtin.rawValue < Builtin.unique.rawValue) && (each === null || each === EachOp.groupBy))) {
                throw Codegen.located(this.error(`func ${f.name} has the name of a built-in function`, f.loc), this.modules?.origins.get(f.name) ?? 0, this.modules);
            }
            this.userFunctions.set(f.name, { index: this.exprs.length, arity: f.params.length });
            this.exprs.push(new Expr([Instr.push(Value.null)]));
        }
        for (const f of pureFunctions) {
            if (!notHigherOrder(f) || (this.file.funcBindings.get(f.name) ?? []).length !== 0) continue;
            const module = this.modules?.origins.get(f.name) ?? 0;
            if (this.inlineCandidate(f.body, module)) this.inlineBodies.set(f.name, new InlineBody(f.params, f.body, module));
        }
        for (const f of pureFunctions) {
            if (!notHigherOrder(f)) continue;
            const slot = this.userFunctions.get(f.name);
            if (slot === undefined) continue;
            const index = slot.index;
            this.noteFunction(f.name, slot.index, f.loc);
            try {
                this.exprs[index] = new Expr(this.functionCode(f));
                if (this.exprs[index].code.length > 4096) {
                    this.inlineEnabled = false;
                    try {
                        this.exprs[index] = new Expr(this.functionCode(f));
                    } finally {
                        this.inlineEnabled = true;
                    }
                }
            } catch (error) {
                if (error instanceof CompileError) throw Codegen.located(error, this.modules?.origins.get(f.name) ?? 0, this.modules);
                throw error;
            }
        }
        this.recorder.function = null;
    }

    callsAction(name, visited = new Set()) {
        const fn = this.file.actionReadings.get(name) ?? this.file.actionFunctions.get(name);
        if (visited.has(name) || fn === undefined) return false;
        if (!(this.file.actionReadings.has(name) || fn.isSingleCall)) return true;
        const last = fn.body.at(-1);
        switch (last?.$) {
            case 'host':
                return this.libraries.function$_$kind(last._0, LoomFunction.Kind.action) !== null;
            case 'callAction':
                return !fn.params.includes(last.name) && this.callsAction(last.name, new Set([...visited, name]));
            case 'emit': case 'append': case 'remove': case 'toggle': case 'cancelTimer': {
                const body = this.pureDeclaration(name)?.body;
                if (!(body != null && body.$ === 'call')) return true;
                const callee = body._0, args = body._1;
                return this.pureDeclaration(this.modules?.symbol(callee, 0) ?? callee) == null && this.enumConstructor(callee, args, new Scope(null)) === null;
            }
            default:
                return false;
        }
    }

    functionCode(f) {
        const scope = new Scope(null, this.modules?.origins.get(f.name) ?? 0);
        for (const p of f.params) scope.bindLocal(p);
        const types = this.file.functionTypes.get(f.name) ?? null;
        if (types !== null) scope.localTypes = new Map(types.parameters);
        const bindings = this.file.funcBindings.get(f.name) ?? [];
        let code = [];
        if (bindings.length === 0) {
            if (types !== null && types.result != null) this.requireType(f.body, types.result, scope, f.loc);
            this.emit(f.body, scope, code);
        } else {
            if (!(f.params.length + bindings.length <= 64)) throw this.error(`func ${f.name} has too many local bindings (max 64)`, f.loc);
            code = [Instr.frame(f.params.length + bindings.length)];
            this.emitPureBindings(bindings, f.body, types?.result ?? null, types?.generics ?? new Set(), scope, f.loc, code);
        }
        return code;
    }

    emitPureBindings(bindings, body, resultType, generics, scope, loc, code) {
        let current = scope;
        for (const binding of bindings) {
            const declared = binding.type ?? null;
            if (declared !== null) {
                this.validateType(declared, binding.loc, generics);
                this.requireType(binding.value, declared, current, binding.loc);
            }
            this.emit(binding.value, current, code);
            const inner = new Scope(current);
            code.push(Instr.store(current.localCount));
            inner.bindLocal(binding.name);
            setOpt(inner.localTypes, binding.name, declared ?? (this.checksTypes ? this.typeOf(binding.value, current) : null));
            current = inner;
        }
        if (resultType !== null && resultType !== undefined) this.requireType(body, resultType, current, loc);
        this.emit(body, current, code);
    }

    isFoldable(f) {
        const known = this.foldable.get(f);
        if (known !== undefined) return known;
        const visited = new Set([f]);
        const pending = [f];
        while (pending.length !== 0) {
            const current = pending.pop();
            for (const i of this.exprs[current].code) {
                let callee;
                switch (i.$) {
                    case 'slot': case 'host':
                        this.foldable.set(f, false);
                        return false;
                    case 'call':
                        if (i._0.requiresEnvironment) {
                            this.foldable.set(f, false);
                            return false;
                        }
                        continue;
                    case 'apply': case 'each':
                        callee = i.$ === 'apply' ? i._0 : i._1;
                        break;
                    default:
                        continue;
                }
                if (this.foldable.get(callee) === false) {
                    this.foldable.set(f, false);
                    return false;
                }
                if (!this.foldable.has(callee) && !visited.has(callee)) {
                    visited.add(callee);
                    pending.push(callee);
                }
            }
        }
        for (const visitedFunction of visited) this.foldable.set(visitedFunction, true);
        return true;
    }

    lowestCapture(f, depth = 0) {
        if (!(depth < VM.callDepthLimit && f < this.exprs.length)) return Int.max;
        let low = this.exprs[f].lowestLocal;
        for (const i of this.exprs[f].code) {
            if (i.$ === 'each') {
                const inner = this.lowestCapture(i._1, depth + 1);
                if (inner < i._2) low = Math.min(low, inner);
            }
        }
        return low;
    }

    lambda(op, fn, element, scope, l) {
        const base = scope.localCount;
        if (!(base + op.frame <= Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, l);
        const resolved = this.closure$_$in(fn, scope);
        const inner = new Scope(resolved?.scope ?? scope);
        inner.localCount = base;
        let params;
        let body;
        const target = resolved?.expression ?? fn;
        if (target.$ === 'lambda') {
            const p = target._0;
            if (!(p.length <= op.frame)) throw this.error(`this lambda takes at most ${op.frame} parameters`, l);
            params = p;
            body = target._1;
        } else if (target.$ === 'literal' && target._0.k === K.string) {
            params = ['@item'];
            body = ExprAST.field(ExprAST.ident('@item', l), target._0.v, null);
        } else {
            throw this.error('expected a lambda like x => x.value', l);
        }
        for (const p of params) inner.bindLocal(p);
        const itemIndex = op === EachOp.reduce ? 1 : 0;
        if (itemIndex < params.length) setOpt(inner.localTypes, params[itemIndex], element);
        if (itemIndex + 1 < params.length) inner.localTypes.set(params[itemIndex + 1], LoomType.named('int'));
        inner.localCount = base + op.frame;
        const ref = this.exprRef(body, inner);
        this.noteLambda(ref, `${op.name} lambda`, l, scope.module);
        return Instr.each(op, ref, base);
    }

    add(n) {
        this.nodes.push(n);
        if (this.recorder.call >= 0) this.recorder.symbols.nodeCalls.set(this.nodes.length - 1, this.recorder.call);
        return this.nodes.length - 1;
    }

    static get maxLocals() { return LoomRuntimeLimits.actionLocals; }

    views(list, scope) {
        try {
            return this.viewNodes(list, scope);
        } catch (error) {
            if (error instanceof CompileError) throw Codegen.located(error, scope.module, this.modules);
            throw error;
        }
    }

    viewNodes(list, scope) {
        let out = [];
        let i = 0;
        while (i < list.length) {
            if (list[i].$ !== 'local') {
                if (list.length === 1) return this.view(list[i], scope);
                out = out.concat(this.view(list[i], scope));
                i += 1;
                continue;
            }
            const inner = new Scope(scope);
            const props = [];
            while (i < list.length && list[i].$ === 'local' && props.length < 64) {
                const local = list[i];
                const name = local._0, e = local._1, l = local._2, declaredType = local._3 ?? null;
                if (declaredType !== null) {
                    this.validateType(declaredType, l);
                    this.requireType(e, declaredType, inner, l);
                }
                const closure = this.closure$_$in(e, inner);
                if (closure !== null) {
                    if (props.length !== 0) break;
                    if (!(scope.depth < 128)) throw this.error('too many closure bindings', l);
                    const binding = new Scope(inner);
                    binding.params.set(name, [closure.expression, closure.scope]);
                    binding.lets.add(name);
                    out = out.concat(this.views(list.slice(i + 1), binding));
                    return out;
                }
                const inferred = declaredType ?? (this.checksTypes ? this.typeOf(e, inner) : null);
                const value = this.propValue(e, inner);
                if (value.$ === 'constant') {
                    inner.bindConstant(name, value._0);
                } else {
                    if (!(inner.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, l);
                    props.push(new Prop(PropKey.items, value));
                    inner.bindLocal(name);
                }
                inner.lets.add(name);
                setOpt(inner.localTypes, name, inferred);
                i += 1;
            }
            const rest = this.views(list.slice(i), inner);
            if (props.length === 0) {
                out = out.concat(rest);
            } else if (rest.length !== 0) {
                out.push(this.add(new Node(NodeKind.bind, props, rest, clampU8(scope.localCount))));
            }
            return out;
        }
        return out;
    }

    static focusedFieldName = 'focusedField';
    static focusedFieldSlotName = '$focusedField';
    static get noFocusedField() { return (noFocusedFieldCache ??= Value.string('')); }

    focusedFieldSlot() {
        if (this.focusSlot !== null) return this.focusSlot;
        const slot = this.file.state.length;
        this.focusSlot = slot;
        return slot;
    }

    modifierTargetLocals(index, callerLocals) {
        let node = this.nodes[index];
        if (node.kind !== NodeKind.bind) return callerLocals;
        while (node.children.count === 1 && this.nodes[node.children.get(0)].kind === NodeKind.bind) node = this.nodes[node.children.get(0)];
        return node.locals + node.props.length;
    }

    static get inputKinds() {
        return (inputKindsCache ??= new Set([NodeKind.textField, NodeKind.searchField, NodeKind.tokenField, NodeKind.codeField]));
    }
    static isFieldEvent(m) {
        return m.name === 'onFocus' || (m.name === 'onChange' && !m.args.some(a => a.label === 'of'));
    }

    onlyField(target, locals, modifiers) {
        if (Codegen.inputKinds.has(this.nodes[target].kind)
            || !modifiers.some(m => Codegen.isFieldEvent(m))) return null;
        const found = [];
        let repeated = false;
        const visit = (index, active, inLoop) => {
            const node = this.nodes[index];
            if (Codegen.inputKinds.has(node.kind)) {
                found.push({ index, locals: active });
                repeated = repeated || inLoop;
                return;
            }
            const inner = node.kind === NodeKind.bind ? Math.max(active, node.locals + node.props.length) : active;
            for (const child of node.children) visit(child, inner, inLoop || node.kind === NodeKind.forEach);
        };
        visit(target, locals, false);
        if (!(found.length === 1 && !repeated)) return null;
        return found[0];
    }

    modifierTarget(index) {
        const node = this.nodes[index];
        if (node.kind !== NodeKind.bind) return index;
        if (node.children.count === 1) return this.modifierTarget(node.children.get(0));
        const stack = this.add(new Node(NodeKind.vstack, [], node.children.array));
        this.nodes[index].children = new NodeChildren([stack]);
        return stack;
    }

    static writtenSlots(actions) {
        const written = new Set();
        const visit = ops => {
            for (const op of ops) {
                switch (op.$) {
                    case 'set': case 'append': case 'remove': case 'toggle': case 'setField': case 'setIndex':
                        written.add(op.slot);
                        break;
                    case 'animate':
                        visit(op.ops);
                        break;
                    case 'timer':
                        if (op.target.$ === 'state') written.add(op.target._0);
                        visit(op.ops);
                        break;
                    case 'ifElse':
                        visit(op.then);
                        visit(op.otherwise);
                        break;
                    default:
                        break;
                }
            }
        };
        for (const action of actions) visit(action.ops);
        return written;
    }

    warnAboutUnscrolledLists(root) {
        const pending = [[root, false]];
        while (pending.length !== 0) {
            const [index, scrolled] = pending.pop();
            const node = this.nodes[index];
            if (!scrolled) {
                const warning = this.unscrolledLists.get(index);
                if (warning !== undefined) this.warnings.push(warning);
            }
            const inside = scrolled || node.kind === NodeKind.scroll;
            for (const child of node.children) pending.push([child, inside]);
        }
    }

    warnAboutEagerRepeats(root, written) {
        const pending = [[root, null]];
        const warned = new Set();
        while (pending.length !== 0) {
            const [index, parent] = pending.pop();
            const node = this.nodes[index];
            const warning = this.dynamicRepeatWarnings.get(index);
            if (parent !== NodeKind.list && parent !== NodeKind.hlist && warning !== undefined) {
                const slot = this.constantRepeatSlots.get(index);
                if (slot === undefined || written.has(slot)) {
                    const key = `${warning.file ?? ''}:${warning.line}:${warning.column}`;
                    if (!warned.has(key)) {
                        warned.add(key);
                        this.warnings.push(warning);
                    }
                }
            }
            const container = node.kind.isTransparent ? parent : node.kind;
            for (const child of node.children.reversed()) pending.push([child, container]);
        }
    }

    hasStaticRepeatBound(items) {
        switch (items.$) {
            case 'list': case 'record':
                return true;
            case 'call': {
                const name = items._0, args = items._1;
                if (name === 'slice' && args.length === 3) {
                    if (args[1].$ === 'literal' && args[1]._0.k === K.int && args[2].$ === 'literal' && args[2]._0.k === K.int) return true;
                    return this.hasStaticRepeatBound(args[0]);
                }
                if ((name === 'filter' || name === 'sortBy' || name === 'map') && args.length === 2) return this.hasStaticRepeatBound(args[0]);
                return false;
            }
            case 'ternary':
                return this.hasStaticRepeatBound(items._1) && this.hasStaticRepeatBound(items._2);
            default:
                return false;
        }
    }

    view(v, scope) {
        const unrolled = this.unrolledView(v, scope);
        if (unrolled !== null && unrolled !== undefined) return unrolled;
        switch (v.$) {
            case 'local': case 'inlineFor':
                return [];
            case 'content':
                return this.expandSlot('content', [], [], scope, null);
            case 'slot':
                return this.expandSlot(v._0, v._1, v._2 ?? null, scope, v._3);
            case 'conditional': {
                const cond = v._0, then = v._1, otherwise = v._2 ?? null;
                const children = [this.add(new Node(NodeKind.group, [], this.views(then, scope)))];
                if (otherwise !== null) children.push(this.add(new Node(NodeKind.group, [], this.views(otherwise, scope))));
                const condition = this.foldedProperty(cond, scope) ?? this.propValue(cond, scope);
                if (condition.$ === 'constant') {
                    const pick = condition._0.isTruthy ? children[0] : children[1];
                    return pick === undefined ? [] : this.nodes[pick].children.array;
                }
                return [this.add(new Node(NodeKind.conditional, [new Prop(PropKey.condition, condition)], children))];
            }
            case 'forEach':
                return this.forEachView(v, scope);
            case 'call':
                return this.callView(v, scope);
        }
        throw new Error(`unknown view ${v.$}`);
    }

    forEachView(v, scope) {
        const { item, index, items, key, body, modifiers, loc } = v;
        const inner = new Scope(scope);
        const base = scope.localCount;
        inner.locals.set(item, base);
        if (this.checksTypes) setOpt(inner.localTypes, item, this.typeOf(items, scope).iterated);
        inner.locals.set(index ?? '@index', base + 1);
        inner.localCount = base + 2;
        const props = [new Prop(PropKey.items, this.propValue(items, scope))];
        const identity = key == null ? this.loopIdentity$_$_$reorderable(items, scope, modifiers.some(m => m.name === 'onMove')) : null;
        const rowKey = key ?? (identity !== null ? this.defaultLoopKey(identity, item, index ?? '@index', loc) : null);
        if (rowKey !== null) props.push(new Prop(PropKey.key, this.propValue(rowKey, inner)));
        for (const m of modifiers) {
            if (m.name === 'rowHeight') {
                const first = m.args[0];
                if (!(m.args.length === 1 && first.label == null && first.value.$ === 'expr' && !props.some(p => p.key === PropKey.rowHeight))) {
                    throw this.error('use one .rowHeight(height) per loop', m.loc);
                }
                const value = first.value._0;
                const row = new Scope(scope);
                row.locals.set(item, base);
                row.localCount = base + 1;
                if (this.checksTypes) setOpt(row.localTypes, item, this.typeOf(items, scope).iterated);
                props.push(new Prop(PropKey.rowHeight, this.propValue(value, row)));
                continue;
            }
            const last = m.args[m.args.length - 1];
            if (!(m.name === 'onMove' && last !== undefined && last.value.$ === 'action')) throw this.error('a for loop takes .rowHeight(height) and .onMove { … }', m.loc);
            const stmts = last.value._0;
            let moveExclusive = false;
            for (const a of m.args.slice(0, -1)) {
                if (a.label === 'exclusive' && a.value.$ === 'expr') {
                    const b = this.constant$_$_(a.value._0, scope);
                    if (b !== null && b.k === K.bool) {
                        moveExclusive = b.v;
                        continue;
                    }
                }
                if (!(a.label === 'hold' && a.value.$ === 'expr')) throw this.error('.onMove takes only hold: and exclusive:', m.loc);
                props.push(new Prop(PropKey.hold, this.propValue(a.value._0, scope)));
            }
            props.push(new Prop(PropKey.onMove, PropValue.action(this.action(stmts, this.actionScope(PropKey.onMove, scope), moveExclusive))));
        }
        const children = this.views(body, inner);
        const node = this.add(new Node(NodeKind.forEach, props, children, clampU8(base)));
        if (this.collectsWarnings) {
            const importedFile = scope.module === 0 ? null : (this.modules?.sources.get(scope.module) ?? null);
            if (loc.offset < LoomCompiler.preludeBase || importedFile !== null) {
                if (props[0].value.$ === 'expr' && !this.hasStaticRepeatBound(items)) {
                    const collection = items.$ === 'ident' ? items._0 : 'items';
                    const warning = this.error(`This for loop builds every row at once and its collection has no compile-time bound. Use a List in a ScrollView (or HList, LazyGrid) for long data, or bound it with slice(${collection}, 0, 50) using the largest count the design allows, not the length of your mock data`, loc);
                    warning.file = importedFile;
                    this.dynamicRepeatWarnings.set(node, warning);
                    if (items.$ === 'ident') {
                        const name = items._0;
                        if (this.file.constantNames.has(name) && scope.lookupReference(name) === null) {
                            const slot = this.slots.get(name);
                            const declared = this.file.state.find(s => s[0] === name);
                            if (slot !== undefined && declared !== undefined && declared[1].$ === 'list' && this.file.sources.every(s => s.slot !== name)) {
                                this.constantRepeatSlots.set(node, slot);
                            }
                        }
                    }
                }
                if (identity !== null) {
                    const warning = this.positionalRecordWarning(identity, item, base, children, loc);
                    if (warning !== null && warning !== undefined) {
                        warning.file = importedFile;
                        this.appendLoopKeyWarning(warning);
                    }
                }
            }
        }
        return [node];
    }

    callView(v, scope) {
        const name = v.name, children = v.children ?? null, trailing = v.trailingAction ?? null, loc = v.loc, outerLoc = loc;
        const callSite = this.sourceMap !== null
            ? (loc.offset < LoomCompiler.preludeBase ? loc.offset : (this.recorder.callSites.length !== 0 ? this.recorder.callSites[this.recorder.callSites.length - 1] : null))
            : null;
        const linked = this.modules !== null ? this.modules.symbol(name, scope.module) : name;
        const fromPrelude = scope.module !== 0 && !this.file.components.has(linked);
        const comp = fromPrelude ? (this.modules?.prelude.get(name) ?? null) : (this.file.components.get(linked) ?? null);
        if (comp !== null) {
            if (Codegen.opaqueScreens.has(name) && (fromPrelude || this.opaquePreludeScreens.has(linked)) && this.clearBackground) {
                throw this.error(`${name} paints .background over the whole view, so a document with meta background = "clear" hides what is under it. Use a bare ZStack or VStack with .fillWidth().fillHeight()`, loc);
            }
            if (callSite !== null) this.recorder.callSites.push(callSite);
            const outerCall = this.recorder.enter(Codegen.displayName(linked), this.site(loc, scope.module));
            try {
                const out = this.expand(comp, v.args, children, v.modifiers, scope, loc, this.modules?.origins.get(linked) ?? 0);
                if (callSite !== null) {
                    this.recorder.callSites.pop();
                    for (const o of out) if (!this.sourceMap.has(o)) this.sourceMap.set(o, callSite);
                }
                return out;
            } finally {
                this.recorder.call = outerCall;
            }
        }
        if (this.in3D) {
            const out = this.node3D(name, v.args, children, trailing, v.modifiers, scope, loc);
            if (out !== null && out !== undefined) {
                if (callSite !== null) for (const o of out) this.sourceMap.set(o, callSite);
                return out;
            }
        }
        let kind = NodeKind.named(name);
        if (kind === null) {
            if (!this.in3D) {
                switch (name) {
                    case 'Mesh': case 'Light': case 'Voxels': case 'Terrain': case 'Model': case 'GlyphGrass': case 'NavGrid': case 'Particles3D': case 'Emitter3D': {
                        const out = this.node3D(name, v.args, children, trailing, v.modifiers, scope, loc);
                        if (out !== null && out !== undefined) {
                            if (callSite !== null) for (const o of out) this.sourceMap.set(o, callSite);
                            return out;
                        }
                        break;
                    }
                    default: break;
                }
            }
            throw this.error(`unknown view ${name}`, loc);
        }
        const args = v.args.slice();
        if (kind === NodeKind.list) {
            kind = this.listAxis(args, loc);
            if (name === 'LazyGrid' || name === 'LazyVGrid') {
                const first = args.findIndex(a => a.label == null);
                if (first >= 0 && args[first].value.$ === 'expr') args[first] = new Arg('columns', args[first].value);
                if (!(kind === NodeKind.list && args.some(a => a.label === 'columns' || a.label === 'minCellWidth'))) throw this.error(`${name} needs columns: or minCellWidth:`, loc);
            }
        }
        if (kind === NodeKind.scroll) {
            kind = this.scrollAxis(args, loc);
        }
        const modifiers = v.modifiers.slice();
        if (kind === NodeKind.scene3D) {
            const at = modifiers.findIndex(m => m.name === 'hoverPaused');
            if (at >= 0) {
                const [m] = modifiers.splice(at, 1);
                if (!(m.args.length <= 1 && (m.args[0]?.label ?? null) === null && !args.some(a => a.label === 'hoverPaused'))) throw this.error('Scene3D takes one .hoverPaused(bool)', m.loc);
                if (m.args[0] !== undefined && m.args[0].value.$ === 'expr') args.push(new Arg('hoverPaused', ArgValue.expr(m.args[0].value._0)));
                else args.push(new Arg('hoverPaused', ArgValue.expr(lit(Value.true))));
            }
        }
        if (kind === NodeKind.scene3D) {
            const at = modifiers.findIndex(m => m.name === 'ascii');
            if (at >= 0) {
                const [m] = modifiers.splice(at, 1);
                if (!(!modifiers.some(x => x.name === 'ascii') && !args.some(a => a.label === 'ascii'))) throw this.error('Scene3D takes one .ascii(…)', m.loc);
                args.push(new Arg('ascii', ArgValue.expr(this.ascii3D(m))));
            }
        }
        const props = [];
        let childIdx = [];
        let plain = args;
        switch (kind) {
            case NodeKind.rect:
                if (name === 'MetalView') {
                    props.push(new Prop(PropKey.shader, this.shaderValue(args, true, 'shader', scope, loc)));
                    plain = [];
                } else if (name === 'Tilemap' || name === 'Sprite') {
                    props.push(...this.gameView(name, args, scope, loc));
                    plain = [];
                }
                break;
            case NodeKind.hscroll:
                if (name === 'Pager') {
                    props.push(new Prop(PropKey.pager, cBool(true)));
                    plain = [];
                    for (const a of args) {
                        const loc = a.loc ?? outerLoc;
                        if (!(a.label === 'selection' && a.value.$ === 'expr')) throw this.error('Pager takes selection: $page (or a value with .onChange) and its pages as children', loc);
                        const e = a.value._0;
                        if (Codegen.isBinding(e, scope)) {
                            props.push(new Prop(PropKey.binding, this.bindingSlot(e, loc, scope)));
                        } else {
                            props.push(new Prop(PropKey.value, this.propValue(e, scope)));
                        }
                    }
                }
                break;
            case NodeKind.zstack:
                if (name === 'Physics') {
                    const fields = [];
                    let aligned = false;
                    for (const a of args) {
                        const loc = a.loc ?? outerLoc;
                        if (!(a.value.$ === 'expr' && a.label != null)) throw this.error(`Physics takes labelled values (${sortedStrings(Codegen.physicsLabels).join(', ')})`, loc);
                        const e = a.value._0, label = a.label;
                        if (label === 'alignment') { aligned = true; props.push(new Prop(PropKey.align, this.propValue(e, scope))); continue; }
                        if (!Codegen.physicsLabels.has(label)) throw this.error(`unknown Physics argument ${label} (${sortedStrings(Codegen.physicsLabels).join(', ')})`, loc);
                        if (label === 'fields') this.validateFields(e, loc);
                        if (label === 'camera') this.validateCamera2D(e, loc);
                        fields.push([label, e]);
                    }
                    plain = [];
                    props.push(new Prop(PropKey.physics, this.propValue(ExprAST.record(fields), scope)));
                    if (!aligned) props.push(new Prop(PropKey.align, cStr('topLeading')));
                }
                break;
            case NodeKind.glassWave: {
                const fields = this.glassWaveFields(args, loc);
                const level = fields.find(f => f[0] === 'level');
                if (level !== undefined) props.push(new Prop(PropKey.value, this.propValue(level[1], scope)));
                props.push(new Prop(PropKey.glassWave, this.propValue(ExprAST.record(fields.filter(f => f[0] !== 'level')), scope)));
                plain = [];
                break;
            }
            default:
                break;
        }
        const metal3D = kind === NodeKind.scene3D && Codegen.isScene3D(args);
        if (metal3D) {
            props.push(this.scene3DProps(args, scope, loc));
            plain = [];
        } else if (kind === NodeKind.particles || kind === NodeKind.scene3D) {
            if (this.collectsWarnings && kind === NodeKind.scene3D) this.reportUnknownOptions(args, name, new Set([...Codegen.scene3DLabels, 'perspective']), name, loc, scope);
            const fields = [];
            plain = [];
            for (const a of args) {
                if (a.value.$ === 'expr' && (a.label != null || kind === NodeKind.scene3D)) {
                    fields.push([a.label ?? 'perspective', a.value._0]);
                } else {
                    plain.push(a);
                }
            }
            if (fields.length !== 0) props.push(new Prop(kind === NodeKind.particles ? PropKey.particles : PropKey.transform, this.propValue(ExprAST.record(fields), scope)));
        } else if (kind === NodeKind.chart || kind === NodeKind.chartPreview || kind === NodeKind.chartLegend) {
            const optionFields = [];
            let explicitOptions = null;
            plain = [];
            for (let i = 0; i < args.length; i++) {
                const a = args[i];
                const loc = a.loc ?? outerLoc;
                if (a.value.$ === 'action') {
                    const key = Codegen.argumentActionKey(a.label ?? null);
                    if (key === null) throw this.error(Codegen.unknownActionArgument(a.label ?? ''), loc);
                    props.push(new Prop(key, PropValue.action(this.action(a.value._0, this.actionScope(key, scope)))));
                    continue;
                }
                if (a.value.$ !== 'expr') continue;
                const e = a.value._0;
                const label = a.label ?? null;
                if (label === 'type') {
                    props.push(new Prop(PropKey.chartType, this.propValue(e, scope)));
                } else if (label === 'series') {
                    props.push(new Prop(PropKey.series, this.propValue(e, scope)));
                } else if (label === 'x') {
                    props.push(new Prop(PropKey.axisX, this.propValue(e, scope)));
                } else if (label === 'range') {
                    if (Codegen.isBinding(e, scope)) {
                        props.push(new Prop(PropKey.chartRange, this.bindingSlot(e, loc, scope)));
                    } else {
                        props.push(new Prop(PropKey.chartRange, this.propValue(e, scope)));
                    }
                } else if (label === 'visible') {
                    if (Codegen.isBinding(e, scope)) {
                        props.push(new Prop(PropKey.chartVisible, this.bindingSlot(e, loc, scope)));
                    } else {
                        props.push(new Prop(PropKey.chartVisible, this.propValue(e, scope)));
                    }
                } else if (label === 'options') {
                    explicitOptions = e;
                } else if (label !== null && Codegen.chartOptionLabels.has(label)) {
                    optionFields.push([label, e]);
                } else if (label === null && i === 0 && kind === NodeKind.chartLegend) {
                    props.push(new Prop(PropKey.series, this.propValue(e, scope)));
                } else if (label === null && i === 0) {
                    props.push(new Prop(PropKey.chartType, this.propValue(e, scope)));
                } else {
                    plain.push(a);
                }
            }
            if (explicitOptions !== null) {
                if (optionFields.length === 0) {
                    props.push(new Prop(PropKey.chartOptions, this.propValue(explicitOptions, scope)));
                } else {
                    const merged = [['_base', explicitOptions]].concat(optionFields);
                    props.push(new Prop(PropKey.chartOptions, this.propValue(ExprAST.record(merged), scope)));
                }
            } else if (optionFields.length !== 0) {
                props.push(new Prop(PropKey.chartOptions, this.propValue(ExprAST.record(optionFields), scope)));
            }
        }
        let buttonExclusive = false;
        if (kind === NodeKind.button) {
            const idx = plain.findIndex(a => a.label === 'exclusive');
            if (idx >= 0) {
                let b = null;
                if (plain[idx].value.$ === 'expr') {
                    const c = this.constant$_$_(plain[idx].value._0, scope);
                    if (c !== null && c.k === K.bool) b = c.v;
                }
                if (b === null) throw this.error('exclusive: must be a constant Bool', plain[idx].loc ?? loc);
                buttonExclusive = b;
                plain = plain.slice();
                plain.splice(idx, 1);
            }
        }
        if (this.collectsWarnings && plain.length > 1 && kind !== NodeKind.button && kind !== NodeKind.toggle) {
            const extra = plain.filter(a => a.isUnlabelledValue)[1];
            if (extra !== undefined) {
                this.reportLostInput(`${name} takes one argument without a label, so this one replaces the one before it` + (kind === NodeKind.text ? '. Join the parts in one string: Text("\\(name): \\(value)")' : ''), extra.loc ?? loc, scope);
            }
        }
        plain.forEach((a, i) => {
            this.positional(kind, i, a, props, childIdx, scope, a.loc ?? loc, buttonExclusive);
        });
        if (trailing !== null) props.push(new Prop(PropKey.onTap, PropValue.action(this.action(trailing, scope, buttonExclusive))));
        if (kind === NodeKind.text && children !== null) {
            props.push(new Prop(PropKey.spans, this.propValue(this.spans(children), scope)));
        } else if (children !== null) {
            const was = this.in3D, hadPanels = this.panel3D;
            this.in3D = metal3D;
            this.panel3D = false;
            try {
                const built = this.views(children, scope);
                childIdx = childIdx.length === 0 ? built : childIdx.concat(built);
                if (metal3D && this.panel3D) props.push(new Prop(PropKey.panel3d, cBool(true)));
            } finally {
                this.in3D = was;
                this.panel3D = hadPanels || this.panel3D;
            }
        }
        const split = firstIndexOr(modifiers, m => m.views != null, modifiers.length);
        const head = modifiers.slice(0, split);
        if (this.collectsWarnings) this.lintFramePadding(head);
        const titledButton = kind === NodeKind.button && plain.some(a => a.label == null);
        if (titledButton) {
            for (const m of Codegen.titledButtonStyle(head, loc)) this.modifier(m, props, scope);
            if (this.collectsWarnings) this.lintTitledButtonInk(head, loc, scope);
        }
        for (const m of head) this.modifier(m, props, scope);
        if (this.collectsWarnings) {
            this.lintTextTransition(head, kind, name, titledButton, scope);
        }
        const checked = Codegen.checkedProps(props, kind, loc);
        let index = this.add(new Node(kind, checked, childIdx));
        this.recorder.symbols.nodeSites.set(index, this.site(loc, scope.module));
        if (callSite !== null) this.sourceMap.set(index, callSite);
        if (this.lintsUnscrolledLists && kind === NodeKind.list) {
            const importedFile = scope.module === 0 ? null : (this.modules?.sources.get(scope.module) ?? null);
            if (loc.offset < LoomCompiler.preludeBase || importedFile !== null) {
                const warning = this.error("This List doesn't scroll by itself, so rows past the visible area are cut off. Put it in a scroll view with a height: ScrollView { List { … } }.grow() (loom docs lists).", loc);
                warning.file = importedFile;
                this.unscrolledLists.set(index, warning);
            }
        }
        if (split < modifiers.length) index = this.masked(index, modifiers.slice(split), scope);
        return [index];
    }

    spans(children) {
        const items = [];
        for (const child of children) {
            if (!(child.$ === 'call' && child.name === 'Span' && child.children == null && child.trailingAction == null)) {
                throw this.error('Text { … } takes only Span("…") children', null);
            }
            const args = child.args, modifiers = child.modifiers, loc = child.loc;
            const first = args[0];
            if (!(first !== undefined && first.value.$ === 'expr' && args.length === 1)) throw this.error('Span takes one text argument', loc);
            const fields = [['text', first.value._0]];
            const yes = () => lit(Value.true);
            for (const raw of modifiers) {
                const m = Codegen.colorModifier(raw) ?? raw;
                const values = [];
                for (const a of m.args) {
                    if (a.value.$ !== 'expr') throw this.error('Span modifiers take values', m.loc);
                    values.push([a.label ?? null, a.value._0]);
                }
                const value = values.length !== 0 ? values[0][1] : null;
                switch (m.name) {
                    case 'bold': fields.push(['weight', Codegen.boldWeight(value)]); break;
                    case 'italic': fields.push(['italic', value ?? yes()]); break;
                    case 'monospaced': case 'mono': fields.push(['mono', value ?? yes()]); break;
                    case 'rounded': fields.push(['rounded', value ?? yes()]); break;
                    case 'code':
                        fields.push(['code', yes()]);
                        fields.push(['mono', yes()]);
                        fields.push(['background', lit(Value.string(LoomRichMarkdown.codeFill.string))]);
                        break;
                    case 'fontWeight': case 'weight':
                        if (value === null) throw this.error(`.${m.name} needs a weight`, m.loc);
                        fields.push(['weight', value]);
                        break;
                    case 'fontSize': case 'size':
                        if (value === null) throw this.error(`.${m.name} needs a size`, m.loc);
                        fields.push(['size', value]);
                        break;
                    case 'font':
                        for (const [label, v] of values) {
                            switch (label) {
                                case 'size': fields.push(['size', v]); break;
                                case 'weight': fields.push(['weight', v]); break;
                                default: throw this.error('Span .font takes size: and weight:', m.loc);
                            }
                        }
                        break;
                    case 'color': case 'foreground':
                        if (value === null) throw this.error(`.${m.name} needs a colour`, m.loc);
                        fields.push(['color', value]);
                        break;
                    case 'background': case 'fill': {
                        if (value === null) throw this.error(`.${m.name} needs a colour`, m.loc);
                        fields.push(['background', value]);
                        const pad = values.find(x => x[0] === 'padding');
                        if (pad !== undefined) fields.push(['backgroundPadding', pad[1]]);
                        break;
                    }
                    case 'pill': {
                        if (value === null) throw this.error('.pill needs a colour', m.loc);
                        fields.push(['background', value]);
                        fields.push(['pill', yes()]);
                        const pad = values.find(x => x[0] === 'padding');
                        if (pad !== undefined) fields.push(['backgroundPadding', pad[1]]);
                        break;
                    }
                    case 'badge':
                        if (value === null) throw this.error('.badge needs a colour', m.loc);
                        fields.push(['background', value]);
                        fields.push(['badge', yes()]);
                        break;
                    case 'strikethrough': fields.push(['strike', value ?? yes()]); break;
                    case 'underline': fields.push(['underline', value ?? yes()]); break;
                    case 'kerning': case 'kern':
                        if (value === null) throw this.error(`.${m.name} needs a spacing in points`, m.loc);
                        fields.push(['kern', value]);
                        break;
                    case 'spoiler': fields.push(['spoiler', value ?? yes()]); break;
                    case 'emoji':
                        if (value === null) throw this.error('.emoji needs a custom emoji id', m.loc);
                        fields.push(['emoji', value]);
                        break;
                    case 'image':
                        if (value === null) throw this.error('.image needs an image name', m.loc);
                        fields.push(['image', value]);
                        break;
                    case 'link':
                        if (value === null) throw this.error('.link needs a target', m.loc);
                        fields.push(['link', value]);
                        break;
                    default: throw this.error(`Span has no modifier .${m.name}`, m.loc);
                }
            }
            const seen = new Set();
            const kept = [];
            for (let i = fields.length - 1; i >= 0; i--) {
                if (seen.has(fields[i][0])) continue;
                seen.add(fields[i][0]);
                kept.push(fields[i]);
            }
            kept.reverse();
            items.push(ExprAST.record(kept));
        }
        if (!(items.length <= LoomSpans.maxSpans)) throw this.error(`a Text with more than ${LoomSpans.maxSpans} spans`, null);
        return ExprAST.list(items);
    }

    static boldWeight(condition) {
        const bold = ExprAST.literal(Value.string('bold'));
        return condition != null ? ExprAST.ternary(condition, bold, ExprAST.literal(Value.null)) : bold;
    }

    static dedupe(props) {
        if (props.length <= 1) return props;
        const seen = new Set();
        const insert = key => {
            if (key === PropKey.changeOf || key === PropKey.onChangeOf) return true;
            if (seen.has(key.rawValue)) return false;
            seen.add(key.rawValue);
            return true;
        };
        for (let i = props.length - 1; i >= 0; i--) {
            if (insert(props[i].key)) continue;
            const result = props.slice(i + 1).reverse();
            for (let j = i - 1; j >= 0; j--) if (insert(props[j].key)) result.push(props[j]);
            result.reverse();
            return result;
        }
        return props;
    }

    expand(comp, args, children, modifiers, scope, loc, module) {
        if (!(this.expansionDepth < 32)) throw this.error(`component ${comp.name} expands too deeply`, loc);
        this.expansionDepth += 1;
        try {
            return this.expandComponent(comp, args, children, modifiers, scope, loc, module);
        } finally {
            this.expansionDepth -= 1;
        }
    }

    expandComponent(comp, args, children, modifiers, scope, loc, module) {
        const inner = new Scope(null, module, true);
        inner.localCount = scope.localCount;
        inner.componentCall = { name: comp.name, loc, module: scope.module };
        let positionalIndex = 0;
        const positional = [];
        const named = new Array(comp.params.length).fill(null);
        for (const arg of args) {
            const label = arg.label ?? null;
            if (label === null) {
                positional.push(arg);
                continue;
            }
            const index = comp.params.findIndex(p => p[0] === label);
            if (index < 0) throw this.error(`unknown parameter ${label} for ${comp.name}`, arg.loc ?? loc);
            if (named[index] !== null) throw this.error(`duplicate argument ${label}`, arg.loc ?? loc);
            named[index] = arg;
        }
        for (let index = 0; index < comp.params.length; index++) {
            const [pname, def] = comp.params[index];
            let value = null;
            let valueLoc = loc;
            const argument = named[index];
            if (argument !== null) {
                valueLoc = argument.loc ?? loc;
                if (argument.value.$ !== 'expr') throw this.error(`parameter ${pname} needs a value`, valueLoc);
                value = argument.value._0;
            } else if (positionalIndex < positional.length && positional[positionalIndex].value.$ === 'expr') {
                value = positional[positionalIndex].value._0;
                valueLoc = positional[positionalIndex].loc ?? loc;
                positionalIndex += 1;
            }
            const declared = comp.paramTypes.get(pname) ?? null;
            if (value !== null) {
                if (declared !== null) this.requireType(value, declared, scope, valueLoc);
                inner.params.set(pname, [value, scope]);
            } else if (def != null) {
                const defaults = inner.defaultArgumentScope(def);
                if (declared !== null) this.requireType(def, declared, defaults, loc);
                inner.params.set(pname, [def, defaults]);
            } else {
                throw this.error(`missing argument ${pname} for ${comp.name}`, loc);
            }
            setOpt(inner.localTypes, pname, declared ?? (this.checksTypes ? (value !== null ? this.typeOf(value, scope) : null) : null));
        }
        if (module === 0) inner.caller = scope;
        if (positionalIndex !== positional.length) throw this.error(`too many arguments for ${comp.name}`, positional[positionalIndex].loc ?? loc);
        if (children !== null && children !== undefined) inner.componentSlots = new ComponentSlots(children, scope, loc);
        let out = this.views(comp.body, inner);
        const slots = inner.componentSlots;
        if (slots !== null) {
            const name = sortedStrings(slots.unused).find(n => this.unrolling === 0 || !Codegen.declaresSlot(n, comp.body));
            if (name !== undefined) throw this.error(`unknown slot ${name} for ${comp.name}`, slots.bindings.get(name)?.loc ?? loc);
        }
        if (inner.componentSlots?.losesContent === true && !Codegen.declaresSlot('content', comp.body)) {
            this.reportLostInput(`${comp.name} has no \`content\`, so the views in this { … } are never shown. Write content in ${comp.name} where they belong, or fill one of its slots with slot name { … }`, loc, scope);
        }
        if (modifiers.length !== 0) {
            if (out.length !== 1) {
                out = [this.add(new Node(NodeKind.vstack, [], out))];
            }
            const split = firstIndexOr(modifiers, m => m.views != null, modifiers.length);
            const head = modifiers.slice(0, split);
            const targetLocals = this.modifierTargetLocals(out[0], scope.localCount);
            const target = this.modifierTarget(out[0]);
            const node = this.nodes[target].clone();
            if (this.collectsWarnings) this.lintFramePadding(head);
            const added = [];
            const modifierScope = targetLocals > scope.localCount ? new Scope(scope) : scope;
            if (modifierScope !== scope) modifierScope.localCount = targetLocals;
            const field = this.onlyField(target, targetLocals, head);
            const fieldNode = field !== null ? this.nodes[field.index].clone() : null;
            let fieldScope = null;
            if (field !== null) {
                if (!(field.locals > scope.localCount)) {
                    fieldScope = scope;
                } else {
                    fieldScope = new Scope(scope);
                    fieldScope.localCount = field.locals;
                }
            }
            for (const m of head) {
                if (fieldNode !== null && fieldScope !== null && (m.name === 'id' || Codegen.isFieldEvent(m))) {
                    this.modifier(m, fieldNode.props, fieldScope);
                    continue;
                }
                const before = node.props.length;
                this.modifier(m, node.props, modifierScope);
                if (this.collectsWarnings && node.kind.isTransparent) added.push([m.name, node.props.slice(before)]);
            }
            if (added.length !== 0) this.lintTransparentModifiers(added, node.props, comp.name, node.kind, scope, loc);
            node.props = Codegen.checkedProps(node.props, node.kind, loc);
            this.nodes[target] = node;
            if (field !== null && fieldNode !== null) {
                fieldNode.props = Codegen.checkedProps(fieldNode.props, fieldNode.kind, loc);
                this.nodes[field.index] = fieldNode;
            }
            if (split < modifiers.length) out = [this.masked(out[0], modifiers.slice(split), scope)];
        }
        return out;
    }

    masked(index, modifiers, scope) {
        const first = modifiers[0];
        if (first === undefined || first.views == null) return index;
        const content = this.views(first.views, scope);
        const mask = this.add(new Node(NodeKind.zstack, [new Prop(PropKey.maskContent, cBool(true))], content));
        const rest = modifiers.slice(1);
        const split = firstIndexOr(rest, m => m.views != null, rest.length);
        const props = [new Prop(PropKey.mask, cStr('content'))];
        for (const m of rest.slice(0, split)) this.modifier(m, props, scope);
        const wrapper = this.add(new Node(NodeKind.zstack, Codegen.dedupe(props), [index, mask]));
        return split < rest.length ? this.masked(wrapper, rest.slice(split), scope) : wrapper;
    }

    listAxis(args, loc) {
        let kind = NodeKind.list;
        const kept = [];
        for (const a of args) {
            if (!((a.label == null || a.label === 'axis') && a.value.$ === 'expr')) { kept.push(a); continue; }
            const e = a.value._0;
            let axis;
            if (e.$ === 'enumCase') {
                axis = e._0;
            } else if (e.$ === 'literal' && e._0.k === K.string && a.label === 'axis') {
                axis = e._0.v;
            } else {
                if (a.label === 'axis') throw this.error('List axis must be .horizontal or .vertical', a.loc ?? loc);
                kept.push(a);
                continue;
            }
            switch (axis) {
                case 'horizontal': kind = NodeKind.hlist; break;
                case 'vertical': kind = NodeKind.list; break;
                default: throw this.error('List axis must be .horizontal or .vertical', a.loc ?? loc);
            }
        }
        args.length = 0;
        args.push(...kept);
        return kind;
    }

    scrollAxis(args, loc) {
        let kind = NodeKind.scroll;
        const kept = [];
        for (const a of args) {
            if (!((a.label == null || a.label === 'axis') && a.value.$ === 'expr')) { kept.push(a); continue; }
            const e = a.value._0;
            let axis;
            if (e.$ === 'enumCase') {
                axis = e._0;
            } else if (e.$ === 'literal' && e._0.k === K.string && a.label === 'axis') {
                axis = e._0.v;
            } else {
                if (a.label === 'axis') throw this.error('ScrollView axis must be .horizontal or .vertical', a.loc ?? loc);
                kept.push(a);
                continue;
            }
            switch (axis) {
                case 'horizontal': kind = NodeKind.hscroll; break;
                case 'vertical': kind = NodeKind.scroll; break;
                default: throw this.error('ScrollView axis must be .horizontal or .vertical', a.loc ?? loc);
            }
        }
        if (kind === NodeKind.scroll && kept.some(a => a.label === 'reveal')) throw this.error('reveal: needs ScrollView(.horizontal)', loc);
        args.length = 0;
        args.push(...kept);
        return kind;
    }

    positional(kind, index, arg, props, children, scope, loc, exclusive = false) {
        if (arg.value.$ === 'action') {
            const key = Codegen.argumentActionKey(arg.label ?? null);
            if (key === null) throw this.error(Codegen.unknownActionArgument(arg.label ?? ''), loc);
            this.actionProp(key, arg.value._0, scope, exclusive, props);
            return;
        }
        if (arg.value.$ !== 'expr') return;
        const e = arg.value._0;
        const label = arg.label ?? null;
        if (label !== null) {
            const N = NodeKind;
            const push = key => { props.push(new Prop(key, this.propValue(e, scope))); };
            if ((kind === N.textField && label === 'text') || (kind === N.searchField && label === 'text') || (kind === N.tokenField && label === 'text')
                || (kind === N.slider && label === 'value') || (kind === N.toggle && label === 'isOn') || (kind === N.codeField && label === 'code') || label === 'binding') {
                props.push(new Prop(PropKey.binding, this.bindingSlot(e, loc, scope, Codegen.bindingAdvice(kind, label))));
                return;
            }
            if ((kind === N.vstack || kind === N.hstack || kind === N.zstack) && label === 'alignment') {
                this.lintValue(PropKey.align, e, 'alignment:', scope, loc);
                return push(PropKey.align);
            }
            if (kind === N.hscroll && label === 'reveal') return push(PropKey.text);
            if ((kind === N.scroll || kind === N.hscroll) && label === 'offset') {
                props.push(new Prop(PropKey.scrollBinding, this.slotTarget(e, 'offset: takes a state binding: ScrollView(offset: $y)', loc, scope)));
                return;
            }
            if (kind === N.hscroll && label === 'wheel') {
                if (!(e.$ === 'literal' && e._0.k === K.string && e._0.v === 'horizontal')) throw this.error('wheel: must be "horizontal"', loc);
                props.push(new Prop(PropKey.stripWheel, cBool(true)));
                return;
            }
            if (kind === N.fireTimer && label === 'deadline') return push(PropKey.value);
            if (kind === N.fireTimer && label === 'timeout') return push(PropKey.maxValue);
            if (kind === N.fireTimer && label === 'colors') return push(PropKey.steps);
            if (kind === N.fireTimer && label === 'disc') return push(PropKey.inset);
            if (kind === N.colorPicker && label === 'color') return push(PropKey.markers);
            if (kind === N.timePicker && label === 'time') return push(PropKey.markers);
            if (kind === N.fireTimer && label === 'paused') return push(PropKey.hold);
            if (kind === N.fireTimer && label === 'sparksWhilePaused') return push(PropKey.markers);
            if (kind === N.codeField && label === 'count') return push(PropKey.columns);
            if ((kind === N.searchField || kind === N.tokenField || kind === N.codeField) && label === 'chrome') {
                if (!(e.$ === 'literal' && e._0.k === K.bool)) throw this.error('chrome: takes true or false', loc);
                if (!e._0.v) props.push(new Prop(PropKey.stripWheel, cBool(true)));
                return;
            }
            if (kind === N.keyEntry && label === 'text') return push(PropKey.text);
            if (kind === N.keyEntry && label === 'selection') return push(PropKey.markers);
            if (kind === N.tokenField && label === 'tokens') return push(PropKey.steps);
            if (kind === N.tokenField && label === 'failed') return push(PropKey.markers);
            if (kind === N.media && label === 'state') return push(PropKey.embedState);
            if (kind === N.pieChart && label === 'items') return push(PropKey.steps);
            const key = PropKey.named(label);
            if (key === null) throw this.error(`unknown argument ${label}`, loc);
            const value = this.propValue(e, scope);
            this.lintTheme(key, value, e, scope, loc);
            this.lintValue(key, e, label + ':', scope, loc);
            props.push(new Prop(key, value));
            return;
        }
        if (e.$ === 'binding') {
            props.push(new Prop(PropKey.binding, this.bindingSlot(e, loc, scope)));
            return;
        }
        const N = NodeKind;
        switch (kind) {
            case N.text: props.push(new Prop(PropKey.text, this.propValue(e, scope))); break;
            case N.image: case N.media: case N.particles: props.push(new Prop(PropKey.image, this.propValue(e, scope))); break;
            case N.textField: case N.searchField: case N.tokenField: props.push(new Prop(PropKey.placeholder, this.propValue(e, scope))); break;
            case N.progress: case N.slider: case N.stepSlider: props.push(new Prop(PropKey.value, this.propValue(e, scope))); break;
            case N.grid: props.push(new Prop(PropKey.columns, this.propValue(e, scope))); break;
            case N.radialProgress: props.push(new Prop(PropKey.text, this.propValue(e, scope))); break;
            case N.infiniteProgress: props.push(new Prop(PropKey.progress, this.propValue(e, scope))); break;
            case N.voiceBlob: props.push(new Prop(PropKey.value, this.propValue(e, scope))); break;
            case N.pieChart: props.push(new Prop(PropKey.steps, this.propValue(e, scope))); break;
            case N.rect: props.push(new Prop(PropKey.pathData, this.propValue(e, scope))); break;
            case N.svg: props.push(new Prop(PropKey.svg, cInt(this.svg(e, scope, loc)))); break;
            case N.vstack: case N.hstack: case N.zstack: case N.list: case N.hlist: case N.wrap: props.push(new Prop(PropKey.spacing, this.propValue(e, scope))); break;
            case N.button: case N.toggle: {
                const labelProps = [new Prop(PropKey.text, this.propValue(e, scope))];
                if (kind === N.button) labelProps.push(new Prop(PropKey.lineLimit, cInt(1)));
                const labelNode = this.add(new Node(N.text, labelProps));
                children.push(labelNode);
                break;
            }
            default:
                throw this.error(`${kind.name} takes no positional arguments`, loc);
        }
    }

    svg(e, scope, loc) {
        const text = this.constant$_$_(e, scope);
        if (!(text !== null && text.k === K.string)) throw this.error('Svg needs a constant: a file name or inline """<svg …>"""', loc);
        let source;
        if (text.v.slice(text.v.match(LEADING_WHITESPACE)[0].length).startsWith('<')) {
            source = text.v;
        } else {
            if (this.trust !== LoomTrust.app) throw this.error(`Svg requires inline data at ${this.trust.name} trust`, loc);
            if (!LoomSVG.isSafeResourceName(text.v)) throw this.error(`Svg file name ${text.v} must be relative, without ..`, loc);
            const loaded = (this.resources !== null ? this.resources(text.v) : null) ?? LoomSVG.bundleResource(text.v);
            if (loaded === null || loaded === undefined) throw this.error(`Svg file ${text.v} not found`, loc);
            source = loaded;
        }
        let compiled;
        try {
            compiled = LoomSVG.compile(source, VectorLimits.of(this.trust));
        } catch (err) {
            if (err instanceof SVGError) throw this.error(err.description ?? `svg: ${err.message}`, loc);
            throw err;
        }
        for (const w of compiled.warnings) {
            const warning = this.error(`svg: ${w}`, loc);
            warning.file = scope.module === 0 ? null : (this.modules?.sources.get(scope.module) ?? null);
            this.warnings.push(warning);
        }
        const i = this.vectorIndex.get(compiled.vector.digest);
        if (i !== undefined && this.vectors[i].equals(compiled.vector)) return i;
        if (!(this.vectors.length < 4096)) throw this.error('more than 4096 Svg drawings in one document', loc);
        this.vectors.push(compiled.vector);
        this.vectorIndex.set(compiled.vector.digest, this.vectors.length - 1);
        return this.vectors.length - 1;
    }

    static declaresSlot(name, views) {
        return views.some(view => {
            switch (view.$) {
                case 'slot': return view._0 === name || Codegen.declaresSlot(name, view._2 ?? []);
                case 'conditional': return Codegen.declaresSlot(name, view._1) || Codegen.declaresSlot(name, view._2 ?? []);
                case 'forEach': case 'inlineFor': return Codegen.declaresSlot(name, view.body);
                case 'call': return Codegen.declaresSlot(name, view.children ?? []) || view.modifiers.some(m => Codegen.declaresSlot(name, m.views ?? []));
                case 'content': return name === 'content';
                case 'local': return false;
            }
            return false;
        });
    }

    static isBinding(e, scope) {
        if (e.$ === 'binding') return true;
        if (e.$ === 'ident') {
            const p = scope.lookupParam(e._0);
            if (p !== null) return Codegen.isBinding(p[0], p[1]);
        }
        const member = Codegen.literalMember(e, scope);
        if (member !== null) return Codegen.isBinding(member[0], member[1]);
        return false;
    }

    static literalMember(e, scope, depth = 0) {
        if (!(depth < 16)) return null;
        const literal = (x, s) => {
            if (x.$ === 'ident') {
                const p = s.lookupParam(x._0);
                if (p !== null) return literal(p[0], p[1]);
            }
            return Codegen.literalMember(x, s, depth + 1) ?? [x, s];
        };
        if (e.$ === 'field') {
            const [b, s] = literal(e._0, scope);
            if (b.$ !== 'record') return null;
            const v = findLast(b._0, f => f[0] === e._1);
            if (v === null) return null;
            return [v[1], s];
        }
        if (e.$ === 'index' && e._1.$ === 'literal' && e._1._0.k === K.int) {
            const k = e._1._0.v;
            const [b, s] = literal(e._0, scope);
            if (!(b.$ === 'list' && k >= 0 && k < b._0.length)) return null;
            return [b._0[k], s];
        }
        return null;
    }

    bindingSlot(e, loc, scope = null, advice = null) {
        if (e.$ === 'ident' && scope != null) {
            const p = scope.lookupParam(e._0);
            if (p !== null) return this.bindingSlot(p[0], loc, p[1], advice);
        }
        if (scope != null) {
            const member = Codegen.literalMember(e, scope);
            if (member !== null) return this.bindingSlot(member[0], loc, member[1], advice);
        }
        const rule = advice ?? Codegen.bindingAdvice(null, 'binding');
        if (e.$ !== 'binding') throw this.error('expected a $binding: ' + rule, Codegen.location(e) ?? loc);
        if (scope != null) {
            const p = scope.lookupParam(e._0);
            if (p !== null) return this.bindingSlot(p[0], e._1, p[1], advice);
        }
        const s = this.slots.get(e._0);
        if (scope?.declaresOwn(e._0) === true || s === undefined) throw this.error(`unknown state ${e._0}: ` + rule, e._1);
        return PropValue.binding(s);
    }

    static bindingAdvice(kind, label) {
        const rule = `${label}: takes $slot, a whole state slot, or a component parameter that was given one; a field or a list item cannot be bound`;
        switch (kind) {
            case NodeKind.toggle: return rule + '; pass the value and change it in an action: Toggle(value: item.on).onTap { … }';
            case NodeKind.slider: return rule + '; pass the value and change it in an action: Slider(item.level).onChange { … newValue … }';
            case NodeKind.textField: case NodeKind.searchField: case NodeKind.tokenField: case NodeKind.codeField:
                return rule + '; keep the text in a slot of its own and copy it into the item in .onChange { … newValue … }';
            case NodeKind.segments: return rule + '; pass the value and change it in an action: Segments(titles: …, selected: item.mode).onChange { … newValue … }';
            default: return rule + '; pass the value as a plain argument and change it in .onChange { … newValue … }';
        }
    }

    static location(e) {
        switch (e.$) {
            case 'ident': case 'binding': return e._1;
            case 'call': return e._2;
            case 'lambda': return e._2;
            case 'awaitCall': return e.loc;
            case 'field': return Codegen.location(e._0) ?? e._2 ?? null;
            case 'index': return Codegen.location(e._0);
            case 'unary': return Codegen.location(e._1);
            case 'binary': return Codegen.location(e._1) ?? Codegen.location(e._2);
            case 'ternary': return Codegen.location(e._0) ?? Codegen.location(e._1) ?? Codegen.location(e._2);
            case 'interpolation': case 'list':
                for (const p of e._0) { const l = Codegen.location(p); if (l !== null) return l; }
                return null;
            case 'record':
                for (const f of e._0) { const l = Codegen.location(f[1]); if (l !== null) return l; }
                return null;
            case 'literal': case 'enumCase': return null;
        }
        return null;
    }

    slotTarget(e, message, loc, scope) {
        if (!Codegen.isBinding(e, scope)) throw this.error(message, loc);
        const bound = this.bindingSlot(e, loc, scope);
        if (bound.$ !== 'binding') throw this.error(message, loc);
        return cInt(bound._0);
    }

    static physicsLabels = new Set(['gravity', 'bounds', 'scale', 'paused', 'pauseAnimations', 'substeps', 'hz', 'seed', 'maxBodies', 'inertia', 'fields', 'eventPairs', 'camera', 'world', 'timeScale', 'tickHz', 'layers', 'continuous']);
    static deformableLabels = deformableLabels;
    static bodyTypes = new Set(['dynamic', 'static', 'kinematic', 'sensor', 'breakable', 'soft', 'rope', 'chain', 'cloth', 'fluid', 'particles', 'platformer', 'custom']);
    static physicsMaterials = new Set(['rubber', 'ice', 'wood', 'metal', 'jelly']);
    static bodyLabels = new Set(['type', 'shape', 'density', 'friction', 'restitution', 'bullet', 'sensor', 'fixedRotation', 'linearDamping', 'angularDamping', 'gravityScale', 'velocity', 'spin', 'drag', 'radius', 'events', 'rolling', 'collide', 'oneWay', 'minArea', 'layer', 'collidesWith',
        ...platformerLabels, ...deformableLabels]);
    static platformerLabels = platformerLabels;
    static letterLabels = new Set(['hertz', 'damping', 'catchAfter', 'gravityScale', 'density', 'friction', 'restitution', 'linearDamping', 'angularDamping', 'collide']);
    static jointLabels = new Set(['to', 'kind', 'at', 'anchor', 'length', 'min', 'max', 'hertz', 'damping', 'lower', 'upper', 'motor', 'torque', 'axis', 'collide', 'links', 'width', 'color', 'force', 'ratio', 'pulleyAnchor', 'breakImpulse']);
    static jointKinds = new Set(['spring', 'distance', 'revolute', 'weld', 'rope', 'prismatic', 'wheel', 'motor', 'mouse', 'pulley', 'gear']);
    static chartOptionLabels = new Set(['dualAxis', 'xFormat', 'currency', 'rate', 'zoomable', 'zoomed', 'zoomToPie', 'header', 'title', 'style', 'animated', 'loading', 'skeletonSeries', 'error', 'strings', 'minRange', 'paged']);

    static get paddingLabels() {
        return (paddingLabelsCache ??= new Map([['h', PropKey.paddingH], ['horizontal', PropKey.paddingH], ['v', PropKey.paddingV], ['vertical', PropKey.paddingV], ['top', PropKey.paddingTop], ['bottom', PropKey.paddingBottom], ['leading', PropKey.paddingLeading], ['trailing', PropKey.paddingTrailing], ['left', PropKey.paddingLeading], ['right', PropKey.paddingTrailing], ['all', PropKey.padding]]));
    }

    static get marginLabels() {
        return (marginLabelsCache ??= new Map([['h', PropKey.marginH], ['horizontal', PropKey.marginH], ['v', PropKey.marginV], ['vertical', PropKey.marginV], ['top', PropKey.marginTop], ['bottom', PropKey.marginBottom], ['leading', PropKey.marginLeading], ['trailing', PropKey.marginTrailing], ['left', PropKey.marginLeading], ['right', PropKey.marginTrailing], ['all', PropKey.margin]]));
    }
    static cornerLabels = new Set(['topLeading', 'topTrailing', 'bottomLeading', 'bottomTrailing', 'all', 'curve', 'clamp']);
    static sideLabels = new Map([['top', 'top'], ['bottom', 'bottom'], ['leading', 'leading'], ['trailing', 'trailing'], ['left', 'leading'], ['right', 'trailing']]);

    static strokeMisuse(args) {
        const paint = 'stroke(start:, end:) only trims a Path\'s stroke; draw the line with .border(color, width), and set caps and joins with .lineCap and .lineJoin';
        if (args.some(a => a.label != null && a.label !== 'start' && a.label !== 'end')) return paint;
        const positional = args.filter(a => a.label == null);
        if (positional.length > 1) return paint;
        const first = positional[0];
        if (first === undefined || first.value.$ !== 'expr') return null;
        const value = first.value._0;
        if (value.$ === 'enumCase' || (value.$ === 'literal' && value._0.k === K.string) || (value.$ === 'call' && value._0 === 'color')) return paint;
        return null;
    }

    static effectKey(name) {
        switch (name) {
            case 'gradient': return PropKey.gradient;
            case 'shadow': return PropKey.shadowStyle;
            case 'alphaMorphology': return PropKey.alphaMorphology;
            case 'pointerTransform': return PropKey.pointerTransform;
            case 'rotation3D': return PropKey.rotation3D;
            case 'mask': return PropKey.mask;
            case 'particles': return PropKey.particles;
            case 'replicate': return PropKey.replicate;
            case 'transform': return PropKey.transform;
            case 'anchor': return PropKey.anchor;
            case 'backdrop': return PropKey.backdrop;
            case 'stroke': return PropKey.stroke;
            case 'scrub': return PropKey.scrub;
            case 'roll': return PropKey.roll;
            case 'alongPath': return PropKey.alongPath;
            case 'cube': return PropKey.cube;
            default: return null;
        }
    }

    static colorModifiers = new Set(['color', 'foreground', 'background', 'fill', 'tint', 'pressColor', 'hoverColor', 'ripple', 'hoverTint', 'pressTint', 'borderColor', 'border', 'caretColor']);
    static colorLabels = new Set(['opacity', 'alpha', 'light', 'dark']);

    static colorModifier(m) {
        if (!(Codegen.colorModifiers.has(m.name) && m.args.some(a => Codegen.colorLabels.has(a.label ?? '')))) return null;
        let color = null;
        let light = null, dark = null, opacity = null;
        const rest = [];
        m.args.forEach((a, i) => {
            if (a.value.$ !== 'expr') { rest.push(a); return; }
            const e = a.value._0;
            switch (a.label ?? null) {
                case 'light': light = e; break;
                case 'dark': dark = e; break;
                case 'opacity': case 'alpha': opacity = e; break;
                case 'color': case 'token': color = e; break;
                case null:
                    if (i === 0) { color = e; break; }
                    rest.push(a);
                    break;
                default: rest.push(a);
            }
        });
        const args = [];
        if (color !== null) args.push(color);
        if (light !== null) args.push(light);
        if (dark !== null) args.push(dark);
        if (!(args.length !== 0 && args.length <= 2 && !(color !== null && light !== null))) {
            throw new CompileError(`.${m.name}(…) takes a colour, or light: and dark:, then opacity:`, m.loc.line, m.loc.column);
        }
        if (opacity !== null) args.push(opacity);
        const call = ExprAST.call('color', args, m.loc);
        return withArgs(m, [new Arg(m.name === 'border' ? 'color' : null, ArgValue.expr(call))].concat(rest));
    }

    static opaqueScreens = new Set(['Screen', 'FillScreen']);

    get clearBackground() {
        return this.file.meta.some(m => m.key === 'background' && m.value.$ === 'literal' && m.value._0.k === K.string && m.value._0.v === 'clear');
    }

    static titledButtonStyle(modifiers, loc) {
        const m = (name, args) => new Modifier(name, args.map(([label, e]) => new Arg(label, ArgValue.expr(e))), loc, null);
        const out = [
            m('font', [['size', lit(Value.int(13))], ['weight', lit(Value.string('medium'))]]),
            m('color', [[null, ExprAST.enumCase('accentText', loc)]]),
            m('padding', [['h', lit(Value.int(12))], ['v', lit(Value.int(6))]]),
            m('background', [[null, ExprAST.enumCase('accent', loc)]]),
            m('cornerRadius', [[null, lit(Value.int(8))]]),
            m('pressScale', [[null, lit(Value.double(0.97))]]),
            m('cursor', [[null, lit(Value.string('pointingHand'))]]),
        ];
        const disabled = findLast(modifiers, x => x.name === 'disabled');
        if (disabled !== null) {
            const first = disabled.args[0];
            const on = first !== undefined && first.value.$ === 'expr' ? first.value._0 : lit(Value.true);
            out.push(m('opacity', [[null, ExprAST.ternary(on, lit(Value.double(0.5)), lit(Value.int(1)))]]));
        }
        return out;
    }

    static horizontalPadding = new Set(['leading', 'trailing', 'left', 'right', 'h', 'horizontal', 'all']);
    static verticalPadding = new Set(['top', 'bottom', 'v', 'vertical', 'all']);

    lintFramePadding(modifiers) {
        let fixedWidth = false, fixedHeight = false;
        for (const m of modifiers) {
            if (m.name === 'frame') {
                m.args.forEach((a, i) => {
                    if (a.label === 'width' || (a.label == null && i === 0)) fixedWidth = true;
                    if (a.label === 'height') fixedHeight = true;
                });
            } else if (m.name === 'padding' && (fixedWidth || fixedHeight) && m.loc.offset < LoomCompiler.preludeBase) {
                const hits = m.args.some(a => {
                    if (a.label == null) return true;
                    return (fixedWidth && Codegen.horizontalPadding.has(a.label)) || (fixedHeight && Codegen.verticalPadding.has(a.label));
                });
                if (!hits || this.lintedPadding.has(m.loc.offset)) continue;
                this.lintedPadding.add(m.loc.offset);
                this.warnings.push(this.error("padding after a fixed .frame(...) is inside the frame: the view keeps the frame's size and its content shrinks. For space outside the view use .margin(...), or put the padding before the frame", m.loc));
                return;
            }
        }
    }

    static get keptOnTransparent() {
        return (keptOnTransparentCache ??= new Set([PropKey.foreground, PropKey.font, PropKey.fontSize, PropKey.fontWeight, PropKey.fontDesign, PropKey.fontFeatures, PropKey.monospaced, PropKey.hidden, PropKey.aboveNatives, PropKey.belowNatives,
            PropKey.onAppear, PropKey.onDisappear, PropKey.changeOf, PropKey.onChangeOf]));
    }

    static exitOnly(p) {
        if (!(p.value.$ === 'constant' && p.value._0.k === K.string)) return false;
        return p.value._0.v.startsWith('|');
    }

    static mayExit(p) {
        if (!(p.value.$ === 'constant' && p.value._0.k === K.string)) return true;
        return p.value._0.v.includes('|');
    }

    lintTransparentModifiers(added, all, component, kind, scope, loc) {
        const exits = all.some(p => p.key === PropKey.transition && Codegen.mayExit(p));
        const kept = p => {
            if (Codegen.keptOnTransparent.has(p.key)) return true;
            if (p.key === PropKey.transition) return Codegen.exitOnly(p);
            if (p.key === PropKey.animation) return exits;
            return false;
        };
        const names = added.filter(([, props]) => !props.every(kept)).map(([name]) => name);
        if (names.length === 0) return;
        let file;
        if (loc.offset < LoomCompiler.preludeBase) {
            file = null;
        } else {
            const path = scope.module !== 0 ? this.modules?.sources.get(scope.module) : undefined;
            if (path === undefined || path === null) return;
            file = path;
        }
        const key = `${scope.module}:${loc.offset}`;
        if (this.lintedTransparent.has(key)) return;
        this.lintedTransparent.add(key);
        const root = kind === NodeKind.forEach ? 'a for loop' : kind === NodeKind.group ? 'a Group' : 'an if';
        const list = names.map(n => '.' + n).join(', ');
        const note = names.includes('transition') ? ' (.transition keeps only its exit side)' : '';
        const warning = this.error(`${list} on ${component} ${names.length === 1 ? 'is' : 'are'} dropped${note}: its body is ${root}, which has no layer or frame, so the renderer ignores them. Give ${component} a ZStack root or move the modifiers into its branches`, loc);
        warning.file = file;
        this.warnings.push(warning);
    }

    static get accessibilityLabels() {
        return (accessibilityLabelsCache ??= new Map([['label', PropKey.accessibilityLabel], ['role', PropKey.accessibilityRole], ['value', PropKey.accessibilityValue], ['help', PropKey.accessibilityHelp], ['selected', PropKey.accessibilitySelected], ['unclippedFrame', PropKey.accessibilityUnclippedFrame]]));
    }
    static get counterLabels() {
        return (counterLabelsCache ??= new Map([['mode', PropKey.counter], ['count', PropKey.counterCount], ['kerned', PropKey.counterKerned], ['reversed', PropKey.counterReversed]]));
    }

    valueChange(m, props, scope) {
        const usage = '.onChange(of: value) { … } takes one value and one action block, which reads newValue and oldValue';
        const of = m.args.find(a => a.label === 'of');
        const block = m.args.find(a => a.label !== 'of');
        if (!(m.args.length === 2 && of !== undefined && of.value.$ === 'expr' && block !== undefined && block.label == null && block.value.$ === 'action')) throw this.error(usage, m.loc);
        props.push(new Prop(PropKey.changeOf, PropValue.expr(this.exprRef(of.value._0, scope))));
        props.push(new Prop(PropKey.onChangeOf, PropValue.action(this.action(block.value._0, this.actionScope(PropKey.onChangeOf, scope), false))));
    }

    recordModifierProp(key, m, props, scope) {
        const fields = [];
        for (const a of m.args) {
            if (a.value.$ !== 'expr') throw this.error(`${m.name} takes values, not actions`, m.loc);
            fields.push([a.label ?? 'value', a.value._0]);
        }
        props.push(new Prop(key, this.propValue(ExprAST.record(fields), scope)));
    }

    modifier(m, props, scope) {
        if (this.collectsWarnings) {
            const known = Codegen.effectOptions.get(m.name);
            if (known !== undefined) this.reportUnknownOptions(m.args, '.' + m.name, known, m.name, m.loc, scope);
        }
        switch (m.name) {
            case 'frame': case 'id': case 'fillWidth': case 'fillHeight': case 'padding': case 'font': case 'accessibility': case 'onTap': case 'margin':
            case 'lineLimit': case 'pixelCenter': case 'offset': case 'textAlign': case 'opacity': case 'clip': case 'pressOpacity': case 'pressScale':
                return this.modifierArguments(m, props, scope);
            case 'onMove':
                throw this.error('.onMove applies to a for loop', m.loc);
            case 'onChange':
                if (m.args.some(a => a.label === 'of')) return this.valueChange(m, props, scope);
                return this.modifierArguments(m, props, scope);
            case 'geometry': {
                if (!(m.args.length === 1 && m.args[0].label == null && m.args[0].value.$ === 'expr')) throw this.error('.geometry takes one state binding: .geometry($size)', m.loc);
                props.push(new Prop(PropKey.geometryBinding, this.slotTarget(m.args[0].value._0, '.geometry takes one state binding: .geometry($size)', m.loc, scope)));
                break;
            }
            case 'game':
                throw this.error('unknown modifier .game; use Tilemap("name") or Sprite("sheet")', m.loc);
            case 'bold': {
                const first = m.args[0];
                if (first === undefined || first.value.$ !== 'expr') { props.push(new Prop(PropKey.fontWeight, cStr('bold'))); break; }
                props.push(new Prop(PropKey.fontWeight, this.propValue(Codegen.boldWeight(first.value._0), scope)));
                break;
            }
            case 'italic':
                return;
            case 'onSwipeDrag': {
                const args = [new Arg('drag', ArgValue.expr(lit(Value.true)))];
                for (const a of m.args) {
                    if (a.value.$ === 'action') {
                        const prelude = Codegen.swipeDragFields.map(f => StmtAST.local(f, ExprAST.field(ExprAST.ident('action', m.loc), f, m.loc), false, new Location(0, 0), null));
                        args.push(new Arg(null, ArgValue.action(prelude.concat(a.value._0))));
                    } else {
                        if (!(a.label != null && Codegen.swipeDragLabels.has(a.label))) throw this.error('onSwipeDrag takes leading:, trailing:, edge: and an action block', a.loc ?? m.loc);
                        args.push(a);
                    }
                }
                return this.modifier(new Modifier('reveal', args, m.loc, null), props, scope);
            }
            case 'accessibilityAdjustable': {
                const blocks = new Map();
                for (const a of m.args) {
                    if (!(a.value.$ === 'action' && a.label != null && (a.label === 'increment' || a.label === 'decrement') && !blocks.has(a.label))) {
                        throw this.error('accessibilityAdjustable takes increment: { … } and decrement: { … }', a.loc ?? m.loc);
                    }
                    blocks.set(a.label, a.value._0);
                }
                const increment = blocks.get('increment'), decrement = blocks.get('decrement');
                if (increment === undefined || decrement === undefined) {
                    throw this.error('accessibilityAdjustable needs both increment: { … } and decrement: { … }', m.loc);
                }
                const stmts = [StmtAST.ifElse(ExprAST.ident(Codegen.adjustDirection, m.loc), increment, decrement)];
                props.push(new Prop(PropKey.onAccessibilityAdjust, PropValue.action(this.action(stmts, this.actionScope(PropKey.onAccessibilityAdjust, scope), false))));
                break;
            }
            case 'reveal': {
                const fields = [];
                let revealExclusive = false;
                const revealActions = [];
                for (const a of m.args) {
                    if (a.value.$ === 'action') {
                        revealActions.push(a.value._0);
                    } else if (a.value.$ === 'expr') {
                        const e = a.value._0;
                        if (a.label === 'exclusive') {
                            const b = this.constant$_$_(e, scope);
                            if (!(b !== null && b.k === K.bool)) throw this.error('exclusive: must be a constant Bool', a.loc ?? m.loc);
                            revealExclusive = b.v;
                            continue;
                        }
                        if (!(a.label != null && Codegen.revealLabels.has(a.label))) throw this.error('reveal takes leading:, trailing:, trailingInset:, style:, surface:, surfaceRadius:, surfaceInset:, edge:, drag: and an action block', a.loc ?? m.loc);
                        fields.push([a.label, e]);
                    }
                }
                for (const stmts of revealActions) {
                    props.push(new Prop(PropKey.onReveal, PropValue.action(this.action(stmts, this.actionScope(PropKey.onReveal, scope), revealExclusive))));
                }
                if (fields.length !== 0) props.push(new Prop(PropKey.reveal, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'sound': {
                const fields = [];
                m.args.forEach((a, i) => {
                    if (a.value.$ !== 'expr') throw this.error('sound takes values, not actions', a.loc ?? m.loc);
                    const label = a.label ?? (i === 0 ? 'name' : '');
                    if (!Codegen.soundLabels.has(label)) {
                        throw this.error(`sound takes a name, then ${sortedStrings([...Codegen.soundLabels].filter(x => x !== 'name')).map(x => x + ':').join(', ')}`, a.loc ?? m.loc);
                    }
                    if (fields.some(f => f[0] === label)) throw this.error(`sound repeats ${label}`, a.loc ?? m.loc);
                    fields.push([label, a.value._0]);
                });
                if (!fields.some(f => f[0] === 'name')) throw this.error('.sound("name") needs a sound name', m.loc);
                props.push(new Prop(PropKey.sound, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'symbol': {
                const fields = [];
                for (const a of m.args) {
                    if (!(a.value.$ === 'expr' && a.label != null && Codegen.symbolLabels.has(a.label))) {
                        throw this.error(`symbol takes ${sortedStrings(Codegen.symbolLabels).map(x => x + ':').join(', ')}`, a.loc ?? m.loc);
                    }
                    const e = a.value._0, label = a.label;
                    if (fields.some(f => f[0] === label)) throw this.error(`symbol repeats ${label}`, a.loc ?? m.loc);
                    if (label === 'weight' && e.$ === 'enumCase') {
                        fields.push([label, lit(Value.string(e._0))]);
                    } else {
                        fields.push([label, e]);
                    }
                }
                if (fields.length === 0) throw this.error('.symbol takes size:, weight: or fallback:', m.loc);
                props.push(new Prop(PropKey.symbol, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'audio': {
                const fields = [];
                for (const a of m.args) {
                    if (!(a.value.$ === 'expr' && a.label != null && Codegen.audioLabels.has(a.label))) {
                        throw this.error(`audio takes ${sortedStrings(Codegen.audioLabels).map(x => x + ':').join(', ')}`, a.loc ?? m.loc);
                    }
                    const e = a.value._0, label = a.label;
                    if (fields.some(f => f[0] === label)) throw this.error(`audio repeats ${label}`, a.loc ?? m.loc);
                    if (label === 'spatial' && e.$ === 'enumCase') {
                        if (!Codegen.audioSpatialModes.has(e._0)) {
                            throw this.error(`audio spatial: is one of ${sortedStrings(Codegen.audioSpatialModes).map(x => '.' + x).join(', ')}`, a.loc ?? m.loc);
                        }
                        fields.push([label, lit(Value.string(e._0))]);
                        continue;
                    }
                    fields.push([label, e]);
                }
                props.push(new Prop(PropKey.audio, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'loadMore': {
                const fields = [];
                for (const a of m.args) {
                    if (!(a.value.$ === 'expr' && a.label != null && Codegen.loadMoreLabels.has(a.label))) {
                        throw this.error('loadMore takes id:, threshold:, hasMore:, loading:, token: and enabled:; handle it in on loadMore(id)', a.loc ?? m.loc);
                    }
                    fields.push([a.label, a.value._0]);
                }
                props.push(new Prop(PropKey.loadMore, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'body': {
                const fields = [];
                m.args.forEach((a, i) => {
                    if (a.value.$ !== 'expr') throw this.error('body takes values, not actions', a.loc ?? m.loc);
                    const e = a.value._0;
                    const label = a.label ?? (i === 0 ? 'type' : '');
                    if (!Codegen.bodyLabels.has(label)) throw this.error(`unknown body argument ${label === '' ? `#${i + 1}` : label} (${sortedStrings(Codegen.bodyLabels).join(', ')})`, a.loc ?? m.loc);
                    if ((label === 'type' || label === 'shape' || label === 'material') && e.$ === 'enumCase') {
                        const allowed = label === 'type' ? Codegen.bodyTypes : (label === 'material' ? Codegen.physicsMaterials : new Set(['box', 'circle', 'capsule', 'rounded']));
                        if (!allowed.has(e._0)) throw this.error(`body ${label} is one of ${sortedStrings(allowed).map(x => '.' + x).join(', ')}`, a.loc ?? m.loc);
                    }
                    fields.push([label, e]);
                });
                if (!fields.some(f => f[0] === 'type')) fields.push(['type', lit(Value.string('dynamic'))]);
                props.push(new Prop(PropKey.body, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'letters': {
                const fields = [['type', lit(Value.string('dynamic'))], ['letters', lit(Value.true)]];
                for (const a of m.args) {
                    if (a.value.$ !== 'expr') throw this.error('letters takes values, not actions', a.loc ?? m.loc);
                    if (!(a.label != null && Codegen.letterLabels.has(a.label))) throw this.error(`letters takes ${sortedStrings(Codegen.letterLabels).map(x => x + ':').join(', ')}`, a.loc ?? m.loc);
                    fields.push([a.label, a.value._0]);
                }
                props.push(new Prop(PropKey.body, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'joint': {
                const fields = [];
                m.args.forEach((a, i) => {
                    if (a.value.$ !== 'expr') throw this.error('joint takes values, not actions', a.loc ?? m.loc);
                    const e = a.value._0;
                    const label = a.label ?? (i === 0 ? 'to' : '');
                    if (!Codegen.jointLabels.has(label)) throw this.error(`unknown joint argument ${label === '' ? `#${i + 1}` : label} (${sortedStrings(Codegen.jointLabels).join(', ')})`, a.loc ?? m.loc);
                    if (label === 'kind' && e.$ === 'enumCase' && !Codegen.jointKinds.has(e._0)) {
                        throw this.error(`joint kind is one of ${sortedStrings(Codegen.jointKinds).map(x => '.' + x).join(', ')}`, a.loc ?? m.loc);
                    }
                    fields.push([label, e]);
                });
                if (!fields.some(f => f[0] === 'kind')) fields.push(['kind', lit(Value.string('spring'))]);
                let sources = [[ExprAST.record(fields), scope]];
                const i = findLastIndex(props, p => p.key === PropKey.joint);
                if (i >= 0) {
                    sources = (this.jointSources.get(structKey(props[i].value)) ?? []).concat(sources);
                    props.splice(i, 1);
                }
                if (!(sources.length <= 16)) throw this.error('at most 16 joints per element', m.loc);
                const merged = new Scope(scope);
                const items = [];
                sources.forEach(([expression, origin], index) => {
                    if (origin === scope) {
                        items.push(expression);
                    } else {
                        merged.params.set(`$joint${index}`, [expression, origin]);
                        items.push(ExprAST.ident(`$joint${index}`, m.loc));
                    }
                });
                const value = this.propValue(ExprAST.list(items), merged);
                this.jointSources.set(structKey(value), sources);
                props.push(new Prop(PropKey.joint, value));
                break;
            }
            case 'glassGroup': {
                if (!(m.args.length <= 1)) throw this.error('glassGroup takes one value, spacing:', m.loc);
                const a = m.args[0];
                if (a === undefined) { props.push(new Prop(PropKey.glassGroup, cInt(0))); return; }
                if (!(a.value.$ === 'expr' && (a.label == null || a.label === 'spacing'))) throw this.error('glassGroup takes spacing:', m.loc);
                props.push(new Prop(PropKey.glassGroup, this.propValue(a.value._0, scope)));
                break;
            }
            case 'glass': {
                const fields = [['material', lit(Value.string('glass'))]];
                for (const a of m.args) {
                    if (a.value.$ !== 'expr') throw this.error('glass takes values, not actions', a.loc ?? m.loc);
                    fields.push([a.label ?? 'radius', a.value._0]);
                }
                props.push(new Prop(PropKey.backdrop, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'hitShape': {
                if (!(m.args.length === 1 && m.args[0].label == null && m.args[0].value.$ === 'expr')) throw this.error('hitShape takes "circle" or "rect"', m.loc);
                const shape = this.constant$_$_(m.args[0].value._0, scope);
                if (shape !== null && !shape.equals(Value.string('circle')) && !shape.equals(Value.string('rect'))) throw this.error('hitShape takes "circle" or "rect"', m.loc);
                this.modifierArguments(m, props, scope);
                break;
            }
            case 'grayscale': {
                if (!(m.args.length === 1 && m.args[0].label === 'linear' && m.args[0].value.$ === 'expr')) throw this.error('grayscale takes linear: and applies to an Image; .colorEffect("grayscale", amount) is the shader', m.loc);
                props.push(new Prop(PropKey.grayscale, this.propValue(m.args[0].value._0, scope)));
                break;
            }
            case 'renderingMode': {
                if (!(m.args.length === 1 && m.args[0].label == null && m.args[0].value.$ === 'expr')) throw this.error('renderingMode takes "original" or "template"', m.loc);
                const mode = this.constant$_$_(m.args[0].value._0, scope);
                if (mode !== null && !mode.equals(Value.string('original')) && !mode.equals(Value.string('template'))) throw this.error('renderingMode takes "original" or "template"', m.loc);
                this.modifierArguments(m, props, scope);
                break;
            }
            case 'glyphRange': {
                if (!(m.args.length === 2 && m.args.every(a => a.label == null) && m.args[0].value.$ === 'expr' && m.args[1].value.$ === 'expr')) {
                    throw this.error('glyphRange takes the first and the end UTF-16 index of the glyphs to draw: glyphRange(from, to)', m.loc);
                }
                props.push(new Prop(PropKey.glyphRange, this.propValue(ExprAST.list([m.args[0].value._0, m.args[1].value._0]), scope)));
                break;
            }
            case 'snapshotSource':
                props.push(new Prop(PropKey.snapshotSource, this.snapshotSourceValue(m.args, scope, m.loc)));
                break;
            case 'rowPin': {
                const fields = [];
                for (const a of m.args) {
                    if (!(a.value.$ === 'expr' && a.label != null && Codegen.rowPinLabels.has(a.label))) {
                        throw this.error('rowPin takes id:, from:, to: or until:, line:, edge:, top:, bottom: and level:', a.loc ?? m.loc);
                    }
                    const e = a.value._0;
                    if (a.label === 'edge' && e.$ === 'enumCase' && e._0 !== 'top' && e._0 !== 'bottom') throw this.error('rowPin edge is .top or .bottom', a.loc ?? m.loc);
                    fields.push([a.label, e]);
                }
                if (fields.some(f => f[0] === 'to') && fields.some(f => f[0] === 'until')) throw this.error('rowPin ends at to: or before until:, not both', m.loc);
                if (!fields.some(f => f[0] === 'from')) throw this.error('rowPin needs the key of its first row: rowPin(from: row.k)', m.loc);
                props.push(new Prop(PropKey.rowPin, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'flightTarget': {
                const fields = [];
                m.args.forEach((a, i) => {
                    if (a.value.$ !== 'expr') throw this.error('flightTarget takes values, not actions', a.loc ?? m.loc);
                    const label = a.label ?? (i === 0 ? 'id' : '');
                    if (!['id', 'hold', 'content', 'standIn'].includes(label)) throw this.error('flightTarget takes the flight id, hold: seconds, content: [x, y, w, h] and standIn: bool', a.loc ?? m.loc);
                    fields.push([label, a.value._0]);
                });
                if (!fields.some(f => f[0] === 'id')) throw this.error('flightTarget needs the flight id: flightTarget("send", hold: 0.5)', m.loc);
                props.push(new Prop(PropKey.flightTarget, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'stroke': {
                const problem = Codegen.strokeMisuse(m.args);
                if (problem !== null) throw this.error(problem, m.loc);
                if (m.args.some(a => a.label != null)) {
                    return this.recordModifierProp(PropKey.stroke, m, props, scope);
                }
                this.modifierArguments(m, props, scope);
                break;
            }
            case 'cornerRadius': case 'radius': case 'corner': {
                if (m.args.some(a => a.label != null)) {
                    const fields = [];
                    for (const a of m.args) {
                        if (a.value.$ !== 'expr') throw this.error(`${m.name} takes values, not actions`, a.loc ?? m.loc);
                        const label = a.label ?? 'all';
                        if (!Codegen.cornerLabels.has(label)) throw this.error(`unknown corner ${label} (topLeading, topTrailing, bottomLeading, bottomTrailing, curve, clamp)`, a.loc ?? m.loc);
                        fields.push([label, a.value._0]);
                    }
                    props.push(new Prop(PropKey.corners, this.propValue(ExprAST.record(fields), scope)));
                    return;
                }
                this.modifierArguments(m, props, scope);
                break;
            }
            case 'contentInsets': case 'scrollerInsets': {
                const fields = [];
                for (const a of m.args) {
                    if (a.value.$ !== 'expr') throw this.error(`${m.name} takes values, not actions`, a.loc ?? m.loc);
                    if (!(a.label != null && (a.label === 'top' || a.label === 'bottom'))) throw this.error(`.${m.name} takes top: and bottom:`, a.loc ?? m.loc);
                    fields.push([a.label, a.value._0]);
                }
                if (fields.length === 0) throw this.error(`.${m.name} needs top: or bottom:`, m.loc);
                props.push(new Prop(m.name === 'contentInsets' ? PropKey.contentInsets : PropKey.scrollerInsets, this.propValue(ExprAST.record(fields), scope)));
                break;
            }
            case 'tint': {
                let mm = Codegen.colorModifier(m) ?? m;
                const i = mm.args.findIndex(a => a.label === 'grey');
                if (i >= 0) {
                    if (!(mm.args[i].value.$ === 'expr' && mm.args.length === 2)) throw this.error('tint takes a colour, then opacity: and grey:', m.loc);
                    props.push(new Prop(PropKey.greyTint, this.propValue(mm.args[i].value._0, scope)));
                    mm = withArgs(mm, mm.args.filter((_, j) => j !== i));
                }
                this.modifierArguments(mm, props, scope);
                break;
            }
            case 'secretText': {
                let mm = m;
                const i = mm.args.findIndex(a => a.label === 'format');
                if (i >= 0) {
                    if (!(mm.args[i].value.$ === 'expr' && mm.args.length === 2)) throw this.error('secretText takes a name, then format:', m.loc);
                    props.push(new Prop(PropKey.secretFormat, this.propValue(mm.args[i].value._0, scope)));
                    mm = withArgs(mm, mm.args.filter((_, j) => j !== i));
                }
                this.modifierArguments(mm, props, scope);
                break;
            }
            case 'border': {
                let mm = Codegen.colorModifier(m) ?? m;
                if (mm.args.some(a => a.label != null && Codegen.sideLabels.has(a.label))) {
                    const fields = [];
                    const rest = [];
                    for (const a of mm.args) {
                        const side = a.label != null ? Codegen.sideLabels.get(a.label) : undefined;
                        if (side !== undefined) {
                            if (a.value.$ !== 'expr') throw this.error('border takes values, not actions', a.loc ?? m.loc);
                            fields.push([side, a.value._0]);
                        } else {
                            rest.push(a);
                        }
                    }
                    props.push(new Prop(PropKey.borderSides, this.propValue(ExprAST.record(fields), scope)));
                    if (!rest.some(a => a.label === 'color' || a.label == null)) props.push(new Prop(PropKey.borderColor, cStr('separator')));
                    mm = withArgs(mm, rest);
                    if (rest.length === 0) return;
                } else if (mm.args.length !== 0 && !mm.args.some((a, i) => a.label === 'width' || (a.label == null && i > 0))
                    && !props.some(p => p.key === PropKey.borderWidth || p.key === PropKey.borderSides)) {
                    props.push(new Prop(PropKey.borderWidth, cInt(1)));
                }
                this.modifierArguments(mm, props, scope);
                break;
            }
            case 'animation': case 'keyframes': case 'colorAnimation':
                if (m.args.some(a => a.label != null)) {
                    return this.recordModifierProp(m.name === 'animation' ? PropKey.animation : (m.name === 'keyframes' ? PropKey.keyframes : PropKey.colorAnimation), m, props, scope);
                }
                this.modifierArguments(m, props, scope);
                break;
            case 'aboveNatives':
                if (m.args.some(a => a.label != null)) {
                    const fields = [];
                    for (const a of m.args) {
                        if (a.value.$ !== 'expr') throw this.error('aboveNatives takes values, not actions', a.loc ?? m.loc);
                        const label = a.label ?? 'value';
                        if (!(label === 'value' || label === 'inScroll')) throw this.error('aboveNatives takes a condition and inScroll:', a.loc ?? m.loc);
                        fields.push([label, a.value._0]);
                    }
                    props.push(new Prop(PropKey.aboveNatives, this.propValue(ExprAST.record(fields), scope)));
                    return;
                }
                this.modifierArguments(m, props, scope);
                break;
            case 'crossfade':
                if (m.args.some(a => a.label != null)) {
                    const fields = [];
                    for (const a of m.args) {
                        if (!(a.value.$ === 'expr' && (a.label == null || a.label === 'hosted'))) throw this.error('crossfade takes seconds and hosted:', a.loc ?? m.loc);
                        fields.push([a.label ?? 'value', a.value._0]);
                    }
                    props.push(new Prop(PropKey.crossfade, this.propValue(ExprAST.record(fields), scope)));
                    return;
                }
                this.modifierArguments(m, props, scope);
                break;
            case 'counter':
                if (m.args.some(a => a.label == null || a.label === 'mode')) {
                    throw this.error('counter() has one behaviour; it takes count:, kerned: and reversed:', m.loc);
                }
                if (m.args.length !== 0) {
                    props.push(new Prop(PropKey.counter, cBool(true)));
                }
                this.modifierArguments(m, props, scope);
                break;
            default: {
                if (Codegen.shaderModifiers.has(m.name)) {
                    props.push(new Prop(PropKey.shader, this.shaderValue(m.args, false, m.name, scope, m.loc)));
                    return;
                }
                const key = Codegen.effectKey(m.name);
                if (key !== null && m.args.some(a => a.label != null) && (m.name !== 'mask' || m.args.length > 1 || m.args[0].label !== 'shape')) {
                    return this.recordModifierProp(key, m, props, scope);
                }
                this.modifierArguments(Codegen.colorModifier(m) ?? m, props, scope);
            }
        }
    }

    static frameModifiers = new Set(['frame', 'fillWidth', 'fillHeight']);

    static namesValue(label, modifier, index) {
        if (!(index === 0 && PropKey.named(modifier) !== null)) return false;
        return label === LoomDocCatalog.valueLabels.get(modifier) || (label === 'color' && Codegen.colorModifiers.has(modifier));
    }

    modifierArguments(m, props, scope) {
        let args = m.args;
        let actionExclusive = false;
        if (args.some(a => a.value.$ === 'action')) {
            const idx = args.findIndex(a => a.label === 'exclusive');
            if (idx >= 0) {
                let b = null;
                if (args[idx].value.$ === 'expr') {
                    const c = this.constant$_$_(args[idx].value._0, scope);
                    if (c !== null && c.k === K.bool) b = c.v;
                }
                if (b === null) throw this.error('exclusive: must be a constant Bool', m.loc);
                actionExclusive = b;
                args = args.slice();
                args.splice(idx, 1);
            }
        }
        for (let i = 0; i < args.length; i++) {
            const a = args[i];
            const loc = a.loc ?? m.loc;
            if (a.value.$ === 'action') {
                const key = Codegen.modifierActionKey(m.name);
                if (key === null) throw this.error(Codegen.unknownActionModifier(m.name), m.loc);
                this.actionProp(key, a.value._0, scope, actionExclusive, props);
                continue;
            }
            if (a.value.$ !== 'expr') continue;
            const e = a.value._0;
            let key;
            const label = a.label ?? null;
            if (label !== null) {
                switch (m.name) {
                    case 'padding': key = Codegen.paddingLabels.get(label) ?? null; break;
                    case 'margin': key = Codegen.marginLabels.get(label) ?? null; break;
                    case 'lineHeight': key = label === 'points' ? PropKey.lineHeightPoints : (label === 'multiple' ? PropKey.lineHeight : null); break;
                    case 'offset': key = label === 'x' ? PropKey.offsetX : (label === 'y' ? PropKey.offsetY : null); break;
                    case 'scale': key = label === 'x' ? PropKey.scaleX : (label === 'y' ? PropKey.scaleY : null); break;
                    case 'font': key = label === 'size' ? PropKey.fontSize : (label === 'weight' ? PropKey.fontWeight : PropKey.named(label)); break;
                    case 'border': key = label === 'width' ? PropKey.borderWidth : (label === 'color' ? PropKey.borderColor : (label === 'dash' ? PropKey.dash : null)); break;
                    case 'accessibility': key = Codegen.accessibilityLabels.get(label) ?? null; break;
                    case 'counter': key = Codegen.counterLabels.get(label) ?? null; break;
                    case 'onLongPress': key = label === 'delay' ? PropKey.longPressDelay : null; break;
                    default:
                        if (PropKey.named(m.name) === null && !Codegen.frameModifiers.has(m.name)) {
                            this.reportLostInput(`unknown modifier .${m.name}${Codegen.similarModifiers(m.name)}; its labels set properties of the view itself`, m.loc, scope);
                        }
                        key = Codegen.namesValue(label, m.name, i) ? PropKey.named(m.name) : PropKey.named(label);
                }
            } else if (i === 0) {
                switch (m.name) {
                    case 'border': key = PropKey.borderColor; break;
                    case 'frame': key = PropKey.width; break;
                    case 'accessibility': key = PropKey.accessibilityLabel; break;
                    case 'weight': key = PropKey.fontWeight; break;
                    default: key = PropKey.named(m.name);
                }
            } else if (m.name === 'border') {
                key = PropKey.borderWidth;
            } else {
                key = null;
            }
            if (key === null) throw this.error(`unknown modifier argument .${m.name}(${label ?? '_'}:)`, loc);
            if (key === PropKey.binding) {
                props.push(new Prop(PropKey.binding, this.bindingSlot(e, loc, scope)));
            } else {
                const value = this.propValue(e, scope);
                if ((key === PropKey.prefix || key === PropKey.suffix) && value.$ === 'constant' && value._0.k === K.string && value._0.v === '') continue;
                this.lintTheme(key, value, e, scope, loc);
                this.lintValue(key, e, '.' + m.name, scope, loc);
                props.push(new Prop(key, value));
            }
        }
        if (args.length === 0 || m.name === 'fillWidth' || m.name === 'fillHeight') {
            switch (m.name) {
                case 'border': props.push(new Prop(PropKey.borderWidth, cInt(1))); props.push(new Prop(PropKey.borderColor, cStr('separator'))); break;
                case 'grow': case 'fill': case 'flexible':
                    props.push(new Prop(PropKey.grow, cInt(1)));
                    break;
                case 'fillWidth': props.push(new Prop(PropKey.maxWidth, cStr('infinity'))); break;
                case 'fillHeight': props.push(new Prop(PropKey.maxHeight, cStr('infinity'))); break;
                case 'shadow': props.push(new Prop(PropKey.shadow, cInt(6))); break;
                case 'animation': props.push(new Prop(PropKey.animation, cDouble(0.25))); break;
                case 'colorAnimation': props.push(new Prop(PropKey.colorAnimation, cDouble(0.25))); break;
                default: {
                    const k = PropKey.named(m.name);
                    if (k === null) throw this.error(`unknown modifier .${m.name}`, m.loc);
                    props.push(new Prop(k, cBool(true)));
                }
            }
        }
    }

    static symbolLabels = new Set(['size', 'weight', 'fallback']);
    static soundLabels = new Set(['name', 'loop', 'volume', 'pitch', 'pan', 'playing', 'trigger', 'spatial', 'range', 'voices', 'fade']);

    static audioLabels = new Set(['music', 'musicVolume', 'loopMusic', 'crossfade', 'volume', 'effectsVolume', 'paused', 'listener', 'range', 'rolloff', 'spatial', 'voices']);

    static audioSpatialModes = new Set(['panning', 'hrtf']);

    static rowPinLabels = new Set(['id', 'from', 'to', 'until', 'line', 'edge', 'top', 'bottom', 'level']);
    static loadMoreLabels = new Set(['id', 'threshold', 'hasMore', 'loading', 'token', 'enabled']);

    static revealLabels = new Set(['leading', 'trailing', 'trailingInset', 'style', 'surface', 'surfaceRadius', 'surfaceInset', 'edge', 'drag']);
    static swipeDragLabels = new Set(['leading', 'trailing', 'edge']);
    static swipeDragFields = ['phase', 'progress', 'velocity', 'translation'];
    static dragFields = ['dx', 'dy', 'ended', 'x', 'y', 'vx', 'vy', 'began', 'modifiers'];
    static adjustDirection = '#increment';

    static actionKey(name) {
        switch (name) {
            case 'onChange': return PropKey.onChange;
            case 'onMenu': return PropKey.onMenu;
            case 'onLink': return PropKey.onLink;
            case 'onTextAction': return PropKey.onTextAction;
            case 'onDrag': return PropKey.onDrag;
            case 'onMove': return PropKey.onMove;
            case 'reveal': case 'onReveal': case 'onSwipeDrag': return PropKey.onReveal;
            case 'onLongPress': return PropKey.onLongPress;
            case 'onSwipe': return PropKey.onSwipe;
            case 'onHover': return PropKey.onHover;
            case 'onRemove': return PropKey.onRemove;
            case 'onFocus': return PropKey.onFocus;
            case 'onScrub': return PropKey.onScrub;
            case 'onPage': return PropKey.onPage;
            case 'onDrop': return PropKey.onDrop;
            case 'onDropHover': return PropKey.onDropHover;
            case 'onDoubleTap': return PropKey.onDoubleTap;
            case 'onMagnify': return PropKey.onMagnify;
            case 'onRotate': return PropKey.onRotate;
            case 'onPress': return PropKey.onPress;
            case 'onScroll': return PropKey.onScroll;
            case 'onLook': return PropKey.onLook;
            case 'onZoom': return PropKey.onZoom;
            case 'onZoomOut': return PropKey.onZoomOut;
            case 'onAppear': return PropKey.onAppear;
            case 'onDisappear': return PropKey.onDisappear;
            case 'onFlight': return PropKey.onFlight;
            case 'accessibilityAction': case 'onAccessibilityAction': return PropKey.onAccessibilityAction;
            case 'onAccessibilityPress': return PropKey.onAccessibilityPress;
            default: return PropKey.onTap;
        }
    }

    static engineHandlerParameters = new Map([
        ['liveScroll', ['phase', 'y', 'id', 't']],
        ['windowInput', ['kind', 'dx', 'dy', 'phase', 'precise', 'over', 'momentum']],
    ]);

    static actionModifierNames = ['onTap', 'onChange', 'onMenu', 'onLongPress', 'onDoubleTap', 'onMagnify', 'onRotate', 'onPress', 'onScroll', 'onLook', 'onHover', 'onDrag', 'onSwipe', 'onSwipeDrag', 'onFocus', 'onLink', 'onTextAction', 'onRemove', 'onScrub', 'onPage', 'onDrop', 'onDropHover', 'onZoom', 'onZoomOut', 'reveal', 'onReveal', 'accessibilityAction', 'onAccessibilityAction', 'onAccessibilityPress', 'onAppear', 'onDisappear', 'onFlight'];

    static modifierActionKey(name) {
        if (!Codegen.actionModifierNames.includes(name)) return null;
        return Codegen.actionKey(name);
    }

    static argumentActionKey(label) {
        if (label === null || label === undefined || label === 'action') return PropKey.onTap;
        return Codegen.modifierActionKey(label);
    }

    static unknownActionArgument(label) {
        return Codegen.unknownAction(`action argument ${label}`, label);
    }

    static swiftUIActionHints = new Map([
        ['onScrollGeometryChange', 'bind the offset with ScrollView(offset: $y) or the extents with .geometry($g); .onChange { … } on the ScrollView runs as it scrolls'],
        ['onScrollPhaseChange', 'bind the offset with ScrollView(offset: $y) or the extents with .geometry($g); .onChange { … } on the ScrollView runs as it scrolls'],
        ['task', 'a document has no appear event; the host sets state or calls an `on` handler'],
        ['onSubmit', 'a TextField runs its .onTap { … } on Return'],
        ['onCommit', 'a TextField runs its .onTap { … } on Return'],
        ['onTapGesture', 'use .onTap { … }'],
        ['onClick', 'use .onTap { … }'],
        ['contextMenu', 'use .onMenu { … }; the block runs on a right click or a long press'],
        ['onKeyPress', 'keys reach a document through `on key(name, modifiers)`: arrows, escape, pageUp, pageDown, home, end, return, delete, space'],
        ['onReceive', 'libraries publish values into state slots; an `on` handler runs when the host calls it'],
        ['onDelete', 'use .reveal(trailing: […]) { … } on the row, or .onRemove { … }'],
        ['gesture', 'use .onDrag { … }, .onLongPress { … } or .onSwipe { … }'],
    ]);

    static unknownActionModifier(name) {
        return Codegen.unknownAction(`action modifier .${name}`, name);
    }

    static unknownAction(what, name) {
        const hint = Codegen.swiftUIActionHints.get(name);
        if (hint !== undefined) {
            return `unknown ${what}: ${hint} (${LoomDocs.unavailable(name) == null ? '`loomc docs start`, What a document cannot see' : `\`loomc docs ${name}\``})`;
        }
        const lowered = name.toLowerCase();
        const limit = Math.max(2, Math.trunc(characterCount(name) / 3));
        const scored = [];
        for (const candidate of Codegen.actionModifierNames) {
            const distance = Codegen.editDistance(lowered, candidate.toLowerCase());
            if (distance <= limit) scored.push({ name: candidate, distance });
        }
        scored.sort((a, b) => (a.distance !== b.distance ? a.distance - b.distance : compareStrings(a.name, b.name)));
        const near = scored.slice(0, 3).map(s => '.' + s.name);
        const suggestion = near.length === 0 ? '' : ` (did you mean ${near.join(', ')}?)`;
        return `unknown ${what}${suggestion}; a block goes on .onTap, .onChange, .onMenu, .onLongPress, .onDoubleTap, .onMagnify, .onRotate, .onPress, .onScroll, .onLook, .onHover, .onDrag, .onSwipe, .onFocus, .onLink, .onTextAction, .onRemove, .onDrop, .onDropHover, .onScrub, .onPage, .onZoom, .onZoomOut, .reveal or .accessibilityAction`;
    }

    actionScope(key, scope) {
        const named = names => {
            const inner = new Scope(scope);
            names.forEach((name, i) => inner.locals.set(name, scope.localCount + i));
            inner.localCount = scope.localCount + names.length;
            return inner;
        };
        switch (key) {
            case PropKey.onChange: return this.changeScope(scope);
            case PropKey.onChangeOf: return named(['newValue', 'oldValue']);
            case PropKey.onLink: return this.linkScope(scope);
            case PropKey.onTextAction: return named(['phase', 'id', 'payload', 'x', 'y', 'width', 'height']);
            case PropKey.onDrag: return named(Codegen.dragFields);
            case PropKey.onReveal: case PropKey.onAccessibilityAction: return named(['action']);
            case PropKey.onAccessibilityAdjust: return named([Codegen.adjustDirection]);
            case PropKey.onSwipe: return named(['direction']);
            case PropKey.onHover: return named(['hovering']);
            case PropKey.onFlight: return named(['landing']);
            case PropKey.onRemove: return named(['id']);
            case PropKey.onFocus: return named(['focused', 'responder', 'animated']);
            case PropKey.onDropHover: case PropKey.onDrop:
                return named(key === PropKey.onDrop ? ['kinds', 'files', 'text', 'pasteboard'] : ['hovering', 'kinds', 'files', 'text']);
            case PropKey.onDoubleTap: return named(['x', 'y']);
            case PropKey.onPress: return named(['pressed', 'x', 'y']);
            case PropKey.onMagnify: case PropKey.onRotate:
                return named([key === PropKey.onMagnify ? 'magnification' : 'degrees', 'ended', 'x', 'y', 'cancelled']);
            case PropKey.onScroll: return named(['dx', 'dy', 'phase', 'momentum', 'x', 'y', 't', 'precise', 'modifiers', 'inverted', 'momentumPhase']);
            case PropKey.onLook: return named(['dx', 'dy', 'locked']);
            case PropKey.onMove: return named(['from', 'to']);
            case PropKey.onScrub: return named(['phase', 'value']);
            case PropKey.onPage: return named(['position', 'animated']);
            case PropKey.onZoom: return named(['x', 'index']);
            case PropKey.onZoomOut: return scope;
            default: return scope;
        }
    }

    linkScope(scope) {
        const inner = new Scope(scope);
        inner.locals.set('url', scope.localCount);
        inner.localCount = scope.localCount + 1;
        return inner;
    }

    changeScope(scope) {
        const inner = new Scope(scope);
        inner.locals.set('newValue', scope.localCount);
        inner.localCount = scope.localCount + 1;
        return inner;
    }

    propValue(e, scope) {
        return this.foldedProperty(e, scope) ?? PropValue.expr(this.exprRef(e, scope));
    }

    foldedProperty(e, scope) {
        const expressionCount = this.exprs.length;
        const code = [];
        const value = this.constant$_$_$_(e, scope, code);
        if (value !== null) return PropValue.constant(value);
        if (!this.foldExceeded && this.exprs.length === expressionCount && code.length <= 4096) {
            return PropValue.expr(this.internExpr(code));
        }
        return null;
    }

    exprRef(e, scope) {
        const code = this.expressionCode(e, scope);
        return this.internExpr(code);
    }

    fieldIndexRef(index, scope) {
        if (index === null || index === undefined) return this.internExpr([Instr.push(Value.null)]);
        const code = this.expressionCode(index, scope);
        if (code.length === 1 && code[0].$ === 'push' && code[0]._0.k === K.null) {
            return this.internExpr([Instr.push(Value.string(''))]);
        }
        return this.internExpr(code);
    }

    expressionCode(e, scope) {
        let code = [];
        this.emit(e, scope, code);
        if (code.length > 4096 && this.inlineEnabled) {
            this.inlineEnabled = false;
            try {
                code = [];
                this.emit(e, scope, code);
            } finally {
                this.inlineEnabled = true;
            }
        }
        if (!(code.length <= 4096)) throw this.error('expression too long', null);
        return code;
    }

    internExpr(code) {
        const key = codeKey(code);
        let bucket = this.exprIndex.get(key);
        if (bucket !== undefined) {
            for (const entry of bucket) if (sameCode(entry.code, code)) return entry.index;
        } else {
            bucket = [];
            this.exprIndex.set(key, bucket);
        }
        const index = this.exprs.length;
        bucket.push({ code, index });
        this.exprs.push(new Expr(code));
        return index;
    }

    static conversionHint(name) {
        switch (name) {
            case 'Double': case 'Int': case 'Float': case 'CGFloat': case 'Int64': case 'Number':
                return '. Numbers need no casts: / is real division (7 / 2 is 3.5) and whole results print without a fraction; use floor, round or fixed(x, 0) for whole numbers and parseInt or parseDouble for strings';
            case 'String':
                return '. Use str(x) or "\\(x)"';
            case 'Bool':
                return '. Compare instead, for example x != 0';
            default:
                return '';
        }
    }

    static foldBudgetMessage(subject) {
        return `${subject}: computing its value when compiling takes more than ${VM.stepLimit} evaluation steps, the compile-time limit. Build fewer or smaller records here; supply large data from the host (runtime.set) or, for tests and shots, from "state" in the screen's .mock.json`;
    }

    constant$_$_(e, scope) {
        return this.constant$_$_$_(e, scope, []);
    }

    constant$_$_$_(e, scope, code) {
        switch (e.$) {
            case 'literal':
                this.foldExceeded = false;
                return e._0;
            case 'enumCase':
                this.foldExceeded = false;
                return Value.string(e._0);
            default:
                this.emit(e, scope, code);
        }
        this.foldExceeded = false;
        if (code.length === 1 && code[0].$ === 'push') return code[0]._0;
        for (const i of code) {
            switch (i.$) {
                case 'slot': case 'local': case 'host': return null;
                case 'call': if (i._0.requiresEnvironment) return null; continue;
                case 'apply': if (!this.isFoldable(i._0)) return null; continue;
                case 'each': if (!this.isFoldable(i._1) || this.lowestCapture(i._1) < i._2) return null; continue;
                default: continue;
            }
        }
        const work = { value: 0 };
        const value = VM.eval$_$slots$locals$env$program$work(new Expr(code), [], [], null, this.exprs, work);
        if (work.value > VM.stepLimit && value.isNull) {
            this.foldExceeded = true;
            return null;
        }
        return value;
    }

    constant(e, scope, code) {
        return code === undefined ? this.constant$_$_(e, scope) : this.constant$_$_$_(e, scope, code);
    }

    checkEnumComparison(a, b, scope) {
        const left = typeUnwrapped(this.typeOf(a, scope));
        const right = typeUnwrapped(this.typeOf(b, scope));
        if (this.declaration(left)?.$ === 'enumeration' && b.$ === 'enumCase') this.requireType(b, left, scope, b._1);
        if (this.declaration(right)?.$ === 'enumeration' && a.$ === 'enumCase') this.requireType(a, right, scope, a._1);
    }

    emit(e, scope, code) {
        try {
            this.emitExpression(e, scope, code);
        } catch (error) {
            if (error instanceof CompileError) throw Codegen.located(error, scope.module, this.modules);
            throw error;
        }
    }

    emitExpression(e, scope, code) {
        if (this.unrolling > 0 && this.emitUnrolled(e, scope, code)) return;
        switch (e.$) {
            case 'literal': code.push(Instr.push(e._0)); break;
            case 'enumCase': code.push(Instr.push(Value.string(e._0))); break;
            case 'ident': this.emitIdentifier(e._0, e._1, scope, code); break;
            case 'binding': this.emitBinding(e._0, e._1, scope, code); break;
            case 'interpolation': this.emitInterpolation(e._0, scope, code); break;
            case 'list': this.emitList(e._0, scope, code); break;
            case 'record': this.emitRecord(e._0, scope, code); break;
            case 'unary':
                this.emitExpression(e._1, scope, code);
                code.push(Instr.unary(e._0));
                break;
            case 'binary': this.emitBinary(e._0, e._1, e._2, scope, code); break;
            case 'ternary': this.emitTernary(e._0, e._1, e._2, scope, code); break;
            case 'field': this.emitField(e._0, e._1, e._2 ?? null, scope, code); break;
            case 'index': this.emitIndex(e._0, e._1, scope, code); break;
            case 'awaitCall': throw Codegen.compileError('await is only allowed inside actions', e.loc);
            case 'lambda': throw Codegen.compileError('a lambda only goes in map, filter, sum, sortBy, any, all, count, first, findIndex, minBy, maxBy groupBy or reduce', e._2);
            case 'call': this.emitCall(e._0, e._1, scope, code, e._2); break;
            default: throw new Error(`unknown expression ${e.$}`);
        }
        if (code.length > 4096) throw Codegen.compileError('expression too long', null);
    }

    emitIdentifier(name, l, scope, code) {
        if (this.emitPreludeConstant(name, l, scope, code)) return;
        const reference = scope.lookupReference(name);
        if (reference !== null && reference.$ === 'local') {
            code.push(Instr.local(reference._0));
        } else if (reference !== null) {
            this.emit(reference._0, reference._1, code);
        } else {
            const slot = scope.module === 0 ? this.slots.get(name) : undefined;
            if (slot !== undefined) {
                code.push(Instr.slot(slot));
            } else if (name === Codegen.focusedFieldName) {
                code.push(Instr.slot(this.focusedFieldSlot()));
            } else if (!this.emitModuleConstant$_$scope$code(name, scope, code)) {
                throw Codegen.compileError(`unknown name ${name}`, l);
            }
        }
    }

    emitBinding(name, l, scope, code) {
        let slot = null;
        if (scope.module === 0 || scope.declaresOwn(name)) {
            const value = this.bindingSlot(ExprAST.binding(name, l), l, scope);
            if (value.$ === 'binding') slot = value._0;
        }
        if (slot === null) throw Codegen.compileError(`unknown state ${name}`, l);
        code.push(Instr.slot(slot));
    }

    emitInterpolation(parts, scope, code) {
        if (!(parts.length <= Codegen.literalChunk * 2)) throw Codegen.compileError(`a string with more than ${Codegen.literalChunk * 2} interpolated parts; split it`, null);
        for (const p of parts) this.emitExpression(p, scope, code);
        code.push(Instr.concat(clampU16(parts.length)));
    }

    emitList(items, scope, code) {
        if (!(items.length <= VM.collectionLimit)) throw Codegen.compileError(`a list literal with more than ${VM.collectionLimit} items`, null);
        let start = 0;
        do {
            const chunk = items.slice(start, Math.min(items.length, start + Codegen.literalChunk));
            for (const i of chunk) this.emitExpression(i, scope, code);
            code.push(Instr.makeList(chunk.length));
            if (start > 0) code.push(Instr.binary(BinaryOp.add));
            start += Codegen.literalChunk;
        } while (start < items.length);
    }

    emitRecord(fields, scope, code) {
        if (!(fields.length <= Codegen.literalChunk * 2)) throw Codegen.compileError(`a record literal with more than ${Codegen.literalChunk * 2} fields; nest it`, null);
        for (const [, v] of fields) this.emitExpression(v, scope, code);
        code.push(Instr.makeRecord(fields.map(f => f[0])));
    }

    emitBinary(op, a, b, scope, code) {
        if (op === BinaryOp.eq || op === BinaryOp.ne) this.checkComparison(a, b, scope);
        this.emitExpression(a, scope, code);
        if (op.shortCircuits) {
            const test = code.length;
            code.push(Instr.shortCircuit(op, 0));
            this.emitExpression(b, scope, code);
            Codegen.closeShortCircuit(op, test, code);
        } else {
            this.emitExpression(b, scope, code);
            code.push(Instr.binary(op));
        }
    }

    checkComparison(a, b, scope) {
        if (this.checksTypes) this.checkEnumComparison(a, b, scope);
    }

    emitTernary(c, a, b, scope, code) {
        this.emitExpression(c, scope, code);
        const jf = code.length;
        code.push(Instr.jumpIfFalse(0));
        this.emitExpression(a, scope, code);
        const j = code.length;
        code.push(Instr.jump(0));
        code[jf] = Instr.jumpIfFalse(code.length);
        this.emitExpression(b, scope, code);
        code[j] = Instr.jump(code.length);
    }

    emitField(base, name, loc, scope, code) {
        const route = this.fieldRoute(base, name, loc, scope, code);
        switch (route.$) {
            case 'emitted':
                return;
            case 'literalField':
                this.emit(route._0, route._1, code);
                break;
            case 'base':
                this.emitExpression(base, scope, code);
                code.push(Instr.field(name));
                break;
        }
    }

    fieldRoute(base, name, loc, scope, code) {
        if (base.$ === 'ident' && this.emitPrefixedField(base._0, base._1, name, scope, code)) return { $: 'emitted' };
        if (name === 'allCases') {
            const enumName = this.enumReference(base, scope);
            const decl = enumName !== null && enumName !== undefined ? this.file.types.get(enumName) : undefined;
            if (decl !== undefined && decl !== null) {
                code.push(Instr.push(Value.list(bareCases(decl).map(Value.string))));
                return { $: 'emitted' };
            }
        }
        if (this.checksTypes) {
            const value = this.checkMember(base, name, scope, loc);
            if (value !== null && value !== undefined) {
                code.push(Instr.push(Value.string(value)));
                return { $: 'emitted' };
            }
        }
        const record = this.recordLiteral(base, scope);
        if (record !== null && record !== undefined) {
            const [fields, origin] = record;
            const field = findLast(fields, f => f[0] === name);
            if (field !== null) return { $: 'literalField', _0: field[1], _1: origin };
        }
        return { $: 'base' };
    }

    emitPrefixedField(prefix, site, name, scope, code) {
        const reference = scope.lookupReference(prefix);
        const found = reference === null && scope.module === 0 ? this.slots.get(prefix) : undefined;
        const slot = found === undefined ? null : found;
        if (reference === null && slot === null && this.modules !== null
            && this.emitModuleConstant$_$scope$code(prefix + '.' + name, scope, code)) return true;
        if (!(site.offset < LoomCompiler.preludeBase && !this.checksTypes)) return false;
        if (slot !== null) {
            code.push(Instr.slot(slot));
            code.push(Instr.field(name));
            return true;
        }
        if (reference !== null && reference.$ === 'local') {
            code.push(Instr.local(reference._0));
            code.push(Instr.field(name));
            return true;
        }
        return false;
    }

    emitIndex(base, i, scope, code) {
        const item = this.literalListItem(base, i, scope);
        if (item !== null) {
            this.emit(item[0], item[1], code);
            return;
        }
        this.emitExpression(base, scope, code);
        this.emitExpression(i, scope, code);
        code.push(Instr.index);
    }

    literalListItem(base, i, scope) {
        if (this.checksTypes && i.$ === 'literal' && i._0.k === K.string) {
            this.checkMember(base, i._0.v, scope, null);
        }
        if (!(i.$ === 'literal' && i._0.k === K.int)) return null;
        const list = this.listLiteral(base, scope);
        if (list === null || list === undefined) return null;
        const k = i._0.v;
        const [items, origin] = list;
        if (!(k >= 0 && k < items.length)) return null;
        return [items[k], origin];
    }

    static closeShortCircuit(op, test, code) {
        if (Codegen.isOperand(code.slice(test + 1))) {
            code.splice(test, 1);
            code.push(Instr.binary(op));
        } else {
            code[test] = Instr.shortCircuit(op, code.length);
        }
    }

    static isOperand(code) {
        const first = code[0];
        if (first === undefined) return false;
        switch (code.length) {
            case 1:
                switch (first.$) {
                    case 'push': case 'slot': case 'local': return true;
                    case 'makeList': return first._0 === 0;
                    case 'makeRecord': return first._0.keys.length === 0;
                    default: return false;
                }
            case 2:
                if (code[1].$ !== 'field') return false;
                return first.$ === 'slot' || first.$ === 'local';
            default:
                return false;
        }
    }

    emitCall(name, args, scope, code, l) {
        const route = this.callRoute(name, args, scope);
        switch (route.$) {
            case 'cubicBezier': return this.emitCubicBezier(args, scope, code, l);
            case 'enumConstructor': return this.emitEnumConstructor(route._0, route._1, route._2, scope, code, l);
            case 'match': return this.emitMatch(args, scope, code, l);
            case 'closure': return this.emitClosureCall(name, route._0, route._1, args, scope, code, l);
            case 'higherOrder': return this.emitHigherOrder(name, args, scope, code, l);
            case 'user': return this.emitUserFunctionCall(name, route._0, route._1, route._2, args, scope, code, l);
            case 'host': return this.emitHostCall(name, args, scope, code, l);
            case 'action': throw Codegen.compileError(route.isAsync ? `${name} is async; call it with \`await\` inside an action` : `${name} is an action function; call it inside an action`, l);
            case 'each': return this.emitEachCall(route._0, name, args, scope, code, l);
            case 'builtin': return this.emitBuiltinCall(name, args, scope, code, l);
        }
    }

    callRoute(name, args, scope) {
        if (name === 'cubicBezier') return { $: 'cubicBezier' };
        const constructor = this.enumConstructor(name, args, scope);
        if (constructor !== null && constructor !== undefined) return { $: 'enumConstructor', _0: constructor[0], _1: constructor[1], _2: constructor[2] };
        if (name === 'match' && !this.userFunctions.has(name)) return { $: 'match' };
        const target = this.closure$named$in(name, scope);
        if (target !== null && target !== undefined) return { $: 'closure', _0: target.expression, _1: target.scope };
        const resolvedName = this.modules !== null ? this.modules.symbol(name, scope.module) : name;
        if (this.file.functionTypes.get(resolvedName)?.isHigherOrder === true) return { $: 'higherOrder' };
        const f = this.userFunctions.get(resolvedName);
        if (f !== undefined) return { $: 'user', _0: resolvedName, _1: f.index, _2: f.arity };
        if (name.includes('.')) return { $: 'host' };
        const af = this.resolvedActionFunctions.get(name);
        if (af !== undefined) return { $: 'action', isAsync: af.isAsync };
        const op = EachOp.named(name);
        if (op !== null && (args.some(a => this.closure$_$in(a, scope) != null) || (args.length === 2 && (Builtin.named(name) === null || Codegen.readsField(op, args[1]))))) return { $: 'each', _0: op };
        return { $: 'builtin' };
    }

    static readsField(op, argument) {
        if (!((op === EachOp.count || op === EachOp.find) && argument.$ === 'literal' && argument._0.k === K.string)) return false;
        return true;
    }

    emitCubicBezier(args, scope, code, l) {
        if (args.length !== 4) throw Codegen.compileError('cubicBezier takes 4 numbers: cubicBezier(x1, y1, x2, y2)', l);
        for (const a of args) this.emitExpression(a, scope, code);
        code.push(Instr.makeList(4));
    }

    emitEnumConstructor(enumeration, member, args, scope, code, l) {
        const decl = this.file.types.get(enumeration) ?? null;
        if (member === 'from' && decl !== null) {
            if (args.length !== 1) throw Codegen.compileError(`${Codegen.displayName(enumeration)}.from takes one string argument`, l);
            const allowed = Value.list(bareCases(decl).map(Value.string));
            const ref = this.internExpr([Instr.push(allowed), Instr.local(0), Instr.call(Builtin.contains, 2), Instr.jumpIfFalse(6), Instr.local(0), Instr.jump(7), Instr.push(Value.null)]);
            this.emitExpression(args[0], scope, code);
            code.push(Instr.apply(ref, 1));
            return;
        }
        const payload = decl?.payloads.get(member) ?? null;
        if (!(payload !== null && args.length === 1)) throw Codegen.compileError('expected an enum case with one payload', l);
        this.requirePayloadType(args[0], payload, scope, l);
        code.push(Instr.push(Value.string(enumeration)));
        code.push(Instr.push(Value.string(member)));
        this.emitExpression(args[0], scope, code);
        code.push(Instr.makeRecord(['$enum', '$case', '$payload']));
    }

    requirePayloadType(value, payload, scope, l) {
        this.requireType(value, payload, scope, l);
    }

    emitClosureCall(name, expression, origin, args, scope, code, l) {
        if (!(expression.$ === 'lambda' && expression._0.length === args.length)) throw Codegen.compileError(`wrong number of closure arguments for ${name}`, l);
        this.emitScopedCall(args, expression._0, new Map(), expression._1, [], scope, origin, new Map(), code, l);
    }

    emitUserFunctionCall(name, resolvedName, index, arity, args, scope, code, l) {
        if (args.length !== arity) throw Codegen.compileError(`${name} takes ${arity} argument${arity === 1 ? '' : 's'}`, l);
        this.checkUserFunctionArguments(resolvedName, args, scope, l);
        if (this.emitInlined(resolvedName, args, scope, code)) return;
        for (const a of args) this.emitExpression(a, scope, code);
        code.push(Instr.apply(index, arity));
    }

    checkUserFunctionArguments(resolvedName, args, scope, l) {
        const types = this.file.functionTypes.get(resolvedName);
        const fn = this.pureDeclaration(resolvedName);
        if (types === undefined || types === null || fn === null) return;
        const bindings = types.generics.size === 0 ? new Map() : this.genericBindings(types, fn.params, args, scope, l);
        const n = Math.min(fn.params.length, args.length);
        for (let i = 0; i < n; i++) {
            const type = types.parameters.get(fn.params[i]);
            if (type !== undefined && type !== null) this.requireType(args[i], this.substitute(type, types.generics, bindings), scope, l);
        }
    }

    emitHostCall(name, args, scope, code, l) {
        const dot = name.indexOf('.');
        const owner = dot < 0 ? name : name.slice(0, dot);
        const ownerIsValue = scope.lookupReference(owner) !== null || (scope.module === 0 && this.slots.has(owner));
        if (ownerIsValue && !(this.modules?.imports.get(scope.module) ?? this.file.imports).has(owner)) {
            const fn = name.slice(owner.length + 1);
            const isDeclared = this.userFunctions.has(this.modules?.symbol(fn, scope.module) ?? fn);
            throw Codegen.compileError(`unknown function ${fn} on ${owner}` + (isDeclared ? `; write ${fn}(${owner})` : `: a value takes only functions of the standard library, as in ${owner}.upper()`), l);
        }
        const index = this.hostFunction(name, args.length, LoomFunction.Kind.pure, l, scope.module);
        for (const a of args) this.emitExpression(a, scope, code);
        code.push(Instr.host(index, clampU8(args.length)));
    }

    emitEachCall(op, name, args, scope, code, l) {
        if (this.emitUnrolledQuantifier(op, args, scope, code)) return;
        if (args.length !== (op === EachOp.reduce ? 3 : 2)) throw Codegen.compileError(op === EachOp.reduce ? 'reduce(list, initial, (acc, x) => …)' : `${name}(list, x => …)`, l);
        for (const a of args.slice(0, -1)) this.emitExpression(a, scope, code);
        const element = this.elementType(args[0], scope);
        code.push(this.lambda(op, args[args.length - 1], element, scope, l));
    }

    elementType(list, scope) {
        return this.checksTypes ? typeIterated(this.typeOf(list, scope)) : null;
    }

    emitBuiltinCall(name, args, scope, code, l) {
        const fn = Builtin.named(name);
        if (fn === null) throw Codegen.compileError(`unknown function ${name}` + Codegen.conversionHint(name), l);
        if (fn === Builtin.jsonDecode) {
            this.emitJSONDecode(args, scope, code, l);
            return;
        }
        const message = Codegen.builtinArityProblem(fn, name, args.length);
        if (message !== null) throw Codegen.compileError(message, l);
        for (const a of args) this.emitExpression(a, scope, code);
        code.push(Instr.call(fn, clampU8(args.length)));
    }

    static builtinArityProblem(fn, name, count) {
        const B = Builtin;
        const within = (lo, hi) => count >= lo && count <= hi;
        switch (fn) {
            case B.jsonParse: case B.jsonEncode: case B.dateParse: case B.parseInt: case B.parseDouble:
                return count === 1 ? null : `${name} takes one argument`;
            case B.dateFormat: case B.dateDayRange:
                return within(1, 2) ? null : `${name} takes a date and an optional time zone`;
            case B.regexExtract:
                return within(2, 3) ? null : 'regexExtract takes string, pattern and optional group';
            case B.regexFindAll:
                return within(2, 4) ? null : 'regexFindAll takes string, pattern, optional limit and optional group';
            case B.mergeRecord:
                return within(1, 16) ? null : 'mergeRecord takes 1…16 records';
            case B.indexOf:
                return within(2, 3) ? null : 'indexOf takes a text or a list, the part to find and an optional start index';
            case B.removeAt:
                return count === 2 ? null : 'removeAt takes a list and an index';
            case B.oklch:
                return count === 1 ? null : 'oklch takes an sRGB colour [r, g, b]';
            case B.luma:
                return count === 1 ? null : 'luma takes one colour: "#rrggbb" or [r, g, b]';
            case B.oklchToRGB:
                return within(1, 3) ? null : 'oklchToRGB takes an OKLCH colour [l, c, h], optional steps and an optional chroma factor';
            case B.log:
                return within(1, 2) ? null : 'log takes a positive number and an optional base';
            case B.darker: case B.lighter:
                return within(1, 2) ? null : `${name} takes a colour and an optional amount 0…1`;
            case B.mix:
                return within(2, 3) ? null : 'mix takes two colours and an optional amount 0…1 of the second';
            case B.mixColors:
                return count === 3 || count === 4 ? null : 'mixColors takes two colours, a fraction from 0 to 1 and an optional space "hsb"';
            case B.textRuns:
                return within(2, 3) ? null : 'textRuns takes a string, a list of marks with UTF-16 offset and length, and an optional base span record';
            case B.bitAnd: case B.bitOr: case B.bitXor: case B.shiftLeft: case B.shiftRight: case B.wrapMul: case B.hash32:
                return count === 2 ? null : `${fn.name} takes two integers`;
            case B.splitWhitespace: case B.codepoints: case B.fromCodepoints: case B.emojiStripSkinTone: case B.emojiNormalize:
                return count === 1 ? null : `${fn.name} takes one argument`;
            case B.emojiWithSkinTone:
                return count === 2 ? null : 'emojiWithSkinTone takes an emoji and a skin tone modifier';
            case B.dateParts:
                return within(1, 2) ? null : 'dateParts takes Unix seconds and an optional time zone';
            case B.shortTime:
                return within(2, 3) ? null : 'shortTime takes an hour, a minute and an optional locale';
            case B.uses12HourClock:
                return within(0, 1) ? null : 'uses12HourClock takes an optional locale';
            case B.datePattern:
                return within(1, 2) ? null : 'datePattern takes a date template and an optional locale';
            case B.formatDatePattern:
                return within(2, 5) ? null : 'formatDatePattern takes Unix seconds, a date pattern, an optional locale, an optional time zone and an optional calendar ("locale" or "current")';
            case B.formatPercent:
                return within(1, 3) ? null : 'formatPercent takes a fraction, an optional maximum of fraction digits and an optional locale';
            case B.formatCompactNumber:
                return within(1, 2) ? null : 'formatCompactNumber takes an integer and an optional locale';
            case B.currencyName:
                return within(1, 2) ? null : 'currencyName takes a currency code and an optional locale';
            case B.formatUnits:
                return within(2, 6) ? null : 'formatUnits takes an integer, its decimals, optional maximum and minimum fraction digits and optional decimal and grouping separators';
            case B.formatDate:
                return within(1, 4) ? null : 'formatDate takes Unix seconds, a style or date template, an optional locale and an optional time zone';
            case B.percentEncode:
                return within(1, 2) ? null : 'percentEncode takes a text and an optional set: "path", "segment", "query", "fragment", "host" or "unreserved"';
            case B.placeDisc:
                return count === 1 ? null : 'placeDisc takes one record: size, step, margin, rects, discs, mode and the fields of the mode';
            case B.capitalize:
                return count === 1 ? null : 'capitalize takes one string';
            case B.symbolAvailable:
                return count === 1 ? null : 'symbolAvailable takes one SF Symbol name';
            case B.imageSize:
                return count === 1 ? null : 'imageSize takes one image name';
            case B.count: case B.str: case B.upper: case B.lower: case B.trim: case B.isEmpty: case B.utf16: case B.keys: case B.first: case B.last: case B.reverse: case B.unique:
            case B.abs: case B.round: case B.floor: case B.ceil: case B.hex: case B.compact: case B.sin: case B.cos: case B.tan: case B.sqrt:
            case B.sha256: case B.uuid: case B.base64: case B.base64Decode: case B.formatFileSize:
                return count === 1 ? null : `${name} takes one argument`;
            case B.contains: case B.startsWith: case B.endsWith: case B.split: case B.regexMatches: case B.zip: case B.chunk: case B.atan2: case B.pow:
                return count === 2 ? null : `${name} takes two arguments`;
            case B.formatCurrency:
                return within(1, 2) ? null : 'formatCurrency takes an amount and a currency code';
            case B.relativeDate:
                return within(1, 2) ? null : 'relativeDate takes Unix seconds and reference Unix seconds';
            case B.clamp: case B.replace: case B.filterEq:
                return count === 3 ? null : `${name} takes three arguments`;
            case B.join: case B.sum: case B.sort: case B.range: case B.random: case B.fixed: case B.formatNumber: case B.formatDuration:
                return within(1, 2) ? null : `${name} takes one or two arguments`;
            case B.slice: case B.substring: case B.padStart: case B.padEnd:
                return within(2, 3) ? null : `${name} takes two or three arguments`;
            case B.hsl:
                return within(3, 4) ? null : `${name} takes a hue, a saturation, a lightness and an optional alpha`;
            default:
                return null;
        }
    }

    emitMatch(args, scope, code, loc) {
        let name = null, member = null, payload = null;
        if (args.length === 4 && args[1].$ === 'field') {
            member = args[1]._1;
            name = this.enumReference(args[1]._0, scope) ?? null;
            if (name !== null) payload = this.file.types.get(name)?.payloads.get(member) ?? null;
        }
        if (!(payload !== null && args[2].$ === 'lambda' && args[2]._0.length === 1)) throw this.error('use match(value, Enum.case, payload => expression, fallback)', loc);
        const parameters = args[2]._0, body = args[2]._1;
        const subjectType = typeUnwrapped(this.typeOf(args[0], scope));
        const pattern = LoomType.named(name);
        if (!(subjectType.$ === 'unknown' || typeEq(this.canonical(subjectType), this.canonical(pattern)))) throw this.error(`pattern expects ${pattern}, got ${subjectType.description$beside(pattern)}`, loc);
        if (!(scope.localCount + EachOp.map.frame <= Codegen.maxLocals)) throw this.error('too many locals in match', loc);
        const subject = ExprAST.ident('$subject', loc);
        const frame = new Scope(scope);
        frame.bindLocal('$subject');
        frame.localCount = scope.localCount + EachOp.map.frame;
        const matched = new Scope(frame);
        matched.params.set(parameters[0], [ExprAST.field(subject, '$payload', null), frame]);
        matched.localTypes.set(parameters[0], payload);
        this.emitExpression(args[0], scope, code);
        code.push(Instr.makeList(1));
        const branch = [Instr.local(scope.localCount), Instr.field('$enum'), Instr.push(Value.string(name)), Instr.binary(BinaryOp.eq),
            Instr.local(scope.localCount), Instr.field('$case'), Instr.push(Value.string(member)), Instr.binary(BinaryOp.eq), Instr.binary(BinaryOp.and)];
        const test = branch.length;
        branch.push(Instr.jumpIfFalse(0));
        this.emitExpression(body, matched, branch);
        const jump = branch.length;
        branch.push(Instr.jump(0));
        branch[test] = Instr.jumpIfFalse(branch.length);
        this.emitExpression(args[3], frame, branch);
        branch[jump] = Instr.jump(branch.length);
        this.exprs.push(new Expr(branch));
        this.noteLambda(this.exprs.length - 1, 'match', loc, scope.module);
        code.push(Instr.each(EachOp.map, this.exprs.length - 1, scope.localCount));
        code.push(Instr.push(Value.int(0)));
        code.push(Instr.index);
    }

    emitJSONDecode(args, scope, code, l) {
        const type = args.length === 2 ? this.jsonDecodeTypeName(args[1], scope) : null;
        if (type === null || type === undefined) throw this.error('use jsonDecode(text, Type)', l);
        const schema = this.jsonSchema$named$loc(type, l);
        this.emitExpression(args[0], scope, code);
        code.push(Instr.push(schema));
        code.push(Instr.call(Builtin.jsonDecode, 2));
    }

    jsonSchema$named$loc(name, loc) {
        const cached = this.jsonSchemas.get(name);
        if (cached !== undefined) return cached;
        const budget = { value: 1024 };
        const schema = this.jsonSchema$_$depth$budget$loc(LoomType.named(name), 0, budget, loc);
        this.jsonSchemas.set(name, schema);
        return schema;
    }

    jsonSchema$_$depth$budget$loc(type, depth, budget, loc) {
        if (!(depth < 14 && budget.value > 0)) throw this.error('JSON type is recursive or too large', loc);
        budget.value -= 1;
        const byKey = (a, b) => compareStrings(a[0], b[0]);
        switch (type.$) {
            case 'named': {
                const name = type._0;
                const shape = this.file.types.get(name)?.shape ?? null;
                if (shape === null) {
                    this.validateType(type, loc);
                    if (name === 'fn') throw this.error('closures cannot be decoded', loc);
                    return Value.string(name);
                }
                if (shape.$ === 'record') {
                    const schema = new Map();
                    for (const [key, fieldType] of [...shape._0].sort(byKey)) schema.set(key, this.jsonSchema$_$depth$budget$loc(fieldType, depth + 1, budget, loc));
                    return Value.list([Value.string('record'), Value.record(schema)]);
                }
                const cases = shape._0;
                const payloadTypes = this.file.types.get(name)?.payloads ?? new Map();
                const payloads = new Map();
                for (const [key, payloadType] of [...payloadTypes].sort(byKey)) payloads.set(key, this.jsonSchema$_$depth$budget$loc(payloadType, depth + 1, budget, loc));
                const shown = this.modules !== null ? this.modules.typeSymbol(name, 0) : name;
                return Value.list([Value.string('enum'), Value.record(new Map([
                    ['name', Value.string(shown)],
                    ['bare', Value.list([...cases].filter(c => !payloadTypes.has(c)).sort(compareStrings).map(Value.string))],
                    ['payloads', Value.record(payloads)],
                ]))]);
            }
            case 'optional': return Value.list([Value.string('optional'), this.jsonSchema$_$depth$budget$loc(type._0, depth + 1, budget, loc)]);
            case 'list': return Value.list([Value.string('list'), this.jsonSchema$_$depth$budget$loc(type._0, depth + 1, budget, loc)]);
            case 'dictionary':
                if (!typeEq(type._0, LoomType.named('string'))) throw this.error('JSON object keys must be strings', loc);
                return Value.list([Value.string('dictionary'), this.jsonSchema$_$depth$budget$loc(type._1, depth + 1, budget, loc)]);
            default:
                throw this.error('expected a JSON type', loc);
        }
    }

    action(stmts, scope, exclusive = false) {
        if (exclusive || this.needsCPS(stmts)) {
            return this.compileAsyncAction(stmts, scope, exclusive);
        }
        const ops = this.actionOps(stmts, scope);
        const a = new Action(ops, exclusive);
        const index = this.actions.length;
        if (this.actions.length < 24) {
            const i = this.actions.findIndex(x => x.equals(a));
            if (i >= 0) return i;
        } else {
            for (let i = this.indexedActionCount; i < this.actions.length; i++) {
                const existing = structKey(this.actions[i]);
                if (!this.actionIndices.has(existing)) this.actionIndices.set(existing, i);
            }
            this.indexedActionCount = this.actions.length;
            const key = structKey(a);
            const found = this.actionIndices.get(key);
            if (found !== undefined) return found;
            this.actionIndices.set(key, index);
            this.indexedActionCount += 1;
        }
        this.actions.push(a);
        return index;
    }

    slot(name, l, scope) {
        if (scope.declaresLet(name)) throw this.error(`${name} is a let; declare it with var to change it`, l);
        const parameter = scope.lookupParam(name);
        if (parameter !== null && Codegen.isBinding(parameter[0], parameter[1])) {
            const bound = this.bindingSlot(parameter[0], l, parameter[1]);
            if (bound.$ === 'binding') return bound._0;
        }
        const s = parameter === null && scope.module === 0 ? this.slots.get(name) : undefined;
        if (s === undefined) {
            if (parameter !== null) throw this.error(`${name} was not given a $binding, so an action cannot change it; pass $slot`, l);
            throw this.error(`unknown state ${name}`, l);
        }
        return s;
    }

    changedSlot(name, l, scope) {
        if (scope.lookupMutable(name) !== null) throw this.error(`${name} is a local var here; assign it a new value with =`, l);
        return this.slot(name, l, scope);
    }

    checkStateMutation(statement, scope) {
        if (this.file.stateTypes.size === 0) return;
        const targetType = (name, loc) => {
            if (scope.lookupParam(name) === null) return scope.declaresLet(name) ? null : (this.file.stateTypes.get(name) ?? null);
            const index = this.slot(name, loc, scope);
            return this.file.stateTypes.get(this.file.state[index][0]) ?? null;
        };
        const indexedType = (type, index, loc) => {
            const element = typeElement(type);
            if (element !== null) return element;
            const shape = this.declaration(type);
            if (!(shape != null && shape.$ === 'record')) return null;
            const expected = index.$ === 'literal' && index._0.k === K.string ? shape._0.get(index._0.v) : undefined;
            if (expected === undefined || expected === null) throw this.error(`use a declared field to update ${typeText(type)}`, loc);
            return expected;
        };
        const fieldType = (type, field, loc) => {
            const u = type.unwrapped;
            if (u.$ === 'dictionary') return u._1;
            const holder = typeElement(type) ?? type;
            const shape = this.declaration(holder);
            if (!(shape != null && shape.$ === 'record')) return null;
            const expected = shape._0.get(field);
            if (expected === undefined || expected === null) throw this.error(`unknown field ${field} on ${typeText(holder)}`, loc);
            return expected;
        };
        switch (statement.$) {
            case 'assign': {
                const name = statement._0, value = statement._1, loc = statement._2;
                if (scope.lookupMutable(name) === null) {
                    const type = targetType(name, loc);
                    if (type !== null) this.requireType(value, type, scope, loc);
                }
                break;
            }
            case 'compound': {
                const name = statement._0, op = statement._1, value = statement._2, loc = statement._3;
                if (scope.lookupMutable(name) === null) {
                    const type = targetType(name, loc);
                    if (type !== null) this.requireType(ExprAST.binary(op, ExprAST.ident(name, loc), value), type, scope, loc);
                }
                break;
            }
            case 'toggle': {
                const type = targetType(statement._0, statement._1);
                if (type !== null) this.requireType(lit(Value.false), type, scope, statement._1);
                break;
            }
            case 'append': {
                const type = targetType(statement._0, statement._2);
                const element = type !== null ? typeElement(type) : null;
                if (element !== null) this.requireType(statement._1, element, scope, statement._2);
                break;
            }
            case 'setIndex': {
                const name = statement._0, index = statement._1, value = statement._2, loc = statement._3;
                const type = targetType(name, loc);
                if (type !== null) {
                    const expected = indexedType(type, index, loc);
                    if (expected !== null) this.requireType(value, expected, scope, loc);
                }
                break;
            }
            case 'setField': {
                const name = statement._0, index = statement._1, field = statement._2, value = statement._3, loc = statement._4;
                const type = targetType(name, loc);
                if (type !== null) {
                    const holder = index !== null ? indexedType(type, index, loc) : type;
                    if (holder !== null) {
                        const expected = fieldType(holder, field, loc);
                        if (expected !== null) this.requireType(value, expected, scope, loc);
                    }
                }
                break;
            }
            default:
                break;
        }
    }

    actionOps(stmts, initialScope) {
        const ops = [];
        let scope = initialScope;
        for (const s of stmts) {
            this.checkStateMutation(s, scope);
            switch (s.$) {
                case 'local': {
                    const name = s._0, e = s._1, mutable = s.mutable, l = s._3;
                    const declaredType = this.linkedType(s._4 ?? null, scope) ?? null;
                    if (declaredType !== null) {
                        this.validateType(declaredType, l);
                        this.requireType(e, declaredType, scope, l);
                    }
                    const target = this.closure$_$in(e, scope);
                    if (target !== null && target !== undefined) {
                        if (mutable) throw this.error('a closure needs an immutable let binding', l);
                        const inner = new Scope(scope);
                        inner.params.set(name, [target.expression, target.scope]);
                        inner.lets.add(name);
                        scope = inner;
                        continue;
                    }
                    if (!(scope.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, l);
                    ops.push(ActionOp.bind(this.exprRef(e, scope)));
                    const inner = new Scope(scope);
                    inner.bindLocal(name, mutable, !mutable && l.line > 0);
                    if (declaredType !== null) inner.localTypes.set(name, declaredType);
                    else if (this.checksTypes) setOpt(inner.localTypes, name, this.inferredLocalType(e, mutable, scope));
                    scope = inner;
                    break;
                }
                case 'assign': {
                    const name = s._0, e = s._1, l = s._2;
                    const local = scope.lookupMutable(name);
                    if (local !== null) {
                        ops.push(ActionOp.setLocal(local, this.exprRef(e, scope)));
                    } else if (scope.lookupLocal(name) !== null && !this.slots.has(name)) {
                        throw this.error(`${name} is a let; declare it with var to change it`, l);
                    } else {
                        const slot = this.slot(name, l, scope);
                        ops.push(ActionOp.set(slot, this.exprRef(e, scope)));
                    }
                    break;
                }
                case 'compound': {
                    const name = s._0, op = s._1, e = s._2, l = s._3;
                    const local = scope.lookupMutable(name);
                    if (local !== null) {
                        ops.push(ActionOp.setLocal(local, this.exprRef(ExprAST.binary(op, ExprAST.ident(name, l), e), scope)));
                    } else if (scope.lookupLocal(name) !== null && !this.slots.has(name)) {
                        throw this.error(`${name} is a let; declare it with var to change it`, l);
                    } else {
                        const slot = this.slot(name, l, scope);
                        ops.push(ActionOp.set(slot, this.exprRef(ExprAST.binary(op, ExprAST.ident(name, l), e), scope)));
                    }
                    break;
                }
                case 'toggle':
                    ops.push(ActionOp.toggle(this.changedSlot(s._0, s._1, scope)));
                    break;
                case 'append': {
                    const slot = this.changedSlot(s._0, s._2, scope);
                    ops.push(ActionOp.append(slot, this.exprRef(s._1, scope)));
                    break;
                }
                case 'remove': {
                    const slot = this.changedSlot(s._0, s._2, scope);
                    ops.push(ActionOp.remove(slot, this.exprRef(s._1, scope)));
                    break;
                }
                case 'setIndex': {
                    const slot = this.changedSlot(s._0, s._3, scope);
                    const index = this.exprRef(s._1, scope);
                    ops.push(ActionOp.setIndex(slot, index, this.exprRef(s._2, scope)));
                    break;
                }
                case 'setField': {
                    const slot = this.changedSlot(s._0, s._4, scope);
                    const index = this.fieldIndexRef(s._1, scope);
                    ops.push(ActionOp.setField(slot, index, s._2, this.exprRef(s._3, scope)));
                    break;
                }
                case 'emit':
                    ops.push(ActionOp.emit(s._0, s._1.map(a => this.exprRef(a, scope))));
                    break;
                case 'timer': {
                    const box = { value: scope };
                    ops.push(this.timerOperation(s._0, s._1 ?? null, s._2, s._3, s._4, box, null, s._5));
                    scope = box.value;
                    break;
                }
                case 'cancelTimer':
                    ops.push(ActionOp.cancelTimer(this.exprRef(ExprAST.ident(s._0, s._1), scope)));
                    break;
                case 'animate':
                    ops.push(ActionOp.animate(Math.trunc(swiftMax(0, swiftMin(60000, s._0 * 1000))), this.actionOps(s._1, scope)));
                    break;
                case 'ifElse': {
                    const folded = this.foldedBranch(s._0, s._1, s._2, scope);
                    if (folded !== null && folded !== undefined) {
                        const branch = this.actionOps(folded, scope);
                        const declaresLocals = branch.some(op => op.$ === 'bind' || (op.$ === 'timer' && op.target === LoomTimerTarget.bind));
                        if (declaresLocals) {
                            ops.push(ActionOp.ifElse(this.exprRef(ExprAST.literal(Value.true), scope), branch, []));
                        } else {
                            ops.push(...branch);
                        }
                    } else {
                        const cond = this.exprRef(s._0, scope);
                        const then = this.actionOps(s._1, scope);
                        ops.push(ActionOp.ifElse(cond, then, this.actionOps(s._2, scope)));
                    }
                    break;
                }
                case 'host': {
                    const index = this.hostFunction(s._0, s._1.length, LoomFunction.Kind.action, s._2, scope.module);
                    ops.push(ActionOp.host(index, s._1.map(a => this.exprRef(a, scope))));
                    break;
                }
                case 'awaitStmt': case 'forEach': case 'tryCatch': case 'callAction': case 'returnStmt':
                    break;
            }
        }
        return ops;
    }
}

function findLast(array, predicate) {
    for (let i = array.length - 1; i >= 0; i--) if (predicate(array[i])) return array[i];
    return null;
}
