import { doubleText, intExactly, parseDouble, parseInt64, utf8Count, utf8Prefix, eq, hashString, hashCombine, ClosedRange } from './swift.js';
import { LoomRecord, installRecord } from './Record.js';
import { LoomRuntimeLimits } from './Limits.js';

export const K = Object.freeze({ null: 0, bool: 1, int: 2, double: 3, string: 4, list: 5, record: 6, spans: 7 });
const NAMES = ['null', 'bool', 'int', 'double', 'string', 'list', 'record', 'spans'];

const smallInts = [];

export class Value {
    constructor(k, v) {
        this.k = k;
        this.v = v;
    }

    static int(i) {
        if (i >= -128 && i < 1024 && Number.isInteger(i)) return smallInts[i + 128];
        return new Value(K.int, i);
    }
    static double(d) { return new Value(K.double, d); }
    static string(s) { return new Value(K.string, s); }
    static list(items) { return items.length === 0 ? EMPTY_LIST : new Value(K.list, items); }
    static bool(b) { return b ? TRUE : FALSE; }
    static record(r) { return new Value(K.record, r instanceof LoomRecord ? r : new LoomRecord(r)); }
    static spans(s) { return new Value(K.spans, s); }

    static from(x) {
        if (x instanceof Value) return x;
        if (x === null || x === undefined) return NULL;
        if (typeof x === 'boolean') return Value.bool(x);
        if (typeof x === 'number') return Number.isSafeInteger(x) ? Value.int(x) : Value.double(x);
        if (typeof x === 'string') return Value.string(x);
        if (Array.isArray(x)) return Value.list(x.map(Value.from));
        if (x instanceof LoomRecord) return Value.record(x);
        if (x instanceof Map) return Value.record(new Map([...x].map(([k, v]) => [k, Value.from(v)])));
        return Value.record(Object.fromEntries(Object.entries(x).map(([k, v]) => [k, Value.from(v)])));
    }

    get kindName() { return NAMES[this.k]; }

    get isNull() { return this.k === K.null; }

    get isTruthy() {
        switch (this.k) {
            case K.null: return false;
            case K.bool: return this.v;
            case K.int: case K.double: return this.v !== 0;
            case K.string: return this.v.length !== 0;
            case K.list: return this.v.length !== 0;
            case K.record: return !this.v.isEmpty;
            case K.spans: return !this.v.isEmpty;
        }
        return false;
    }

    get asDouble() {
        switch (this.k) {
            case K.int: case K.double: return this.v;
            case K.bool: return this.v ? 1 : 0;
            case K.string: return parseDouble(this.v);
            default: return null;
        }
    }

    get asFiniteDouble() {
        const value = this.asDouble;
        return value !== null && Number.isFinite(value) ? value : null;
    }

    get asCoordinate() {
        const value = this.asDouble;
        if (value === null || Number.isNaN(value)) return null;
        return Math.max(-LoomRuntimeLimits.coordinate, Math.min(LoomRuntimeLimits.coordinate, value));
    }

    get asFiniteFloat() {
        const d = this.asFiniteDouble;
        if (d === null) return null;
        const narrowed = Math.fround(d);
        return Number.isFinite(narrowed) ? narrowed : null;
    }

    clampedFloat$in(range) {
        const d = this.asFiniteDouble;
        return d === null ? null : Math.fround(Math.min(Math.max(d, range.lowerBound), range.upperBound));
    }

    clampedFloat$limit(limit) { return this.clampedFloat$in(new ClosedRange(-limit, limit)); }

    get asInt() {
        switch (this.k) {
            case K.int: return this.v;
            case K.double: return Number.isFinite(this.v) && Math.abs(this.v) < 9.2e18 ? intExactly(Math.trunc(this.v)) : null;
            case K.bool: return this.v ? 1 : 0;
            case K.string: return parseInt64(this.v);
            default: return null;
        }
    }

    get asString() { return this.k === K.string ? this.v : null; }
    get asList() { return this.k === K.list ? this.v : null; }
    get asRecord() { return this.k === K.record ? this.v : null; }
    get asBool() { return this.k === K.bool ? this.v : null; }
    get asSpans() { return this.k === K.spans ? this.v : null; }

    get text() {
        switch (this.k) {
            case K.null: return '';
            case K.bool: return this.v ? 'true' : 'false';
            case K.int: return String(this.v);
            case K.double: {
                const d = this.v;
                if (Math.round(d) === d && Math.abs(d) < 9.2e18) {
                    if (Math.abs(d) > Number.MAX_SAFE_INTEGER) return BigInt(d).toString();
                    return String(Math.trunc(d) === 0 ? 0 : Math.trunc(d));
                }
                return doubleText(d);
            }
            case K.string: return this.v;
            case K.spans: return this.v.string;
            case K.list: case K.record: {
                const out = { s: '', budget: LoomRuntimeLimits.stringBytes };
                Value.append(this, out);
                return out.s;
            }
        }
        return '';
    }

    static append(value, out) {
        const emit = s => {
            if (out.budget <= 0) return;
            const n = utf8Count(s);
            if (n <= out.budget) {
                out.s += s;
                out.budget -= n;
            } else {
                out.s += utf8Prefix(s, out.budget);
                out.budget = 0;
            }
        };
        switch (value.k) {
            case K.list: {
                emit('[');
                const l = value.v;
                for (let i = 0; i < l.length; i++) {
                    if (out.budget <= 0) return;
                    if (i > 0) emit(', ');
                    Value.append(l[i], out);
                }
                emit(']');
                break;
            }
            case K.record: {
                emit('{');
                const r = value.v;
                for (let i = 0; i < r.values.length; i++) {
                    if (out.budget <= 0) return;
                    if (i > 0) emit(', ');
                    emit(r.shape.keys[i] + ': ');
                    Value.append(r.values[i], out);
                }
                emit('}');
                break;
            }
            default:
                emit(value.text);
        }
    }

    get recordShapeID() { return this.k === K.record ? this.v.shape.id : null; }
    listElement(i) { return this.k === K.list ? (i < this.v.length ? this.v[i] : NULL) : null; }
    recordField(i) { return this.k === K.record ? (i < this.v.values.length ? this.v.values[i] : NULL) : NULL; }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof Value) || o.k !== this.k) return false;
        switch (this.k) {
            case K.null: return true;
            case K.bool: case K.int: case K.string: return this.v === o.v;
            case K.double: return this.v === o.v;
            case K.list: return eq(this.v, o.v);
            case K.record: return this.v.equals(o.v);
            case K.spans: return this.v.equals(o.v);
        }
        return false;
    }

    hash() {
        let h = hashCombine(0x811c9dc5, this.k);
        switch (this.k) {
            case K.bool: return hashCombine(h, this.v ? 1 : 0);
            case K.int: case K.double: return hashString(String(this.v), h);
            case K.string: return hashString(this.v, h);
            case K.list: for (const x of this.v) h = hashCombine(h, x.hash()); return h;
            case K.record: return hashCombine(h, this.v.hash());
            case K.spans: return hashCombine(h, this.v.cachedHash ?? 0);
        }
        return h;
    }

    get key() {
        switch (this.k) {
            case K.null: return 'n';
            case K.bool: return this.v ? 't' : 'f';
            case K.int: return 'i' + this.v;
            case K.double: return 'd' + (Object.is(this.v, -0) ? '-0' : String(this.v));
            case K.string: return 's' + this.v;
            case K.list: return 'l[' + this.v.map(x => x.key).join(',') + ']';
            case K.record: return 'r{' + this.v.shape.keys.map((k, i) => JSON.stringify(k) + ':' + this.v.values[i].key).join(',') + '}';
            case K.spans: return 'p' + this.v.string + '#' + (this.v.cachedHash ?? 0);
        }
        return '?';
    }

    toString() { return `.${NAMES[this.k]}(${this.k === K.null ? '' : this.text})`; }
}

const NULL = new Value(K.null, null);
const TRUE = new Value(K.bool, true);
const FALSE = new Value(K.bool, false);
const EMPTY_LIST = new Value(K.list, Object.freeze([]));
for (let i = -128; i < 1024; i++) smallInts.push(new Value(K.int, i));
Value.null = NULL;
Value.true = TRUE;
Value.false = FALSE;
Value.emptyList = EMPTY_LIST;
installRecord(Value);

export function finiteDouble(list, index) { return index >= 0 && index < list.length ? list[index].asFiniteDouble : null; }
export function finiteFloat(list, index) { return index >= 0 && index < list.length ? list[index].asFiniteFloat : null; }
export function clampedFloatAt$in(list, index, range) { return index >= 0 && index < list.length ? list[index].clampedFloat$in(range) : null; }
export function clampedFloatAt$limit(list, index, limit) { return clampedFloatAt$in(list, index, new ClosedRange(-limit, limit)); }

export class SlotSet {
    constructor(slot) {
        this.set = new Set();
        if (slot !== undefined) this.insert(slot);
    }
    static get empty() { return new SlotSet(); }
    clone() { const s = new SlotSet(); s.set = new Set(this.set); return s; }
    get isEmpty() { return this.set.size === 0; }
    insert(slot) { if (slot >= 0) this.set.add(slot); }
    contains(slot) { return this.set.has(slot); }
    formUnion(other) { for (const s of other.set) this.set.add(s); }
    intersects(other) {
        const [a, b] = this.set.size <= other.set.size ? [this.set, other.set] : [other.set, this.set];
        for (const s of a) if (b.has(s)) return true;
        return false;
    }
    subtracting(other) { const out = new SlotSet(); for (const s of this.set) if (!other.set.has(s)) out.set.add(s); return out; }
    isOnly(slot) { return slot >= 0 && this.set.size === 1 && this.set.has(slot); }
    get slots() { return [...this.set].sort((a, b) => a - b); }
    equals(o) { if (!(o instanceof SlotSet) || o.set.size !== this.set.size) return false; for (const s of this.set) if (!o.set.has(s)) return false; return true; }
    hash() { let h = 0; for (const s of this.set) h ^= Math.imul(s + 1, 0x9e3779b1); return h >>> 0; }
}
