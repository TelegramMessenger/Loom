import { NSRange } from '../core/Markdown.js';
import { Builtin, EachOp } from '../core/Expr.js';
import { PropKey } from '../core/Document.js';
import { LoomTrust } from '../core/Library.js';
import { utf8, fromUTF8, compareStrings } from '../core/swift.js';
import { CompileError, Lexer, graphemes } from './Syntax.js';
import { LoomCompiler } from './Codegen.js';

class LoomTokenKind {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return LoomTokenKind.allCases[n] ?? null; }
}
LoomTokenKind.allCases = Object.freeze(['keyword', 'view', 'identifier', 'number', 'string', 'symbol', 'comment', 'enumCase', 'binding', 'interpolation']
    .map((name, i) => (LoomTokenKind[name] = new LoomTokenKind(name, i))));

export class LoomToken {
    static Kind = LoomTokenKind;

    constructor(kind, range) {
        this.kind = kind;
        this.range = range;
    }
    clone() { return new LoomToken(this.kind, this.range.clone()); }
    equals(o) { return o instanceof LoomToken && o.kind === this.kind && this.range.equals(o.range); }
}

export class LoomDiagnostic {
    constructor(message, line, column, range) {
        this.message = message;
        this.line = line;
        this.column = column;
        this.range = range;
    }
    clone() { return new LoomDiagnostic(this.message, this.line, this.column, this.range.clone()); }
    equals(o) {
        return o instanceof LoomDiagnostic && o.message === this.message && o.line === this.line && o.column === this.column && this.range.equals(o.range);
    }
}

export class LoomComponentInfo {
    constructor(name, parameters) {
        this.name = name;
        this.parameters = parameters;
    }
    clone() { return new LoomComponentInfo(this.name, this.parameters.slice()); }
    equals(o) {
        return o instanceof LoomComponentInfo && o.name === this.name && o.parameters.length === this.parameters.length
            && o.parameters.every((p, i) => p === this.parameters[i]);
    }
}

const UPPERCASE = /^\p{Uppercase}$/u;
function isUppercaseCharacter(c) {
    if ([...c].length === 1) return UPPERCASE.test(c);
    return c.toUpperCase() === c && c.toLowerCase() !== c;
}

const WHITESPACES_AND_NEWLINES = /^[\p{Z}\t\n\v\f\r\u0085]$/u;
const UNICODE_WORD = /^[\p{Alphabetic}\p{Mn}\p{Mc}\p{Me}\p{Nd}\p{Pc}\u200c\u200d]$/u;
const TRIM_WHITESPACES = /^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu;

const componentKeyword = Array.from(utf8('component'));
const stateKeyword = Array.from(utf8('state'));
const letKeyword = Array.from(utf8('let'));
const varKeyword = Array.from(utf8('var'));

function scalarAt(bytes, i) {
    const b = bytes[i];
    if (b < 0x80) return [b, 1];
    if (b < 0xc0) return null;
    if (b < 0xe0) return [((b & 0x1f) << 6) | (bytes[i + 1] & 0x3f), 2];
    if (b < 0xf0) return [((b & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f), 3];
    return [((b & 0x07) << 18) | ((bytes[i + 1] & 0x3f) << 12) | ((bytes[i + 2] & 0x3f) << 6) | (bytes[i + 3] & 0x3f), 4];
}

let keywords = null;
let modifiers = null;
let builtins = null;
let lambdaFunctions = null;

export class LoomSyntax {
    static get keywords() {
        keywords ??= new Set(['import', 'state', 'let', 'var', 'func', 'return', 'component', 'shader', 'if', 'else', 'for', 'in', 'key', 'id', 'title', 'content', 'true', 'false', 'nil', 'emit', 'withAnimation', 'animate', 'voxels', 'pixels', 'tilemap', 'spritesheet', 'type', 'enum', 'slot', 'from', 'after', 'every', 'debounce', 'throttle', 'async', 'await', 'try', 'catch', 'exclusive', 'meta', 'requires']);
        return keywords;
    }

    static lexed(source) {
        const lexer = new Lexer(source, 0, 1, false, true);
        let raw = [];
        const recoveredComments = [];
        try {
            raw = lexer.tokens();
        } catch {
            raw = lexer.produced;
            const lastEnd = raw.length > 0 ? raw[raw.length - 1].end : 0;
            const lastComment = lexer.comments.length > 0 ? lexer.comments[lexer.comments.length - 1][1] : 0;
            const offset = Math.max(lastEnd, lastComment);
            const head = source.slice(0, offset);
            let line = 1;
            for (let k = 0; k < head.length; k++) if (head.charCodeAt(k) === 10) line += 1;
            raw = raw.concat(LoomSyntax.lexerPartial(source.slice(offset), offset, line, c => { recoveredComments.push(...c); }));
        }
        return { tokens: raw, comments: lexer.comments.concat(recoveredComments) };
    }

    static tokens(source) {
        const { tokens: raw, comments } = LoomSyntax.lexed(source);
        const out = [];
        let previousDot = false;
        let previousDollar = false;
        const Kind = LoomTokenKind;
        for (const t of raw) {
            const range = new NSRange(t.loc.offset, Math.max(0, t.end - t.loc.offset));
            switch (t.kind.$) {
                case 'eof':
                    continue;
                case 'ident': {
                    const name = t.kind._0;
                    let kind;
                    if (previousDollar) kind = Kind.binding;
                    else if (previousDot) kind = Kind.enumCase;
                    else if (LoomSyntax.keywords.has(name)) kind = Kind.keyword;
                    else if (name.length > 0 && isUppercaseCharacter(graphemes(name).next().value)) kind = Kind.view;
                    else kind = Kind.identifier;
                    out.push(new LoomToken(kind, range));
                    break;
                }
                case 'number':
                    out.push(new LoomToken(Kind.number, range));
                    break;
                case 'string':
                    out.push(new LoomToken(t.kind._0.includes('\u0001') ? Kind.interpolation : Kind.string, range));
                    break;
                case 'symbol':
                    out.push(new LoomToken(Kind.symbol, range));
                    break;
            }
            if (t.kind.$ === 'symbol') {
                previousDot = t.kind._0 === '.';
                previousDollar = t.kind._0 === '$';
            } else {
                previousDot = false;
                previousDollar = false;
            }
        }
        for (const [a, b] of comments) out.push(new LoomToken(Kind.comment, new NSRange(a, b - a)));
        return out.sort((x, y) => x.range.location - y.range.location);
    }

    static lexerPartial(source, offset = 0, line = 1, comments = null) {
        const result = [];
        let lineStart = 0;
        let consumed = offset;
        while (lineStart < source.length) {
            const newline = source.indexOf('\n', lineStart);
            let lineEnd, nextStart;
            if (newline < 0) {
                lineEnd = source.length;
                nextStart = source.length;
            } else {
                lineEnd = newline > lineStart && source.charCodeAt(newline - 1) === 13 ? newline - 1 : newline;
                nextStart = newline + 1;
            }
            const lexer = new Lexer(source.slice(lineStart, lineEnd), consumed, line);
            let tokens;
            try {
                tokens = lexer.tokens();
            } catch {
                tokens = lexer.produced;
            }
            const count = tokens.length > 0 && tokens[tokens.length - 1].kind.$ === 'eof' ? tokens.length - 1 : tokens.length;
            for (let k = 0; k < count; k++) result.push(tokens[k]);
            if (comments !== null) comments(lexer.comments);
            consumed += nextStart - lineStart;
            lineStart = nextStart;
            line += 1;
        }
        return result;
    }

    static diagnose(source, prelude, libraries = null, trust = LoomTrust.app) {
        try {
            LoomCompiler.compile$_$prelude$libraries$trust$resources$modules$sourceID$theme$warnings(source, prelude, libraries, trust);
            return null;
        } catch (e) {
            if (e instanceof CompileError) {
                return new LoomDiagnostic(e.message, e.line, e.column, LoomSyntax.range(source, e.line, e.column));
            }
            return new LoomDiagnostic(String(e?.description ?? e), 0, 0, new NSRange(0, 0));
        }
    }

    static range(source, line, column) {
        if (!(line > 0)) return new NSRange(0, 0);
        let lineStart = 0;
        for (let k = 1; k < line; k++) {
            const newline = source.indexOf('\n', lineStart);
            if (newline < 0) return new NSRange(source.length, 1);
            lineStart = newline + 1;
        }
        return LoomSyntax.diagnosticRange(source, lineStart, column);
    }

    static diagnosticRanges(source, locations) {
        if (locations.length <= 1) return locations.map(l => LoomSyntax.range(source, l.line, l.column));
        const textLength = source.length;
        const lineStarts = [0];
        let reachedEnd = false;
        return locations.map(location => {
            if (!(location.line > 0)) return new NSRange(0, 0);
            while (lineStarts.length < location.line && !reachedEnd) {
                const newline = source.indexOf('\n', lineStarts[lineStarts.length - 1]);
                if (newline < 0) {
                    reachedEnd = true;
                    break;
                }
                lineStarts.push(newline + 1);
            }
            if (!(location.line <= lineStarts.length)) return new NSRange(textLength, 1);
            return LoomSyntax.diagnosticRange(source, lineStarts[location.line - 1], location.column);
        });
    }

    static diagnosticRange(source, startOffset, column) {
        let offset = startOffset;
        let currentColumn = 1;
        const it = graphemes(source.slice(startOffset));
        let step = it.next();
        while (!step.done) {
            const character = step.value;
            if (currentColumn >= column || character === '\n' || character === '\r\n') break;
            offset += character.length;
            currentColumn += Lexer.columnCharacters(character).length;
            step = it.next();
        }
        if (step.done || step.value === '\n' || step.value === '\r\n') return new NSRange(offset, 1);
        const character = step.value;
        let length;
        if (Lexer.isIdentifierPart(character)) {
            length = 0;
            while (!step.done && Lexer.isIdentifierPart(step.value)) {
                length += step.value.length;
                step = it.next();
            }
        } else {
            length = character.length;
        }
        return new NSRange(offset, length);
    }

    static components(source) {
        const bytes = utf8(source);
        const end = bytes.length;
        const result = [];
        let i = 0;
        let hidden = null;
        while (i < end) {
            if (bytes[i] !== 0x63) {
                i += 1;
                continue;
            }
            const afterKeyword = LoomSyntax.matchASCII(bytes, i, componentKeyword);
            if (afterKeyword === null) {
                i += 1;
                continue;
            }
            const offset = fromUTF8(bytes.subarray(0, i)).length;
            hidden ??= LoomSyntax.commentAndStringRanges(source);
            if (hidden.some(([lower, upper]) => offset >= lower && offset < upper)) {
                i = afterKeyword;
                continue;
            }
            const nameStart = LoomSyntax.skipWhitespace(bytes, afterKeyword);
            if (!(nameStart > afterKeyword && nameStart < end && LoomSyntax.isASCIIWordStart(bytes[nameStart]))) {
                i = afterKeyword;
                continue;
            }
            const nameEnd = LoomSyntax.skipWordChars(bytes, nameStart + 1);
            const name = fromUTF8(bytes.subarray(nameStart, nameEnd));
            const afterNameSpaces = LoomSyntax.skipWhitespace(bytes, nameEnd);
            if (afterNameSpaces < end && bytes[afterNameSpaces] === 0x28) {
                const paramStart = afterNameSpaces + 1;
                let close = paramStart;
                while (close < end && bytes[close] !== 0x29) close += 1;
                if (close < end) {
                    const params = LoomSyntax.parseComponentParameters(bytes, paramStart, close);
                    result.push(new LoomComponentInfo(name, params));
                    i = close + 1;
                    continue;
                }
            }
            result.push(new LoomComponentInfo(name, []));
            i = afterNameSpaces;
        }
        return result;
    }

    static commentAndStringRanges(source) {
        const { tokens, comments } = LoomSyntax.lexed(source);
        const strings = tokens.filter(t => t.kind.$ === 'string').map(t => [t.loc.offset, t.end]);
        return strings.concat(comments.map(([a, b]) => [a, b]));
    }

    static stateSlots(source) {
        const bytes = utf8(source);
        const end = bytes.length;
        const slots = [];
        let i = 0;
        while (i < end) {
            const kwStart = LoomSyntax.skipWhitespace(bytes, i);
            if (!(kwStart < end)) break;
            let afterKeyword;
            switch (bytes[kwStart]) {
                case 0x73: afterKeyword = LoomSyntax.matchASCII(bytes, kwStart, stateKeyword); break;
                case 0x6c: afterKeyword = LoomSyntax.matchASCII(bytes, kwStart, letKeyword); break;
                case 0x76: afterKeyword = LoomSyntax.matchASCII(bytes, kwStart, varKeyword); break;
                default: afterKeyword = null;
            }
            if (afterKeyword !== null) {
                const nameStart = LoomSyntax.skipWhitespace(bytes, afterKeyword);
                if (nameStart > afterKeyword && nameStart < end && LoomSyntax.isASCIIWordStart(bytes[nameStart])) {
                    const nameEnd = LoomSyntax.skipWordChars(bytes, nameStart + 1);
                    slots.push(fromUTF8(bytes.subarray(nameStart, nameEnd)));
                    i = LoomSyntax.advanceToNextLineStart(bytes, nameEnd);
                    continue;
                }
            }
            i = LoomSyntax.advanceToNextLineStart(bytes, kwStart);
        }
        return slots;
    }

    static matchASCII(bytes, index, literal) {
        let i = index;
        for (const byte of literal) {
            if (!(i < bytes.length && bytes[i] === byte)) return null;
            i += 1;
        }
        return i;
    }

    static isASCIIWordStart(byte) {
        return (byte >= 0x41 && byte <= 0x5a) || (byte >= 0x61 && byte <= 0x7a) || byte === 0x5f;
    }

    static isASCIIWordChar(byte) {
        return LoomSyntax.isASCIIWordStart(byte) || (byte >= 0x30 && byte <= 0x39);
    }

    static isUnicodeWordScalar(scalar) {
        return UNICODE_WORD.test(String.fromCodePoint(scalar));
    }

    static skipWhitespace(bytes, index) {
        const end = bytes.length;
        let i = index;
        while (i < end) {
            const b = bytes[i];
            if (b < 0x80) {
                if (b === 0x20 || (b >= 0x09 && b <= 0x0d)) i += 1;
                else break;
            } else {
                const scalar = scalarAt(bytes, i);
                if (scalar === null) break;
                if (WHITESPACES_AND_NEWLINES.test(String.fromCodePoint(scalar[0]))) i += scalar[1];
                else break;
            }
        }
        return i;
    }

    static skipWordChars(bytes, index) {
        const end = bytes.length;
        let i = index;
        while (i < end) {
            const b = bytes[i];
            if (b < 0x80) {
                if (LoomSyntax.isASCIIWordChar(b)) i += 1;
                else break;
            } else {
                const scalar = scalarAt(bytes, i);
                if (scalar === null) break;
                if (LoomSyntax.isUnicodeWordScalar(scalar[0])) i += scalar[1];
                else break;
            }
        }
        return i;
    }

    static advanceToNextLineStart(bytes, index) {
        const end = bytes.length;
        let i = index;
        while (i < end) {
            const b = bytes[i];
            if (b === 0x0a || b === 0x0b || b === 0x0c) return i + 1;
            if (b === 0x0d) {
                const next = i + 1;
                if (next < end && bytes[next] === 0x0a) return next + 1;
                return next;
            }
            if (b >= 0x80) {
                const scalar = scalarAt(bytes, i);
                if (scalar !== null) {
                    const next = i + scalar[1];
                    if (scalar[0] === 0x85 || scalar[0] === 0x2028 || scalar[0] === 0x2029) return next;
                    i = next;
                    continue;
                }
            }
            i += 1;
        }
        return end;
    }

    static parseComponentParameters(bytes, start, end) {
        const params = [];
        let cursor = start;
        while (cursor < end) {
            let comma = cursor;
            while (comma < end && bytes[comma] !== 0x2c) comma += 1;
            let tokenStart = cursor;
            while (tokenStart < comma && (bytes[tokenStart] === 0x3d || bytes[tokenStart] === 0x3a)) tokenStart += 1;
            let tokenEnd = tokenStart;
            while (tokenEnd < comma && bytes[tokenEnd] !== 0x3d && bytes[tokenEnd] !== 0x3a) tokenEnd += 1;
            if (tokenEnd > tokenStart) {
                const trimmed = LoomSyntax.trimHorizontalWhitespace(bytes, tokenStart, tokenEnd);
                if (trimmed.length > 0) params.push(trimmed);
            }
            if (comma === end) break;
            cursor = comma + 1;
        }
        return params;
    }

    static trimHorizontalWhitespace(bytes, start, end) {
        let s = start;
        while (s < end && (bytes[s] === 0x20 || bytes[s] === 0x09)) s += 1;
        let e = end;
        while (e > s) {
            const b = bytes[e - 1];
            if (b === 0x20 || b === 0x09) e -= 1;
            else break;
        }
        if (!(s < e)) return '';
        const text = fromUTF8(bytes.subarray(s, e));
        if (bytes[s] >= 0x80 || bytes[e - 1] >= 0x80) return text.replace(TRIM_WHITESPACES, '');
        return text;
    }

    static views = ['VStack', 'HStack', 'ZStack', 'Text', 'Image', 'Spacer', 'Divider', 'Button', 'Toggle', 'TextField', 'SearchField', 'TokenField', 'Slider', 'Progress', 'ScrollView', 'Pager', 'List', 'LazyGrid', 'Grid', 'Rect', 'Circle', 'Path', 'MetalView', 'Group', 'Wrap', 'Spinner', 'StepSlider', 'Media', 'Scene3D', 'Particles', 'Segments', 'ViewThatFits', 'RadialProgress', 'InfiniteProgress', 'VoiceBlob', 'PieChart', 'Chart', 'ChartPreview', 'ChartLegend', 'Svg', 'Span', 'Physics', 'Mesh', 'Light', 'Voxels', 'Terrain', 'Model', 'GlyphGrass', 'Particles3D', 'Emitter3D', 'NavGrid', 'Panel3D', 'FireTimer', 'TimePicker', 'ColorPicker', 'CodeField', 'KeyEntry', 'GlassWave'];

    static get modifiers() {
        if (modifiers !== null) return modifiers;
        const names = new Set(PropKey.allCases.map(k => k.name));
        for (const n of ['padding', 'frame', 'font', 'bold', 'color', 'fill', 'border', 'offset', 'onTap', 'onChange', 'fillWidth', 'fillHeight', 'grow', 'shadow', 'cornerRadius', 'opacity', 'animation', 'transition', 'lineLimit', 'lineBreak', 'textAlign', 'monospaced', 'strikethrough', 'underline', 'hidden', 'clip', 'scale', 'rotation', 'accessibility', 'priority', 'disabled', 'pressColor', 'justify', 'background', 'foreground', 'tint', 'aspect', 'glass', 'letters', 'body3d', 'joint3d', 'position', 'size', 'material', 'castShadow', 'receiveShadow', 'visible', 'move', 'spin', 'tag', 'play', 'stop', 'speed', 'time', 'attach', 'events', 'mix', 'ascii', 'footIK', 'lookAt', 'springBones', 'locomotion', 'part', 'hoverable', 'sway', 'meshes', 'materialColors']) names.add(n);
        for (const n of ['binding', 'condition', 'items', 'key', 'onTap', 'physics', 'scene3d', 'node3d', 'panel3d', 'maskContent']) names.delete(n);
        names.add('onTap');
        modifiers = [...names].sort(compareStrings);
        return modifiers;
    }

    static get builtins() {
        builtins ??= Builtin.allCases.filter(b => !b.isInternal).map(b => b.name)
            .concat(['len', 'tr', 'where', 'cubicBezier'])
            .concat(LoomSyntax.lambdaFunctions.filter(n => Builtin.named(n) === null));
        return builtins;
    }

    static get lambdaFunctions() {
        lambdaFunctions ??= EachOp.allCases.map(op => (op === EachOp.find ? 'first' : op.name)).concat(['find']);
        return lambdaFunctions;
    }
}
