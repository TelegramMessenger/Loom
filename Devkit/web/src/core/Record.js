import { compareStrings, eq, hashString, hashCombine } from './swift.js';

let ValueClass = null;
const NULL = () => ValueClass.null;
export function installRecord(Value) { ValueClass = Value; }

export class LoomShape {
    constructor(id, keys) {
        this.id = id;
        this.keys = keys;
        this.keysHash = hashString(keys.join('\u0000'));
        this.lookup = null;
        if (keys.length > LoomShape.linearLimit) {
            this.lookup = new Map();
            keys.forEach((k, i) => this.lookup.set(k, i));
        }
    }

    get count() { return this.keys.length; }

    index(key) {
        if (this.lookup) return this.lookup.get(key) ?? null;
        const keys = this.keys;
        for (let i = 0; i < keys.length; i++) if (keys[i] === key) return i;
        return null;
    }

    static detached(sortedKeys) { return sortedKeys.length === 0 ? LoomShape.empty : new LoomShape(0xffffffff, sortedKeys); }

    static ofSorted(keys) {
        if (keys.length === 0) return LoomShape.empty;
        const id = keys.join('\u0000');
        let s = table.get(id);
        if (s) return s;
        s = new LoomShape(nextId++, keys.slice());
        if (table.size < LoomShape.internLimit) table.set(id, s);
        return s;
    }

    static of(keys) {
        if (keys.length < 2) return LoomShape.ofSorted(keys);
        const sorted = keys.slice().sort(compareStrings);
        let count = 1;
        for (let i = 1; i < sorted.length; i++) {
            if (sorted[i] !== sorted[count - 1]) {
                if (count !== i) sorted[count] = sorted[i];
                count++;
            }
        }
        sorted.length = count;
        return LoomShape.ofSorted(sorted);
    }

    static builder(keys) { return new LoomShapeBuilder(keys); }

    inserting(key) {
        let at = 0;
        while (at < this.keys.length && compareStrings(this.keys[at], key) < 0) at++;
        const k = this.keys.slice();
        k.splice(at, 0, key);
        return { shape: LoomShape.ofSorted(k), at };
    }

    removing(i) {
        const k = this.keys.slice();
        k.splice(i, 1);
        return LoomShape.ofSorted(k);
    }
}
LoomShape.linearLimit = 12;
LoomShape.internLimit = 1 << 14;
LoomShape.empty = new LoomShape(1, []);
const table = new Map([['', LoomShape.empty]]);
let nextId = 2;

export class LoomShapeBuilder {
    constructor(keys) {
        const literal = new LoomRecordLiteral(keys);
        this.shape = literal.shape;
        this.source = literal.source;
        this.identity = literal.isPlain;
    }
    make(...values) {
        const list = values.length === 1 && Array.isArray(values[0]) ? values[0] : values;
        return ValueClass.record(this.record(list));
    }
    record(values) {
        if (this.identity && values.length === this.shape.count) return LoomRecord.make(this.shape, values.slice());
        return LoomRecord.make(this.shape, LoomRecordLiteral.permuted(values, 0, this.source));
    }
}

export class LoomRecordLiteral {
    constructor(keys) {
        this.keys = keys;
        const shape = LoomShape.of(keys);
        this.shape = shape;
        if (eq(keys, shape.keys)) {
            this.source = keys.map((_, i) => i);
            this.isPlain = true;
            return;
        }
        const source = new Array(shape.count).fill(-1);
        keys.forEach((k, i) => {
            const index = shape.index(k);
            if (index !== null) source[index] = i;
        });
        this.source = source;
        this.isPlain = false;
    }

    static permuted(values, base, source) {
        const out = new Array(source.length);
        const end = values.length;
        for (let j = 0; j < source.length; j++) {
            const i = base + source[j];
            out[j] = i < end && i >= base ? values[i] : NULL();
        }
        return out;
    }

    make(values, base) {
        const shape = this.shape;
        if (this.isPlain) {
            if (base === 0 && values.length === shape.count) return LoomRecord.make(shape, Array.from(values));
            const end = Math.min(values.length, base + shape.count);
            return LoomRecord.make(shape, base < end ? Array.prototype.slice.call(values, base, end) : []);
        }
        return LoomRecord.make(shape, LoomRecordLiteral.permuted(values, base, this.source));
    }

    equals(o) { return o instanceof LoomRecordLiteral && eq(this.keys, o.keys); }
    hash() { return hashString(this.keys.join('\u0000')); }
}

export class LoomFieldSite {
    constructor(name) {
        this.name = name;
        this.cacheShape = 0;
        this.cacheIndex = -1;
    }
    static make(name) { return new LoomFieldSite(name); }

    read(r) {
        if (this.cacheShape === r.shape.id) {
            const i = this.cacheIndex;
            return i >= 0 && i < r.values.length ? r.values[i] : NULL();
        }
        return this.miss(r);
    }

    readValue(value) {
        const r = value.asRecord;
        if (r === null) return null;
        return this.read(r);
    }

    miss(r) {
        const shape = r.shape;
        const index = shape.index(this.name);
        if (shape.id !== 0xffffffff) {
            this.cacheShape = shape.id;
            this.cacheIndex = index ?? -1;
        }
        return index === null ? NULL() : r.values[index];
    }

    equals(o) { return o instanceof LoomFieldSite && o.name === this.name; }
    hash() { return hashString(this.name); }
}

export class LoomRecord {
    constructor(dictionary) {
        this.shape = LoomShape.empty;
        this.values = [];
        if (dictionary == null) return;
        const entries = dictionary instanceof Map ? [...dictionary] : Object.entries(dictionary);
        if (entries.length === 0) return;
        entries.sort((a, b) => compareStrings(a[0], b[0]));
        this.shape = LoomShape.ofSorted(entries.map(e => e[0]));
        this.values = entries.map(e => e[1]);
    }

    static make(shape, values) {
        if (values.length !== shape.count) throw new Error('LoomRecord: values do not match shape');
        const r = new LoomRecord();
        r.shape = shape;
        r.values = values;
        return r;
    }

    static pairs(pairs) {
        if (pairs.length === 0) return new LoomRecord();
        const shape = LoomShape.of(pairs.map(p => p[0]));
        const values = shape.keys.map(key => {
            for (let i = pairs.length - 1; i >= 0; i--) if (pairs[i][0] === key) return pairs[i][1];
            return NULL();
        });
        return LoomRecord.make(shape, values);
    }

    clone() { return LoomRecord.make(this.shape, this.values.slice()); }

    get count() { return this.values.length; }
    get isEmpty() { return this.values.length === 0; }
    get keys() { return this.shape.keys; }

    get(key) {
        const i = this.shape.index(key);
        return i === null ? null : this.values[i];
    }
    has(key) { return this.shape.index(key) !== null; }

    set(key, value) {
        const i = this.shape.index(key);
        if (i !== null) {
            if (value != null) {
                this.values[i] = value;
            } else {
                this.shape = this.shape.removing(i);
                this.values.splice(i, 1);
            }
        } else if (value != null) {
            const { shape, at } = this.shape.inserting(key);
            this.shape = shape;
            this.values.splice(at, 0, value);
        }
    }

    takeList(index) {
        if (index < 0 || index >= this.values.length) return null;
        const value = this.values[index];
        const list = value.asList;
        if (list === null) return null;
        this.values[index] = NULL();
        return list;
    }

    putValue(value, index) { this.values[index] = value; }

    get dictionary() {
        const d = new Map();
        this.shape.keys.forEach((k, i) => d.set(k, this.values[i]));
        return d;
    }

    merging(other, combine) {
        const r = this.clone();
        const entries = other instanceof LoomRecord ? [...other] : other instanceof Map ? [...other] : Object.entries(other);
        for (const [k, v] of entries) {
            if (combine) {
                const old = r.get(k);
                r.set(k, old === null ? v : combine(old, v));
            } else {
                r.set(k, v);
            }
        }
        return r;
    }

    *[Symbol.iterator]() {
        for (let i = 0; i < this.values.length; i++) yield [this.shape.keys[i], this.values[i]];
    }

    sameStorage(other) { return this.shape === other.shape && this.values === other.values; }

    equals(o) {
        if (!(o instanceof LoomRecord)) return false;
        if (!(this.shape === o.shape || (this.shape.id !== 0xffffffff && this.shape.id === o.shape.id) || eq(this.shape.keys, o.shape.keys))) return false;
        return eq(this.values, o.values);
    }

    hash() {
        let h = this.shape.keysHash;
        for (const v of this.values) h = hashCombine(h, v.hash());
        return h;
    }
}
