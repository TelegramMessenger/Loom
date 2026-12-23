import { utf8, fromUTF8, eq } from './swift.js';

const MARKER = '//@family ';
const MARKER_BYTES = utf8(MARKER);

function bytesEqual(bytes, at, pattern) {
    if (at + pattern.length > bytes.length) return false;
    for (let i = 0; i < pattern.length; i++) if (bytes[at + i] !== pattern[i]) return false;
    return true;
}

function decode(bytes, start, end) { return fromUTF8(bytes.subarray(start, end)); }

export class LoomPreludeBundleFamily {
    constructor(name, text) {
        this.name = name;
        this.text = text;
    }
    clone() { return new LoomPreludeBundleFamily(this.name, this.text); }
    equals(o) { return o instanceof LoomPreludeBundleFamily && this.name === o.name && this.text === o.text; }
}

export class LoomPreludeBundle {
    static get Family() { return LoomPreludeBundleFamily; }
    static get marker() { return MARKER; }

    constructor(core = '', families = []) {
        this.core = core;
        this.families = families;
    }

    static init$core$families(core, families) { return new LoomPreludeBundle(core, families); }

    static init$_(text) {
        const bytes = utf8(text);
        const marker = MARKER_BYTES;
        const starts = [];
        let index = 0;
        while (index < bytes.length) {
            if (bytes.length - index >= marker.length && bytesEqual(bytes, index, marker)) {
                starts.push(index);
            }
            while (index < bytes.length && bytes[index] !== 0x0A) index += 1;
            index += 1;
        }
        if (starts.length === 0) return null;
        const first = starts[0];
        const core = decode(bytes, 0, Math.max(0, first - 1));
        const families = [];
        starts.forEach((start, position) => {
            const end = position + 1 < starts.length ? starts[position + 1] - 1 : bytes.length;
            const nameStart = start + marker.length;
            let newline = nameStart;
            while (newline < end && bytes[newline] !== 0x0A) newline += 1;
            const name = decode(bytes, nameStart, newline);
            const body = newline < end ? decode(bytes, newline + 1, end) : '';
            families.push(new LoomPreludeBundleFamily(name, body));
        });
        return new LoomPreludeBundle(core, families);
    }

    clone() { return new LoomPreludeBundle(this.core, this.families.map(f => f.clone())); }
    equals(o) { return o instanceof LoomPreludeBundle && this.core === o.core && eq(this.families, o.families); }

    get text() {
        let out = this.core;
        for (const family of this.families) {
            out += '\n' + MARKER + family.name + '\n' + family.text;
        }
        return out;
    }

    owners() {
        const owners = new Map();
        this.families.forEach((family, index) => {
            for (const name of LoomPreludeNames.declared(family.text)) owners.set(name, index);
        });
        return owners;
    }

    append(definition, index) {
        if (index !== null && index !== undefined && index >= 0 && index < this.families.length) {
            const family = this.families[index].clone();
            family.text += '\n' + definition + '\n';
            this.families = this.families.slice();
            this.families[index] = family;
        } else {
            this.core += '\n' + definition + '\n';
        }
    }
}

const KEYWORDS = ['component ', 'func ', 'let ', 'type ', 'enum '].map(k => utf8(k));

function isIdentifierStart(byte) {
    return (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte === 0x5F;
}

function isDigit(byte) {
    return byte >= 0x30 && byte <= 0x39;
}

function isIdentifierPart(byte) {
    return isIdentifierStart(byte) || isDigit(byte);
}

export class LoomPreludeNames {
    static declared(text) {
        const bytes = utf8(text);
        const names = [];
        let index = 0;
        while (index < bytes.length) {
            const name = LoomPreludeNames.declaredName(bytes, index);
            if (name !== null) names.push(name);
            while (index < bytes.length && bytes[index] !== 0x0A) index += 1;
            index += 1;
        }
        return names;
    }

    static declaredName(bytes, index) {
        const keyword = LoomPreludeNames.keywordLength(bytes, index);
        if (keyword === null) return null;
        let start = index + keyword;
        while (start < bytes.length && bytes[start] === 0x20) start += 1;
        let end = start;
        while (end < bytes.length && isIdentifierPart(bytes[end])) end += 1;
        if (!(end > start && isIdentifierStart(bytes[start]))) return null;
        return decode(bytes, start, end);
    }

    static identifiers(text) {
        const words = new Set();
        LoomPreludeNames.forEachIdentifier(text, word => words.add(word));
        return words;
    }

    static references(text) {
        const result = new Map();
        for (const [name, body] of LoomPreludeChanges.definitions(text)) result.set(name, LoomPreludeNames.identifiers(body));
        return result;
    }

    static forEachIdentifier(text, body) {
        const bytes = utf8(text);
        let index = 0;
        while (index < bytes.length) {
            const byte = bytes[index];
            if (isIdentifierStart(byte)) {
                const start = index;
                index += 1;
                while (index < bytes.length && isIdentifierPart(bytes[index])) index += 1;
                body(decode(bytes, start, index));
            } else if (isDigit(byte)) {
                index += 1;
                while (index < bytes.length && isIdentifierPart(bytes[index])) index += 1;
            } else {
                index += 1;
            }
        }
    }

    static keywordLength(bytes, index) {
        for (const keyword of KEYWORDS) {
            if (!(index + keyword.length <= bytes.length)) continue;
            if (bytesEqual(bytes, index, keyword)) return keyword.length;
        }
        return null;
    }

    static isIdentifierStart(byte) { return isIdentifierStart(byte); }
    static isDigit(byte) { return isDigit(byte); }
    static isIdentifierPart(byte) { return isIdentifierPart(byte); }
}

export class LoomPreludeChanges {
    constructor(base, prelude) {
        const before = LoomPreludeChanges.definitions(base);
        const after = LoomPreludeChanges.definitions(prelude);
        const changed = new Set();
        for (const [name, body] of after) if (before.get(name) !== body) changed.add(name);
        for (const name of before.keys()) if (!after.has(name)) changed.add(name);
        this.changed = changed;
        const callers = new Map();
        for (const [name, body] of before) {
            for (const word of LoomPreludeNames.identifiers(body)) {
                if (word === name || !before.has(word)) continue;
                let list = callers.get(word);
                if (list === undefined) callers.set(word, list = []);
                list.push(name);
            }
        }
        const reaching = new Set(changed);
        const queue = [...changed];
        while (queue.length > 0) {
            const next = queue.pop();
            for (const caller of callers.get(next) ?? []) {
                if (reaching.has(caller)) continue;
                reaching.add(caller);
                queue.push(caller);
            }
        }
        this.reaching = reaching;
    }

    get isEmpty() { return this.changed.size === 0; }

    affects(source) {
        if (this.reaching.size === 0) return false;
        let hit = false;
        LoomPreludeNames.forEachIdentifier(source, word => {
            if (!hit && this.reaching.has(word)) hit = true;
        });
        return hit;
    }

    static definitions(text) {
        const bytes = utf8(text);
        const marker = MARKER_BYTES;
        const definitions = new Map();
        let name = null;
        let start = 0;
        let contentEnd = 0;
        const close = () => {
            if (name === null) return;
            definitions.set(name, decode(bytes, start, contentEnd));
        };
        let index = 0;
        while (index < bytes.length) {
            let end = index;
            while (end < bytes.length && bytes[end] !== 0x0A) end += 1;
            let declared;
            if (end - index >= marker.length && bytesEqual(bytes, index, marker)) {
                close();
                name = null;
            } else if ((declared = LoomPreludeNames.declaredName(bytes, index)) !== null) {
                close();
                name = declared;
                start = index;
                contentEnd = end;
            } else if (name !== null && bytes.subarray(index, end).some(b => b !== 0x20 && b !== 0x09)) {
                contentEnd = end;
            }
            index = end + 1;
        }
        close();
        return definitions;
    }
}
