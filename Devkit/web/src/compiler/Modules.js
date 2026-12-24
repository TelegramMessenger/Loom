import { Instr } from '../core/Expr.js';
import { compareStrings, utf8Count, scalars } from '../core/swift.js';
import { LoomBuiltinModules } from './BuiltinModules.js';
import { CompileError, FileAST, ActionFuncAST, Lexer, ViewAST, Modifier, PureBinding } from './Syntax.js';
import { Parser } from './Parser.js';
import { LoomType, FunctionTypes, TypeDeclaration, TypeDeclarationShape } from './Types.js';
import { Codegen, Scope, LoomCompiler } from './Codegen.js';

export class ModuleFailure extends Error {
    constructor(description) {
        super(description);
        this.name = 'ModuleFailure';
        this._description = description;
    }
    get description() { return this._description; }
    toString() { return this._description; }
}

function describe(error) {
    if (error instanceof CompileError) return `${error.line}:${error.column}: ${error.message}`;
    if (error !== null && typeof error === 'object' && typeof error.description === 'string') return error.description;
    if (error instanceof Error) return error.message;
    return String(error);
}

export class ModuleImport {
    constructor(path, alias, loc) {
        this.path = path;
        this.alias = alias ?? null;
        this.loc = loc;
    }
    clone() { return new ModuleImport(this.path, this.alias, this.loc); }
}

class ParseCacheEntry {
    constructor(input, file, size) {
        this.input = input;
        this.file = file;
        this.size = size;
    }
    matches(input) { return LoomCompiler.identicalSource(this.input.id, input.id); }
}

export class ModuleParseCache {
    constructor() {
        this.entries = [];
    }

    parse(input, parseModule = source => FileAST.parseModule(source)) {
        const sourceSize = utf8Count(input.text);
        const idSize = utf8Count(input.id);
        if (!(sourceSize <= 128 * 1024 && idSize <= 1024)) return parseModule(input.text);

        const index = this.entries.findIndex(entry => entry.matches(input));
        if (index >= 0 && LoomCompiler.identicalSource(this.entries[index].input.text, input.text)) {
            const [entry] = this.entries.splice(index, 1);
            this.entries.push(entry);
            return entry.file;
        }

        const file = parseModule(input.text);
        const size = sourceSize + idSize;
        this.entries = this.entries.filter(entry => !entry.matches(input));
        let retainedBytes = this.entries.reduce((total, entry) => total + entry.size, size);
        while (this.entries.length >= 16 || retainedBytes > 512 * 1024) {
            retainedBytes -= this.entries.shift().size;
        }
        this.entries.push(new ParseCacheEntry(input, file, size));
        return file;
    }
}

function mapValues(map, transform) {
    const out = new Map();
    for (const [key, value] of map) out.set(key, transform(value));
    return out;
}

function copyFile(file) {
    const copy = typeof file.clone === 'function' ? file.clone() : Object.assign(Object.create(Object.getPrototypeOf(file)), file);
    copy.types = new Map(file.types);
    copy.components = new Map(file.components);
    copy.functions = file.functions.slice();
    copy.funcBindings = new Map(file.funcBindings);
    copy.actionFunctions = new Map(file.actionFunctions);
    copy.functionTypes = new Map(file.functionTypes);
    return copy;
}

function copyStruct(value) {
    return typeof value.clone === 'function' ? value.clone() : Object.assign(Object.create(Object.getPrototypeOf(value)), value);
}

export class ModuleGraph {
    static sourceLimit = 1_048_576;
    static totalLimit = 4 * 1_048_576;
    static preludeModule = -1;

    constructor() {
        this.visible = new Map();
        this.visibleTypes = new Map();
        this.origins = new Map();
        this.sources = new Map();
        this.imports = new Map();
        this.constants = new Map();
        this.constantTypes = new Map();
        this.orderedConstants = [];
        this.prelude = new Map();
    }

    clone() {
        const g = new ModuleGraph();
        g.visible = mapValues(this.visible, m => new Map(m));
        g.visibleTypes = mapValues(this.visibleTypes, m => new Map(m));
        g.origins = new Map(this.origins);
        g.sources = new Map(this.sources);
        g.imports = mapValues(this.imports, s => new Set(s));
        g.constants = new Map(this.constants);
        g.constantTypes = new Map(this.constantTypes);
        g.orderedConstants = this.orderedConstants.slice();
        g.prelude = new Map(this.prelude);
        return g;
    }

    symbol(name, module) {
        return this.visible.get(module)?.get(name) ?? (module === 0 ? name : `@${module}.${name}`);
    }

    typeSymbol(name, module) {
        return this.visibleTypes.get(module)?.get(name) ?? name;
    }

    preludeConstant(name) {
        return this.visible.get(ModuleGraph.preludeModule)?.get(name) ?? null;
    }

    addPreludeConstants(entries) {
        const added = [];
        const visibleIn = module => {
            let table = this.visible.get(module);
            if (table === undefined) {
                table = new Map();
                this.visible.set(module, table);
            }
            return table;
        };
        for (const entry of entries) {
            const key = `@prelude.${entry.name}`;
            this.constants.set(key, [entry.value, entry.loc]);
            this.origins.set(key, ModuleGraph.preludeModule);
            visibleIn(ModuleGraph.preludeModule).set(entry.name, key);
            added.push(key);
            for (const module of [0, ...this.sources.keys()]) {
                if (this.visible.get(module)?.get(entry.name) !== undefined) continue;
                visibleIn(module).set(entry.name, key);
            }
        }
        this.orderedConstants = added.concat(this.orderedConstants);
    }
}

class Linker {
    constructor(resolver, graph = new ModuleGraph(), ids = new Map(), stack = [], loaded = new Map(), entry = null, parseModule = null, totalBytes = 0, edges = 0, texts = []) {
        if (graph instanceof FileAST) {
            entry = graph;
            graph = new ModuleGraph();
        }
        this.resolver = resolver;
        this.graph = graph;
        this.ids = ids;
        this.stack = stack;
        this.loaded = loaded;
        this.entry = entry === null ? null : copyFile(entry);
        this.parseModule = parseModule;
        this.totalBytes = totalBytes;
        this.edges = edges;
        this.texts = texts;
    }

    static init$resolver$entry(resolver, entry) { return new Linker(resolver, new ModuleGraph(), new Map(), [], new Map(), entry); }

    link(rootID) {
        if (rootID != null) this.stack.push(rootID);
        const root = this.entry;
        this.connect(root, 0, rootID ?? null);
        return [this.entry, this.graph];
    }

    remapType(type, table, generics = new Set()) {
        switch (type.$) {
            case 'named': {
                const name = type._0;
                if (generics.size !== 0 && generics.has(name)) return type;
                return LoomType.named(table.get(name) ?? name);
            }
            case 'list':
                return LoomType.list(this.remapType(type._0, table, generics));
            case 'dictionary':
                return LoomType.dictionary(this.remapType(type._0, table, generics), this.remapType(type._1, table, generics));
            case 'optional':
                return LoomType.optional(this.remapType(type._0, table, generics));
            default:
                return type;
        }
    }

    remapDeclaration(decl, table) {
        let shape;
        switch (decl.shape.$) {
            case 'record':
                shape = TypeDeclarationShape.record(mapValues(decl.shape._0, t => this.remapType(t, table)));
                break;
            default:
                shape = TypeDeclarationShape.enumeration(decl.shape._0);
        }
        const payloads = mapValues(decl.payloads, t => this.remapType(t, table));
        return new TypeDeclaration(shape, decl.loc, payloads, decl.orderedCases);
    }

    remapView(view, table) {
        const remapAll = views => views.map(v => this.remapView(v, table));
        switch (view.$) {
            case 'local':
                return ViewAST.local(view._0, view._1, view._2, view._3 == null ? null : this.remapType(view._3, table));
            case 'conditional':
                return ViewAST.conditional(view._0, remapAll(view._1), view._2 == null ? null : remapAll(view._2));
            case 'forEach':
                return ViewAST.forEach(view.item, view.index, view.items, view.key, remapAll(view.body), view.modifiers, view.loc);
            case 'inlineFor':
                return ViewAST.inlineFor(view.item, view.index, view.items, remapAll(view.body), view.loc);
            case 'call': {
                const remappedModifiers = view.modifiers.map(modifier => {
                    const views = modifier.views == null ? null : remapAll(modifier.views);
                    return new Modifier(modifier.name, modifier.args, modifier.loc, views);
                });
                return ViewAST.call(view.name, view.args, view.children == null ? null : remapAll(view.children), view.trailingAction, remappedModifiers, view.loc);
            }
            case 'slot':
                return ViewAST.slot(view._0, view._1, view._2 == null ? null : remapAll(view._2), view._3);
            case 'content':
                return ViewAST.content;
        }
        return view;
    }

    connect(file, id, sourceID) {
        const own = new Map();
        const singleCalls = new Map();
        if (id !== 0) {
            for (const [name, action] of file.actionFunctions) if (action.isSingleCall) singleCalls.set(name, action);
        }
        const functionNames = file.functions.map(f => f.name).concat([...singleCalls.keys()]);
        const declarations = [...file.components.values()].map(c => [c.name, c.loc])
            .concat(file.functions.map(f => [f.name, f.loc]), [...singleCalls.values()].map(a => [a.name, a.loc]), file.state.map(s => [s[0], s[2]]));
        declarations.sort((a, b) => compareStrings(a[0], b[0]) || a[1].offset - b[1].offset);
        for (const [name, loc] of declarations) {
            const linked = id === 0 ? name : `@${id}.${name}`;
            const existed = own.has(name);
            own.set(name, linked);
            if (existed && id !== 0) throw new CompileError(`duplicate declaration ${name}`, loc.line, loc.column, sourceID);
            this.graph.origins.set(linked, id);
        }
        const ownTypes = new Map();
        for (const name of [...file.types.keys()].sort(compareStrings)) {
            ownTypes.set(name, id === 0 ? name : `@${id}.${name}`);
        }
        const visible = new Map(own);
        const visibleTypes = new Map(ownTypes);
        for (const dependency of file.moduleImports) {
            try {
                const exports = this.load(dependency.path, sourceID);
                for (const [name, linked] of [...exports.symbols].sort((a, b) => compareStrings(a[0], b[0]))) {
                    const exposed = dependency.alias != null ? `${dependency.alias}.${name}` : name;
                    const existed = visible.has(exposed);
                    visible.set(exposed, linked);
                    if (existed) throw new ModuleFailure(`duplicate imported declaration ${exposed}`);
                }
                for (const [name, linked] of [...exports.types].sort((a, b) => compareStrings(a[0], b[0]))) {
                    const exposed = dependency.alias != null ? `${dependency.alias}.${name}` : name;
                    const existed = visibleTypes.has(exposed);
                    visibleTypes.set(exposed, linked);
                    if (existed) throw new ModuleFailure(`duplicate imported type ${exposed}`);
                    if (id === 0) {
                        const decl = this.entry.types.get(linked);
                        if (decl !== undefined) {
                            if (this.entry.types.has(exposed)) throw new ModuleFailure(`duplicate imported type ${exposed}`);
                            this.entry.types.set(exposed, decl);
                        }
                    }
                }
            } catch (error) {
                if (error instanceof CompileError && error.file != null) throw error;
                throw new CompileError(`${dependency.path}: ${describe(error)}`, dependency.loc.line, dependency.loc.column, id === 0 ? null : sourceID);
            }
        }
        this.graph.visible.set(id, visible);
        this.graph.visibleTypes.set(id, visibleTypes);
        this.graph.imports.set(id, file.imports);
        this.loaded.set(id, { symbols: own, types: ownTypes });
        if (id === 0) return;
        for (const [name, decl] of file.types) {
            const key = ownTypes.get(name);
            if (key === undefined) continue;
            this.entry.types.set(key, this.remapDeclaration(decl, visibleTypes));
        }
        for (const [name, component] of file.components) {
            const key = own.get(name);
            if (key === undefined) continue;
            const remapped = copyStruct(component);
            remapped.paramTypes = mapValues(component.paramTypes, t => this.remapType(t, visibleTypes));
            remapped.body = component.body.map(v => this.remapView(v, visibleTypes));
            this.entry.components.set(key, remapped);
        }
        for (const fn of file.functions) {
            const key = own.get(fn.name);
            if (key === undefined) continue;
            this.entry.functions.push({ name: key, params: fn.params, body: fn.body, loc: fn.loc });
            const bindings = file.funcBindings.get(fn.name);
            if (bindings !== undefined) {
                const generics = file.functionTypes.get(fn.name)?.generics ?? new Set();
                this.entry.funcBindings.set(key, bindings.map(b =>
                    new PureBinding(b.name, b.type == null ? null : this.remapType(b.type, visibleTypes, generics), b.value, b.loc)));
            }
        }
        for (const [name, action] of singleCalls) {
            const key = own.get(name);
            if (key === undefined) continue;
            this.entry.actionFunctions.set(key, action);
        }
        for (const name of functionNames) {
            const key = own.get(name);
            if (key === undefined) continue;
            const types = file.functionTypes.get(name);
            const generics = types?.generics ?? new Set();
            if (types !== undefined) {
                this.entry.functionTypes.set(key, new FunctionTypes(
                    mapValues(types.parameters, t => this.remapType(t, visibleTypes, generics)),
                    types.result == null ? null : this.remapType(types.result, visibleTypes, generics),
                    generics,
                ));
            }
        }
        for (const [name, expr, loc] of file.state) {
            const key = own.get(name);
            if (key === undefined) continue;
            this.graph.constants.set(key, [expr, loc]);
            const type = file.stateTypes.get(name);
            if (type !== undefined) this.graph.constantTypes.set(key, this.remapType(type, visibleTypes));
            else this.graph.constantTypes.delete(key);
            this.graph.orderedConstants.push(key);
        }
    }

    load(path, importer) {
        this.edges += 1;
        if (!(this.edges <= 256 && this.stack.length < 32)) throw new ModuleFailure('too many module imports');
        let input;
        const builtinPath = LoomBuiltinModules.isBuiltin(path);
        if (builtinPath) {
            const builtin = LoomBuiltinModules.source(path);
            if (builtin === null) {
                throw new ModuleFailure(`unknown built-in module ${path} (${LoomBuiltinModules.names.concat(LoomBuiltinModules.hostNames).join(', ')})`);
            }
            input = builtin;
        } else {
            if (!(utf8Count(path) <= 512 && (path.startsWith('./') || path.startsWith('../')) && path.endsWith('.loom')
                && !path.includes('\\') && !scalars(path).some(s => s < 32))) {
                throw new ModuleFailure('expected a relative .loom module path or a built-in loom: module');
            }
            input = this.resolver(path, importer ?? null);
        }
        if (this.stack.includes(input.id)) throw new ModuleFailure('module import cycle: ' + this.stack.concat([input.id]).join(' → '));
        const known = this.ids.get(input.id);
        if (known !== undefined) {
            const exports = this.loaded.get(known);
            if (exports !== undefined) return exports;
        }
        const size = utf8Count(input.text);
        this.totalBytes += size;
        if (!(this.ids.size < 64 && size <= ModuleGraph.sourceLimit && this.totalBytes <= ModuleGraph.totalLimit)) {
            throw new ModuleFailure('module source limit exceeded');
        }
        const id = this.ids.size + 1;
        this.ids.set(input.id, id);
        this.texts.push(input.text);
        this.graph.sources.set(id, input.id);
        this.stack.push(input.id);
        try {
            let file;
            try {
                if (builtinPath) {
                    file = LoomBuiltinModules.parsed(input);
                } else if (this.parseModule !== null) {
                    file = this.parseModule(input);
                } else {
                    file = FileAST.parseModule(input.text);
                }
            } catch (error) {
                if (error instanceof CompileError) error.file = input.id;
                throw error;
            }
            this.connect(file, id, input.id);
            return this.loaded.get(id) ?? { symbols: new Map(), types: new Map() };
        } finally {
            this.stack.pop();
        }
    }
}
ModuleGraph.Linker = Linker;
export { Linker as ModuleGraphLinker };

function isSingleCall() {
    if (this.isAsync || this.body.length !== 1) return false;
    switch (this.body[0].$) {
        case 'host': case 'callAction': return true;
        default: return false;
    }
}

function parseModule(source) {
    const lexer = new Lexer(source, LoomCompiler.preludeBase);
    const parser = new Parser(lexer.documentTokens());
    const file = parser.file();
    if (!file.isModule) throw new ModuleFailure('modules may declare types, enums, components, functions and let constants');
    return file;
}

function isModule() {
    let singleCall = false;
    for (const action of this.actionFunctions.values()) {
        if (action.isSingleCall) { singleCall = true; break; }
    }
    return this.roots.length === 0 && this.handlers.length === 0 && this.sources.length === 0 && this.meta.length === 0
        && this.requirements.length === 0 && this.shaders.length === 0 && this.voxels.length === 0 && this.gameAssets.length === 0
        && this.title.length === 0
        && this.state.every(s => this.constantNames.has(s[0]))
        && (this.components.size !== 0 || this.functions.length !== 0 || singleCall
            || this.state.length !== 0 || this.types.size !== 0 || this.moduleImports.length !== 0);
}

const codegenMethods = {
    emitModuleConstant$_$scope$code(name, scope, code) {
        const modules = this.modules;
        if (modules == null) return false;
        return this.emitModuleConstant$key$name$code(modules.symbol(name, scope.module), name, code);
    },

    emitPreludeConstant(name, loc, scope, code) {
        if (!(loc.offset >= LoomCompiler.preludeBase) || scope.module !== 0) return false;
        const key = this.modules?.preludeConstant(name) ?? null;
        if (key === null || scope.declaresOwn(name)) return false;
        return this.emitModuleConstant$key$name$code(key, name, code);
    },

    emitModuleConstant$key$name$code(key, name, code) {
        const modules = this.modules;
        if (modules == null) return false;
        const value = this.moduleValues.get(key);
        if (value !== undefined) {
            code.push(Instr.push(value));
            return true;
        }
        const constant = modules.constants.get(key);
        if (constant === undefined) return false;
        const [expression, loc] = constant;
        if (!(this.constantStack.size < 64) || this.constantStack.has(key)) throw this.error(`module constant cycle at ${name}`, loc);
        this.constantStack.add(key);
        try {
            this.emittedModuleConstant = true;
            this.emit(expression, new Scope(null, modules.origins.get(key) ?? 0), code);
        } finally {
            this.constantStack.delete(key);
        }
        return true;
    },
};

function isModuleSource(source) {
    let tokens;
    try {
        tokens = new Lexer(source).tokens();
    } catch {
        return false;
    }
    const parser = new Parser(tokens);
    try {
        return parser.file().isModule === true;
    } catch {
        return false;
    }
}

export function install() {
    Object.defineProperty(ActionFuncAST.prototype, 'isSingleCall', { get: isSingleCall, configurable: true });
    Object.defineProperty(FileAST.prototype, 'isModule', { get: isModule, configurable: true });
    FileAST.parseModule = parseModule;
    Object.assign(Codegen.prototype, codegenMethods);
    LoomCompiler.isModuleSource = isModuleSource;
}
