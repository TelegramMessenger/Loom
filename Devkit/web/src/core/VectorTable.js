import { compareStrings, Range, utf8 } from './swift.js';
import { VectorLimits, LoomVector } from './Vector.js';

export class LoomVectorTableFormatError extends Error {
    constructor(description) {
        super(description);
        this.name = 'FormatError';
        this.description = description;
    }
    toString() { return this.description; }
}

export class LoomVectorTableScaling {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return n === 0 ? LoomVectorTableScaling.vector : n === 1 ? LoomVectorTableScaling.raster : null; }
}
LoomVectorTableScaling.vector = new LoomVectorTableScaling('vector', 0);
LoomVectorTableScaling.raster = new LoomVectorTableScaling('raster', 1);

export class LoomVectorTableEntry {
    constructor(name, vector, scaling = LoomVectorTableScaling.vector) {
        this.name = name;
        this.vector = vector;
        this.scaling = scaling;
    }
    clone() { return new LoomVectorTableEntry(this.name, this.vector, this.scaling); }
}

const strictUTF8 = new TextDecoder('utf-8', { fatal: true });

export class LoomVectorTable {
    static FormatError = LoomVectorTableFormatError;
    static Scaling = LoomVectorTableScaling;
    static Entry = LoomVectorTableEntry;

    static magic = Object.freeze([0x4c, 0x56, 0x54, 0x32]);
    static maxEntries = 16_384;
    static maxBytes = 64 << 20;
    static maxNameBytes = 128;
    static maxIconSetEntries = 512;
    static maxIconSetBytes = 2 << 20;
    static scalingAttribute = 'data-loom-scaling';

    constructor(bytes, limits = VectorLimits.app) {
        if (!(bytes.length <= LoomVectorTable.maxBytes)) throw new LoomVectorTableFormatError(`table is larger than ${LoomVectorTable.maxBytes} bytes`);
        if (!(bytes.length >= 8 && LoomVectorTable.magic.every((b, k) => bytes[k] === b))) throw new LoomVectorTableFormatError('not a vector table');
        const count = LoomVectorTable.readU32(bytes, 4);
        if (!(count <= LoomVectorTable.maxEntries)) throw new LoomVectorTableFormatError('too many vectors');
        let pos = 8;
        const ranges = new Map();
        const scalings = new Map();
        for (let n = 0; n < count; n++) {
            if (!(pos < bytes.length)) throw new LoomVectorTableFormatError('truncated name');
            const nameLength = bytes[pos];
            pos += 1;
            if (!(nameLength > 0 && pos + nameLength + 5 <= bytes.length)) throw new LoomVectorTableFormatError('truncated name');
            let name = null;
            try {
                name = strictUTF8.decode(Uint8Array.from(bytes.slice(pos, pos + nameLength)));
            } catch {
                name = null;
            }
            if (name === null || !LoomVectorTable.isValidName(name)) throw new LoomVectorTableFormatError('bad vector name');
            pos += nameLength;
            const scaling = LoomVectorTableScaling.fromRaw(bytes[pos]);
            if (scaling === null) throw new LoomVectorTableFormatError(`bad scaling for ${name}`);
            pos += 1;
            const length = LoomVectorTable.readU32(bytes, pos);
            pos += 4;
            if (!(length > 0 && length <= bytes.length - pos)) throw new LoomVectorTableFormatError(`truncated vector ${name}`);
            if (ranges.has(name)) throw new LoomVectorTableFormatError(`duplicate vector name ${name}`);
            ranges.set(name, new Range(pos, pos + length));
            scalings.set(name, scaling);
            pos += length;
        }
        if (pos !== bytes.length) throw new LoomVectorTableFormatError('trailing bytes');
        this.bytes = bytes;
        this.ranges = ranges;
        this.scalings = scalings;
        this.limits = limits;
        this.decoded = new Map();
        this.rejected = new Set();
    }

    get names() { return [...this.ranges.keys()].sort(compareStrings); }
    get count() { return this.ranges.size; }

    static scaling$ofSVG(text) {
        const bytes = utf8(text);
        const range = rootSVGTag(bytes);
        if (range === null) return LoomVectorTableScaling.vector;
        const attribute = LoomVectorTable.scalingAttribute$in$within(bytes, range);
        switch (attribute.$) {
            case 'missing': return LoomVectorTableScaling.vector;
            case 'invalid': return null;
            default: return attribute._0;
        }
    }

    static scalingAttribute$in$within(bytes, range) {
        const missing = { $: 'missing' }, invalid = { $: 'invalid' };
        const wanted = utf8(LoomVectorTable.scalingAttribute);
        const upper = range.upperBound;
        let cursor = range.lowerBound;
        while (cursor < upper) {
            while (cursor < upper && xmlWhitespace(bytes[cursor])) cursor += 1;
            if (!(cursor < upper)) break;
            if (bytes[cursor] === 47) {
                cursor += 1;
                continue;
            }
            const nameStart = cursor;
            while (cursor < upper && !xmlWhitespace(bytes[cursor]) && bytes[cursor] !== 61 && bytes[cursor] !== 47) cursor += 1;
            const nameEnd = cursor;
            while (cursor < upper && xmlWhitespace(bytes[cursor])) cursor += 1;
            if (!(cursor < upper && bytes[cursor] === 61)) continue;
            cursor += 1;
            while (cursor < upper && xmlWhitespace(bytes[cursor])) cursor += 1;
            if (!(cursor < upper && (bytes[cursor] === 34 || bytes[cursor] === 39))) continue;
            const quote = bytes[cursor];
            cursor += 1;
            const valueStart = cursor;
            while (cursor < upper && bytes[cursor] !== quote) cursor += 1;
            if (!(cursor < upper)) return bytesEqual(bytes, nameStart, nameEnd, wanted) ? invalid : missing;
            const valueEnd = cursor;
            cursor += 1;
            if (bytesEqual(bytes, nameStart, nameEnd, wanted)) {
                if (bytesEqual(bytes, valueStart, valueEnd, VECTOR)) return { $: 'value', _0: LoomVectorTableScaling.vector };
                if (bytesEqual(bytes, valueStart, valueEnd, RASTER)) return { $: 'value', _0: LoomVectorTableScaling.raster };
                return invalid;
            }
        }
        return missing;
    }

    static isValidName(name) {
        if (!(name.length > 0 && name.length <= LoomVectorTable.maxNameBytes)) return false;
        for (let k = 0; k < name.length; k++) {
            const b = name.charCodeAt(k);
            if (!((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a) || b === 0x5f || b === 0x2d || b === 0x2e)) return false;
        }
        return true;
    }

    static encode(entries) {
        const list = entries.map(e => e instanceof LoomVectorTableEntry ? e : new LoomVectorTableEntry(e.name, e.vector));
        if (!(list.length <= LoomVectorTable.maxEntries)) throw new LoomVectorTableFormatError(`more than ${LoomVectorTable.maxEntries} vectors`);
        const out = LoomVectorTable.magic.slice();
        LoomVectorTable.appendU32(out, list.length);
        const seen = new Set();
        const sorted = list.slice().sort((a, b) => compareStrings(a.name, b.name));
        for (const entry of sorted) {
            if (!LoomVectorTable.isValidName(entry.name)) throw new LoomVectorTableFormatError(`bad vector name ${entry.name}`);
            if (seen.has(entry.name)) throw new LoomVectorTableFormatError(`duplicate vector name ${entry.name}`);
            seen.add(entry.name);
            const body = entry.vector.encoded();
            out.push(entry.name.length & 0xff);
            for (let k = 0; k < entry.name.length; k++) out.push(entry.name.charCodeAt(k));
            out.push(entry.scaling.rawValue);
            LoomVectorTable.appendU32(out, body.length);
            for (const b of body) out.push(b);
            if (!(out.length <= LoomVectorTable.maxBytes)) throw new LoomVectorTableFormatError(`table is larger than ${LoomVectorTable.maxBytes} bytes`);
        }
        return out;
    }

    contains(name) { return this.ranges.has(name); }

    scaling$named(name) { return this.scalings.get(name) ?? null; }

    vector(name) {
        const range = this.ranges.get(name);
        if (range === undefined) return null;
        const hit = this.decoded.get(name);
        if (hit !== undefined) return hit;
        if (this.rejected.has(name)) return null;
        let vector;
        try {
            vector = LoomVector.decode$_$limits(Array.from(this.bytes.slice(range.lowerBound, range.upperBound)), this.limits);
        } catch {
            this.rejected.add(name);
            return null;
        }
        this.decoded.set(name, vector);
        return vector;
    }

    static appendU32(out, value) {
        value = value >>> 0;
        out.push(value & 0xff, (value >>> 8) & 0xff, (value >>> 16) & 0xff, value >>> 24);
    }

    static readU32(bytes, at) {
        return (bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24)) >>> 0;
    }
}

const VECTOR = Uint8Array.from([118, 101, 99, 116, 111, 114]);
const RASTER = Uint8Array.from([114, 97, 115, 116, 101, 114]);

function bytesEqual(bytes, start, end, pattern) {
    if (end - start !== pattern.length) return false;
    for (let i = 0; i < pattern.length; i++) if (bytes[start + i] !== pattern[i]) return false;
    return true;
}

function rootSVGTag(bytes) {
    let cursor = bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf ? 3 : 0;
    while (cursor < bytes.length) {
        if (xmlWhitespace(bytes[cursor])) {
            cursor += 1;
            continue;
        }
        if (bytes[cursor] !== 60) return null;
        if (matches(bytes, '?', cursor + 1)) {
            const end = bytesEnd(bytes, cursor + 2, [63, 62]);
            if (end === null) return null;
            cursor = end;
            continue;
        }
        if (matches(bytes, '!--', cursor + 1)) {
            const end = bytesEnd(bytes, cursor + 4, [45, 45, 62]);
            if (end === null) return null;
            cursor = end;
            continue;
        }
        if (matches(bytes, '!DOCTYPE', cursor + 1)) {
            const end = doctypeEnd(bytes, cursor + 9);
            if (end === null) return null;
            cursor = end;
            continue;
        }
        if (!matches(bytes, 'svg', cursor + 1)) return null;
        const content = cursor + 4;
        if (!(content < bytes.length && (xmlWhitespace(bytes[content]) || bytes[content] === 47 || bytes[content] === 62))) return null;
        return openingTagContents(bytes, content);
    }
    return null;
}

function openingTagContents(bytes, start) {
    let quote = null;
    let quotedClose = null;
    for (let cursor = start; cursor < bytes.length; cursor++) {
        const byte = bytes[cursor];
        if (quote !== null) {
            if (byte === quote) {
                quote = null;
            } else if (byte === 62 && quotedClose === null) {
                quotedClose = cursor;
            }
        } else if (byte === 34 || byte === 39) {
            quote = byte;
        } else if (byte === 62) {
            return new Range(start, cursor);
        }
    }
    return quotedClose === null ? null : new Range(start, quotedClose);
}

function doctypeEnd(bytes, start) {
    let quote = null;
    let subset = 0;
    for (let cursor = start; cursor < bytes.length; cursor++) {
        const byte = bytes[cursor];
        if (quote !== null) {
            if (byte === quote) quote = null;
        } else if (byte === 34 || byte === 39) {
            quote = byte;
        } else if (byte === 91) {
            subset += 1;
        } else if (byte === 93) {
            subset = Math.max(0, subset - 1);
        } else if (byte === 62 && subset === 0) {
            return cursor + 1;
        }
    }
    return null;
}

function bytesEnd(bytes, start, terminator) {
    for (let cursor = start; cursor + terminator.length <= bytes.length; cursor++) {
        if (bytesEqual(bytes, cursor, cursor + terminator.length, terminator)) return cursor + terminator.length;
    }
    return null;
}

function matches(bytes, text, index) {
    if (!(index >= 0 && index + text.length <= bytes.length)) return false;
    for (let i = 0; i < text.length; i++) if (bytes[index + i] !== text.charCodeAt(i)) return false;
    return true;
}

function xmlWhitespace(byte) {
    return byte === 32 || byte === 9 || byte === 10 || byte === 13;
}
