import { characters, characterCount } from '../core/swift.js';

const ALPHABETIC = /^\p{Alphabetic}/u;
const GC_NUMBER = /^\p{N}/u;
const WHITE_SPACE = /^\p{White_Space}/u;
const NUMERIC_TYPE_EXTRA = new Set([
    0x3405, 0x3483, 0x382A, 0x3B4D, 0x4E00, 0x4E03, 0x4E07, 0x4E09, 0x4E24, 0x4E5D, 0x4E8C, 0x4E94, 0x4E96, 0x4EAC,
    0x4EBF, 0x4EC0, 0x4EDF, 0x4EE8, 0x4F0D, 0x4F70, 0x4FE9, 0x5006, 0x5104, 0x5146, 0x5169, 0x516B, 0x516D, 0x5341,
    0x5343, 0x5344, 0x5345, 0x534C, 0x53C1, 0x53C2, 0x53C3, 0x53C4, 0x56DB, 0x58F1, 0x58F9, 0x5E7A, 0x5EFE, 0x5EFF,
    0x5F0C, 0x5F0D, 0x5F0E, 0x5F10, 0x62D0, 0x62FE, 0x634C, 0x67D2, 0x6D1E, 0x6F06, 0x7396, 0x767E, 0x7695, 0x79ED,
    0x8086, 0x842C, 0x8CAE, 0x8CB3, 0x8D30, 0x920E, 0x94A9, 0x9621, 0x9646, 0x964C, 0x9678, 0x96F6, 0xF96B, 0xF973,
    0xF978, 0xF9B2, 0xF9D1, 0xF9D3, 0xF9FD, 0x12038, 0x12039, 0x12079, 0x12226, 0x1222B, 0x1230B, 0x1230D, 0x12399,
    0x20001, 0x20064, 0x200E2, 0x20121, 0x2092A, 0x20983, 0x2098C, 0x2099C, 0x20AEA, 0x20AFD, 0x20B19, 0x22390,
    0x22998, 0x23B1B, 0x2626D, 0x2F890,
]);

export function isLetterCharacter(c) { return ALPHABETIC.test(c); }
export function isNumberCharacter(c) { return GC_NUMBER.test(c) || NUMERIC_TYPE_EXTRA.has(c.codePointAt(0)); }
export function isWhitespaceCharacter(c) { return WHITE_SPACE.test(c); }
export function asciiValue(c) {
    if (c.length === 1) {
        const x = c.charCodeAt(0);
        return x < 128 ? x : null;
    }
    return c === '\r\n' ? 10 : null;
}
function isSemicolon(c) { return c === ';' || c === '\u037e'; }

let segmenter = null;
export function* graphemes(s) {
    segmenter ??= new Intl.Segmenter(undefined, { granularity: 'grapheme' });
    for (const { segment } of segmenter.segment(s)) yield segment;
}

export class CompileError extends Error {
    constructor(message, line, column, file = null, strict = false, isLocated = false, isViewlessModule = false) {
        super(message);
        this.name = 'CompileError';
        this.message = message;
        this.line = line;
        this.column = column;
        this.file = file;
        this.strict = strict;
        this.isLocated = isLocated;
        this.isViewlessModule = isViewlessModule;
    }

    get description() { return `${this.line}:${this.column}: ${this.message}`; }
    toString() { return this.description; }

    clone() {
        return new CompileError(this.message, this.line, this.column, this.file, this.strict, this.isLocated, this.isViewlessModule);
    }

    excerpt$in$width(source, width = 96) {
        return CompileError.excerpt$_$line$column$width(source, this.line, this.column, width);
    }

    static excerpt$_$line$column$width(source, line, column, width = 96) {
        if (!(line > 0 && column > 0 && width >= 16)) return null;
        let current = 1;
        const text = [];
        for (const character of graphemes(source)) {
            if (character === '\n' || character === '\r\n') {
                if (current === line) break;
                current += 1;
                continue;
            }
            if (current === line) text.push(...(character === '\t' || character === '\r' ? [' '] : Lexer.columnCharacters(character)));
            if (current > line) break;
        }
        if (current !== line) return null;
        const caret = Math.min(column - 1, text.length);
        let start = 0;
        let end = text.length;
        if (text.length > width) {
            start = Math.max(0, caret - Math.trunc(width / 2));
            end = Math.min(text.length, start + width);
            start = Math.max(0, end - width);
        }
        const lead = start > 0 ? '…' : '';
        const tail = end < text.length ? '…' : '';
        const number = String(line);
        const gutter = ' '.repeat(number.length);
        const shown = lead + text.slice(start, end).join('') + tail;
        const pad = ' '.repeat(caret - start + characterCount(lead));
        return `${number} | ${shown}\n${gutter} | ${pad}^`;
    }
}

export class Location {
    constructor(line, column, offset = 0) {
        this.line = line;
        this.column = column;
        this.offset = offset;
    }
    clone() { return new Location(this.line, this.column, this.offset); }
}

export const TokenKind = Object.freeze({
    ident: s => ({ $: 'ident', _0: s }),
    number: (v, isInt) => ({ $: 'number', _0: v, isInt }),
    string: s => ({ $: 'string', _0: s }),
    symbol: s => ({ $: 'symbol', _0: s }),
    eof: Object.freeze({ $: 'eof' }),
    equals: (a, b) => a === b || (a.$ === b.$ && a._0 === b._0 && a.isInt === b.isInt),
});

export class Token {
    constructor(kind, loc, end = 0, contentLine = 0, interpolations = [], integerMagnitude = null) {
        this.kind = kind;
        this.loc = loc;
        this.end = end;
        this.contentLine = contentLine;
        this.interpolations = interpolations;
        this.integerMagnitude = integerMagnitude;
    }
    clone() { return new Token(this.kind, this.loc.clone(), this.end, this.contentLine, this.interpolations.map(l => l.clone()), this.integerMagnitude); }
}

class RestartPoint {
    constructor(offset, line, tokenIndex) {
        this.offset = offset;
        this.line = line;
        this.tokenIndex = tokenIndex;
    }
    clone() { return new RestartPoint(this.offset, this.line, this.tokenIndex); }
}

const ASCII_TABLE = Array.from({ length: 128 }, (_, i) => String.fromCharCode(i));

function asciiString(codes, start, end) {
    let s = '';
    for (let k = start; k < end; k += 4096) s += String.fromCharCode.apply(null, codes.slice(k, Math.min(end, k + 4096)));
    return s;
}

class Characters {
    constructor(source) {
        const n = source.length;
        const codes = [];
        const table = [];
        const special = k => {
            const c = source.charCodeAt(k);
            return c >= 128 || c === 13;
        };
        let k = 0;
        while (k < n) {
            let a = k;
            while (a < n && !special(a)) a++;
            if (a === n) {
                for (let x = k; x < n; x++) codes.push(source.charCodeAt(x));
                break;
            }
            const regionStart = Math.max(k, a - 1);
            for (let x = k; x < regionStart; x++) codes.push(source.charCodeAt(x));
            let b = a;
            while (b < n && special(b)) b++;
            let e = Math.min(n, b + 1);
            while (e < n && special(e)) {
                b = e;
                while (b < n && special(b)) b++;
                e = Math.min(n, b + 1);
            }
            for (const character of graphemes(source.slice(regionStart, e))) {
                const pieces = Characters.delimiterPieces(character);
                if (pieces === null) {
                    Characters.append(codes, table, character);
                } else {
                    for (const piece of pieces) Characters.append(codes, table, piece);
                }
            }
            k = e;
        }
        this.codes = codes;
        this.table = table;
        this.count = codes.length;
    }

    static append(codes, table, character) {
        if (character.length === 1 && character.charCodeAt(0) < 128) {
            codes.push(character.charCodeAt(0));
        } else {
            codes.push(128 + table.length);
            table.push(character);
        }
    }

    static delimiterPieces(character) {
        if (character.length < 2 || (character.charCodeAt(0) !== 34 && character.charCodeAt(0) !== 41)) return null;
        return [character[0], ...characters(character.slice(1))];
    }

    byte(index) {
        const code = this.codes[index];
        return code < 128 ? code : null;
    }

    at(index) {
        const code = this.codes[index];
        return code < 128 ? ASCII_TABLE[code] : this.table[code - 128];
    }
}

function isDigit(byte) { return byte >= 48 && byte <= 57; }

function isIdentifierStartByte(byte) {
    return (byte >= 64 && byte <= 90) || byte === 95 || (byte >= 97 && byte <= 122);
}

function isIdentifierPartByte(byte) {
    return (byte >= 48 && byte <= 57) || (byte >= 64 && byte <= 90) || byte === 95 || (byte >= 97 && byte <= 122);
}

const QUOTED_STRING = -1;
const RAW_STRING = -2;
const LINE_COMMENT = -3;
const BLOCK_COMMENT = -4;

export class Lexer {
    static RestartPoint = RestartPoint;

    static columnCharacters(character) {
        return Characters.delimiterPieces(character) ?? [character];
    }

    constructor(source, offsetBase = 0, line = 1, recordRestartPoints = false, skipsInvalidCharacters = false) {
        this.chars = new Characters(source);
        this.i = 0;
        this.line = line;
        this.col = 1;
        this.u16 = offsetBase;
        this.comments = [];
        this.produced = [];
        this.warnings = [];
        this.spanningStrings = [];
        this.unclosedComment = null;
        this.skipsInvalidCharacters = skipsInvalidCharacters;
        this.restartPoints = recordRestartPoints ? [] : null;
        this.lastRestartOffset = offsetBase > 0 ? offsetBase : null;
    }

    symbol(byte) {
        const chars = this.chars;
        const follows = (expected, offset = 1) => this.i + offset < chars.count && chars.at(this.i + offset) === expected;
        switch (byte) {
            case 123: return '{';
            case 125: return '}';
            case 40: return '(';
            case 41: return ')';
            case 91: return '[';
            case 93: return ']';
            case 44: return ',';
            case 58: return ':';
            case 47: return '/';
            case 37: return '%';
            case 36: return '$';
            case 46: return follows('.') && follows('.', 2) ? '...' : '.';
            case 38: return follows('&') ? '&&' : null;
            case 124: return follows('|') ? '||' : null;
            case 61:
                if (follows('>')) return '=>';
                return follows('=') ? '==' : '=';
            case 33: return follows('=') ? '!=' : '!';
            case 60: return follows('=') ? '<=' : '<';
            case 62: return follows('=') ? '>=' : '>';
            case 43: return follows('=') ? '+=' : '+';
            case 45:
                if (follows('>')) return '->';
                return follows('=') ? '-=' : '-';
            case 42: return follows('=') ? '*=' : '*';
            case 63:
                if (follows('.')) return '?.';
                return follows('?') ? '??' : '?';
            default: return null;
        }
    }

    isPercentEnd(from) {
        const chars = this.chars;
        let j = from;
        while (j < chars.count) {
            const c = chars.at(j);
            if (c === ')' || c === ',' || c === ']' || c === '}' || c === ':' || isSemicolon(c) || c === '\n' || c === '\r\n') {
                return true;
            } else if (isWhitespaceCharacter(c)) {
                j += 1;
            } else if (c === '/' && j + 1 < chars.count) {
                if (chars.at(j + 1) === '/') return true;
                if (chars.at(j + 1) !== '*') return false;
                j += 2;
                while (j + 1 < chars.count && (chars.at(j) !== '*' || chars.at(j + 1) !== '/')) j += 1;
                if (!(j + 1 < chars.count)) return false;
                j += 2;
            } else {
                return false;
            }
        }
        return true;
    }

    advance(allowRestart = false) {
        const chars = this.chars;
        let newline;
        const code = chars.codes[this.i];
        if (code >= 128) {
            const c = chars.table[code - 128];
            this.u16 += c.length;
            newline = c === '\n' || c === '\r\n';
        } else {
            this.u16 += 1;
            newline = code === 10;
        }
        if (newline) {
            this.line += 1;
            this.col = 1;
            if (allowRestart && this.restartPoints !== null && (this.lastRestartOffset === null || this.u16 - this.lastRestartOffset >= 256)) {
                this.restartPoints.push(new RestartPoint(this.u16, this.line, this.produced.length));
                this.lastRestartOffset = this.u16;
            }
        } else {
            this.col += 1;
        }
        this.i += 1;
    }

    isNumber(index) {
        const byte = this.chars.byte(index);
        return byte !== null ? isDigit(byte) : isNumberCharacter(this.chars.at(index));
    }

    static isIdentifierPart(c) {
        if (typeof c === 'number') return isIdentifierPartByte(c);
        const byte = asciiValue(c);
        if (byte === null) return isLetterCharacter(c) || isNumberCharacter(c);
        return isIdentifierPartByte(byte);
    }

    get atRawQuote() {
        const chars = this.chars, i = this.i;
        return i + 2 < chars.count && chars.at(i) === '"' && chars.at(i + 1) === '"' && chars.at(i + 2) === '"';
    }

    scanInterpolation() {
        const chars = this.chars;
        const regions = [1];
        while (this.i < chars.count && regions.length > 0) {
            const last = regions.length - 1;
            const region = regions[last];
            const character = chars.at(this.i);
            const next = this.i + 1 < chars.count ? chars.at(this.i + 1) : null;
            if (region > 0) {
                switch (character) {
                    case '(':
                        regions[last] = region + 1;
                        break;
                    case ')':
                        if (region > 1) {
                            regions[last] = region - 1;
                        } else {
                            regions.pop();
                            if (regions.length === 0) return true;
                        }
                        break;
                    case '"':
                        if (this.atRawQuote) {
                            regions.push(RAW_STRING);
                            this.advance(); this.advance();
                        } else {
                            regions.push(QUOTED_STRING);
                        }
                        break;
                    case '/':
                        if (next === '/') {
                            regions.push(LINE_COMMENT);
                            this.advance();
                        } else if (next === '*') {
                            regions.push(BLOCK_COMMENT);
                            this.advance();
                        }
                        break;
                    default: break;
                }
            } else if (region === QUOTED_STRING) {
                if (character === '\\' && next !== null) {
                    if (next === '(') regions.push(1);
                    this.advance();
                } else if (character === '"') {
                    regions.pop();
                }
            } else if (region === RAW_STRING) {
                if (this.atRawQuote) {
                    regions.pop();
                    this.advance(); this.advance();
                }
            } else if (region === LINE_COMMENT) {
                if (character === '\n' || character === '\r\n') regions.pop();
            } else {
                if (character === '*' && next === '/') {
                    regions.pop();
                    this.advance();
                }
            }
            this.advance();
        }
        return false;
    }

    shortInteger() {
        const codes = this.chars.codes;
        let end = this.i;
        let value = 0;
        while (end < codes.length) {
            const byte = codes[end];
            if (!isDigit(byte)) {
                if (byte >= 128 || byte === 46 || byte === 95 || byte === 37) return null;
                break;
            }
            const next = value * 10 + (byte - 48);
            if (!Number.isSafeInteger(next)) return null;
            value = next;
            end += 1;
        }
        if (!(end > this.i)) return null;
        this.col += end - this.i;
        this.u16 += end - this.i;
        this.i = end;
        return value;
    }

    identifier() {
        const chars = this.chars, codes = chars.codes;
        const start = this.i;
        let s = '';
        while (this.i < codes.length && isIdentifierPartByte(codes[this.i])) this.i += 1;
        if (this.i > start) s = asciiString(codes, start, this.i);
        if (this.i === start || (this.i < codes.length && codes[this.i] >= 128)) {
            while (this.i < chars.count && Lexer.isIdentifierPart(chars.at(this.i))) {
                s += chars.at(this.i);
                this.i += 1;
            }
            this.u16 += s.length;
        } else {
            this.u16 += this.i - start;
        }
        this.col += this.i - start;
        return s;
    }

    plainText() {
        const codes = this.chars.codes;
        const start = this.i;
        while (this.i < codes.length) {
            const byte = codes[this.i];
            if (byte >= 128 || byte === 34 || byte === 92 || byte === 10) break;
            this.i += 1;
        }
        if (this.i > start) {
            this.u16 += this.i - start;
            this.col += this.i - start;
            return asciiString(codes, start, this.i);
        }
        return '';
    }

    tokens() {
        const chars = this.chars;
        this.produced = [];
        const produced = this.produced;
        while (true) {
            const byte = this.skipTrivia();
            const loc = new Location(this.line, this.col, this.u16);
            if (!(this.i < chars.count)) {
                produced.push(new Token(TokenKind.eof, loc, this.u16));
                return produced;
            }
            if (byte !== null ? isIdentifierStartByte(byte) : isLetterCharacter(chars.at(this.i))) {
                const s = this.identifier();
                produced.push(new Token(TokenKind.ident(s), loc, this.u16));
            } else if (byte !== null ? isDigit(byte) : isNumberCharacter(chars.at(this.i))) {
                const value = this.shortInteger();
                if (value !== null) {
                    produced.push(new Token(TokenKind.number(value, true), loc, this.u16, 0, [], value));
                    continue;
                }
                let s = '';
                let isInt = true;
                while (this.i < chars.count) {
                    const c = chars.at(this.i);
                    if (!(this.isNumber(this.i) || c === '_' || (c === '.' && isInt && this.i + 1 < chars.count && this.isNumber(this.i + 1)))) break;
                    if (c === '.') isInt = false;
                    if (c !== '_') s += c;
                    this.advance();
                }
                const v = swiftDouble(s);
                if (v === null) {
                    if (this.skipsInvalidCharacters) continue;
                    throw new CompileError(`bad number ${s}`, loc.line, loc.column);
                }
                if (this.i < chars.count && chars.at(this.i) === '%' && this.isPercentEnd(this.i + 1)) {
                    this.advance();
                    produced.push(new Token(TokenKind.string(s + '%'), loc, this.u16));
                    continue;
                }
                produced.push(new Token(TokenKind.number(v, isInt), loc, this.u16, 0, [], isInt ? unsignedMagnitude(s) : null));
            } else if (byte === 34 && this.atRawQuote) {
                this.advance(); this.advance(); this.advance();
                if (this.i < chars.count && (chars.at(this.i) === '\n' || chars.at(this.i) === '\r\n')) this.advance();
                const contentLine = this.line;
                let s = '';
                while (true) {
                    if (!(this.i < chars.count)) throw new CompileError('unterminated """ string', loc.line, loc.column);
                    if (this.atRawQuote) {
                        this.advance(); this.advance(); this.advance();
                        break;
                    }
                    const c = chars.at(this.i);
                    s += c === '\u0001' || c === '\u0002' ? ' ' : c;
                    this.advance();
                }
                produced.push(new Token(TokenKind.string(s), loc, this.u16, contentLine));
            } else if (byte === 34) {
                this.advance();
                let s = '';
                const interpolations = [];
                while (true) {
                    s += this.plainText();
                    if (!(this.i < chars.count)) throw new CompileError('unterminated string', loc.line, loc.column);
                    const ch = chars.at(this.i);
                    if (ch === '"') { this.advance(); break; }
                    if (ch === '\\' && this.i + 1 < chars.count) {
                        const n = chars.at(this.i + 1);
                        const escapeLine = this.line, escapeColumn = this.col;
                        this.advance(); this.advance();
                        switch (n) {
                            case 'n': s += '\n'; break;
                            case 't': s += '\t'; break;
                            case '(': {
                                interpolations.push(new Location(this.line, this.col, this.u16));
                                const start = this.i;
                                if (!this.scanInterpolation()) throw new CompileError('unterminated string', loc.line, loc.column);
                                s += '\u0001';
                                for (let index = start; index < this.i; index++) s += chars.at(index);
                                s += '\u0002';
                                this.advance();
                                break;
                            }
                            default:
                                if (/^[A-Za-z0-9]$/.test(n)) {
                                    const code = n.codePointAt(0) ?? 0;
                                    this.warnings.push(new CompileError(`\\${n} is not a string escape: the backslash is dropped and the text keeps "${n}". For a regular expression write \\\\${n}; for a character by its code use fromCodepoints([${code}])`, escapeLine, escapeColumn));
                                }
                                s += n;
                        }
                        continue;
                    }
                    s += ch;
                    this.advance();
                    if ((ch === '\n' || ch === '\r\n') && this.spanningStrings.at(-1)?.offset !== loc.offset) this.spanningStrings.push(loc);
                }
                produced.push(new Token(TokenKind.string(s), loc, this.u16, 0, interpolations));
            } else {
                const match = byte === null ? null : this.symbol(byte);
                if (match === null) {
                    if (this.skipsInvalidCharacters) {
                        this.advance();
                        continue;
                    }
                    throw new CompileError(`unexpected character '${chars.at(this.i)}'`, loc.line, loc.column);
                }
                const length = match.length;
                this.i += length;
                this.col += length;
                this.u16 += length;
                produced.push(new Token(TokenKind.symbol(match), loc, this.u16));
            }
        }
    }

    skipTrivia() {
        const chars = this.chars;
        while (this.i < chars.count) {
            const byte = chars.byte(this.i);
            if (byte !== null) {
                if (byte === 32) {
                    const start = this.i;
                    const codes = chars.codes;
                    do { this.i += 1; } while (this.i < codes.length && codes[this.i] === 32);
                    this.col += this.i - start;
                    this.u16 += this.i - start;
                    continue;
                }
                if ((byte >= 9 && byte <= 13) || byte === 59) {
                    this.advance(true);
                    continue;
                }
                if (byte !== 47) return byte;
            } else {
                const character = chars.at(this.i);
                if (!(isWhitespaceCharacter(character) || isSemicolon(character))) return null;
                this.advance(true);
                continue;
            }
            if (!(this.i + 1 < chars.count)) return 47;
            if (chars.at(this.i + 1) === '/') {
                const start = this.u16;
                while (this.i < chars.count && chars.at(this.i) !== '\n' && chars.at(this.i) !== '\r\n') this.advance();
                this.comments.push([start, this.u16]);
                continue;
            }
            if (chars.at(this.i + 1) === '*') {
                const start = this.u16;
                const opening = new Location(this.line, this.col, this.u16);
                this.advance(); this.advance();
                while (this.i + 1 < chars.count && !(chars.at(this.i) === '*' && chars.at(this.i + 1) === '/')) this.advance();
                if (this.i + 1 < chars.count) {
                    this.advance(); this.advance();
                } else {
                    if (this.i < chars.count) this.advance();
                    this.restartPoints = null;
                    this.unclosedComment = opening;
                }
                this.comments.push([start, this.u16]);
                continue;
            }
            return 47;
        }
        return null;
    }
}

function swiftDouble(s) {
    if (!/^(\d+(\.\d*)?|\.\d+)$/.test(s)) return null;
    return Number(s);
}

function unsignedMagnitude(s) {
    if (!/^[0-9]+$/.test(s)) return null;
    const digits = s.replace(/^0+(?=.)/, '');
    if (digits.length > 20 || (digits.length === 20 && digits > '18446744073709551615')) return null;
    return Number(digits);
}

export const ExprAST = Object.freeze({
    literal: v => ({ $: 'literal', _0: v }),
    ident: (name, loc) => ({ $: 'ident', _0: name, _1: loc }),
    binding: (name, loc) => ({ $: 'binding', _0: name, _1: loc }),
    enumCase: (name, loc) => ({ $: 'enumCase', _0: name, _1: loc }),
    interpolation: parts => ({ $: 'interpolation', _0: parts }),
    list: items => ({ $: 'list', _0: items }),
    record: fields => ({ $: 'record', _0: fields }),
    unary: (op, e) => ({ $: 'unary', _0: op, _1: e }),
    binary: (op, a, b) => ({ $: 'binary', _0: op, _1: a, _2: b }),
    ternary: (c, a, b) => ({ $: 'ternary', _0: c, _1: a, _2: b }),
    field: (e, name, loc = null) => ({ $: 'field', _0: e, _1: name, _2: loc }),
    index: (e, i) => ({ $: 'index', _0: e, _1: i }),
    call: (name, args, loc) => ({ $: 'call', _0: name, _1: args, _2: loc }),
    lambda: (params, body, loc) => ({ $: 'lambda', _0: params, _1: body, _2: loc }),
    awaitCall: (name, args, timeout, loc) => ({ $: 'awaitCall', name, args, timeout, loc }),
});

export const StmtAST = Object.freeze({
    assign: (name, e, loc) => ({ $: 'assign', _0: name, _1: e, _2: loc }),
    compound: (name, op, e, loc) => ({ $: 'compound', _0: name, _1: op, _2: e, _3: loc }),
    toggle: (name, loc) => ({ $: 'toggle', _0: name, _1: loc }),
    append: (name, e, loc) => ({ $: 'append', _0: name, _1: e, _2: loc }),
    remove: (name, e, loc) => ({ $: 'remove', _0: name, _1: e, _2: loc }),
    setField: (name, index, field, e, loc) => ({ $: 'setField', _0: name, _1: index, _2: field, _3: e, _4: loc }),
    setIndex: (name, index, e, loc) => ({ $: 'setIndex', _0: name, _1: index, _2: e, _3: loc }),
    emit: (name, args) => ({ $: 'emit', _0: name, _1: args }),
    animate: (duration, body) => ({ $: 'animate', _0: duration, _1: body }),
    timer: (kind, key, delay, binding, body, loc) => ({ $: 'timer', _0: kind, _1: key, _2: delay, _3: binding, _4: body, _5: loc }),
    cancelTimer: (name, loc) => ({ $: 'cancelTimer', _0: name, _1: loc }),
    ifElse: (c, t, o) => ({ $: 'ifElse', _0: c, _1: t, _2: o }),
    host: (name, args, loc) => ({ $: 'host', _0: name, _1: args, _2: loc }),
    local: (name, e, mutable, loc, type = null) => ({ $: 'local', _0: name, _1: e, mutable, _3: loc, _4: type }),
    awaitStmt: (name, args, timeout, loc) => ({ $: 'awaitStmt', name, args, timeout, loc }),
    forEach: (item, index, items, body, loc) => ({ $: 'forEach', item, index, items, body, loc }),
    tryCatch: (body, error, catchBody, loc) => ({ $: 'tryCatch', body, error, catchBody, loc }),
    callAction: (name, args, loc) => ({ $: 'callAction', name, args, loc }),
    returnStmt: (e, loc) => ({ $: 'returnStmt', _0: e, _1: loc }),
});

export const ArgValue = Object.freeze({
    expr: e => ({ $: 'expr', _0: e }),
    action: stmts => ({ $: 'action', _0: stmts }),
});

export class Arg {
    constructor(label, value, loc = null) {
        this.label = label;
        this.value = value;
        this.loc = loc;
    }
    clone() { return new Arg(this.label, this.value, this.loc); }

    get isUnlabelledValue() {
        if (!(this.label === null && this.value.$ === 'expr')) return false;
        if (this.value._0.$ === 'binding') return false;
        return true;
    }
}

export class Modifier {
    constructor(name, args, loc, views = null) {
        this.name = name;
        this.args = args;
        this.loc = loc;
        this.views = views;
    }
    clone() { return new Modifier(this.name, this.args.slice(), this.loc, this.views === null ? null : this.views.slice()); }
}

export const ViewAST = Object.freeze({
    call: (name, args, children, trailingAction, modifiers, loc) => ({ $: 'call', name, args, children, trailingAction, modifiers, loc }),
    conditional: (c, then, otherwise) => ({ $: 'conditional', _0: c, _1: then, _2: otherwise }),
    forEach: (item, index, items, key, body, modifiers, loc) => ({ $: 'forEach', item, index, items, key, body, modifiers, loc }),
    inlineFor: (item, index, items, body, loc) => ({ $: 'inlineFor', item, index, items, body, loc }),
    local: (name, e, loc, type = null) => ({ $: 'local', _0: name, _1: e, _2: loc, _3: type }),
    content: Object.freeze({ $: 'content' }),
    slot: (name, args, body, loc) => ({ $: 'slot', _0: name, _1: args, _2: body, _3: loc }),
});

export class ComponentAST {
    constructor(name, params, body, paramTypes = new Map(), loc = null) {
        this.name = name;
        this.params = params;
        this.body = body;
        this.paramTypes = paramTypes;
        this.loc = loc;
    }
    clone() { return new ComponentAST(this.name, this.params.map(p => p.slice()), this.body.slice(), new Map(this.paramTypes), this.loc); }
}

export class ActionFuncAST {
    constructor(name, params, body, isAsync, loc) {
        this.name = name;
        this.params = params;
        this.body = body;
        this.isAsync = isAsync;
        this.loc = loc;
    }
    clone() { return new ActionFuncAST(this.name, this.params.slice(), this.body.slice(), this.isAsync, this.loc); }
}

export class PureBinding {
    constructor(name, type, value, loc) {
        this.name = name;
        this.type = type;
        this.value = value;
        this.loc = loc;
    }
    clone() { return new PureBinding(this.name, this.type, this.value, this.loc); }
}

export function PureFunction(name, params, body, loc) { return { name, params, body, loc }; }

export class FileAST {
    constructor() {
        this.spans = new Map();
        this.imports = new Set();
        this.moduleImports = [];
        this.constantNames = new Set();
        this.types = new Map();
        this.stateTypes = new Map();
        this.functionTypes = new Map();
        this.funcBindings = new Map();
        this.handlers = [];
        this.sources = [];
        this.meta = [];
        this.requirements = [];
        this.shaders = [];
        this.title = '';
        this.state = [];
        this.components = new Map();
        this.functions = [];
        this.actionFunctions = new Map();
        this.actionReadings = new Map();
        this.voxels = [];
        this.gameAssets = [];
        this.roots = [];
    }

    clone() {
        const copy = (x) => (x !== null && typeof x === 'object' && typeof x.clone === 'function' ? x.clone() : x);
        const f = new FileAST();
        f.spans = new Map(this.spans);
        f.imports = new Set(this.imports);
        f.moduleImports = this.moduleImports.slice();
        f.constantNames = new Set(this.constantNames);
        f.types = new Map([...this.types].map(([k, v]) => [k, copy(v)]));
        f.stateTypes = new Map(this.stateTypes);
        f.functionTypes = new Map([...this.functionTypes].map(([k, v]) => [k, copy(v)]));
        f.funcBindings = new Map([...this.funcBindings].map(([k, v]) => [k, v.map(b => b.clone())]));
        f.handlers = this.handlers.map(h => ({ ...h, params: h.params.slice(), body: h.body.slice() }));
        f.sources = this.sources.map(s => ({ ...s, args: s.args.slice() }));
        f.meta = this.meta.map(m => ({ ...m }));
        f.requirements = this.requirements.map(r => ({ ...r }));
        f.shaders = this.shaders.map(s => ({ ...s }));
        f.title = this.title;
        f.state = this.state.map(s => s.slice());
        f.components = new Map([...this.components].map(([k, v]) => [k, v.clone()]));
        f.functions = this.functions.map(fn => ({ ...fn, params: fn.params.slice() }));
        f.actionFunctions = new Map([...this.actionFunctions].map(([k, v]) => [k, v.clone()]));
        f.actionReadings = new Map([...this.actionReadings].map(([k, v]) => [k, v.clone()]));
        f.voxels = this.voxels.map(v => ({ ...v, args: v.args.slice() }));
        f.gameAssets = this.gameAssets.map(g => ({ ...g, args: g.args.slice() }));
        f.roots = this.roots.slice();
        return f;
    }
}
