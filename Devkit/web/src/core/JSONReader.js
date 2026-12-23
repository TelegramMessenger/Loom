import { Value } from './Value.js';
import { LoomRecord, LoomShape } from './Record.js';
import { parseDouble } from './swift.js';

class Invalid extends Error {}
const invalid = () => new Invalid('invalid JSON');

const MAX_SAFE = Number.MAX_SAFE_INTEGER;
const decoder = new TextDecoder('utf-8', { ignoreBOM: true });

function dictionaryKey(key) {
    return /^[\x00-\x7f]*$/.test(key) ? key : key.normalize('NFC');
}

export class LoomJSONReader {
    constructor(bytes, nodes, uniqueKeys = false, strict = false) {
        const text = typeof bytes === 'string' ? bytes : decoder.decode(bytes);
        this.text = text;
        this.cursor = text.charCodeAt(0) === 0xfeff ? 1 : 0;
        this.nodes = nodes;
        this.uniqueKeys = uniqueKeys;
        this.strict = strict;
    }

    read(depth) {
        let value;
        try {
            value = this.value(depth);
        } catch (e) {
            if (e instanceof Invalid) return null;
            throw e;
        }
        this.skipWhitespace();
        return this.cursor === this.text.length ? value : null;
    }

    get byte() {
        return this.cursor < this.text.length ? this.text.charCodeAt(this.cursor) : -1;
    }

    next() { this.cursor += 1; }

    take(expected) {
        if (this.byte !== expected) return false;
        this.next();
        return true;
    }

    expect(expected) {
        if (!this.take(expected)) throw invalid();
    }

    skipWhitespace() {
        for (;;) {
            const b = this.byte;
            if (b === 32 || b === 10 || b === 13 || b === 9) this.next(); else return;
        }
    }

    value(depth, preceding = []) {
        if (!(this.nodes > 0)) throw invalid();
        this.nodes -= 1;
        this.skipWhitespace();
        const b = this.byte;
        if (b < 0) throw invalid();
        switch (b) {
            case 34: return Value.string(this.string());
            case 45: case 48: case 49: case 50: case 51: case 52: case 53: case 54: case 55: case 56: case 57:
                return this.number();
            case 91: return Value.list(this.array(depth));
            case 123: return Value.record(this.record(depth, LoomJSONReader.repeatedShape(preceding)));
            case 110: this.literal('null'); return Value.null;
            case 116: this.literal('true'); return Value.true;
            case 102: this.literal('false'); return Value.false;
            default: throw invalid();
        }
    }

    literal(text) {
        for (let i = 0; i < text.length; i++) this.expect(text.charCodeAt(i));
    }

    beginContainer(depth) {
        if (!(depth > 0)) throw invalid();
        this.next();
        this.skipWhitespace();
    }

    ended(close) {
        this.skipWhitespace();
        if (this.take(close)) return true;
        this.expect(44);
        this.skipWhitespace();
        return !this.strict && this.take(close);
    }

    array(depth) {
        this.beginContainer(depth);
        if (this.take(93)) return [];
        const values = [];
        do {
            const element = this.value(depth - 1, values);
            values.push(element);
        } while (!this.ended(93));
        return values;
    }

    static repeatedShape(values) {
        if (values.length < 2) return null;
        const last = values[values.length - 1], previous = values[values.length - 2];
        const a = last.asRecord, b = previous.asRecord;
        if (a === null || b === null || a.shape !== b.shape || !(a.shape.count <= 64)) return null;
        return a.shape;
    }

    record(depth, shape) {
        this.beginContainer(depth);
        if (this.take(125)) return new LoomRecord();
        const fields = new Map();
        let ordered = [];
        const seen = shape !== null ? new Array(shape.count).fill(false) : null;
        let seenCount = 0;
        const copyFields = from => {
            for (let i = 0; i < from.keys.length; i++) {
                if (seen[i]) fields.set(dictionaryKey(from.keys[i]), [from.keys[i], ordered[i]]);
            }
        };
        do {
            const key = this.string();
            this.skipWhitespace();
            this.expect(58);
            const value = this.value(depth - 1);
            const index = fields.size === 0 && shape !== null ? shape.index(key) : null;
            if (index !== null && shape.keys[index] === key) {
                if (!seen[index]) {
                    if (ordered.length === 0) ordered = new Array(shape.count).fill(Value.null);
                    ordered[index] = value;
                    seen[index] = true;
                    seenCount += 1;
                } else if (this.uniqueKeys) {
                    throw invalid();
                }
            } else {
                if (fields.size === 0 && shape !== null && seenCount !== 0) copyFields(shape);
                const k = dictionaryKey(key);
                if (!fields.has(k)) fields.set(k, [key, value]); else if (this.uniqueKeys) throw invalid();
            }
        } while (!this.ended(125));
        if (fields.size === 0 && shape !== null && seenCount !== 0) {
            if (seenCount === shape.count) return LoomRecord.make(LoomShape.ofSorted(shape.keys), ordered);
            copyFields(shape);
        }
        return new LoomRecord(new Map(fields.values()));
    }

    string() {
        this.expect(34);
        const text = this.text;
        let start = this.cursor;
        let output = null;
        for (;;) {
            const b = this.byte;
            if (b < 0) break;
            if (b === 34) {
                const fragment = text.slice(start, this.cursor);
                this.next();
                return output === null ? fragment : output + fragment;
            } else if (b === 92) {
                if (output === null) output = '';
                output += text.slice(start, this.cursor);
                this.next();
                output += String.fromCodePoint(this.escape());
                start = this.cursor;
            } else if (b < 32) {
                throw invalid();
            } else {
                this.next();
            }
        }
        throw invalid();
    }

    escape() {
        const b = this.byte;
        if (b < 0) throw invalid();
        this.next();
        switch (b) {
            case 34: case 47: case 92: return b;
            case 98: return 0x8;
            case 102: return 0xc;
            case 110: return 0xa;
            case 114: return 0xd;
            case 116: return 0x9;
            case 117: {
                const first = this.hexUnit();
                if (first >= 0xd800 && first <= 0xdbff) {
                    this.expect(92);
                    this.expect(117);
                    const second = this.hexUnit();
                    if (!(second >= 0xdc00 && second <= 0xdfff)) throw invalid();
                    return 0x10000 + ((first - 0xd800) << 10) + second - 0xdc00;
                }
                if (first >= 0xd800 && first <= 0xdfff) throw invalid();
                return first;
            }
            default:
                throw invalid();
        }
    }

    hexUnit() {
        let result = 0;
        for (let i = 0; i < 4; i++) {
            const b = this.byte;
            if (b < 0) throw invalid();
            let digit;
            if (b >= 48 && b <= 57) digit = b - 48;
            else if (b >= 65 && b <= 70) digit = b - 55;
            else if (b >= 97 && b <= 102) digit = b - 87;
            else throw invalid();
            result = (result << 4) | digit;
            this.next();
        }
        return result;
    }

    digits() {
        const start = this.cursor;
        for (;;) {
            const b = this.byte;
            if (b >= 48 && b <= 57) this.next(); else break;
        }
        return this.cursor - start;
    }

    number() {
        const text = this.text;
        const start = this.cursor;
        const negative = this.take(45);
        const significandStart = this.cursor;
        let whole = 0;
        let magnitude = 0;
        if (this.take(48)) {
            whole = 1;
        } else {
            for (;;) {
                const b = this.byte;
                if (!(b >= 48 && b <= 57)) break;
                if (whole < 19) magnitude = magnitude * 10 + (b - 48);
                whole += 1;
                this.next();
            }
        }
        if (!(whole > 0)) throw invalid();
        let fraction = 0;
        if (this.take(46)) {
            fraction = this.digits();
            if (!(fraction > 0)) throw invalid();
        }
        const significandEnd = this.cursor;
        let exponent = 0;
        const hasExponent = this.take(101) || this.take(69);
        if (hasExponent) {
            const negExponent = this.take(45);
            if (!negExponent) this.take(43);
            const exponentStart = this.cursor;
            if (!(this.digits() > 0)) throw invalid();
            const parsed = Number(text.slice(exponentStart, this.cursor));
            exponent = Math.min(parsed, 100000) * (negExponent ? -1 : 1);
        }
        if (fraction === 0 && !hasExponent && whole <= 19) {
            if (magnitude <= MAX_SAFE) return Value.int(negative ? 0 - magnitude : magnitude);
        }
        const token = text.slice(start, this.cursor);
        const scalar = parseDouble(token);
        if (scalar === null || !Number.isFinite(scalar)) throw invalid();
        if (this.strict) return Value.double(scalar);
        if (scalar === 0) return Value.int(0);
        if (Math.trunc(scalar) === scalar) {
            const integer = LoomJSONReader.exactInteger(text.slice(significandStart, significandEnd), negative, whole + fraction, exponent - fraction);
            if (integer !== null) return Value.int(integer);
        }
        return Value.double(scalar);
    }

    static exactInteger(significand, negative, digits, shift) {
        if (!(shift >= -digits && shift <= 19)) return null;
        const kept = digits + Math.min(shift, 0);
        let magnitude = 0;
        let index = 0;
        for (let i = 0; i < significand.length; i++) {
            const b = significand.charCodeAt(i);
            if (b === 46) continue;
            if (index >= kept) {
                if (b !== 48) return null;
            } else {
                magnitude = magnitude * 10 + (b - 48);
                if (magnitude > MAX_SAFE) return null;
            }
            index += 1;
        }
        for (let i = 0; i < Math.max(shift, 0); i++) {
            magnitude *= 10;
            if (magnitude > MAX_SAFE) return null;
        }
        return negative ? 0 - magnitude : magnitude;
    }
}
