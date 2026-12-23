import { utf8, characters, characterCount, prefix, dropFirst } from '../core/swift.js';
import { SVGError, SVGBuilder, XMLReader, trimWSNL, hasPrefix, indexOfChar, lastIndexOfChar, splitChars, isCharacterWhitespace, fromUTF8 } from './SVG.js';

class Compound {
    constructor() {
        this.type = null;
        this.isRoot = false;
        this.ids = [];
        this.classes = [];
        this.attributes = [];
    }

    get specificity() {
        const middle = this.classes.length + this.attributes.length + (this.isRoot ? 1 : 0);
        return (Math.min(this.ids.length, 1023) << 20) | (Math.min(middle, 1023) << 10) | (this.type === null ? 0 : 1);
    }

    matches(node, isRoot) {
        if (this.type !== null && this.type !== node.element.name) return false;
        if (this.isRoot && !isRoot) return false;
        const attrs = node.element.attrs;
        return this.ids.every(id => attrs.get('id') === id) && this.classes.every(name => node.classes.includes(name))
            && this.attributes.every(({ name, value }) => {
                const v = attrs.get(name);
                return v !== undefined ? value === null || v === value : false;
            });
    }
}

class Declaration {
    constructor(name, value, isImportant) {
        this.name = name;
        this.value = value;
        this.isImportant = isImportant;
    }
}

class Rule {
    constructor(compounds, combinators, specificity, declarations) {
        this.compounds = compounds;
        this.combinators = combinators;
        this.specificity = specificity;
        this.declarations = declarations;
    }
}

class Node {
    constructor(element) {
        this.element = element;
        const raw = element.attrs.get('class');
        this.classes = raw === undefined ? [] : splitChars(raw, isCharacterWhitespace);
    }
}

const properties = new Set([
    'color', 'fill', 'fill-opacity', 'fill-rule', 'clip-rule', 'clip-path', 'stroke', 'stroke-opacity', 'stroke-width', 'stroke-linecap',
    'stroke-linejoin', 'stroke-miterlimit', 'stroke-dasharray', 'stroke-dashoffset', 'paint-order', 'opacity', 'display', 'visibility', 'stop-color',
    'stop-opacity', 'filter', 'mask', 'transform-origin', 'transform-box', 'font-size', 'overflow', 'marker', 'marker-start', 'marker-mid', 'marker-end',
]);
const paints = new Set(['color', 'fill', 'stroke', 'stop-color']);

const maximumCompounds = 16;
const maximumNesting = 8;

const BRACE_OPEN = 0x7b, BRACE_CLOSE = 0x7d, SEMI = 0x3b, COMMA = 0x2c, AT = 0x40, GT = 0x3e, STAR = 0x2a, DOT = 0x2e, HASH = 0x23, COLON = 0x3a;
const BRACKET_OPEN = 0x5b, BRACKET_CLOSE = 0x5d, PAREN_OPEN = 0x28, PAREN_CLOSE = 0x29, BACKSLASH = 0x5c;

function startsWithAt(css, i, ascii) {
    if (i + ascii.length > css.length) return false;
    for (let k = 0; k < ascii.length; k++) if (css[i + k] !== ascii.charCodeAt(k)) return false;
    return true;
}

export class SVGStyleSheet {
    constructor(maximumSteps) {
        this.warnings = [];
        this.rules = [];
        this.byID = new Map();
        this.byClass = new Map();
        this.byType = new Map();
        this.universal = [];
        this.maximumSteps = maximumSteps;
        this.steps = 0;
    }

    static get paints() { return paints; }

    static expandedNames(name) {
        return name === 'marker' ? ['marker-start', 'marker-mid', 'marker-end'] : [name];
    }

    add(element) {
        if (element instanceof Rule) return this.addRule(element);
        const type = trimWSNL(element.attrs.get('type') ?? '').toLowerCase();
        if (!(type.length === 0 || type === 'text/css')) {
            this.warnings.push(`style sheets of type ${prefix(type, 32)} are ignored`);
            return;
        }
        if (!this.applies(element.attrs.get('media') ?? '')) return;
        const css = SVGStyleSheet.withoutComments(utf8(element.text));
        this.parseBlocks(css, 0, css.length, 0);
    }

    apply(root) {
        if (this.rules.length === 0) return;
        const styled = [];
        const path = [];
        this.collect(root, path, styled);
        for (const [element, winners] of styled) SVGStyleSheet.write(winners, element);
    }

    collect(element, path, styled) {
        const node = new Node(element);
        path.push(node);
        try {
            const candidates = new Set(this.universal);
            for (const index of this.byType.get(element.name) ?? []) candidates.add(index);
            const id = element.attrs.get('id');
            if (id !== undefined) for (const index of this.byID.get(id) ?? []) candidates.add(index);
            for (const name of node.classes) for (const index of this.byClass.get(name) ?? []) candidates.add(index);
            const matched = [];
            for (const index of candidates) {
                if (this.match(this.rules[index], 0, path, path.length - 1) === 'matched') matched.push(index);
            }
            matched.sort((a, b) => (this.rules[a].specificity - this.rules[b].specificity) || (a - b));
            const winners = new Map();
            for (const index of matched) {
                for (const declaration of this.rules[index].declarations) {
                    const known = winners.get(declaration.name);
                    if (known !== undefined && known.isImportant && !declaration.isImportant) continue;
                    winners.set(declaration.name, declaration);
                }
            }
            if (winners.size !== 0) styled.push([element, winners]);
            for (const child of element.children) this.collect(child, path, styled);
        } finally {
            path.pop();
        }
    }

    match(rule, position, path, depth) {
        this.steps += 1;
        if (!(this.steps <= this.maximumSteps)) throw new SVGError(`style sheets need more than ${this.maximumSteps} matching steps`);
        if (!rule.compounds[position].matches(path[depth], depth === 0)) return 'failed';
        if (!(position < rule.combinators.length)) return 'matched';
        switch (rule.combinators[position]) {
            case 'child':
                return depth > 0 ? this.match(rule, position + 1, path, depth - 1) : 'exhausted';
            case 'descendant':
            default:
                for (let ancestor = depth - 1; ancestor >= 0; ancestor--) {
                    const outcome = this.match(rule, position + 1, path, ancestor);
                    if (outcome !== 'failed') return outcome;
                }
                return 'exhausted';
        }
    }

    static stripImportant(value) {
        const mark = lastIndexOfChar(value, '!');
        if (mark < 0 || trimWSNL(value.slice(mark + 1)).toLowerCase() !== 'important') return { value, isImportant: false };
        return { value: trimWSNL(value.slice(0, mark)), isImportant: true };
    }

    static write(winners, element) {
        const inline = SVGStyleSheet.withoutComments(utf8(element.attrs.get('style') ?? ''));
        const fixed = new Set();
        for (const part of SVGStyleSheet.inlineDeclarations(inline)) {
            const colon = indexOfChar(part, ':');
            if (colon < 0 || !SVGStyleSheet.stripImportant(part.slice(colon + 1)).isImportant) continue;
            fixed.add(trimWSNL(part.slice(0, colon)).toLowerCase());
        }
        let important = '';
        for (const [name, declaration] of winners) {
            if (!declaration.isImportant) {
                element.attrs.set(name, declaration.value);
            } else if (!fixed.has(name)) {
                important += `${name}:${declaration.value}!important;`;
            }
        }
        if (important.length !== 0) element.attrs.set('style', important + fromUTF8(inline));
    }

    applies(media) {
        const queries = splitChars(media.toLowerCase(), ch => ch === ',').map(trimWSNL);
        if (queries.length === 0 || queries.some(q => q.length === 0 || q === 'all' || q === 'screen')) return true;
        if (queries.some(q => q !== 'print')) this.warnings.push('media conditions in style sheets are ignored with their rules');
        return false;
    }

    parseBlocks(css, lower, upper, nesting) {
        let start = lower;
        while (start < upper) {
            while (start < upper && SVGStyleSheet.isSpace(css[start])) start += 1;
            const isAtRule = start < upper && css[start] === AT;
            const end = SVGStyleSheet.end(css, start, upper, b => b === BRACE_OPEN || (isAtRule && b === SEMI));
            const prelude = SVGStyleSheet.string(css, start, end);
            if (!(end < upper && css[end] === BRACE_OPEN)) {
                if (hasPrefix(prelude.toLowerCase(), '@import')) this.warnings.push('external references are ignored');
                start = end + 1;
                continue;
            }
            const close = SVGStyleSheet.closingBrace(css, end + 1, upper);
            if (isAtRule) {
                this.parseAtRule(prelude, css, end + 1, close, nesting);
            } else {
                this.parseRule(prelude, css, end + 1, close);
            }
            start = close + 1;
        }
    }

    parseAtRule(prelude, css, lower, upper, nesting) {
        let head = '';
        for (const ch of characters(prelude)) {
            if (isCharacterWhitespace(ch) || ch === '(') break;
            head += ch;
        }
        const name = head.toLowerCase();
        switch (name) {
            case '@media':
                if (!(nesting < maximumNesting && this.applies(dropFirst(prelude, characterCount(name))))) return;
                this.parseBlocks(css, lower, upper, nesting + 1);
                break;
            case '@font-face': case '@page': break;
            case '@keyframes': case '@-webkit-keyframes': this.warnings.push('SVG animations are ignored; animate with Loom modifiers'); break;
            default: this.warnings.push(`${prefix(name, 32)} rules in style sheets are ignored`);
        }
    }

    parseRule(prelude, css, lower, upper) {
        const declarations = this.parseDeclarations(css, lower, upper);
        if (declarations.length === 0) return;
        const source = utf8(prelude);
        let start = 0;
        while (start <= source.length) {
            const end = SVGStyleSheet.end(source, start, source.length, b => b === COMMA);
            const parsed = SVGStyleSheet.selector(source, start, end);
            if (parsed !== null) {
                const [compounds, combinators] = parsed;
                this.add(new Rule(compounds, combinators, compounds.reduce((sum, c) => sum + c.specificity, 0), declarations));
            } else {
                this.warnings.push(`the style selector ${prefix(SVGStyleSheet.string(source, start, end), 48)} is not supported and is ignored`);
            }
            start = end + 1;
        }
    }

    addRule(rule) {
        const index = this.rules.length;
        this.rules.push(rule);
        const subject = rule.compounds[0];
        const append = (map, key) => {
            const list = map.get(key);
            if (list === undefined) map.set(key, [index]); else list.push(index);
        };
        if (subject.ids.length !== 0) {
            append(this.byID, subject.ids[0]);
        } else if (subject.classes.length !== 0) {
            append(this.byClass, subject.classes[0]);
        } else if (subject.type !== null) {
            append(this.byType, subject.type);
        } else {
            this.universal.push(index);
        }
    }

    parseDeclarations(css, lower, upper) {
        const out = [];
        let start = lower;
        while (start < upper) {
            const end = SVGStyleSheet.end(css, start, upper, b => b === SEMI);
            const text = SVGStyleSheet.string(css, start, end);
            start = end + 1;
            const colon = indexOfChar(text, ':');
            if (colon < 0 || text.includes('{') || text.includes(';')) continue;
            const name = trimWSNL(text.slice(0, colon)).toLowerCase();
            const { value, isImportant } = SVGStyleSheet.stripImportant(trimWSNL(text.slice(colon + 1)));
            if (name === 'transform') this.warnings.push('transform in style sheets is ignored; use the transform attribute');
            if (!(properties.has(name) && value.length !== 0)) continue;
            if (!(!paints.has(name) || SVGStyleSheet.isPaint(value))) {
                this.warnings.push(`unknown paint ${prefix(value, 32)}`);
                continue;
            }
            for (const property of SVGStyleSheet.expandedNames(name)) {
                out.push(new Declaration(property, value, isImportant));
            }
        }
        return out;
    }

    static selector(source, lower, upper) {
        const compounds = [];
        const combinators = [];
        let pending = null;
        const at = { i: lower };
        while (true) {
            const start = at.i;
            while (at.i < upper && SVGStyleSheet.isSpace(source[at.i])) at.i += 1;
            if (!(at.i < upper)) break;
            if (source[at.i] === GT) {
                if (!(compounds.length !== 0 && pending === null)) return null;
                pending = 'child';
                at.i += 1;
                continue;
            }
            if (compounds.length !== 0) {
                if (!(pending !== null || at.i > start)) return null;
                combinators.push(pending ?? 'descendant');
                pending = null;
            }
            if (!(compounds.length < maximumCompounds)) return null;
            const next = SVGStyleSheet.compound(source, upper, at);
            if (next === null) return null;
            compounds.push(next);
        }
        if (!(compounds.length !== 0 && pending === null)) return null;
        return [compounds.reverse(), combinators.reverse()];
    }

    static compound(source, upper, at) {
        const out = new Compound();
        const start = at.i;
        if (source[at.i] === STAR) {
            at.i += 1;
        } else {
            out.type = SVGStyleSheet.identifier(source, upper, at);
        }
        while (at.i < upper) {
            const mark = source[at.i];
            if (mark === DOT || mark === HASH) {
                at.i += 1;
                const name = SVGStyleSheet.identifier(source, upper, at);
                if (name === null) return null;
                if (mark === DOT) out.classes.push(name); else out.ids.push(name);
            } else if (mark === COLON) {
                at.i += 1;
                if (SVGStyleSheet.identifier(source, upper, at) !== 'root') return null;
                out.isRoot = true;
            } else if (mark === BRACKET_OPEN) {
                const test = SVGStyleSheet.attribute(source, upper, at);
                if (test === null) return null;
                out.attributes.push(test);
            } else {
                break;
            }
        }
        return at.i > start ? out : null;
    }

    static attribute(source, upper, at) {
        let close = at.i + 1;
        while (close < upper && source[close] !== BRACKET_CLOSE) {
            if (SVGStyleSheet.isQuote(source[close])) {
                const quote = source[close];
                close += 1;
                while (close < upper && source[close] !== quote) {
                    close += source[close] === BACKSLASH ? 2 : 1;
                }
                close = Math.min(close + 1, upper);
            } else {
                close += 1;
            }
        }
        if (!(close < upper)) return null;
        const text = SVGStyleSheet.string(source, at.i + 1, close);
        at.i = close + 1;
        const equals = indexOfChar(text, '=');
        if (equals < 0) return SVGStyleSheet.isName(text) ? { name: text, value: null } : null;
        const name = trimWSNL(text.slice(0, equals));
        let value = trimWSNL(text.slice(equals + 1));
        const chars = characters(value);
        const quote = chars.length > 0 ? chars[0] : null;
        if (quote !== null && (quote === '"' || quote === "'")) {
            if (!(chars.length >= 2 && chars[chars.length - 1] === quote)) return null;
            value = chars.slice(1, chars.length - 1).join('');
        } else if (!SVGStyleSheet.isName(value)) {
            return null;
        }
        return SVGStyleSheet.isName(name) && !value.includes('\\') ? { name, value } : null;
    }

    static isPaint(value) {
        const lower = value.toLowerCase();
        return ['none', 'inherit'].includes(lower) || ['url(', 'var(', 'context-'].some(p => hasPrefix(lower, p)) || SVGBuilder.color(value, 0) !== null;
    }

    static isName(text) {
        if (text.length === 0) return false;
        for (const b of utf8(text)) if (!(SVGStyleSheet.isNameByte(b) || b === COLON)) return false;
        return true;
    }

    static identifier(source, upper, at) {
        const start = at.i;
        if (!(at.i < upper && !(source[at.i] >= 0x30 && source[at.i] <= 0x39))) return null;
        while (at.i < upper && SVGStyleSheet.isNameByte(source[at.i])) at.i += 1;
        return at.i > start ? fromUTF8(Uint8Array.from(source.slice(start, at.i))) : null;
    }

    static isNameByte(byte) {
        return (byte >= 0x61 && byte <= 0x7a) || (byte >= 0x41 && byte <= 0x5a) || (byte >= 0x30 && byte <= 0x39) || byte === 0x2d || byte === 0x5f || byte >= 0x80;
    }

    static isSpace(byte) { return XMLReader.isSpace(byte) || byte === 0x0c; }

    static string(bytes, lower, upper) {
        return trimWSNL(fromUTF8(Uint8Array.from(bytes.slice(lower, upper))));
    }

    static pastString(css, i, limit) {
        let k = i + 1;
        while (k < limit && css[k] !== css[i]) k += css[k] === BACKSLASH ? 2 : 1;
        return Math.min(k + 1, limit);
    }

    static isQuote(byte) { return byte === 0x22 || byte === 0x27; }

    static end(css, lower, upper, stops) {
        let i = lower;
        let brackets = 0;
        while (i < upper) {
            const byte = css[i];
            if (SVGStyleSheet.isQuote(byte)) { i = SVGStyleSheet.pastString(css, i, upper); continue; }
            if (byte === PAREN_OPEN || byte === BRACKET_OPEN) brackets += 1;
            if (byte === PAREN_CLOSE || byte === BRACKET_CLOSE) brackets = Math.max(0, brackets - 1);
            if (brackets === 0 && stops(byte)) return i;
            i += 1;
        }
        return upper;
    }

    static inlineDeclarations(css) {
        const declarations = [];
        let start = 0;
        while (start < css.length) {
            const stop = SVGStyleSheet.end(css, start, css.length, b => b === SEMI);
            declarations.push(SVGStyleSheet.string(css, start, stop));
            start = stop + 1;
        }
        return declarations;
    }

    static closingBrace(css, lower, upper) {
        let i = lower;
        let depth = 0;
        while (i < upper) {
            const byte = css[i];
            if (SVGStyleSheet.isQuote(byte)) { i = SVGStyleSheet.pastString(css, i, upper); continue; }
            if (byte === BRACE_OPEN) depth += 1;
            if (byte === BRACE_CLOSE) {
                if (depth === 0) return i;
                depth -= 1;
            }
            i += 1;
        }
        return upper;
    }

    static withoutComments(css) {
        const out = [];
        let i = 0;
        while (i < css.length) {
            if (SVGStyleSheet.isQuote(css[i])) {
                const end = SVGStyleSheet.pastString(css, i, css.length);
                for (let k = i; k < end; k++) out.push(css[k]);
                i = end;
            } else if (startsWithAt(css, i, '/*')) {
                i += 2;
                while (i < css.length && !startsWithAt(css, i, '*/')) i += 1;
                i = Math.min(i + 2, css.length);
                out.push(0x20);
            } else if (startsWithAt(css, i, '<!--')) {
                i += 4;
            } else if (startsWithAt(css, i, '-->')) {
                i += 3;
            } else {
                out.push(css[i]);
                i += 1;
            }
        }
        return Uint8Array.from(out);
    }
}
