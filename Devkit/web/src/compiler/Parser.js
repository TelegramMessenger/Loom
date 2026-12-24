import { Value, K } from '../core/Value.js';
import { UnaryOp, BinaryOp, Builtin, EachOp } from '../core/Expr.js';
import { Document } from '../core/Document.js';
import { intExactly, Int } from '../core/swift.js';
import {
    CompileError, TokenKind, Token, Location, Lexer, ExprAST, StmtAST, ArgValue, Arg, Modifier, ViewAST, ComponentAST,
    ActionFuncAST, PureBinding, PureFunction, FileAST, isLetterCharacter, isNumberCharacter, graphemes,
} from './Syntax.js';
import { LoomType, FunctionTypes } from './Types.js';
import { ModuleImport } from './Modules.js';
import { Codegen } from './Codegen.js';
import { TimerBinding } from './TimerActions.js';
import { containsAwait } from './AsyncCodegen.js';

function documentTokens() {
    try {
        const document = this.tokens();
        if (this.unclosedComment !== null) this.checkDocument(document, this.unclosedComment);
        return document;
    } catch (error) {
        if (!(error instanceof CompileError) || this.unclosedComment !== null) throw error;
        const end = new Location(this.line, this.col, this.u16);
        const parser = new Parser([...this.produced, new Token(TokenKind.eof, end)]);
        if (this.spanningStrings.length === 0) throw error;
        const failure = parser.fileFailure();
        if (failure === null || parser.foundUnclosedBrace || !before(failure, end)) throw error;
        const unclosed = this.spanningStrings.findLast(l => !before(failure, l));
        if (unclosed === undefined) throw failure;
        throw new CompileError('unterminated string', unclosed.line, unclosed.column);
    }
}

function checkDocument(document, comment) {
    const parser = new Parser(document);
    let isHidden;
    try {
        const file = parser.file();
        isHidden = file.roots.length === 0 && !file.isModule;
    } catch (failure) {
        if (!(failure instanceof CompileError)) throw failure;
        isHidden = parser.foundUnclosedBrace || !before(failure, comment);
    }
    if (isHidden) throw new CompileError('unterminated comment', comment.line, comment.column);
    const warning = new CompileError('this /* has no */, so the rest of the document is a comment', comment.line, comment.column);
    warning.strict = true;
    this.warnings.push(warning);
}

function before(a, b) { return a.line < b.line || (a.line === b.line && a.column < b.column); }

export function install() {
    Object.assign(Lexer.prototype, { documentTokens, checkDocument });
}

const PrimaryForm = Object.freeze({
    number: (v, isInt) => ({ $: 'number', _0: v, isInt }),
    string: s => ({ $: 'string', _0: s }),
    qualifiedCall: Object.freeze({ $: 'qualifiedCall' }),
    lambda: name => ({ $: 'lambda', _0: name }),
    parenthesizedLambda: Object.freeze({ $: 'parenthesizedLambda' }),
    identifier: name => ({ $: 'identifier', _0: name }),
    binding: Object.freeze({ $: 'binding' }),
    enumCase: Object.freeze({ $: 'enumCase' }),
    parenthesized: Object.freeze({ $: 'parenthesized' }),
    spreadRecord: Object.freeze({ $: 'spreadRecord' }),
    bracket: Object.freeze({ $: 'bracket' }),
    invalid: Object.freeze({ $: 'invalid' }),
});

const EXPORTABLE = new Set(['type', 'enum', 'func', 'async', 'component', 'let']);
const COLOR_LABELS = new Set(['light', 'dark', 'opacity', 'alpha', 'setAlpha']);
const MUTATION_SYMBOLS = ['=', '+=', '-=', '*=', '.', '['];

export class Parser {
    static environmentDirectionSlot = 'env.rtl';
    static environmentFields = new Set(['rtl', 'reduceMotion', 'reduceTransparency']);
    static maxDepth = 128;
    static maxReturnChain = 1024;
    static gameAssetKeywords = new Set(['pixels', 'tilemap', 'spritesheet']);
    static maxConditionalChain = 1024;

    constructor(tokens, recordsViewSpans = false) {
        this.tokens = tokens;
        this.p = 0;
        this.recordsViewSpans = recordsViewSpans;
        this.spans = new Map();
        this.nameOffsets = [];
        this.valueOffsets = [];
        this.imports = new Set();
        this.moduleAliases = new Set();
        this.enumNames = new Set();
        this.environmentSlots = [];
        this.warnings = [];
        this.depth = 0;
        this.returnChain = 0;
        this.returnChainTooLong = false;
        this.foundUnclosedBrace = false;
        this.conditionalChain = 0;
        this.awaits = 0;
    }

    enter() {
        this.depth += 1;
        if (!(this.depth <= Parser.maxDepth)) throw this.error(`nesting deeper than ${Parser.maxDepth} levels`);
    }

    get tok() { return this.tokens[this.p]; }
    get loc() { return this.tok.loc; }

    error(m) { return new CompileError(m, this.loc.line, this.loc.column); }

    isSymbol(s, offset = 0) {
        if (!(this.p + offset < this.tokens.length)) return false;
        const kind = this.tokens[this.p + offset].kind;
        return kind.$ === 'symbol' && kind._0 === s;
    }

    isIdent(s) {
        const kind = this.tok.kind;
        return kind.$ === 'ident' && kind._0 === s;
    }

    identAt(offset) {
        const kind = this.tokens[Math.min(this.p + offset, this.tokens.length - 1)].kind;
        return kind.$ === 'ident' ? kind._0 : null;
    }

    identAtUnclamped(offset) {
        const kind = this.tokens[this.p + offset]?.kind;
        return kind !== undefined && kind.$ === 'ident' ? kind._0 : null;
    }

    next() { if (this.p < this.tokens.length - 1) this.p += 1; }

    nextName() {
        if (this.recordsViewSpans) this.nameOffsets.push(this.loc.offset);
        this.next();
    }

    expect(s) {
        if (!this.isSymbol(s)) throw this.error(`expected '${s}'`);
        this.next();
    }

    ident() {
        const kind = this.tok.kind;
        if (kind.$ !== 'ident') throw this.error('expected identifier');
        this.nextName();
        return kind._0;
    }

    fileFailure() {
        try {
            this.file();
            return null;
        } catch (error) {
            return error instanceof CompileError ? error : null;
        }
    }

    file(allowingComponentOverrides = false) {
        const f = new FileAST();
        const handlerNames = new Set();
        const functionNames = new Set();
        while (this.tok.kind !== TokenKind.eof) {
            if (this.isIdent('export')) {
                const kw = this.identAt(1);
                if (kw !== null && EXPORTABLE.has(kw)) {
                    this.next();
                    continue;
                }
            }
            if (this.isIdent('exclusive') && this.identAt(1) === 'on' && this.identAt(2) !== null && (this.isSymbol('(', 3) || this.isSymbol('{', 3))) {
                this.next();
                this.parseHandler(f, handlerNames, true);
            } else if (this.isIdent('on') && this.identAt(1) !== null && (this.isSymbol('(', 2) || this.isSymbol('{', 2))) {
                this.parseHandler(f, handlerNames, false);
            } else if (this.isIdent('meta') && this.identAt(1) !== null && this.isSymbol('=', 2)) {
                this.next();
                const l = this.loc;
                const key = this.ident();
                this.expect('=');
                if (f.meta.some(m => m.key === key)) throw this.error(`duplicate meta ${key}`);
                if (Codegen.headerMeta.has(key)) throw this.error(`meta ${key} is written by the compiler from \`requires\` and \`import\``);
                f.meta.push({ key, value: this.expr(), loc: l });
            } else if (this.isIdent('requires') && this.identAt(1) !== null) {
                do {
                    this.next();
                    const l = this.loc;
                    const name = this.ident();
                    if (f.requirements.some(r => r.name === name)) {
                        throw new CompileError(`${name} is required twice`, l.line, l.column);
                    }
                    f.requirements.push({ name, loc: l });
                } while (this.isSymbol(','));
            } else if ((this.isIdent('type') || this.isIdent('enum')) && this.identAt(1) !== null) {
                const isEnum = this.isIdent('enum');
                this.next();
                const l = this.loc;
                const name = this.ident();
                if (!(!f.types.has(name) && !LoomType.builtins.has(name))) throw this.error(`duplicate type ${name}`);
                f.types.set(name, this.typeDeclaration(isEnum, l));
                if (isEnum) this.enumNames.add(name);
            } else if (this.isIdent('async') && this.identAt(1) === 'func' && this.identAt(2) !== null && this.isSymbol('(', 3)) {
                this.next();
                this.parseFunc(f, functionNames, true);
            } else if (this.isIdent('func') && this.identAt(1) !== null && (this.isSymbol('(', 2) || this.isSymbol('<', 2))) {
                this.parseFunc(f, functionNames, false);
            } else if (this.isIdent('voxels') && this.identAt(1) !== null && this.isSymbol('(', 2)) {
                this.next();
                const l = this.loc;
                const name = this.ident();
                const args = this.argList();
                if (f.voxels.some(v => v.name === name)) throw new CompileError(`voxels ${name} is declared twice`, l.line, l.column);
                f.voxels.push({ name, args, loc: l });
            } else if (this.tok.kind.$ === 'ident' && Parser.gameAssetKeywords.has(this.tok.kind._0) && this.identAt(1) !== null && this.isSymbol('(', 2)) {
                const keyword = this.tok.kind._0;
                this.next();
                const l = this.loc;
                const name = this.ident();
                const args = this.argList();
                if (f.gameAssets.some(g => g.keyword === keyword && g.name === name)) throw new CompileError(`${keyword} ${name} is declared twice`, l.line, l.column);
                f.gameAssets.push({ keyword, name, args, loc: l });
            } else if (this.isIdent('import')) {
                this.next();
                const l = this.loc;
                let alias = null;
                if (this.tok.kind.$ === 'ident') {
                    const name = this.ident();
                    for (const c of graphemes(name)) {
                        if (!(isLetterCharacter(c) || isNumberCharacter(c) || c === '_')) throw this.error(`bad import name ${name}`);
                    }
                    if (!this.isIdent('from')) {
                        if (this.moduleAliases.has(name)) throw new CompileError(`duplicate import name ${name}`, l.line, l.column);
                        f.imports.add(name);
                        this.imports.add(name);
                        continue;
                    }
                    this.next();
                    if (this.imports.has(name)) throw new CompileError(`duplicate import name ${name}`, l.line, l.column);
                    const inserted = !this.moduleAliases.has(name);
                    this.moduleAliases.add(name);
                    if (!inserted) throw new CompileError(`duplicate import name ${name}`, l.line, l.column);
                    alias = name;
                }
                const kind = this.tok.kind;
                if (kind.$ !== 'string') throw this.error('expected library name or relative module path');
                this.next();
                f.moduleImports.push(new ModuleImport(kind._0, alias, l));
            } else if (this.isIdent('title') && !this.isSymbol('(', 1)) {
                this.next();
                const kind = this.tok.kind;
                if (kind.$ !== 'string') throw this.error('expected title string');
                if (this.tok.interpolations.length !== 0) throw this.error('title is plain text and cannot hold \\(…)');
                f.title = kind._0;
                this.next();
            } else if (this.isIdent('state') || this.isIdent('let') || this.isIdent('var')) {
                const isConstant = this.isIdent('let');
                this.next();
                const l = this.loc;
                const name = this.ident();
                if (isConstant) f.constantNames.add(name);
                if (this.isSymbol(':')) {
                    this.next();
                    f.stateTypes.set(name, this.typeName());
                }
                this.expect('=');
                f.state.push([name, this.expr(), l]);
                if (this.isIdent('from')) {
                    this.next();
                    const cl = this.loc;
                    if (!this.isQualifiedCall(0, false)) throw this.error('expected library.source(…) after from');
                    const [call, args] = this.qualifiedCall();
                    f.sources.push({ slot: name, call, args, loc: cl });
                }
            } else if (this.isIdent('shader') && this.identAt(1) !== null) {
                const l = this.loc.clone();
                this.next();
                const declaration = this.loc;
                const name = this.ident();
                const kind = this.tok.kind;
                if (kind.$ !== 'string') throw this.error(`expected """ Metal source """ after shader ${name}`);
                l.line = this.tok.contentLine;
                this.next();
                if (f.shaders.some(s => s.name === name)) throw new CompileError(`shader ${name} is declared twice`, declaration.line, declaration.column);
                f.shaders.push({ name, source: kind._0, loc: l });
            } else if (this.isIdent('component')) {
                this.next();
                const declaration = this.loc;
                const name = this.ident();
                if (!(allowingComponentOverrides || !f.components.has(name))) {
                    throw new CompileError(`duplicate component ${name}`, declaration.line, declaration.column);
                }
                const params = [];
                const annotations = new Map();
                if (this.isSymbol('(')) {
                    this.next();
                    while (!this.isSymbol(')')) {
                        const pn = this.ident();
                        if (this.isSymbol(':')) { this.next(); annotations.set(pn, this.typeName()); }
                        let def = null;
                        if (this.isSymbol('=')) { this.next(); def = this.expr(); }
                        if (params.some(p => p[0] === pn)) throw this.error(`duplicate parameter ${pn}`);
                        params.push([pn, def]);
                        if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(')')) throw this.error("expected ',' or ')'");
                    }
                    this.expect(')');
                }
                f.components.set(name, new ComponentAST(name, params, this.viewBlock(), annotations, declaration));
            } else {
                if (this.isSymbol('}')) throw this.surplusBrace();
                f.roots.push(this.view());
            }
        }
        for (const [slot, l] of this.environmentSlots) {
            if (f.state.some(s => s[0] === slot)) continue;
            f.state.push([slot, ExprAST.literal(Value.bool(false)), l]);
        }
        f.spans = new Map(this.spans);
        return f;
    }

    parseHandler(f, names, exclusive) {
        this.next();
        const l = this.loc;
        const name = this.ident();
        const params = [];
        if (this.isSymbol('(')) {
            this.next();
            while (!this.isSymbol(')')) {
                params.push(this.ident());
                if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(')')) throw this.error("expected ',' or ')'");
            }
            this.next();
        }
        if (name === Document.openingMetaHandler) throw this.error(`on ${name} is written by the compiler for \`meta\` values that read state`);
        if (names.has(name)) throw this.error(`duplicate handler ${name}`);
        names.add(name);
        f.handlers.push({ name, params, body: this.actionBlock(), exclusive, loc: l });
    }

    parseFunc(f, names, forceAsync) {
        this.next();
        const l = this.loc;
        const name = this.ident();
        const generics = new Set();
        if (this.isSymbol('<')) {
            this.next();
            while (true) {
                const parameter = this.ident();
                if (!(generics.size < 8 && !generics.has(parameter) && (generics.add(parameter), true) && !LoomType.builtins.has(parameter))) {
                    throw this.error(`invalid type parameter ${parameter}`);
                }
                if (!this.isSymbol(',')) break;
                this.next();
            }
            this.expect('>');
        }
        this.expect('(');
        const params = [];
        const annotations = new Map();
        while (!this.isSymbol(')')) {
            const parameter = this.ident();
            if (params.includes(parameter)) throw this.error(`duplicate parameter ${parameter}`);
            params.push(parameter);
            if (this.isSymbol(':')) { this.next(); annotations.set(parameter, this.typeName()); }
            if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(')')) throw this.error("expected ',' or ')'");
        }
        this.next();
        let result;
        if (this.isSymbol('->')) { this.next(); result = this.typeName(); } else { result = null; }
        if (annotations.size > 0 || result !== null || generics.size > 0) f.functionTypes.set(name, new FunctionTypes(annotations, result, generics));
        if (names.has(name)) throw this.error(`duplicate func ${name}`);
        names.add(name);
        if (!(params.length <= 16)) throw this.error(`func ${name} takes at most 16 parameters`);
        if (forceAsync) {
            f.actionFunctions.set(name, new ActionFuncAST(name, params, this.actionBlock(), true, l));
            return;
        }
        if (this.isSymbol('{')) {
            const savedP = this.p;
            const savedDepth = this.depth;
            const savedWarningCount = this.warnings.length;
            const savedNameCount = this.nameOffsets.length;
            let pureFailure = null;
            let actionFailure = null;
            try {
                const pureBlock = this.parsePureFunctionBlock();
                if (containsAwait(pureBlock.body) || pureBlock.bindings.some(b => containsAwait(b.value))) {
                    throw new CompileError('await is only allowed inside actions', l.line, l.column);
                }
                if (pureBlock.bindings.length > 0) f.funcBindings.set(name, pureBlock.bindings);
                f.functions.push(PureFunction(name, params, pureBlock.body, l));
                if (pureBlock.bindings.length > 0 && generics.size === 0) {
                    const stmts = this.actionReading(pureBlock.body, savedP);
                    if (stmts !== null) f.actionReadings.set(name, new ActionFuncAST(name, params, stmts, false, l));
                }
                return;
            } catch (failure) {
                if (!(failure instanceof CompileError)) throw failure;
                if (this.returnChainTooLong) throw failure;
                pureFailure = failure;
            }
            this.p = savedP;
            this.depth = savedDepth;
            this.warnings.length = savedWarningCount;
            this.nameOffsets.length = savedNameCount;
            let actionBody = null;
            try {
                actionBody = this.actionBlock();
            } catch (failure) {
                if (!(failure instanceof CompileError)) throw failure;
                if (this.foundUnclosedBrace) throw failure;
                actionFailure = failure;
            }
            if (actionBody !== null) {
                const stmts = actionBody;
                const isPureBuiltinCall = stmts.length === 1 && stmts[0].$ === 'callAction'
                    && (Builtin.named(stmts[0].name) !== null || EachOp.named(stmts[0].name) !== null);
                if (!isPureBuiltinCall) {
                    if (generics.size > 0) throw this.error('type parameters need a pure function');
                    f.actionFunctions.set(name, new ActionFuncAST(name, params, stmts, false, l));
                    return;
                }
            }
            this.p = savedP;
            this.depth = savedDepth;
            this.warnings.length = savedWarningCount;
            this.nameOffsets.length = savedNameCount;
            this.next();
            try {
                const body = this.expr();
                this.expect('}');
                f.functions.push(PureFunction(name, params, body, l));
                return;
            } catch (failure) {
                if (!(failure instanceof CompileError)) throw failure;
                throw Parser.furthest([actionFailure, pureFailure, failure].filter(x => x !== null));
            }
        }
        this.expect('=');
        f.functions.push(PureFunction(name, params, this.expr(), l));
    }

    actionReading(result, start) {
        if (!(result.$ === 'call' && Builtin.named(result._0) === null && EachOp.named(result._0) === null)) return null;
        const end = this.p, savedDepth = this.depth, savedWarningCount = this.warnings.length;
        try {
            this.p = start;
            try { return this.actionBlock(); } catch { return null; }
        } finally {
            this.p = end;
            this.depth = savedDepth;
            this.warnings.length = savedWarningCount;
        }
    }

    static furthest(failures) {
        let best = failures[0];
        for (const failure of failures.slice(1)) {
            if (failure.line > best.line || (failure.line === best.line && failure.column > best.column)) best = failure;
        }
        return best;
    }

    parsePureFunctionBlock() {
        this.expect('{');
        const bindings = [];
        while (this.isIdent('let') && this.identAt(1) !== null && (this.isSymbol('=', 2) || this.isSymbol(':', 2))) {
            this.next();
            const bl = this.loc;
            const bname = this.ident();
            let btype = null;
            if (this.isSymbol(':')) {
                this.next();
                btype = this.typeName();
            }
            this.expect('=');
            const value = this.expr();
            bindings.push(new PureBinding(bname, btype, value, bl));
        }
        if (this.isIdent('if')) {
            const body = this.pureReturns();
            this.expect('}');
            return { bindings, body };
        }
        if (this.isIdent('return')) {
            this.next();
            const body = this.expr();
            this.expect('}');
            return { bindings, body };
        }
        if (bindings.length > 0) {
            const body = this.expr();
            this.expect('}');
            return { bindings, body };
        }
        throw this.error('not a pure let/return block');
    }

    pureReturns() {
        this.returnChain += 1;
        try {
            return this.pureReturnsBody();
        } finally {
            this.returnChain -= 1;
        }
    }

    pureReturnsBody() {
        if (this.returnChain > Parser.maxReturnChain) {
            this.returnChainTooLong = true;
            throw this.error(`more than ${Parser.maxReturnChain} chained returns in one function`);
        }
        if (this.isIdent('return')) {
            this.next();
            return this.expr();
        }
        if (!this.isIdent('if')) throw this.error('not a pure let/return block');
        this.next();
        const condition = this.expr();
        const then = this.pureBranch();
        if (this.isIdent('else')) {
            this.next();
            const otherwise = this.isIdent('if') ? this.pureReturns() : this.pureBranch();
            if (!this.isSymbol('}')) throw this.error('not a pure let/return block');
            return ExprAST.ternary(condition, then, otherwise);
        }
        return ExprAST.ternary(condition, then, this.pureReturns());
    }

    pureBranch() {
        this.expect('{');
        const body = this.pureReturns();
        this.expect('}');
        return body;
    }

    isQualifiedCall(offset = 0, importedOnly = true) {
        if (!(this.p + offset + 3 < this.tokens.length)) return false;
        const kind = this.tokens[this.p + offset].kind;
        if (kind.$ !== 'ident') return false;
        const lib = kind._0;
        if (!(!importedOnly || this.imports.has(lib))) return false;
        let index = offset;
        while (this.p + index + 3 < this.tokens.length && this.isSymbol('.', index + 1) && this.tokens[this.p + index + 2].kind.$ === 'ident') {
            index += 2;
            if (this.isSymbol('(', index + 1)) return index === offset + 2 || this.imports.has(lib) || this.moduleAliases.has(lib);
        }
        return false;
    }

    qualifiedCall() {
        let name = this.ident();
        this.expect('.');
        name += '.' + this.ident();
        while (this.isSymbol('.')) {
            this.next();
            name += '.' + this.ident();
        }
        this.expect('(');
        return [name, this.callArguments()];
    }

    viewBlock() {
        this.expect('{');
        const out = [];
        while (!this.isSymbol('}')) {
            this.checkBlockContinues();
            out.push(this.view());
        }
        this.next();
        return out;
    }

    view() {
        this.enter();
        try {
            return this.viewBody();
        } finally {
            this.depth -= 1;
        }
    }

    viewBody() {
        if (this.isIdent('if')) {
            this.next();
            const cond = this.expr();
            const then = this.viewBlock();
            let otherwise = null;
            if (this.isIdent('else')) {
                this.next();
                otherwise = this.isIdent('if') ? [this.view()] : this.viewBlock();
            }
            return ViewAST.conditional(cond, then, otherwise);
        }
        if (this.isIdent('inline') && this.identAt(1) === 'for') {
            const l = this.loc;
            this.next();
            this.next();
            const item = this.ident();
            let index = null;
            if (this.isSymbol(',')) { this.next(); index = this.ident(); }
            if (!this.isIdent('in')) throw this.error("expected 'in'");
            this.next();
            const items = this.expr();
            const body = this.viewBlock();
            if (this.isSymbol('.')) throw this.error('an inline for takes no modifiers');
            return ViewAST.inlineFor(item, index, items, body, l);
        }
        if (this.isIdent('for') || this.isIdent('ForEach')) {
            const l = this.loc;
            this.next();
            const item = this.ident();
            let index = null;
            if (this.isSymbol(',')) { this.next(); index = this.ident(); }
            if (!this.isIdent('in')) throw this.error("expected 'in'");
            this.next();
            const items = this.expr();
            let key = null;
            if (this.isIdent('key') || this.isIdent('id')) { this.next(); key = this.expr(); }
            const body = this.viewBlock();
            return ViewAST.forEach(item, index, items, key, body, this.modifierList(), l);
        }
        if (this.isIdent('slot') && this.identAt(1) !== null) {
            const l = this.loc;
            this.next();
            const name = this.ident();
            const args = [];
            if (this.isSymbol('(')) {
                this.next();
                while (!this.isSymbol(')')) {
                    args.push(this.expr());
                    if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(')')) throw this.error("expected ',' or ')'");
                }
                this.next();
            }
            const body = this.isSymbol('{') ? this.viewBlock() : null;
            return ViewAST.slot(name, args, body, l);
        }
        if (this.isIdent('content') && !this.isSymbol('(', 1)) {
            this.next();
            return ViewAST.content;
        }
        if ((this.isIdent('let') || this.isIdent('var')) && this.identAt(1) !== null && (this.isSymbol('=', 2) || this.isSymbol(':', 2))) {
            this.next();
            const l = this.loc;
            const name = this.ident();
            let declaredType = null;
            if (this.isSymbol(':')) {
                this.next();
                declaredType = this.typeName();
            }
            this.expect('=');
            return ViewAST.local(name, this.expr(), l, declaredType);
        }
        const l = this.loc;
        let name = this.ident();
        if (this.moduleAliases.has(name) && this.isSymbol('.') && this.identAtUnclamped(1) !== null) {
            this.next();
            name += '.' + this.ident();
        }
        const args = this.argList();
        let children = null;
        let trailing = null;
        if (this.isSymbol('{')) {
            const takesAction = name === 'Button' && args.some(a => a.label === null);
            if (takesAction) trailing = this.actionBlock(); else children = this.viewBlock();
            if (this.isSymbol('{')) {
                throw this.error(name === 'Button' ? 'Button takes ("title") { actions } or { label views }.onTap { actions }, not two blocks' : `${name} takes one { … } block`);
            }
        }
        const modifiers = this.modifierList();
        if (this.recordsViewSpans) this.spans.set(l.offset, this.tokens[this.p - 1].end);
        return ViewAST.call(name, args, children, trailing, modifiers, l);
    }

    modifierList() {
        const modifiers = [];
        while (this.isSymbol('.') && this.identAtUnclamped(1) !== null) {
            this.next();
            const ml = this.loc;
            const mname = this.ident();
            const margs = this.argList();
            if (mname === 'mask' && margs.length === 0 && this.isSymbol('{')) {
                modifiers.push(new Modifier(mname, [], ml, this.viewBlock()));
                continue;
            }
            if (this.isSymbol('{')) margs.push(new Arg(null, ArgValue.action(this.actionBlock())));
            modifiers.push(new Modifier(mname, margs, ml));
        }
        return modifiers;
    }

    argList() {
        if (!this.consume('(') || this.consume(')')) return [];
        const first = this.argument();
        if (!this.moreArguments()) return [first];
        const args = [first, this.argument()];
        while (this.moreArguments()) args.push(this.argument());
        return args;
    }

    argument() {
        const l = this.loc;
        const label = this.consumeArgumentLabel();
        const value = this.isSymbol('{') && !this.isSymbol('...', 1) ? ArgValue.action(this.actionBlock()) : ArgValue.expr(this.expr());
        return new Arg(label, value, l);
    }

    actionBlock() {
        this.expect('{');
        const out = [];
        while (!this.isSymbol('}')) {
            this.checkBlockContinues();
            out.push(this.statement());
        }
        this.next();
        return out;
    }

    parseAwaitTarget() {
        let timeout = null;
        if (this.isSymbol('(')) {
            this.next();
            if (this.isIdent('timeout') && this.isSymbol(':', 1)) { this.next(); this.next(); }
            timeout = this.expr();
            this.expect(')');
        }
        if (this.isQualifiedCall(0, false)) {
            const [name, args] = this.qualifiedCall();
            return { name, args, timeout };
        }
        const kind = this.tok.kind;
        if (kind.$ === 'ident' && this.isSymbol('(', 1)) {
            this.next();
            this.expect('(');
            return { name: kind._0, args: this.callArguments(), timeout };
        }
        throw this.error('expected a function call after await');
    }

    get mutatesVariable() {
        return MUTATION_SYMBOLS.some(s => this.isSymbol(s, 1));
    }

    statement() {
        this.enter();
        try {
            return this.statementBody();
        } finally {
            this.depth -= 1;
        }
    }

    statementBody() {
        const l = this.loc;
        if (this.isTimerAction && this.hasTimerBody()) return this.timerAction(TimerBinding.discard, l);
        if (this.isIdent('await')) {
            this.next();
            const target = this.parseAwaitTarget();
            return StmtAST.awaitStmt(target.name, target.args, target.timeout, l);
        }
        if (this.isIdent('try') && !this.mutatesVariable) {
            this.next();
            const body = this.actionBlock();
            if (!this.isIdent('catch')) throw this.error("expected 'catch' after try block");
            this.next();
            let errName = null;
            const kind = this.tok.kind;
            if (kind.$ === 'ident' && !this.isSymbol('{')) { errName = kind._0; this.nextName(); }
            const catchBody = this.actionBlock();
            return StmtAST.tryCatch(body, errName, catchBody, l);
        }
        if (this.isIdent('for')) {
            this.next();
            const item = this.ident();
            let index = null;
            if (this.isSymbol(',')) { this.next(); index = this.ident(); }
            if (!this.isIdent('in')) throw this.error("expected 'in'");
            this.next();
            const items = this.expr();
            return StmtAST.forEach(item, index, items, this.actionBlock(), l);
        }
        if (this.isIdent('return')) {
            const retLine = l.line;
            this.next();
            if (this.isSymbol('}') || this.tok.kind === TokenKind.eof || this.loc.line > retLine) {
                return StmtAST.returnStmt(null, l);
            }
            return StmtAST.returnStmt(this.expr(), l);
        }
        if (this.isQualifiedCall()) {
            const [name, args] = this.qualifiedCall();
            return StmtAST.host(name, args, l);
        }
        if ((this.isIdent('emit') || this.isIdent('send')) && !this.mutatesVariable) {
            const word = this.isIdent('send') ? 'send' : 'emit';
            this.next();
            this.expect('(');
            const kind = this.tok.kind;
            if (kind.$ !== 'string' || this.tok.interpolations.length !== 0) {
                throw this.error(word === 'send' ? 'send(…) is emit(…), which needs an event name as a string literal first: send("name", …); name a function of your own something else' : 'emit needs an event name as a string literal first: emit("name", value, …); the name cannot be a variable');
            }
            this.next();
            const args = [];
            while (this.consume(',') && !this.isSymbol(')')) args.push(this.expr());
            this.expect(')');
            return StmtAST.emit(kind._0, args);
        }
        if ((this.isIdent('withAnimation') || this.isIdent('animate')) && !this.mutatesVariable) {
            this.next();
            let d = 0.25;
            if (this.isSymbol('(')) {
                this.next();
                const kind = this.tok.kind;
                if (kind.$ === 'number') { d = kind._0; this.next(); }
                this.expect(')');
            }
            return StmtAST.animate(d, this.actionBlock());
        }
        if ((this.isIdent('let') || this.isIdent('var')) && this.identAt(1) !== null && (this.isSymbol('=', 2) || this.isSymbol(':', 2))) {
            const mutable = this.isIdent('var');
            this.next();
            const name = this.ident();
            let declaredType = null;
            if (this.isSymbol(':')) {
                this.next();
                declaredType = this.typeName();
            }
            this.expect('=');
            if (this.isTimerAction && this.hasTimerBody()) return this.timerAction(TimerBinding.local(name, mutable), l);
            return StmtAST.local(name, this.expr(), mutable, l, declaredType);
        }
        if (this.isIdent('if')) {
            this.next();
            const c = this.expr();
            const t = this.actionBlock();
            let o = [];
            if (this.isIdent('else')) {
                this.next();
                o = this.isIdent('if') ? [this.statement()] : this.actionBlock();
            }
            return StmtAST.ifElse(c, t, o);
        }
        const name = this.ident();
        if (this.consume('(')) return StmtAST.callAction(name, this.callArguments(), l);
        const awaited = [];
        let index = null;
        let field = null;
        let fieldLocation = l;
        if (this.isSymbol('[')) {
            this.next();
            index = this.operand('$index', awaited);
            this.expect(']');
        }
        const member = this.identAt(1);
        if (this.isSymbol('.') && member !== null && !this.isSymbol('(', 2)) {
            this.next();
            fieldLocation = this.loc;
            this.next();
            field = member;
        }
        const target = Parser.targetText(name, index, field);
        if (this.isSymbol('[') || (this.isSymbol('.') && !this.isSymbol('(', 2))) {
            throw this.error(`${target} cannot be extended here: an assignment target is name, name.field, name[i] or name[i].field; to change something deeper, assign the whole item (name[i] = [...name[i], "field": value])`);
        }
        if (this.isSymbol('.')) {
            this.next();
            const method = this.ident();
            if (method === 'cancel' && index === null && field === null) {
                this.expect('('); this.expect(')');
                return StmtAST.cancelTimer(name, l);
            }
            switch (method) {
                case 'toggle': {
                    this.expect('('); this.expect(')');
                    if (!(index !== null || field !== null)) return StmtAST.toggle(name, l);
                    return Parser.after(awaited, Parser.store(name, index, field, ExprAST.unary(UnaryOp.not, Parser.read(name, index, field, l, fieldLocation)), l));
                }
                case 'append': {
                    this.expect('(');
                    const e = index === null && field === null ? this.expr() : this.operand('$value', awaited);
                    this.consume(',');
                    this.expect(')');
                    if (!(index !== null || field !== null)) return StmtAST.append(name, e, l);
                    const current = Parser.read(name, index, field, l, fieldLocation);
                    const appended = ExprAST.binary(BinaryOp.add, ExprAST.binary(BinaryOp.coalesce, current, ExprAST.list([])), ExprAST.list([e]));
                    return Parser.after(awaited, Parser.store(name, index, field, ExprAST.binary(BinaryOp.coalesce, appended, current), l));
                }
                case 'remove': {
                    this.expect('(');
                    if (this.isIdent('at') && this.isSymbol(':', 1)) { this.next(); this.next(); }
                    const e = index === null && field === null ? this.expr() : this.operand('$value', awaited);
                    this.consume(',');
                    this.expect(')');
                    if (!(index !== null || field !== null)) return StmtAST.remove(name, e, l);
                    return Parser.after(awaited, Parser.store(name, index, field, ExprAST.call('$removeAt', [Parser.read(name, index, field, l, fieldLocation), e], l), l));
                }
                default:
                    throw this.error(`unknown mutation .${method}(): ${target} takes = value, += value, -= value, *= value, .toggle(), .append(value) or .remove(at: index)`);
            }
        }
        if (this.isSymbol('=')) {
            this.next();
            if (index === null && field === null && this.isTimerAction && this.hasTimerBody()) {
                return this.timerAction(TimerBinding.assign(name), l);
            }
            return Parser.after(awaited, Parser.store(name, index, field, this.expr(), l));
        }
        let compound = null;
        const kind = this.tok.kind;
        if (kind.$ === 'symbol') {
            switch (kind._0) {
                case '+=': compound = BinaryOp.add; break;
                case '-=': compound = BinaryOp.sub; break;
                case '*=': compound = BinaryOp.mul; break;
                default: compound = null;
            }
        }
        if (compound !== null) {
            this.next();
            const value = [];
            const e = index === null && field === null ? this.expr() : this.operand('$value', value);
            if (!(index !== null || field !== null)) return StmtAST.compound(name, compound, e, l);
            if (index !== null && value.length > 0 && awaited.length === 0) {
                awaited.push(StmtAST.local('$index', index, false, l, null));
                index = ExprAST.ident('$index', l);
            }
            awaited.push(...value);
            return Parser.after(awaited, Parser.store(name, index, field, ExprAST.binary(compound, Parser.read(name, index, field, l, fieldLocation), e), l));
        }
        if (index === null && field === null) throw this.error('expected an assignment');
        throw this.error(`expected =, +=, -=, *=, .toggle(), .append(value) or .remove(at: index) after ${target}`);
    }

    operand(name, awaited) {
        const l = this.loc;
        const before = this.awaits;
        const e = this.expr();
        if (!(this.awaits > before)) return e;
        awaited.push(StmtAST.local(name, e, false, l, null));
        return ExprAST.ident(name, l);
    }

    static after(awaited, change) {
        return awaited.length === 0 ? change : StmtAST.ifElse(ExprAST.literal(Value.bool(true)), [...awaited, change], []);
    }

    static targetText(name, index, field) {
        return name + (index === null ? '' : '[…]') + (field === null ? '' : '.' + field);
    }

    static read(name, index, field, l, fieldLocation) {
        let e = ExprAST.ident(name, l);
        if (index !== null) e = ExprAST.index(e, index);
        if (field !== null) e = ExprAST.field(e, field, fieldLocation);
        return e;
    }

    static store(name, index, field, value, l) {
        if (index === null && field === null) return StmtAST.assign(name, value, l);
        if (field === null) return StmtAST.setIndex(name, index, value, l);
        return StmtAST.setField(name, index, field, value, l);
    }

    expr() {
        const c = this.binary(0);
        if (this.consume('?')) {
            this.conditionalChain += 1;
            try {
                if (!(this.conditionalChain <= Parser.maxConditionalChain)) throw this.error(`more than ${Parser.maxConditionalChain} chained conditionals in one expression`);
                const a = this.expr();
                this.expect(':');
                const b = this.expr();
                return ExprAST.ternary(c, a, b);
            } finally {
                this.conditionalChain -= 1;
            }
        }
        return c;
    }

    static infixOperator(symbol) {
        switch (symbol) {
            case '??': return { operation: BinaryOp.coalesce, precedence: 1 };
            case '||': return { operation: BinaryOp.or, precedence: 2 };
            case '&&': return { operation: BinaryOp.and, precedence: 3 };
            case '==': return { operation: BinaryOp.eq, precedence: 4 };
            case '!=': return { operation: BinaryOp.ne, precedence: 4 };
            case '<': return { operation: BinaryOp.lt, precedence: 5 };
            case '<=': return { operation: BinaryOp.le, precedence: 5 };
            case '>': return { operation: BinaryOp.gt, precedence: 5 };
            case '>=': return { operation: BinaryOp.ge, precedence: 5 };
            case '+': return { operation: BinaryOp.add, precedence: 6 };
            case '-': return { operation: BinaryOp.sub, precedence: 6 };
            case '*': return { operation: BinaryOp.mul, precedence: 7 };
            case '/': return { operation: BinaryOp.div, precedence: 7 };
            case '%': return { operation: BinaryOp.mod, precedence: 7 };
            default: return null;
        }
    }

    binary(minPrec) {
        let lhs = this.unary();
        const operators = { value: 0 };
        let op;
        while ((op = this.consumeInfixOperator(minPrec, operators)) !== null) {
            const rhs = this.binary(op.precedence);
            lhs = ExprAST.binary(op.operation, lhs, rhs);
        }
        return lhs;
    }

    consumeInfixOperator(minPrec, operators) {
        const kind = this.tok.kind;
        if (kind.$ !== 'symbol') return null;
        const op = Parser.infixOperator(kind._0);
        if (op === null || !(op.precedence > minPrec)) return null;
        operators.value += 1;
        if (!(operators.value <= Parser.maxDepth)) throw this.error('too many operators in one expression');
        this.next();
        return op;
    }

    unary() {
        this.enter();
        try {
            if (this.consume('!')) return ExprAST.unary(UnaryOp.not, this.unary());
            if (this.consume('-')) {
                const isMinimumMagnitude = this.tok.integerMagnitude === -Int.min;
                const operand = this.unary();
                if (isMinimumMagnitude && operand.$ === 'literal' && operand._0.k === K.double) return ExprAST.literal(Value.int(Int.min));
                return ExprAST.unary(UnaryOp.neg, operand);
            }
            const l = this.consumeIdentifier('await');
            if (l !== null) return this.awaitExpression(l);
            return this.postfix(this.primary());
        } finally {
            this.depth -= 1;
        }
    }

    awaitExpression(l) {
        this.awaits += 1;
        const target = this.parseAwaitTarget();
        return this.postfix(ExprAST.awaitCall(target.name, target.args, target.timeout, l));
    }

    consume(symbol) {
        if (!this.isSymbol(symbol)) return false;
        this.next();
        return true;
    }

    consumeIdentifier(name) {
        if (!this.isIdent(name)) return null;
        const l = this.loc;
        this.next();
        return l;
    }

    postfix(base) {
        let e = base;
        let count = 0;
        while (true) {
            if (!(count < Parser.maxDepth)) throw this.error('too many member operations in one expression');
            count += 1;
            const f = this.isSymbol('.') ? this.identAtUnclamped(1) : null;
            if (f !== null) {
                if (this.isSymbol('(', 2) && (Builtin.named(f) !== null || EachOp.named(f) !== null)) {
                    this.next();
                    const callLocation = this.loc;
                    this.next();
                    const args = [e];
                    this.expect('(');
                    args.push(...this.callArguments());
                    e = ExprAST.call(f, args, callLocation);
                } else {
                    this.next();
                    const fieldLocation = this.loc;
                    this.next();
                    if (this.isSymbol('(')) {
                        throw new CompileError(`unknown function ${f}: a value takes only functions of the standard library, as in name.upper()`, fieldLocation.line, fieldLocation.column);
                    }
                    if (Parser.environmentFields.has(f) && e.$ === 'ident' && e._0 === 'env') {
                        const identLocation = e._1;
                        const slot = 'env.' + f;
                        if (!this.environmentSlots.some(s => s[0] === slot)) this.environmentSlots.push([slot, identLocation]);
                        e = ExprAST.ident(slot, identLocation);
                    } else {
                        e = ExprAST.field(e, f, fieldLocation);
                    }
                }
            } else if (this.isSymbol('?.')) {
                this.next();
                const fieldLocation = this.loc;
                e = ExprAST.field(e, this.ident(), fieldLocation);
            } else if (this.isSymbol('[')) {
                this.next();
                const i = this.expr();
                this.expect(']');
                e = ExprAST.index(e, i);
            } else {
                return e;
            }
        }
    }

    static colorArguments(args, labels, l) {
        if (!labels.some(x => x !== null)) return args;
        const named = new Map();
        const positional = [];
        const n = Math.min(args.length, labels.length);
        for (let k = 0; k < n; k++) {
            const a = args[k], label = labels[k];
            if (label !== null) {
                if (!COLOR_LABELS.has(label)) throw new CompileError(`color() takes light:, dark:, opacity: and setAlpha:, not ${label}:`, l.line, l.column);
                const key = label === 'alpha' ? 'opacity' : label;
                if (named.has(key)) throw new CompileError(`duplicate color() argument ${key}:`, l.line, l.column);
                named.set(key, a);
            } else {
                positional.push(a);
            }
        }
        const out = positional;
        if (named.has('light')) out.push(named.get('light'));
        if (named.has('dark')) out.push(named.get('dark'));
        if (named.has('opacity')) out.push(named.get('opacity'));
        if (named.has('setAlpha')) {
            if (named.has('opacity')) throw new CompileError('color() takes opacity: or setAlpha:, not both', l.line, l.column);
            out.push(ExprAST.list([named.get('setAlpha')]));
        }
        if (!(out.length <= 3)) throw new CompileError('too many color() arguments', l.line, l.column);
        return out;
    }

    primary() {
        this.enter();
        try {
            const [form, l] = this.primaryForm();
            switch (form.$) {
                case 'number': {
                    const magnitude = this.tok.integerMagnitude;
                    this.next();
                    const exact = magnitude === null ? null : intExactly(magnitude);
                    if (exact !== null) return ExprAST.literal(Value.int(exact));
                    const v = form._0;
                    if (form.isInt && v < 9e15) {
                        const i = intExactly(v);
                        return ExprAST.literal(i !== null ? Value.int(i) : Value.double(v));
                    }
                    return ExprAST.literal(Value.double(v));
                }
                case 'string': return this.stringLiteral(form._0, l);
                case 'qualifiedCall': return this.qualifiedCallExpression(l);
                case 'lambda': return this.singleParameterLambda(form._0, l);
                case 'parenthesizedLambda': return this.parenthesizedLambda(l);
                case 'identifier': return this.identifierExpression(form._0, l);
                case 'binding':
                    this.next();
                    return ExprAST.binding(this.ident(), l);
                case 'enumCase': return this.enumCaseExpression(l);
                case 'parenthesized': {
                    this.next();
                    const e = this.expr();
                    this.expect(')');
                    return e;
                }
                case 'spreadRecord':
                    this.next();
                    return this.parseSpreadRecord('}', l);
                case 'bracket': return this.bracketExpression(l);
                default: throw this.unexpectedExpression();
            }
        } finally {
            this.depth -= 1;
        }
    }

    primaryForm() {
        const l = this.loc;
        const kind = this.tok.kind;
        switch (kind.$) {
            case 'number': return [PrimaryForm.number(kind._0, kind.isInt), l];
            case 'string': return [PrimaryForm.string(kind._0), l];
            case 'ident':
                if (this.isQualifiedCall(0, false) && !this.isMethodCall()) return [PrimaryForm.qualifiedCall, l];
                if (this.isSymbol('=>', 1)) return [PrimaryForm.lambda(kind._0), l];
                return [PrimaryForm.identifier(kind._0), l];
            case 'symbol':
                switch (kind._0) {
                    case '(': return [this.isLambdaHead() ? PrimaryForm.parenthesizedLambda : PrimaryForm.parenthesized, l];
                    case '$': return [PrimaryForm.binding, l];
                    case '.': return [PrimaryForm.enumCase, l];
                    case '{': return [this.isSymbol('...', 1) ? PrimaryForm.spreadRecord : PrimaryForm.invalid, l];
                    case '[': return [PrimaryForm.bracket, l];
                    default: return [PrimaryForm.invalid, l];
                }
            default: return [PrimaryForm.invalid, l];
        }
    }

    unexpectedExpression() {
        return this.error('expected an expression');
    }

    stringLiteral(s, l) {
        const starts = this.tok.interpolations;
        this.next();
        return this.interpolate(s, l, starts);
    }

    qualifiedCallExpression(l) {
        const [name, args] = this.qualifiedCall();
        return ExprAST.call(name, args, l);
    }

    singleParameterLambda(name, l) {
        this.nextName(); this.next();
        return ExprAST.lambda([name], this.expr(), l);
    }

    parenthesizedLambda(l) {
        this.next();
        const params = [];
        while (!this.isSymbol(')')) {
            params.push(this.ident());
            if (this.isSymbol(',')) this.next();
        }
        this.next(); this.next();
        return ExprAST.lambda(params, this.expr(), l);
    }

    identifierExpression(name, l) {
        if (this.recordsViewSpans) this.valueOffsets.push(l.offset);
        this.nextName();
        switch (name) {
            case 'true': return ExprAST.literal(Value.true);
            case 'false': return ExprAST.literal(Value.false);
            case 'nil': case 'null': return ExprAST.literal(Value.null);
            case 'infinity': return ExprAST.literal(Value.string('infinity'));
            default: break;
        }
        if (!this.consume('(')) return ExprAST.ident(name, l);
        const isColor = name === 'color' || name === 'colour';
        return ExprAST.call(name, this.callArguments(isColor ? l : null), l);
    }

    callArguments(location = null) {
        if (this.consume(')')) return [];
        const firstLabel = this.consumeArgumentLabel();
        const args = [this.expr()];
        const labels = location === null ? [] : [firstLabel];
        while (this.moreArguments()) {
            const label = this.consumeArgumentLabel();
            if (location !== null) labels.push(label);
            args.push(this.expr());
        }
        if (location !== null) return Parser.colorArguments(args, labels, location);
        return args;
    }

    consumeArgumentLabel() {
        const kind = this.tok.kind;
        if (!(kind.$ === 'ident' && this.isSymbol(':', 1))) return null;
        this.next(); this.next();
        return kind._0;
    }

    moreArguments() {
        if (this.consume(')')) return false;
        if (!this.consume(',')) throw this.error("expected ',' or ')'");
        return !this.consume(')');
    }

    enumCaseExpression(l) {
        this.next();
        const name = this.ident();
        if (!this.isSymbol('(')) return ExprAST.enumCase(name, l);
        this.next();
        const fields = [['case', ExprAST.literal(Value.string(name))]];
        let position = 0;
        while (!this.isSymbol(')')) {
            let key = `_${position}`;
            const kind = this.tok.kind;
            if (kind.$ === 'ident' && this.isSymbol(':', 1)) { key = kind._0; this.next(); this.next(); } else { position += 1; }
            if (fields.some(x => x[0] === key)) throw this.error(`duplicate argument ${key}`);
            fields.push([key, this.expr()]);
            if (!(fields.length <= 16)) throw this.error('at most 16 arguments');
            if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(')')) throw this.error("expected ',' or ')'");
        }
        this.next();
        return ExprAST.record(fields);
    }

    static recordKey(parser, first) {
        switch (first.$) {
            case 'literal': return first._0.text;
            case 'ident': return first._0;
            default: throw parser.error('record keys must be names or strings');
        }
    }

    bracketExpression(l) {
        this.next();
        if (this.isSymbol(':')) { this.next(); this.expect(']'); return ExprAST.record([]); }
        if (this.isSymbol('...')) return this.parseSpreadRecord(']', l);
        const items = [];
        let fields = [];
        const spreadParts = [];
        while (!this.isSymbol(']')) {
            if (this.isSymbol('...')) {
                if (items.length > 0) throw this.error('record spread cannot mix with list items');
                if (fields.length > 0) { spreadParts.push(ExprAST.record(fields)); fields = []; }
                this.next();
                spreadParts.push(this.expr());
            } else {
                const first = this.expr();
                if (this.isSymbol(':')) {
                    if (items.length > 0) throw this.error('record fields cannot mix with list items');
                    this.next();
                    const key = Parser.recordKey(this, first);
                    fields.push([key, this.expr()]);
                } else {
                    if (spreadParts.length > 0) throw this.error('record spread entries need key: value');
                    if (fields.length > 0) throw this.error('record fields cannot mix with list items');
                    items.push(first);
                }
            }
            if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(']')) throw this.error("expected ',' or ']'");
        }
        this.next();
        if (spreadParts.length > 0) {
            if (fields.length > 0) spreadParts.push(ExprAST.record(fields));
            return ExprAST.call('$mergeRecord', spreadParts, l);
        }
        if (fields.length > 0) return ExprAST.record(fields);
        return ExprAST.list(items);
    }

    parseSpreadRecord(closing, l) {
        const parts = [];
        let fields = [];
        while (!this.isSymbol(closing)) {
            if (this.isSymbol('...')) {
                if (fields.length > 0) { parts.push(ExprAST.record(fields)); fields = []; }
                this.next();
                parts.push(this.expr());
            } else {
                const first = this.expr();
                this.expect(':');
                const key = Parser.recordKey(this, first);
                fields.push([key, this.expr()]);
            }
            if (this.isSymbol(',')) this.next(); else if (!this.isSymbol(closing)) throw this.error(`expected ',' or '${closing}'`);
        }
        this.next();
        if (fields.length > 0) parts.push(ExprAST.record(fields));
        if (!(parts.length > 0 && parts.length <= 16)) throw this.error('record spread needs 1…16 segments');
        return ExprAST.call('$mergeRecord', parts, l);
    }

    isMethodCall() {
        const kind = this.tok.kind;
        if (kind.$ !== 'ident') return false;
        const base = kind._0;
        if (this.imports.has(base) || this.moduleAliases.has(base) || this.enumNames.has(base)) return false;
        if (!(this.p + 2 < this.tokens.length)) return false;
        const fk = this.tokens[this.p + 2].kind;
        if (fk.$ !== 'ident') return false;
        return Builtin.named(fk._0) !== null || EachOp.named(fk._0) !== null;
    }

    isLambdaHead() {
        let k = 1;
        while (this.p + k < this.tokens.length) {
            if (this.isSymbol(')', k)) return this.isSymbol('=>', k + 1);
            if (this.tokens[this.p + k].kind.$ !== 'ident') return false;
            k += 1;
            if (this.isSymbol(',', k)) k += 1; else if (!this.isSymbol(')', k)) return false;
        }
        return false;
    }

    interpolate(s, l, starts = []) {
        if (!(starts.length > 0 || s.includes('\u0001'))) return ExprAST.literal(Value.string(s));
        const parts = [];
        let literal = '';
        let code = '';
        let inCode = false;
        let segment = 0;
        for (let k = 0; k < s.length; k++) {
            const ch = s[k];
            if (ch === '\u0001') {
                if (literal.length > 0) { parts.push(ExprAST.literal(Value.string(literal))); literal = ''; }
                inCode = true;
            } else if (ch === '\u0002') {
                const start = segment < starts.length ? starts[segment] : l;
                segment += 1;
                const lexer = new Lexer(code, start.offset);
                lexer.line = start.line;
                lexer.col = start.column;
                const sub = new Parser(lexer.tokens());
                sub.imports = new Set(this.imports);
                sub.moduleAliases = new Set(this.moduleAliases);
                sub.enumNames = new Set(this.enumNames);
                sub.environmentSlots = this.environmentSlots.slice();
                sub.depth = this.depth;
                parts.push(sub.expr());
                if (sub.tok.kind !== TokenKind.eof) throw new CompileError('bad interpolation', sub.loc.line, sub.loc.column);
                this.environmentSlots = sub.environmentSlots;
                this.awaits += sub.awaits;
                this.warnings.push(...lexer.warnings);
                this.warnings.push(...sub.warnings);
                code = '';
                inCode = false;
            } else if (inCode) {
                code += ch;
            } else {
                literal += ch;
            }
        }
        if (literal.length > 0) parts.push(ExprAST.literal(Value.string(literal)));
        return ExprAST.interpolation(parts);
    }
}
