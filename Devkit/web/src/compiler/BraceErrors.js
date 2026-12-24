import { CompileError } from './Syntax.js';
import { Parser } from './Parser.js';

function OpenBrace(loc, indent) { return { loc, indent }; }

function isSymbolKind(kind, s) { return kind.$ === 'symbol' && kind._0 === s; }

function readBraces() {
    const open = [];
    let unclosed = null;
    let surplus = null;
    let line = 0;
    let indent = 0;
    for (let index = 0; index <= this.p; index++) {
        const token = this.tokens[index];
        const startsLine = token.loc.line !== line;
        if (startsLine) { line = token.loc.line; indent = token.loc.column; }
        if (isSymbolKind(token.kind, '{')) {
            open.push(OpenBrace(token.loc, indent));
        } else if (isSymbolKind(token.kind, '}')) {
            const brace = open.pop();
            if (brace !== undefined && startsLine) {
                if (indent < brace.indent && unclosed === null) unclosed = brace.loc;
                if (indent > brace.indent && surplus === null) surplus = token.loc;
            }
        }
    }
    return { open, unclosed, surplus, indent };
}

const DECLARATION_FOLLOWS = new Map([
    ['state', ['=', ':']], ['meta', ['=', ':']],
    ['func', ['(', '<']],
    ['component', ['(', '{']], ['on', ['(', '{']],
    ['type', ['{']], ['enum', ['{']],
]);

export function install() {
    Object.defineProperty(Parser.prototype, 'declarationKeyword', {
        configurable: true,
        get() {
            if (!(this.p + 1 < this.tokens.length) || this.tokens[this.p + 1].kind.$ !== 'ident' || this.tok.kind.$ !== 'ident') return null;
            const keyword = this.tok.kind._0;
            const follows = DECLARATION_FOLLOWS.get(keyword);
            if (follows === undefined) return null;
            return follows.some(s => this.isSymbol(s, 2)) ? keyword : null;
        },
    });
    Object.assign(Parser.prototype, {
        readBraces,

        unclosedBrace() {
            const braces = this.readBraces();
            const brace = braces.unclosed ?? braces.open.at(-1)?.loc ?? this.loc;
            this.foundUnclosedBrace = true;
            return new CompileError("expected '}': this { is never closed", brace.line, brace.column);
        },

        surplusBrace() {
            const brace = this.readBraces().surplus ?? this.loc;
            return new CompileError("unexpected '}': every { is already closed", brace.line, brace.column);
        },

        checkBlockContinues() {
            if (this.tok.kind.$ === 'eof') throw this.unclosedBrace();
            const keyword = this.declarationKeyword;
            if (keyword === null) return;
            const braces = this.readBraces();
            const block = braces.open.at(-1);
            if (!(braces.indent === this.loc.column && block !== undefined && braces.indent <= block.indent)) {
                throw this.error(`${keyword} belongs at the top level of the document, outside views, components and actions`);
            }
            throw this.unclosedBrace();
        },
    });
}
