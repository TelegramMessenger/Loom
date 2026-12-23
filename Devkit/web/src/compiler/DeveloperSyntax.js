import { compareStrings } from '../core/swift.js';
import { Value, K } from '../core/Value.js';
import { Builtin, EachOp, BinaryOp, UnaryOp, Instr, Expr, VM } from '../core/Expr.js';
import { Lexer, CompileError } from './Syntax.js';
import { Parser } from './Parser.js';
import { Codegen } from './Codegen.js';

function isSymbol(kind, s) { return kind.$ === 'symbol' && kind._0 === s; }

class LoomFixtureStepArgument {
    constructor(label, expression) {
        this.label = label;
        this.expression = expression;
    }
}

export class LoomFixtureStep {
    static get Argument() { return LoomFixtureStepArgument; }

    constructor(name, line, args) {
        this.name = name;
        this.line = line;
        this.arguments = args;
    }
}

export class LoomFixtureBlock {
    constructor(name, line, steps) {
        this.name = name;
        this.line = line;
        this.steps = steps;
    }

    static parse(source, keyword) {
        const lexer = new Lexer(source);
        const parser = new Parser(lexer.tokens());
        const blocks = [];
        const names = new Set();
        while (parser.tok.kind.$ !== 'eof') {
            const line = parser.loc.line;
            if (parser.ident() !== keyword) throw parser.error(`expected ${keyword}`);
            const kind = parser.tok.kind;
            if (!(kind.$ === 'string' && kind._0.length !== 0)) throw parser.error('expected a quoted name');
            const name = kind._0;
            if (names.has(name)) throw parser.error(`duplicate ${keyword} ${name}`);
            names.add(name);
            parser.next();
            parser.expect('{');
            const steps = [];
            while (!parser.isSymbol('}')) {
                const stepLine = parser.loc.line;
                const stepName = parser.ident();
                if (!parser.isSymbol('(')) {
                    if (['let', 'var', 'if', 'for', 'while', 'func', 'else'].includes(stepName)) {
                        throw parser.error(`a ${keyword} takes only command calls such as set(…), tap(…) and expect(…); \`${stepName}\` is not supported. Write the value inside expect(…), for example expect(count(state("items")) == 3)`);
                    }
                    throw parser.error(`expected '(' after ${stepName}: each step of a ${keyword} is a command call such as tap("id") or expect(…)`);
                }
                parser.next();
                const args = [];
                while (!parser.isSymbol(')')) {
                    let label = null;
                    if (parser.tok.kind.$ === 'ident' && parser.isSymbol(':', 1)) {
                        const key = parser.tok.kind._0;
                        label = key;
                        parser.next();
                        parser.next();
                        if (args.some(a => a.label === label)) throw parser.error(`duplicate argument ${key}`);
                    }
                    const expression = new LoomFixtureExpression(parser.expr());
                    args.push(new LoomFixtureStepArgument(label, expression));
                    if (parser.isSymbol(',')) parser.next();
                    else if (!parser.isSymbol(')')) throw parser.error("expected ',' or ')'");
                }
                parser.next();
                steps.push(new LoomFixtureStep(stepName, stepLine, args));
            }
            parser.next();
            blocks.push(new LoomFixtureBlock(name, line, steps));
        }
        return blocks;
    }
}

export class LoomFixtureError extends Error {
    constructor(message) {
        super(message);
        this.name = 'LoomFixtureError';
        this.message = message;
    }

    get description() { return this.message; }
    toString() { return this.message; }
}

const ALLOWED = 'A test expression holds literals, operators, .field, [index], a ? b : c, slot names or state("slot"), element("id"), the document\'s pure functions (statusText(["count": 3]), or call("statusText", [["count": 3]])) and built-in functions without lambdas (count, where, contains, indexOf, first, last, slice, keys, join, …); lambdas, handlers and action functions are not available';

export class LoomFixtureExpression {
    constructor(expression) {
        this.expression = expression;
    }

    static parse(source) {
        const lexer = new Lexer(source);
        const parser = new Parser(lexer.tokens());
        const expression = parser.expr();
        if (parser.tok.kind.$ !== 'eof') throw parser.error('unexpected token after test expression');
        return new LoomFixtureExpression(expression);
    }

    evaluate$resolve(resolve) {
        return LoomFixtureExpression.evaluate$_$functions$constant$resolve(this.expression, new Set(), false, resolve);
    }

    evaluate$functions$resolve(functions, resolve) {
        return LoomFixtureExpression.evaluate$_$functions$constant$resolve(this.expression, functions, false, resolve);
    }

    constant() {
        return LoomFixtureExpression.evaluate$_$functions$constant$resolve(this.expression, new Set(), true, name => {
            throw new CompileError(`expected a constant, got ${name}`, 0, 0);
        });
    }

    get source() { return LoomFixtureExpression.source(this.expression); }

    failure$resolve(resolve) {
        return LoomFixtureExpression.failure$_$functions$resolve(this.expression, new Set(), resolve);
    }

    failure$functions$resolve(functions, resolve) {
        return LoomFixtureExpression.failure$_$functions$resolve(this.expression, functions, resolve);
    }

    static compute(instructions) {
        return VM.eval$_$slots$locals$env$program(new Expr(instructions), [], [], null);
    }

    static evaluate$_$functions$constant$resolve(expression, functions, constant = false, resolve) {
        const evaluate = e => LoomFixtureExpression.evaluate$_$functions$constant$resolve(e, functions, constant, resolve);
        const compute = LoomFixtureExpression.compute;
        switch (expression.$) {
            case 'literal': return expression._0;
            case 'enumCase': return Value.string(expression._0);
            case 'interpolation': return Value.string(expression._0.map(p => evaluate(p).text).join(''));
            case 'list': return Value.list(expression._0.map(evaluate));
            case 'record': {
                const values = new Map();
                for (const [key, e] of expression._0) values.set(key, evaluate(e));
                return Value.record(values);
            }
            case 'field': {
                const base = expression._0, key = expression._1;
                const value = evaluate(base);
                if (base.$ === 'call' && base._0 === 'element' && value.k === K.record && !value.v.has(key)) {
                    const args = base._1;
                    let id = '';
                    try { id = args.length > 0 ? evaluate(args[0]).text : ''; } catch { id = ''; }
                    const exists = value.v.get('exists');
                    if (exists != null && exists.equals(Value.false)) {
                        throw new LoomFixtureError(`no element has id ${id}, so element("${id}").${key} has no value; check element("${id}").exists first. Rows of a lazy List exist only near the viewport; scroll(…) first`);
                    }
                    throw new LoomFixtureError(`element("${id}") has no ${key}; it has ${[...value.v.keys].sort(compareStrings).join(', ')}`);
                }
                return compute([Instr.push(value), Instr.field(key)]);
            }
            case 'index':
                return compute([Instr.push(evaluate(expression._0)), Instr.push(evaluate(expression._1)), Instr.index]);
            case 'unary':
                return compute([Instr.push(evaluate(expression._1)), Instr.unary(expression._0)]);
            case 'binary': {
                const op = expression._0;
                const left = evaluate(expression._1);
                if (op === BinaryOp.and && !left.isTruthy) return left;
                if (op === BinaryOp.or && left.isTruthy) return left;
                if (op === BinaryOp.coalesce && left.k !== K.null) return left;
                return compute([Instr.push(left), Instr.push(evaluate(expression._2)), Instr.binary(op)]);
            }
            case 'ternary':
                return evaluate(expression._0).isTruthy ? evaluate(expression._1) : evaluate(expression._2);
            case 'ident': case 'binding': {
                const name = expression._0, l = expression._1;
                if (constant) throw new CompileError(`expected a constant, got ${name}`, l.line, l.column);
                try {
                    return resolve('state', [Value.string(name)]);
                } catch (error) {
                    if (error instanceof CompileError && error.line === 0) throw new CompileError(error.message, l.line, l.column);
                    throw error;
                }
            }
            case 'call': {
                const name = expression._0, l = expression._2;
                const readsField = expression._1.length === 2 && expression._1[1].$ === 'literal' && expression._1[1]._0.k === K.string;
                const op = functions.has(name) ? null : EachOp.named(name);
                if (op !== null && (Builtin.named(name) === null || (readsField && (op === EachOp.count || op === EachOp.find)))) {
                    throw new CompileError(`${name} takes a lambda (x => …), which a test expression cannot hold; count matching records with count(where(list, "field", value)). ${ALLOWED}`, l.line, l.column);
                }
                const values = expression._1.map(evaluate);
                const builtin = functions.has(name) ? null : Builtin.named(name);
                if (builtin !== null && values.length <= 255 && builtin !== Builtin.random && builtin !== Builtin.imageSize) {
                    const message = Codegen.builtinArityProblem(builtin, name, values.length);
                    if (message !== null) throw new CompileError(message, l.line, l.column);
                    return compute([...values.map(v => Instr.push(v)), Instr.call(builtin, values.length)]);
                }
                try {
                    return resolve(name, values);
                } catch (error) {
                    if (error instanceof CompileError && error.line === 0) throw new CompileError(error.message, l.line, l.column);
                    throw error;
                }
            }
            case 'lambda': {
                const l = expression._2;
                throw new CompileError(`a test expression cannot hold a lambda (x => …); count matching records with count(where(list, "field", value)). ${ALLOWED}`, l.line, l.column);
            }
            case 'awaitCall': {
                const l = expression.loc;
                throw new CompileError(`a test expression cannot await. ${ALLOWED}`, l.line, l.column);
            }
        }
        throw new Error(`LoomFixtureExpression: unknown expression ${expression.$}`);
    }

    static get allowed() { return ALLOWED; }

    static unknownFunction(name) {
        return `unknown function ${name} in a test: the document has no func ${name}. ${ALLOWED}`;
    }

    static failure$_$functions$resolve(expression, functions, resolve) {
        const evaluate = e => LoomFixtureExpression.evaluate$_$functions$constant$resolve(e, functions, false, resolve);
        const failure = e => LoomFixtureExpression.failure$_$functions$resolve(e, functions, resolve);
        const source = LoomFixtureExpression.source;
        const describe = LoomFixtureExpression.describe;
        if (expression.$ === 'binary' && expression._0 === BinaryOp.and) {
            return evaluate(expression._1).isTruthy ? failure(expression._2) : failure(expression._1);
        }
        if (expression.$ === 'binary' && [BinaryOp.eq, BinaryOp.ne, BinaryOp.lt, BinaryOp.le, BinaryOp.gt, BinaryOp.ge].includes(expression._0)) {
            const op = expression._0, lhs = expression._1, rhs = expression._2;
            const left = evaluate(lhs), right = evaluate(rhs);
            const leftPart = isLiteral(lhs) ? describe(left) : `${source(lhs)} is ${describe(left)}`;
            if (isLiteral(rhs)) {
                return `${source(expression)}: ${leftPart}, expected ${op === BinaryOp.eq ? '' : LoomFixtureExpression.symbol(op) + ' '}${describe(right)}`;
            }
            return `${source(expression)}: ${leftPart} and ${source(rhs)} is ${describe(right)}`;
        }
        if (expression.$ === 'unary' && expression._0 === UnaryOp.not) {
            const inner = expression._1;
            return `${source(expression)}: ${source(inner)} is ${describe(evaluate(inner))}`;
        }
        return `${source(expression)} is ${describe(evaluate(expression))}`;
    }

    static isLiteral(expression) { return isLiteral(expression); }

    static describe(value) {
        switch (value.k) {
            case K.null: return 'nil';
            case K.string: return `"${value.v}"`;
            case K.list: {
                const items = value.v;
                return '[' + items.slice(0, 8).map(LoomFixtureExpression.describe).join(', ') + (items.length > 8 ? `, … ${items.length} items` : '') + ']';
            }
            case K.record: {
                if (value.v.size === 0) return '[:]';
                const fields = [...value.v].sort((a, b) => compareStrings(a[0], b[0])).slice(0, 8);
                return '[' + fields.map(([key, v]) => `${key}: ${LoomFixtureExpression.describe(v)}`).join(', ') + (value.v.size > 8 ? `, … ${value.v.size} fields` : '') + ']';
            }
            default: return value.text;
        }
    }

    static symbol(op) {
        switch (op) {
            case BinaryOp.add: return '+';
            case BinaryOp.sub: return '-';
            case BinaryOp.mul: return '*';
            case BinaryOp.div: return '/';
            case BinaryOp.mod: return '%';
            case BinaryOp.eq: return '==';
            case BinaryOp.ne: return '!=';
            case BinaryOp.lt: return '<';
            case BinaryOp.le: return '<=';
            case BinaryOp.gt: return '>';
            case BinaryOp.ge: return '>=';
            case BinaryOp.and: return '&&';
            case BinaryOp.or: return '||';
            case BinaryOp.coalesce: return '??';
        }
        return '';
    }

    static source(expression) {
        const source = LoomFixtureExpression.source;
        const nested = e => (e.$ === 'binary' || e.$ === 'ternary' ? '(' + source(e) + ')' : source(e));
        switch (expression.$) {
            case 'literal': return LoomFixtureExpression.describe(expression._0);
            case 'enumCase': return '.' + expression._0;
            case 'interpolation': return '"' + expression._0.map(part => {
                if (part.$ === 'literal' && part._0.k === K.string) return part._0.v;
                return '\\(' + source(part) + ')';
            }).join('') + '"';
            case 'list': return '[' + expression._0.map(source).join(', ') + ']';
            case 'record':
                if (expression._0.length === 0) return '[:]';
                return '[' + expression._0.map(([key, e]) => `"${key}": ` + source(e)).join(', ') + ']';
            case 'unary': return (expression._0 === UnaryOp.not ? '!' : '-') + nested(expression._1);
            case 'binary': return nested(expression._1) + ' ' + LoomFixtureExpression.symbol(expression._0) + ' ' + nested(expression._2);
            case 'ternary': return nested(expression._0) + ' ? ' + nested(expression._1) + ' : ' + nested(expression._2);
            case 'field': return nested(expression._0) + '.' + expression._1;
            case 'index': return nested(expression._0) + '[' + source(expression._1) + ']';
            case 'ident': return expression._0;
            case 'binding': return '$' + expression._0;
            case 'call': return expression._0.replace(/^\$+/, '') + '(' + expression._1.map(source).join(', ') + ')';
            default: return '…';
        }
    }
}

function isLiteral(expression) {
    switch (expression.$) {
        case 'literal': case 'enumCase': return true;
        case 'unary': return expression._0 === UnaryOp.neg && isLiteral(expression._1);
        default: return false;
    }
}

export class LoomSourceIndex {
    static scan(input) {
        if (typeof input === 'string') return LoomSourceIndex.scan(new Lexer(input).tokens());
        const tokens = input;
        const strings = [];
        const imports = [];
        for (let i = 0; i < tokens.length; i++) {
            const kind = tokens[i].kind;
            if (kind.$ === 'string') {
                const parts = kind._0.split('\u0001').slice(1);
                const starts = tokens[i].interpolations;
                for (let k = 0; k < Math.min(parts.length, starts.length); k++) {
                    const part = parts[k], start = starts[k];
                    const end = part.indexOf('\u0002');
                    const lexer = new Lexer(end < 0 ? part : part.slice(0, end), 0, start.line);
                    let inner = null;
                    try { inner = lexer.tokens(); } catch { inner = null; }
                    if (inner !== null) strings.push(...LoomSourceIndex.scan(inner).strings);
                }
            }
            if (kind.$ !== 'ident') continue;
            const name = kind._0;
            switch (name) {
                case 'import':
                    if (i + 1 < tokens.length && tokens[i + 1].kind.$ === 'ident') imports.push(tokens[i + 1].kind._0);
                    break;
                case 'l10n': case 'tr': case 'l10nPlural': {
                    if ((i === 0 || !isSymbol(tokens[i - 1].kind, '.'))
                        && i + 3 < tokens.length && isSymbol(tokens[i + 1].kind, '(')
                        && tokens[i + 2].kind.$ === 'string' && !tokens[i + 2].kind._0.includes('\u0001')
                        && (isSymbol(tokens[i + 3].kind, ')') || isSymbol(tokens[i + 3].kind, ','))) {
                        const key = tokens[i + 2].kind._0;
                        const catalogKey = name === 'l10nPlural' && !key.endsWith('_other') ? key + '_other' : key;
                        strings.push({ key: catalogKey, line: tokens[i].loc.line });
                    }
                    break;
                }
                default:
                    break;
            }
        }
        return { strings, imports };
    }
}
