import { K, Value } from '../core/Value.js';
import { UnaryOp, BinaryOp, Builtin, EachOp } from '../core/Expr.js';
import { compareStrings, hashString } from '../core/swift.js';
import { ExprAST, Location, CompileError } from './Syntax.js';
import { Parser } from './Parser.js';
import { Codegen } from './Codegen.js';

export class LoomType {
    constructor($, _0, _1) {
        this.$ = $;
        if (_0 !== undefined) this._0 = _0;
        if (_1 !== undefined) this._1 = _1;
        Object.freeze(this);
    }

    static named(name) { return new LoomType('named', name); }
    static list(element) { return new LoomType('list', element); }
    static dictionary(key, value) { return new LoomType('dictionary', key, value); }
    static optional(wrapped) { return new LoomType('optional', wrapped); }
    static null = new LoomType('null');
    static unknown = new LoomType('unknown');

    static builtins = new Set(['string', 'int', 'double', 'number', 'bool', 'value', 'any', 'record', 'date', 'fn']);

    get description() {
        switch (this.$) {
            case 'named': return Codegen.displayName(this._0);
            case 'list': return `[${this._0.description}]`;
            case 'dictionary': return `[${this._0.description}: ${this._1.description}]`;
            case 'optional': return `${this._0.description}?`;
            case 'unknown': return 'unknown';
            case 'null': return 'nil';
        }
        return 'unknown';
    }

    toString() { return this.description; }

    description$beside(other) {
        return this.description === other.description ? `a different ${this.description}` : this.description;
    }

    get unwrapped() { return this.$ === 'optional' ? this._0 : this; }

    get element() {
        const u = this.unwrapped;
        switch (u.$) {
            case 'list': return u._0;
            case 'dictionary': return u._1;
            default: return null;
        }
    }

    get iterated() {
        const u = this.unwrapped;
        return u.$ === 'list' ? u._0 : null;
    }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof LoomType) || o.$ !== this.$) return false;
        switch (this.$) {
            case 'named': return this._0 === o._0;
            case 'list': case 'optional': return this._0.equals(o._0);
            case 'dictionary': return this._0.equals(o._0) && this._1.equals(o._1);
            default: return true;
        }
    }

    get key() {
        switch (this.$) {
            case 'named': return 'n' + JSON.stringify(this._0);
            case 'list': return `l(${this._0.key})`;
            case 'dictionary': return `d(${this._0.key},${this._1.key})`;
            case 'optional': return `o(${this._0.key})`;
            default: return this.$;
        }
    }

    hash() { return hashString(this.key); }
}

const named = name => LoomType.named(name);

export class FunctionTypes {
    constructor(parameters, result, generics) {
        this.parameters = parameters;
        this.result = result ?? null;
        this.generics = generics;
    }

    get isHigherOrder() {
        const fn = named('fn');
        for (const type of this.parameters.values()) if (type.equals(fn)) return true;
        return false;
    }

    clone() { return new FunctionTypes(new Map(this.parameters), this.result, new Set(this.generics)); }
}

export const TypeDeclarationShape = Object.freeze({
    record: fields => ({ $: 'record', _0: fields }),
    enumeration: cases => ({ $: 'enumeration', _0: cases }),
});

export class TypeDeclaration {
    static Shape = TypeDeclarationShape;

    constructor(shape, loc, payloads, orderedCases = []) {
        this.shape = shape;
        this.loc = loc;
        this.payloads = payloads;
        this.orderedCases = orderedCases;
    }

    get bareCases() { return this.orderedCases.filter(c => !this.payloads.has(c)); }

    clone() { return new TypeDeclaration(this.shape, this.loc, this.payloads, this.orderedCases); }
}

export class TypeCompletion extends Error {
    static marker = '@loomCompleteMember';

    constructor(fields, isEnum) {
        super('type completion');
        this.name = 'TypeCompletion';
        this.fields = fields;
        this.isEnum = isEnum;
    }
}

function typeName() {
    this.enter();
    try {
        let type;
        if (this.isSymbol('[')) {
            this.next();
            const element = this.typeName();
            if (this.isSymbol(':')) {
                this.next();
                type = LoomType.dictionary(element, this.typeName());
            } else {
                type = LoomType.list(element);
            }
            this.expect(']');
        } else {
            let name = this.ident();
            if (this.moduleAliases.has(name) && this.isSymbol('.') && this.tokens[Math.min(this.p + 1, this.tokens.length - 1)].kind.$ === 'ident') {
                this.next();
                name += '.' + this.ident();
            }
            type = LoomType.named(name);
        }
        if (this.isSymbol('?')) {
            this.next();
            return LoomType.optional(type);
        }
        return type;
    } finally {
        this.depth -= 1;
    }
}

function typeDeclaration(isEnum, loc) {
    this.expect('{');
    const fields = new Map();
    const cases = new Set();
    const ordered = [];
    const payloads = new Map();
    while (!this.isSymbol('}')) {
        const nameLocation = this.loc;
        const name = this.ident();
        if (cases.has(name)) throw new CompileError(`duplicate ${isEnum ? 'case' : 'field'} ${name}`, nameLocation.line, nameLocation.column);
        cases.add(name);
        ordered.push(name);
        if (!isEnum) {
            this.expect(':');
            fields.set(name, this.typeName());
        } else if (this.isSymbol('(')) {
            this.next();
            payloads.set(name, this.typeName());
            this.expect(')');
        }
        if (this.isSymbol(',')) this.next(); else if (!this.isSymbol('}')) throw this.error("expected ',' or '}'");
    }
    this.next();
    if (cases.size === 0) throw this.error(`a type must declare at least one ${isEnum ? 'case' : 'field'}`);
    return new TypeDeclaration(isEnum ? TypeDeclarationShape.enumeration(cases) : TypeDeclarationShape.record(fields), loc, payloads, isEnum ? ordered : []);
}

const isNullLiteral = e => e.$ === 'literal' && e._0.k === K.null;

function missingField(fields, found) {
    let missing = null;
    for (const [name, fieldType] of fields) {
        if (fieldType.$ === 'optional') continue;
        if (found.has(name)) continue;
        if (missing === null || compareStrings(name, missing) < 0) missing = name;
    }
    return missing;
}

function hasPayload(declaration, member) {
    return declaration !== undefined && declaration !== null && declaration.payloads.has(member);
}

function projects(expression) {
    switch (expression.$) {
        case 'ident': case 'field': case 'index': return true;
        default: return false;
    }
}

const codegenMethods = {
    declaration(type) {
        const u = type.unwrapped;
        if (u.$ !== 'named') return null;
        const name = u._0;
        const declared = this.file.types.get(name);
        if (declared !== undefined) return declared.shape;
        return name === 'date' ? TypeDeclarationShape.record(new Map([['seconds', named('number')]])) : null;
    },

    recordMemberType(field, type) {
        const shape = this.declaration(type);
        if (shape === null || shape.$ !== 'record') return null;
        const member = shape._0.get(field);
        if (member === undefined) return null;
        if (type.$ === 'optional' && member.equals(member.unwrapped)) return LoomType.optional(member);
        return member;
    },

    validateType(type, loc, generics = new Set()) {
        switch (type.$) {
            case 'named': {
                const name = type._0;
                if (!(LoomType.builtins.has(name) || this.file.types.has(name) || generics.has(name))) throw this.error(`unknown type ${name}`, loc);
                break;
            }
            case 'optional': case 'list':
                this.validateType(type._0, loc, generics);
                break;
            case 'dictionary':
                this.validateType(type._0, loc, generics);
                this.validateType(type._1, loc, generics);
                break;
            default: break;
        }
    },

    validateDeclarations() {
        const types = [...this.file.types].sort((a, b) => compareStrings(a[0], b[0]));
        for (const [name, entry] of types) {
            let module = 0;
            if (name.startsWith('@')) {
                const digits = name.slice(1).split('.')[0];
                module = /^[+-]?[0-9]+$/.test(digits) ? Number(digits) : 0;
            }
            this.locating(module, () => {
                if (entry.shape.$ === 'record') {
                    const fields = [...entry.shape._0].sort((a, b) => compareStrings(a[0], b[0]));
                    for (const [, fieldType] of fields) this.validateType(fieldType, entry.loc);
                }
                for (const type of entry.payloads.values()) this.validateType(type, entry.loc);
            });
        }
        for (const [name, , loc] of this.file.state) {
            const type = this.file.stateTypes.get(name);
            if (type !== undefined) this.validateType(type, loc);
        }
        for (const [name, fn] of [...this.file.actionFunctions].sort((a, b) => compareStrings(a[0], b[0]))) {
            const types = this.file.functionTypes.get(name);
            if (types === undefined) continue;
            try {
                for (const parameter of fn.params) {
                    const type = types.parameters.get(parameter);
                    if (type !== undefined) this.validateType(type, fn.loc);
                }
                if (types.result !== null) this.validateType(types.result, fn.loc);
            } catch (error) {
                if (error instanceof CompileError) throw Codegen.located(error, this.modules?.origins.get(name) ?? 0, this.modules);
                throw error;
            }
        }
        for (const fn of this.file.functions) {
            const types = this.file.functionTypes.get(fn.name);
            if (types === undefined) continue;
            this.locating(this.modules?.origins.get(fn.name) ?? 0, () => {
                for (const name of fn.params) {
                    const type = types.parameters.get(name);
                    if (type !== undefined) this.validateType(type, fn.loc, types.generics);
                }
                if (types.result !== null) this.validateType(types.result, fn.loc, types.generics);
            });
        }
        for (const [name, component] of this.file.components) {
            this.locating(this.modules?.origins.get(name) ?? 0, () => {
                for (const type of component.paramTypes.values()) this.validateType(type, component.loc);
            });
        }
    },

    locating(module, body) {
        try {
            body();
        } catch (error) {
            if (error instanceof CompileError) throw Codegen.located(error, module, this.modules);
            throw error;
        }
    },

    requireType(expression, expected, scope, loc, depth = 0) {
        if (!(depth < 128)) throw this.error('typed expression is too deeply nested', loc);
        if (expression.$ === 'ident') {
            const original = this.loweredExpressions.get(expression._0);
            if (original !== undefined && !this.compatible(this.typeOf(expression, scope), expected)) {
                return this.requireType(original, expected, scope, loc, depth + 1);
            }
        }
        if (this.unrolling > 0 && projects(expression)) {
            const [literal, origin] = this.resolved(expression, scope, 0, true);
            if (literal.$ === 'record' || literal.$ === 'list') return this.requireType(literal, expected, origin, loc, depth + 1);
        }
        cases: {
            if (expected.$ === 'optional') {
                if (isNullLiteral(expression)) return;
                if (expression.$ === 'ternary') {
                    this.requireType(expression._1, expected, scope, loc, depth + 1);
                    this.requireType(expression._2, expected, scope, loc, depth + 1);
                    return;
                }
                const actual = this.typeOf(expression, scope);
                if (actual.equals(LoomType.null)) return;
                if (actual.$ === 'optional') break cases;
                this.requireType(expression, expected._0, scope, loc, depth + 1);
                return;
            }
            if (expected.$ === 'list' && expression.$ === 'list') {
                for (const item of expression._0) this.requireType(item, expected._0, scope, loc, depth + 1);
                return;
            }
            if (expected.$ === 'dictionary' && expression.$ === 'record') {
                for (const [name, value] of expression._0) {
                    this.requireType(ExprAST.literal(Value.string(name)), expected._0, scope, loc, depth + 1);
                    this.requireType(value, expected._1, scope, loc, depth + 1);
                }
                return;
            }
            if (expected.$ === 'dictionary' && expression.$ === 'call' && this.mergesRecords(expression._0, scope)) {
                const key = expected._0, element = expected._1;
                const elements = [element, element.unwrapped];
                for (const argument of expression._1) {
                    if (argument.$ === 'record') {
                        for (const [, value] of argument._0) this.requireType(value, element, scope, loc, depth + 1);
                        continue;
                    }
                    const baseType = this.typeOf(argument, scope, depth + 1).unwrapped;
                    let matches;
                    const declared = this.declaration(baseType);
                    if (declared !== null && declared.$ === 'record') {
                        matches = [...declared._0.values()].every(field => elements.some(e => this.compatible(field, e)));
                    } else {
                        matches = elements.some(e => this.compatible(baseType, LoomType.dictionary(key, e)))
                            || [LoomType.null, named('record'), named('value'), named('any')].some(t => t.equals(baseType));
                    }
                    if (!matches) throw this.error(`expected ${expected}, got ${baseType.description$beside(expected)}`, loc);
                }
                return;
            }
            if (expression.$ === 'ternary') {
                this.requireType(expression._1, expected, scope, loc, depth + 1);
                this.requireType(expression._2, expected, scope, loc, depth + 1);
                return;
            }
        }
        const shape = this.declaration(expected);
        if (shape !== null) {
            if (shape.$ === 'record' && expression.$ === 'record') {
                const fields = shape._0;
                const found = new Set();
                for (const [name, expr] of expression._0) {
                    if (found.has(name)) throw this.error(`duplicate field ${name} on ${expected}`, loc);
                    found.add(name);
                    const type = fields.get(name);
                    if (type === undefined) throw this.error(`unknown field ${name} on ${expected}`, loc);
                    this.requireType(expr, type, scope, loc, depth + 1);
                }
                if (found.size !== fields.size) {
                    const missing = missingField(fields, found);
                    if (missing !== null) throw this.error(`missing field ${missing} on ${expected}`, loc);
                }
                return;
            }
            if (shape.$ === 'record' && expression.$ === 'call' && this.mergesRecords(expression._0, scope)) {
                const fields = shape._0;
                const found = new Set();
                let allLiterals = true;
                for (const argument of expression._1) {
                    if (argument.$ === 'record') {
                        for (const [name, expr] of argument._0) {
                            found.add(name);
                            const type = fields.get(name);
                            if (type === undefined) throw this.error(`unknown field ${name} on ${expected}`, loc);
                            this.requireType(expr, type, scope, loc, depth + 1);
                        }
                    } else {
                        allLiterals = false;
                        const baseType = this.typeOf(argument, scope, depth + 1);
                        if (!(this.compatible(baseType, expected) || baseType.equals(named('record')))) {
                            throw this.error(`expected ${expected}, got ${baseType.description$beside(expected)}`, loc);
                        }
                    }
                }
                if (allLiterals && found.size !== fields.size) {
                    const missing = missingField(fields, found);
                    if (missing !== null) throw this.error(`missing field ${missing} on ${expected}`, loc);
                }
                return;
            }
            if (shape.$ === 'enumeration' && expression.$ === 'enumCase') {
                const name = expression._0;
                if (name === TypeCompletion.marker && expected.$ === 'named') {
                    const declared = this.file.types.get(expected._0);
                    if (declared !== undefined) throw new TypeCompletion(declared.bareCases.map(c => [c, `${expected}`]), true);
                }
                if (!shape._0.has(name)) throw this.error(`unknown case ${name} on ${expected}`, loc);
                if (expected.$ === 'named' && hasPayload(this.file.types.get(expected._0), name)) throw this.error(`${expected}.${name} requires a payload`, loc);
                return;
            }
        }
        const actual = this.typeOf(expression, scope);
        if (!this.passes(actual, expected)) throw this.error(`expected ${expected}, got ${actual.description$beside(expected)}`, loc);
    },

    mergesRecords(name, scope) {
        return name === '$mergeRecord' || (name === 'mergeRecord' && this.pureDeclaration(this.modules?.symbol(name, scope.module) ?? name) == null);
    },

    canonical(type, module = 0) {
        const modules = this.modules;
        if (modules == null) return type;
        switch (type.$) {
            case 'named': return named(modules.typeSymbol(type._0, module));
            case 'list': return LoomType.list(this.canonical(type._0, module));
            case 'optional': return LoomType.optional(this.canonical(type._0, module));
            case 'dictionary': return LoomType.dictionary(this.canonical(type._0, module), this.canonical(type._1, module));
            default: return type;
        }
    },

    linkedType(type, scope) {
        if (scope.module === 0) return type ?? null;
        return type == null ? null : this.canonical(type, scope.module);
    },

    compatible(actual, expected) {
        if (actual.equals(expected) || this.canonical(actual).equals(this.canonical(expected)) || actual.equals(LoomType.unknown)
            || expected.equals(LoomType.unknown) || expected.equals(named('value')) || expected.equals(named('any'))) return true;
        const a = this.canonical(actual), b = this.canonical(expected);
        if (a.$ === 'named' && b.$ === 'named' && ((a._0 === 'int' && (b._0 === 'double' || b._0 === 'number')) || (a._0 === 'double' && b._0 === 'number'))) return true;
        if ((a.$ === 'list' && b.$ === 'list') || (a.$ === 'optional' && b.$ === 'optional')) return this.compatible(a._0, b._0);
        if (a.$ === 'dictionary' && b.$ === 'dictionary') return this.compatible(a._0, b._0) && this.compatible(a._1, b._1);
        if (b.$ === 'optional') return a.equals(LoomType.null) || this.compatible(a, b._0);
        return false;
    },

    passes(actual, expected) {
        if (this.compatible(actual, expected)) return true;
        const a = this.canonical(actual), b = this.canonical(expected);
        if ((a.$ === 'list' && b.$ === 'list') || (a.$ === 'optional' && b.$ === 'optional')) return this.passes(a._0, b._0);
        if (a.$ === 'dictionary' && b.$ === 'dictionary') return this.compatible(a._0, b._0) && this.passes(a._1, b._1);
        const isRecord = t => t.$ === 'named' && t._0 === 'record';
        if (isRecord(a) && b.$ === 'dictionary') return this.compatible(named('string'), b._0);
        if (a.$ === 'dictionary' && isRecord(b)) return this.compatible(named('string'), a._0);
        if (isRecord(a) && b.$ === 'named') return this.declaration(named(b._0))?.$ === 'record';
        if (a.$ === 'named' && isRecord(b)) return this.declaration(named(a._0))?.$ === 'record';
        return false;
    },

    typeOf(expression, scope, depth = 0) {
        if (!(depth < 64)) return LoomType.unknown;
        const infer = e => this.typeOf(e, scope, depth + 1);
        switch (expression.$) {
            case 'ident': case 'binding': {
                const name = expression._0;
                const type = scope.lookupType(name);
                if (type != null) return type;
                const param = scope.lookupParam(name);
                if (param != null) return this.typeOf(param[0], param[1], depth + 1);
                return scope.module === 0 ? (this.file.stateTypes.get(name) ?? LoomType.unknown) : LoomType.unknown;
            }
            case 'literal':
                switch (expression._0.k) {
                    case K.string: return named('string');
                    case K.int: return named('int');
                    case K.double: return named('double');
                    case K.bool: return named('bool');
                    case K.null: return LoomType.null;
                    default: return LoomType.unknown;
                }
            case 'interpolation': case 'enumCase': return named('string');
            case 'record': return named('record');
            case 'list': {
                const items = expression._0;
                if (items.length === 0) return LoomType.list(LoomType.unknown);
                const element = infer(items[0]);
                let same = true;
                for (let i = 1; i < items.length; i++) {
                    if (!infer(items[i]).equals(element)) { same = false; break; }
                }
                return LoomType.list(same ? element : LoomType.unknown);
            }
            case 'field': {
                const base = expression._0, field = expression._1;
                const enumeration = this.enumReference(base, scope);
                if (enumeration !== null) return field === 'allCases' ? LoomType.list(named(enumeration)) : named(enumeration);
                const type = infer(base);
                const member = this.recordMemberType(field, type);
                if (member !== null) return member;
                if (type.equals(LoomType.list(LoomType.unknown)) || type.equals(named('string')) || type.element !== null) {
                    if (field === 'count') return named('int');
                    if (field === 'isEmpty') return named('bool');
                    if (field === 'first' || field === 'last') return LoomType.optional(type.element ?? LoomType.unknown);
                }
                return LoomType.unknown;
            }
            case 'index': {
                const type = infer(expression._0);
                const index = expression._1;
                if (index.$ === 'literal' && index._0.k === K.string) {
                    const member = this.recordMemberType(index._0.v, type);
                    if (member !== null) return member;
                }
                return type.element ?? LoomType.unknown;
            }
            case 'unary': return expression._0 === UnaryOp.not ? named('bool') : infer(expression._1);
            case 'binary': {
                const op = expression._0;
                const a = infer(expression._1), b = infer(expression._2);
                switch (op) {
                    case BinaryOp.eq: case BinaryOp.ne: case BinaryOp.lt: case BinaryOp.le: case BinaryOp.gt: case BinaryOp.ge:
                        return named('bool');
                    case BinaryOp.and: return a.equals(b) ? a : LoomType.unknown;
                    case BinaryOp.or: return a.equals(b) || a.unwrapped.equals(b) ? b : LoomType.unknown;
                    case BinaryOp.coalesce: return a.unwrapped.equals(b) ? b : LoomType.unknown;
                    case BinaryOp.div: return named('double');
                    default:
                        if (op === BinaryOp.add && (a.equals(named('string')) || b.equals(named('string')))) return named('string');
                        return a.equals(b) ? a : LoomType.unknown;
                }
            }
            case 'call': {
                const name = expression._0, args = expression._1;
                const constructor = this.enumConstructor(name, args, scope);
                if (constructor !== null) {
                    const [enumeration, member] = constructor;
                    if (member === 'from') return LoomType.optional(named(enumeration));
                    if (hasPayload(this.file.types.get(enumeration), member)) return named(enumeration);
                }
                const symbol = this.modules?.symbol(name, scope.module) ?? name;
                const types = this.file.functionTypes.get(symbol);
                if (types !== undefined && types.result !== null) {
                    if (types.generics.size === 0) return types.result;
                    const fn = this.pureDeclaration(symbol);
                    if (fn != null) {
                        let bindings;
                        try {
                            bindings = this.genericBindings(types, fn.params, args, scope, null, depth + 1);
                        } catch {
                            bindings = new Map();
                        }
                        return this.substitute(types.result, types.generics, bindings);
                    }
                }
                if (this.pureDeclaration(symbol) != null) return LoomType.unknown;
                const first = () => args.length > 0 ? infer(args[0]) : null;
                switch (name) {
                    case 'mergeRecord': case '$mergeRecord': {
                        const base = first();
                        if (base === null) return named('record');
                        const declared = this.declaration(base);
                        if (!(declared !== null && declared.$ === 'record')) return base;
                        const fields = declared._0;
                        const keepsFields = args.slice(1).every(patch => {
                            if (patch.$ === 'record') return patch._0.every(([k]) => fields.has(k));
                            return this.canonical(infer(patch)).equals(this.canonical(base));
                        });
                        return keepsFields ? base : LoomType.unknown;
                    }
                    case 'jsonDecode': {
                        if (args.length === 2) {
                            const typeName = this.jsonDecodeTypeName(args[1], scope);
                            if (typeName !== null) return LoomType.optional(named(typeName));
                        }
                        return LoomType.unknown;
                    }
                    case 'dateParse': return LoomType.optional(named('date'));
                    case 'dateFormat': case 'jsonEncode': case 'regexExtract': return LoomType.optional(named('string'));
                    case 'regexFindAll': return LoomType.list(named('string'));
                    case 'parseInt': return LoomType.optional(named('int'));
                    case 'parseDouble': return LoomType.optional(named('double'));
                    case 'dateDayRange': return LoomType.optional(LoomType.list(named('date')));
                    case 'indexOf': return named('int');
                    case 'oklch': return LoomType.optional(LoomType.list(named('double')));
                    case 'oklchToRGB': return LoomType.optional(LoomType.list(named('double')));
                    case 'luma': return LoomType.optional(named('double'));
                    case 'log': return LoomType.optional(named('double'));
                    case 'darker': case 'lighter': case 'mix': case 'mixColors': return LoomType.optional(named('string'));
                    case 'textRuns': return LoomType.optional(LoomType.list(named('record')));
                    case 'bitAnd': case 'bitOr': case 'bitXor': case 'shiftLeft': case 'shiftRight': case 'wrapMul': case 'hash32':
                        return LoomType.optional(named('int'));
                    case 'percentEncode': return LoomType.optional(named('string'));
                    case 'placeDisc': return LoomType.optional(LoomType.list(named('double')));
                    case 'capitalize': return named('string');
                    case 'symbolAvailable': return named('bool');
                    case 'imageSize': return LoomType.optional(LoomType.list(named('double')));
                    case 'splitWhitespace': return LoomType.list(named('string'));
                    case 'codepoints': return LoomType.list(named('int'));
                    case 'fromCodepoints': return LoomType.optional(named('string'));
                    case 'emojiStripSkinTone': case 'emojiWithSkinTone': case 'emojiNormalize':
                        return named('string');
                    case 'dateParts': return LoomType.optional(named('record'));
                    case 'uses12HourClock': return LoomType.optional(named('bool'));
                    case 'shortTime': case 'datePattern': case 'formatPercent': case 'currencyName': case 'formatUnits': case 'formatCompactNumber': case 'formatDatePattern':
                        return LoomType.optional(named('string'));
                    case 'removeAt': case '$removeAt':
                        return first() ?? LoomType.unknown;
                    case 'filter': case 'sort': case 'sortBy': case 'reverse': case 'slice': case 'unique': {
                        const type = first() ?? LoomType.unknown;
                        const u = type.unwrapped;
                        if (u.$ === 'dictionary' || (u.$ === 'named' && u._0 === 'record')) return LoomType.unknown;
                        if (this.declaration(type)?.$ === 'record') return LoomType.unknown;
                        return type;
                    }
                    case 'first': case 'last': case 'find': case 'minBy': case 'maxBy':
                        return args.length > 0 ? (infer(args[0]).iterated ?? LoomType.unknown) : LoomType.unknown;
                    case 'str': case 'string': case 'trim': case 'upper': case 'lower': case 'join': case 'format': case 'l10n': case 'tr': return named('string');
                    case 'count': case 'len': case 'round': case 'floor': case 'ceil': return named('int');
                    default: return LoomType.unknown;
                }
            }
            case 'ternary': {
                const first = infer(expression._1);
                return first.equals(infer(expression._2)) ? first : LoomType.unknown;
            }
            default: return LoomType.unknown;
        }
    },

    commonType(a, b) {
        if (a.equals(b) || this.canonical(a).equals(this.canonical(b))) return a;
        if (a.$ === 'unknown') return b;
        if (b.$ === 'unknown') return a;
        if (a.$ === 'list' && b.$ === 'list') { const t = this.commonType(a._0, b._0); return t === null ? null : LoomType.list(t); }
        if (a.$ === 'optional' && b.$ === 'optional') { const t = this.commonType(a._0, b._0); return t === null ? null : LoomType.optional(t); }
        if (a.$ === 'dictionary' && b.$ === 'dictionary') {
            const key = this.commonType(a._0, b._0), value = this.commonType(a._1, b._1);
            if (key === null || value === null) return null;
            return LoomType.dictionary(key, value);
        }
        if (this.compatible(a, b)) return b;
        return this.compatible(b, a) ? a : null;
    },

    inferredLocalType(value, mutable, scope) {
        const type = this.typeOf(value, scope);
        return mutable && type.equals(LoomType.null) ? LoomType.unknown : type;
    },

    genericBindings(types, parameters, args, scope, loc, depth = 0) {
        const bindings = new Map();
        const bind = (pattern, actual) => {
            if (actual.equals(LoomType.unknown) || actual.equals(LoomType.null)) return;
            if (pattern.$ === 'named' && types.generics.has(pattern._0)) {
                const name = pattern._0;
                const first = bindings.get(name) ?? actual;
                const common = this.commonType(first, actual);
                if (common === null) throw this.error(`type parameter ${name} is both ${first} and ${actual.description$beside(first)}`, loc);
                bindings.set(name, common);
            } else if (pattern.$ === 'list' && actual.$ === 'list') {
                bind(pattern._0, actual._0);
            } else if (pattern.$ === 'optional') {
                bind(pattern._0, actual.unwrapped);
            } else if (pattern.$ === 'dictionary' && actual.$ === 'dictionary') {
                bind(pattern._0, actual._0);
                bind(pattern._1, actual._1);
            }
        };
        const n = Math.min(parameters.length, args.length);
        for (let i = 0; i < n; i++) {
            const pattern = types.parameters.get(parameters[i]);
            if (pattern !== undefined) bind(pattern, this.typeOf(args[i], scope, depth));
        }
        return bindings;
    },

    substitute(type, generics, bindings) {
        switch (type.$) {
            case 'named': return generics.has(type._0) ? (bindings.get(type._0) ?? LoomType.unknown) : type;
            case 'list': return LoomType.list(this.substitute(type._0, generics, bindings));
            case 'optional': return LoomType.optional(this.substitute(type._0, generics, bindings));
            case 'dictionary': return LoomType.dictionary(this.substitute(type._0, generics, bindings), this.substitute(type._1, generics, bindings));
            default: return type;
        }
    },

    jsonDecodeTypeName(expression, scope) {
        let name;
        if (expression.$ === 'ident') name = expression._0;
        else if (expression.$ === 'field' && expression._0.$ === 'ident') name = expression._0._0 + '.' + expression._1;
        else return null;
        return this.modules?.typeSymbol(name, scope.module) ?? name;
    },

    enumReference(expression, scope) {
        if (this.file.types.size === 0) return null;
        const isEnumeration = name => this.file.types.get(name)?.shape.$ === 'enumeration';
        if (expression.$ === 'ident' && scope.lookupReference(expression._0) == null
            && (scope.module !== 0 || !this.slots.has(expression._0))) {
            const name = expression._0;
            const resolved = this.modules?.typeSymbol(name, scope.module) ?? name;
            if (isEnumeration(resolved)) return resolved;
            if (isEnumeration(name)) return name;
        }
        if (expression.$ === 'field' && expression._0.$ === 'ident') {
            const alias = expression._0._0, name = expression._1;
            if (scope.lookupReference(alias) == null && (scope.module !== 0 || !this.slots.has(alias))) {
                const qualified = alias + '.' + name;
                const resolved = this.modules?.typeSymbol(qualified, scope.module) ?? qualified;
                if (isEnumeration(resolved)) return resolved;
                if (isEnumeration(qualified)) return qualified;
            }
        }
        return null;
    },

    enumConstructor(name, args, scope) {
        if (args.length === 2 && (Builtin.named(name) !== null || EachOp.named(name) !== null)) {
            const enumeration = this.enumReference(args[0], scope);
            if (enumeration !== null) return [enumeration, name, [args[1]]];
        }
        if (this.file.types.size === 0 || !name.includes('.')) return null;
        const parts = name.split('.').filter(part => part.length > 0);
        if (!(parts.length === 2 || parts.length === 3)) return null;
        const member = parts[parts.length - 1];
        const expr = parts.length === 2
            ? ExprAST.ident(parts[0], new Location(0, 0))
            : ExprAST.field(ExprAST.ident(parts[0], new Location(0, 0)), parts[1], null);
        const enumeration = this.enumReference(expr, scope);
        if (enumeration === null) return null;
        return [enumeration, member, args];
    },

    checkMember(base, field, scope, loc) {
        const name = this.enumReference(base, scope);
        const shape = name === null ? null : this.file.types.get(name)?.shape ?? null;
        if (shape !== null && shape.$ === 'enumeration') {
            const cases = shape._0;
            const shown = Codegen.displayName(name);
            if (field === TypeCompletion.marker) {
                throw new TypeCompletion([...cases].sort(compareStrings).map(c => [c, shown]).concat([['allCases', `[${shown}]`]]), true);
            }
            if (!cases.has(field)) throw this.error(`unknown case ${field} on ${shown}`, loc);
            if (hasPayload(this.file.types.get(name), field)) throw this.error(`${shown}.${field} requires a payload`, loc);
            return field;
        }
        const type = this.typeOf(base, scope);
        const declared = this.declaration(type);
        if (declared !== null && declared.$ === 'record') {
            const fields = declared._0;
            if (field === TypeCompletion.marker) {
                throw new TypeCompletion([...fields].sort((a, b) => compareStrings(a[0], b[0])).map(([key, value]) => [key, value.description]), false);
            }
            if (!fields.has(field)) throw this.error(`unknown field ${field} on ${type}`, loc);
        }
        return null;
    },
};

export function install() {
    Object.assign(Parser.prototype, { typeName, typeDeclaration });
    Object.defineProperty(Codegen.prototype, 'checksTypes', {
        get() {
            return (this.file.types.size !== 0 && !this.preludeTypesOnly) || this.file.stateTypes.size !== 0 || this.file.functionTypes.size !== 0;
        },
        configurable: true,
    });
    Object.assign(Codegen.prototype, codegenMethods);
    Codegen.projects = projects;
}

