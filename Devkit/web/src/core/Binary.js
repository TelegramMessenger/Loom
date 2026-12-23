import { Int32, compareStrings, characters, characterCount, utf8 as utf8Bytes } from './swift.js';
import { Value, K } from './Value.js';
import { LoomRecord, LoomShape, LoomRecordLiteral, LoomFieldSite } from './Record.js';
import { LoomRuntimeLimits } from './Limits.js';
import { Expr, Instr, UnaryOp, BinaryOp, Builtin, EachOp } from './Expr.js';
import { LoomVector, VectorLimits } from './Vector.js';
import { LoomTimerKind, LoomTimerTarget } from './ActionTimers.js';
import { Document, NodeKind, PropKey, PropValue, Prop, NodeChildren, Node, StateSlot, ActionOp, Action, Handler, Source, LoomAwaitBranch } from './Document.js';

export class DecodeError extends Error {
    constructor(message, offset) {
        super(message);
        this.name = 'DecodeError';
        this.offset = offset;
    }
    get description() { return `loom decode error at ${this.offset}: ${this.message}`; }
    toString() { return this.description; }
}

export class DecodeLimits {
    constructor() {
        this.maxBytes = 16 << 20;
        this.maxNodes = 200_000;
        this.maxExprs = 200_000;
        this.maxInstrs = 64;
        this.maxStrings = 200_000;
        this.maxCollection = 100_000;
        this.maxDepth = 64;
        this.maxShapes = 16_384;
        const app = VectorLimits.app;
        this.vectors = typeof app.clone === 'function' ? app.clone() : app;
    }

    static get bundled() {
        const limits = new DecodeLimits();
        limits.maxDepth = 128;
        return limits;
    }

    clone() {
        const c = new DecodeLimits();
        Object.assign(c, this);
        c.vectors = typeof this.vectors.clone === 'function' ? this.vectors.clone() : this.vectors;
        return c;
    }

    equals(o) {
        return o instanceof DecodeLimits && o.maxBytes === this.maxBytes && o.maxNodes === this.maxNodes && o.maxExprs === this.maxExprs
            && o.maxInstrs === this.maxInstrs && o.maxStrings === this.maxStrings && o.maxCollection === this.maxCollection
            && o.maxDepth === this.maxDepth && o.maxShapes === this.maxShapes
            && (o.vectors === this.vectors || (typeof this.vectors.equals === 'function' && this.vectors.equals(o.vectors)));
    }
}

const TWO32 = 4294967296;
const MAX_SAFE_BIG = BigInt(Number.MAX_SAFE_INTEGER);
const f64 = new DataView(new ArrayBuffer(8));

function isASCIIString(s) {
    for (let i = 0; i < s.length; i++) if (s.charCodeAt(i) >= 0x80) return false;
    return true;
}

export class Writer {
    constructor() {
        this.bytes = [];
        this.strings = new Map();
        this.stringList = [];
        this.shapes = new Map();
        this.shapeKeyIndices = [];
        this.shaped = true;
        this.requiresVersion7 = false;
        this.requiresVersion8 = false;
        this.requiresVersion9 = false;
        this.requiresVersion10 = false;
    }

    u8(v) { this.bytes.push(v & 0xff); }

    propKey(key) {
        const raw = key.rawValue;
        this.u8(raw & 0xff);
        const high = (raw >> 8) & 0xff;
        if (high !== 0) this.requiresVersion9 = true;
        return (high << PropKey.valueTagBits) & 0xff;
    }

    intern(s) {
        let index = this.strings.get(s);
        if (index === undefined) {
            index = this.stringList.length;
            this.stringList.push(s);
            this.strings.set(s, index);
        }
        return index;
    }

    shape(s) {
        const known = this.shapes.get(s);
        if (known !== undefined) {
            this.uint(known);
            return;
        }
        const indices = [];
        for (const k of s.keys) indices.push(this.intern(k));
        const i = this.shapeKeyIndices.length;
        this.shapes.set(s, i);
        this.shapeKeyIndices.push(indices);
        this.uint(i);
    }

    varint(v) {
        const bytes = this.bytes;
        if (typeof v === 'bigint') {
            while (v >= 0x80n) {
                bytes.push(Number(v & 0x7fn) | 0x80);
                v >>= 7n;
            }
            bytes.push(Number(v));
            return;
        }
        while (v >= 0x80) {
            bytes.push((v % 128) | 0x80);
            v = Math.floor(v / 128);
        }
        bytes.push(v);
    }

    uint(v) { this.varint(Math.max(0, v)); }

    sint(v) {
        if (typeof v === 'number' && Math.abs(v) < 2 ** 52) {
            this.varint(v >= 0 ? v * 2 : -v * 2 - 1);
            return;
        }
        const b = BigInt(v);
        this.varint(b >= 0n ? b << 1n : ((-b) << 1n) - 1n);
    }

    string(s) { this.uint(this.intern(s)); }

    double(d) {
        f64.setFloat64(0, d, true);
        for (let i = 0; i < 8; i++) this.bytes.push(f64.getUint8(i));
    }

    value(v) {
        switch (v.k) {
            case K.null: this.u8(0); break;
            case K.bool: this.u8(v.v ? 2 : 1); break;
            case K.int: this.u8(3); this.sint(v.v); break;
            case K.double: this.u8(4); this.double(v.v); break;
            case K.string: this.u8(5); this.string(v.v); break;
            case K.list: {
                const l = v.v;
                this.u8(6);
                this.uint(l.length);
                for (const e of l) this.value(e);
                break;
            }
            case K.record: {
                const r = v.v;
                if (r.isEmpty || !this.shaped) {
                    this.u8(7);
                    this.uint(r.count);
                    for (const [k, x] of r) {
                        this.string(k);
                        this.value(x);
                    }
                } else {
                    this.u8(8);
                    this.shape(r.shape);
                    for (const x of r.values) this.value(x);
                }
                break;
            }
            case K.spans:
                this.value(v.v.asValueList());
                break;
        }
    }
}

const fatalUTF8 = new TextDecoder('utf-8', { fatal: true });
const plainUTF8 = new TextDecoder('utf-8');

export class Reader {
    constructor(bytes, limits) {
        this.bytes = bytes;
        this.pos = 0;
        this.version = 1;
        this.strings = [];
        this.shapes = [];
        this.limits = limits;
        this.depth = 0;
        this.remainingValues = LoomRuntimeLimits.valueNodes;
        this.remainingInstructions = LoomRuntimeLimits.valueNodes;
        this.internsShapes = true;
        this.literals = new Map();
    }

    clone() {
        const r = new Reader(this.bytes, this.limits);
        r.pos = this.pos;
        r.version = this.version;
        r.strings = this.strings.slice();
        r.shapes = this.shapes.slice();
        r.depth = this.depth;
        r.remainingValues = this.remainingValues;
        r.remainingInstructions = this.remainingInstructions;
        r.internsShapes = this.internsShapes;
        r.literals = new Map(this.literals);
        return r;
    }

    fail(m) { return new DecodeError(m, this.pos); }

    static isASCII(bytes, start, end) {
        let bits = 0;
        for (let i = start; i < end; i++) bits |= bytes[i];
        return bits < 0x80;
    }

    chargeInstructions(count) {
        if (!(count <= this.remainingInstructions)) throw this.fail('too many instructions');
        this.remainingInstructions -= count;
    }

    u8() {
        if (!(this.pos < this.bytes.length)) throw this.fail('unexpected end');
        return this.bytes[this.pos++];
    }

    varint() {
        const pos = this.pos;
        if (pos < this.bytes.length) {
            const b = this.bytes[pos];
            if (b < 0x80) {
                this.pos = pos + 1;
                return b;
            }
        }
        return this.readVarintSlow();
    }

    readVarintSlow() {
        let result = 0;
        let big = null;
        let shift = 0;
        while (true) {
            const b = this.u8();
            if (shift === 63 && b > 1) throw this.fail('varint overflow');
            if (big === null && shift < 49) {
                result += (b & 0x7f) * 2 ** shift;
            } else {
                if (big === null) big = BigInt(result);
                big |= BigInt(b & 0x7f) << BigInt(shift);
            }
            if ((b & 0x80) === 0) {
                if (big === null) return result;
                return big <= MAX_SAFE_BIG ? Number(big) : big;
            }
            shift += 7;
            if (shift > 63) throw this.fail('varint too long');
        }
    }

    overLimit(value, max) { return this.fail(`value ${value} over limit ${max}`); }

    uint(max = Int32.max) {
        const v = this.varint();
        if (!(max >= 0 && v <= max)) throw this.overLimit(v, max);
        return Number(v);
    }

    sint() {
        const v = this.sint64();
        if (typeof v === 'bigint') throw this.fail(`integer ${v} out of range`);
        return v;
    }

    sint64() {
        const v = this.varint();
        if (typeof v === 'number') {
            const half = Math.floor(v / 2);
            return v % 2 === 1 ? -half - 1 : half;
        }
        const r = (v & 1n) === 1n ? -(v >> 1n) - 1n : v >> 1n;
        return r <= MAX_SAFE_BIG && r >= -MAX_SAFE_BIG ? Number(r) : r;
    }

    index32(count) {
        const v = this.uint();
        if (!(v < count)) throw this.fail(`index ${v} out of range ${count}`);
        return v;
    }

    string() {
        const i = this.uint();
        if (!(i < this.strings.length)) throw this.fail(`string index ${i}`);
        return this.strings[i];
    }

    literal(keys) {
        const key = JSON.stringify(keys);
        const known = this.literals.get(key);
        if (known !== undefined) return known;
        const l = new LoomRecordLiteral(keys);
        this.literals.set(key, l);
        return l;
    }

    shape() {
        const i = this.uint();
        if (!(i < this.shapes.length)) throw this.fail(`shape index ${i}`);
        return this.shapes[i];
    }

    shapeTable() {
        const count = this.uint(this.limits.maxShapes);
        let keysLeft = this.limits.maxStrings;
        for (let s = 0; s < count; s++) {
            const n = this.uint(this.limits.maxCollection);
            keysLeft -= n;
            if (!(n > 0 && keysLeft >= 0)) throw this.fail('bad shape');
            const keys = [];
            for (let j = 0; j < n; j++) {
                const k = this.string();
                if (keys.length > 0 && !(compareStrings(keys[keys.length - 1], k) < 0)) throw this.fail('shape keys not sorted');
                keys.push(k);
            }
            this.shapes.push(this.internsShapes ? LoomShape.ofSorted(keys) : LoomShape.detached(keys));
        }
    }

    double() {
        if (!(this.pos + 8 <= this.bytes.length)) throw this.fail('unexpected end');
        for (let i = 0; i < 8; i++) f64.setUint8(i, this.bytes[this.pos + i]);
        this.pos += 8;
        return f64.getFloat64(0, true);
    }

    value() {
        if (!(this.remainingValues > 0)) throw this.fail('too many constant values');
        this.remainingValues -= 1;
        this.depth += 1;
        try {
            if (!(this.depth <= this.limits.maxDepth)) throw this.fail('value too deep');
            switch (this.u8()) {
                case 0: return Value.null;
                case 1: return Value.false;
                case 2: return Value.true;
                case 3: {
                    const v = this.sint64();
                    return typeof v === 'number' ? Value.int(v) : Value.double(Number(v));
                }
                case 4: return Value.double(this.double());
                case 5: return Value.string(this.string());
                case 6: {
                    const n = this.uint(this.limits.maxCollection);
                    const l = [];
                    for (let i = 0; i < n; i++) l.push(this.value());
                    return Value.list(l);
                }
                case 7: {
                    const n = this.uint(this.limits.maxCollection);
                    const r = new Map();
                    for (let i = 0; i < n; i++) {
                        const k = this.string();
                        r.set(k, this.value());
                    }
                    return Value.record(new LoomRecord(r));
                }
                case 8: {
                    const shape = this.shape();
                    const l = [];
                    for (let i = 0; i < shape.count; i++) l.push(this.value());
                    return Value.record(LoomRecord.make(shape, l));
                }
                default: throw this.fail('bad value tag');
            }
        } finally {
            this.depth -= 1;
        }
    }
}

class RecentPropLists {
    constructor() { this.buckets = []; }

    bucket(reader, start) {
        const bytes = reader.bytes;
        if (!(bytes.length - start >= 4)) return null;
        const prefix = bytes[start] | (bytes[start + 1] << 8) | (bytes[start + 2] << 16) | (bytes[start + 3] << 24);
        return Math.imul(prefix, 0x9e3779b9) >>> 26;
    }

    read(reader, start, bucket) {
        if (this.buckets.length === 0) return null;
        const entry = this.buckets[bucket];
        if (entry === null || !(entry.constantValues <= reader.remainingValues) || !(entry.length <= reader.bytes.length - start)) return null;
        const bytes = reader.bytes;
        for (let i = 0; i < entry.length; i++) if (bytes[start + i] !== bytes[entry.start + i]) return null;
        reader.remainingValues -= entry.constantValues;
        reader.pos = start + entry.length;
        return entry.props;
    }

    remember(props, start, length, constantValues, bucket) {
        if (!(length <= RecentPropLists.maximumLength)) return;
        if (this.buckets.length === 0) this.buckets = new Array(RecentPropLists.bucketCount).fill(null);
        this.buckets[bucket] = { start, length, constantValues, props };
    }
}
RecentPropLists.minimumNodes = 256;
RecentPropLists.minimumMatches = 8;
RecentPropLists.bucketCount = 64;
RecentPropLists.maximumLength = 128;

export class PropListPool {
    constructor(nodes) {
        let size = 16;
        while (size < nodes * 2) size *= 2;
        this.table = new Int32Array(size);
        this.entries = [];
        this.mask = size - 1;
    }

    share(bytes, start, end, ref) {
        let lo = 0x84222325, hi = 0xcbf29ce4;
        for (let i = start; i < end; i++) {
            lo = (lo ^ bytes[i]) >>> 0;
            const p = lo * 0x1b3;
            hi = (Math.imul(hi, 0x1b3) + Math.floor(p / TWO32) + (lo << 8)) >>> 0;
            lo = p >>> 0;
        }
        const length = end - start;
        let slot = (lo ^ ((lo >>> 29) | (hi << 3))) & this.mask;
        let probes = 0;
        while (true) {
            const index = this.table[slot];
            if (index === 0) break;
            const entry = this.entries[index - 1];
            if (entry.lo === lo && entry.hi === hi && entry.end - entry.start === length && PropListPool.same(bytes, entry.start, start, length)) {
                ref.props = entry.props;
                return true;
            }
            probes += 1;
            if (!(probes < PropListPool.probeLimit)) return false;
            slot = (slot + 1) & this.mask;
        }
        if (!(this.entries.length < this.table.length / 2)) return false;
        this.entries.push({ start, end, lo, hi, props: ref.props });
        this.table[slot] = this.entries.length;
        return false;
    }

    static same(bytes, a, b, length) {
        for (let i = 0; i < length; i++) if (bytes[a + i] !== bytes[b + i]) return false;
        return true;
    }
}
PropListPool.probeLimit = 16;

export class BinaryPrefix {
    constructor(reader) { this.reader = reader; }
    get encodedByteCount() { return this.reader.bytes.length; }
}

export class Summary {
    constructor(title, state, functions) {
        this.title = title;
        this.state = state;
        this.functions = functions;
    }
    equals(o) {
        return o instanceof Summary && o.title === this.title && o.state.length === this.state.length && o.state.every((s, i) => s === this.state[i])
            && o.functions.length === this.functions.length && o.functions.every((s, i) => s === this.functions[i]);
    }
}

function toBytes(data) {
    if (data instanceof Uint8Array) return data;
    if (data instanceof ArrayBuffer) return new Uint8Array(data);
    if (ArrayBuffer.isView(data)) return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    return Uint8Array.from(data);
}

const letterRE = /^\p{Alphabetic}/u;
const numberRE = /^\p{N}/u;

function encoded() { return this.encoded$formatVersion(Document.formatVersion); }

function encoded$formatVersion(requested) {
    const body = new Writer();
    const version = requested;
    body.shaped = version >= 6;
    body.string(this.title);
    body.uint(this.state.length);
    for (const s of this.state) {
        body.string(s.name);
        body.value(s.initial);
    }
    if (version >= 2) {
        body.uint(this.functions.length);
        for (const f of this.functions) body.string(f);
    }
    body.uint(this.exprs.length);
    for (const e of this.exprs) {
        body.uint(e.code.length);
        for (const i of e.code) encodeInstr(i, body);
    }
    body.uint(this.actions.length);
    for (const a of this.actions) encodeOps(a.ops, body);
    body.uint(this.nodes.length);
    for (const n of this.nodes) {
        body.u8(n.kind.rawValue);
        body.u8(n.locals);
        body.uint(n.props.length);
        for (const p of n.props) {
            const keyHigh = body.propKey(p.key);
            const v = p.value;
            switch (v.$) {
                case 'constant': body.u8(keyHigh); body.value(v._0); break;
                case 'expr': body.u8(keyHigh | 1); body.uint(v._0); break;
                case 'binding': body.u8(keyHigh | 2); body.uint(v._0); break;
                case 'action': body.u8(keyHigh | 3); body.uint(v._0); break;
            }
        }
        body.uint(n.children.count);
        for (const c of n.children) body.uint(c);
    }
    body.uint(this.root);
    if (version >= 3) {
        body.uint(this.handlers.length);
        for (const h of this.handlers) {
            body.string(h.name);
            body.uint(h.parameters);
            body.uint(h.action);
        }
    }
    if (version >= 4) {
        body.uint(this.sources.length);
        for (const s of this.sources) {
            body.uint(s.slot);
            body.uint(s.function);
            body.uint(s.args.length);
            for (const a of s.args) body.uint(a);
        }
        body.value(Value.record(this.meta));
    }
    let written = version === 10 && !body.requiresVersion10 ? 9 : version;
    if (written === 9 && !body.requiresVersion9) written = 8;
    if (written === 8 && !body.requiresVersion8) written = 7;
    if (written === 7 && !body.requiresVersion7 && !this.hasAsyncActions) written = 6;
    if (written === 6 && body.shapeKeyIndices.length === 0) written = this.vectors.length === 0 ? 4 : 5;
    if (written >= 5) {
        body.uint(this.vectors.length);
        for (const v of this.vectors) LoomVector.encode$_$_$VectorContent(v.content, body);
    }
    if (written >= 7) {
        const exclusiveIndices = [];
        this.actions.forEach((a, i) => { if (a.exclusive) exclusiveIndices.push(i); });
        if (exclusiveIndices.length !== 0) {
            body.uint(exclusiveIndices.length);
            for (const i of exclusiveIndices) body.uint(i);
        }
    }
    const out = new Writer();
    out.bytes = Document.magic.slice();
    out.u8(written & 0xff);
    out.u8(written >> 8);
    out.uint(body.stringList.length);
    for (const s of body.stringList) {
        if (isASCIIString(s)) {
            out.uint(s.length);
            for (let i = 0; i < s.length; i++) out.bytes.push(s.charCodeAt(i));
        } else {
            const b = utf8Bytes(s);
            out.uint(b.length);
            for (const x of b) out.bytes.push(x);
        }
    }
    if (written >= 6) {
        out.uint(body.shapeKeyIndices.length);
        for (const indices of body.shapeKeyIndices) {
            out.uint(indices.length);
            for (const index of indices) out.uint(index);
        }
    }
    const result = new Uint8Array(out.bytes.length + body.bytes.length);
    result.set(out.bytes, 0);
    result.set(body.bytes, out.bytes.length);
    return result;
}

function encodeInstr(i, w) {
    switch (i.$) {
        case 'push': w.u8(0); w.value(i._0); break;
        case 'slot': w.u8(1); w.uint(i._0); break;
        case 'local': w.u8(2); w.uint(i._0); break;
        case 'field': w.u8(3); w.string(i._0.name); break;
        case 'index': w.u8(4); break;
        case 'unary': w.u8(5); w.u8(i._0.rawValue); break;
        case 'binary': w.u8(6); w.u8(i._0.rawValue); break;
        case 'jump': w.u8(7); w.uint(i._0); break;
        case 'jumpIfFalse': w.u8(8); w.uint(i._0); break;
        case 'shortCircuit': w.requiresVersion10 = true; w.u8(18); w.u8(i._0.rawValue); w.uint(i._1); break;
        case 'call': {
            const fn = i._0;
            if (fn.requiresVersion7) w.requiresVersion7 = true;
            if (fn.requiresVersion8) w.requiresVersion8 = true;
            w.u8(9); w.u8(fn.rawValue); w.u8(i._1);
            break;
        }
        case 'host': w.u8(13); w.uint(i._0); w.u8(i._1); break;
        case 'apply': w.u8(14); w.uint(i._0); w.u8(i._1); break;
        case 'each':
            if (i._0 === EachOp.groupBy) w.requiresVersion7 = true;
            w.u8(15); w.u8(i._0.rawValue); w.uint(i._1); w.u8(i._2);
            break;
        case 'frame': w.requiresVersion8 = true; w.u8(16); w.u8(i._0); break;
        case 'store': w.requiresVersion8 = true; w.u8(17); w.u8(i._0); break;
        case 'localField': case 'localIndex': break;
        case 'concat': w.u8(10); w.uint(i._0); break;
        case 'makeList': w.u8(11); w.uint(i._0); break;
        case 'makeRecord':
            w.u8(12); w.uint(i._0.keys.length);
            for (const k of i._0.keys) w.string(k);
            break;
    }
}

function encodeIndex(w, index) { w.uint(index < 0 ? 0 : index + 1); }

function encodeOps(ops, w) {
    w.uint(ops.length);
    for (const op of ops) {
        switch (op.$) {
            case 'set': w.u8(0); w.uint(op.slot); w.uint(op.expr); break;
            case 'append': w.u8(1); w.uint(op.slot); w.uint(op.expr); break;
            case 'remove': w.u8(2); w.uint(op.slot); w.uint(op.index); break;
            case 'toggle': w.u8(3); w.uint(op.slot); break;
            case 'emit':
                w.u8(4); w.string(op.name); w.uint(op.args.length);
                for (const a of op.args) w.uint(a);
                break;
            case 'setField': w.u8(5); w.uint(op.slot); w.uint(op.index); w.string(op.field); w.uint(op.expr); break;
            case 'animate': w.u8(6); w.uint(op.duration); encodeOps(op.ops, w); break;
            case 'ifElse': w.u8(7); w.uint(op.cond); encodeOps(op.then, w); encodeOps(op.otherwise, w); break;
            case 'host':
                w.u8(8); w.uint(op.function); w.uint(op.args.length);
                for (const a of op.args) w.uint(a);
                break;
            case 'bind': w.u8(9); w.uint(op.expr); break;
            case 'setLocal': w.u8(10); w.uint(op.index); w.uint(op.expr); break;
            case 'setIndex': w.u8(11); w.uint(op.slot); w.uint(op.index); w.uint(op.expr); break;
            case 'timer': {
                w.requiresVersion7 = true;
                w.u8(12); w.u8(op.kind.rawValue); w.uint(op.delay);
                if (op.key !== null) w.uint(op.key + 1); else w.uint(0);
                const target = op.target;
                switch (target.$) {
                    case 'discard': w.u8(0); break;
                    case 'bind': w.u8(1); break;
                    case 'local': w.u8(2); w.uint(target._0); break;
                    case 'state': w.u8(3); w.uint(target._0); break;
                }
                encodeOps(op.ops, w);
                break;
            }
            case 'cancelTimer':
                w.requiresVersion7 = true;
                w.u8(13); w.uint(op.expr);
                break;
            case 'awaitHost':
                w.u8(14);
                w.uint(op.function);
                w.uint(op.args.length);
                for (const a of op.args) w.uint(a);
                encodeIndex(w, op.timeout);
                encodeIndex(w, op.resultLocal);
                encodeIndex(w, op.resume);
                encodeIndex(w, op.catchLocal);
                encodeIndex(w, op.onError);
                break;
            case 'jump':
                w.u8(15);
                w.uint(op.action);
                break;
            case 'awaitGroup':
                w.requiresVersion8 = true;
                w.u8(16); w.u8(op.race ? 1 : 0); w.uint(op.branches.length);
                for (const branch of op.branches) {
                    w.uint(branch.function); w.uint(branch.args.length);
                    for (const arg of branch.args) w.uint(arg);
                }
                for (const index of [op.timeout, op.resultLocal, op.resume, op.catchLocal, op.onError]) encodeIndex(w, index);
                break;
        }
    }
}

function encode(x, w) {
    if (Array.isArray(x)) encodeOps(x, w);
    else encodeInstr(x, w);
}

function init$data$limits(data, limits = new DecodeLimits()) {
    return init$binaryPrefix(prepareBinaryPrefix(data, limits));
}

function summary(data, limits = new DecodeLimits()) {
    const r = prepareBinaryPrefix(data, limits).reader.clone();
    r.internsShapes = false;
    if (r.version >= 6) r.shapeTable();
    const title = r.string();
    const stateCount = r.uint(4096);
    const state = [];
    for (let i = 0; i < stateCount; i++) {
        state.push(r.string());
        r.value();
    }
    const functions = [];
    if (r.version >= 2) {
        const functionCount = r.uint(1024);
        for (let i = 0; i < functionCount; i++) {
            const name = r.string();
            if (!validName(name, 128, true)) throw r.fail('bad function name');
            functions.push(name);
        }
    }
    return new Summary(title, state, functions);
}

function prepareBinaryPrefix(data, limits = new DecodeLimits()) {
    const bytes = toBytes(data);
    if (!(bytes.length <= limits.maxBytes)) throw new DecodeError('too large', 0);
    const r = new Reader(bytes, limits);
    const magic = Document.magic;
    if (!(r.bytes.length >= 6 && r.bytes[0] === magic[0] && r.bytes[1] === magic[1] && r.bytes[2] === magic[2] && r.bytes[3] === magic[3])) throw r.fail('bad magic');
    r.pos = 4;
    const version = r.u8() | (r.u8() << 8);
    if (!(version >= 1 && version <= Document.formatVersion)) throw r.fail(`unsupported version ${version}`);
    r.version = version;
    const stringCount = r.uint(limits.maxStrings);
    for (let n = 0; n < stringCount; n++) {
        const len = r.uint(Math.min(r.bytes.length, LoomRuntimeLimits.stringBytes));
        if (!(len <= r.bytes.length - r.pos)) throw r.fail('string past end');
        const start = r.pos, end = r.pos + len;
        let s;
        if (Reader.isASCII(r.bytes, start, end)) {
            s = len <= 64 ? String.fromCharCode.apply(null, r.bytes.subarray(start, end)) : plainUTF8.decode(r.bytes.subarray(start, end));
        } else if (len >= 3 && r.bytes[start] === 0xef && r.bytes[start + 1] === 0xbb && r.bytes[start + 2] === 0xbf) {
            try { s = fatalUTF8.decode(r.bytes.subarray(start, end)); } catch { throw r.fail('bad utf8'); }
        } else {
            try { s = fatalUTF8.decode(r.bytes.subarray(start, end)); } catch { throw r.fail('bad utf8'); }
        }
        r.pos += len;
        r.strings.push(s);
    }
    return new BinaryPrefix(r);
}

function init$binaryPrefix(binaryPrefix) {
    const r = binaryPrefix.reader.clone();
    const version = r.version;
    const limits = r.limits;
    if (version >= 6) r.shapeTable();
    const title = r.string();
    const stateCount = r.uint(4096);
    const state = [];
    for (let i = 0; i < stateCount; i++) {
        const name = r.string();
        state.push(new StateSlot(name, r.value()));
    }
    const functions = [];
    if (version >= 2) {
        const functionCount = r.uint(1024);
        for (let i = 0; i < functionCount; i++) {
            const name = r.string();
            if (!validName(name, 128, true)) throw r.fail('bad function name');
            functions.push(name);
        }
    }

    const exprCount = r.uint(limits.maxExprs);
    const exprs = [];
    for (let e = 0; e < exprCount; e++) {
        const n = r.uint(4096);
        r.chargeInstructions(n);
        const code = [];
        let invalidJump = false;
        for (let pc = 0; pc < n; pc++) {
            const instruction = decodeInstr(r, stateCount, functions.length, exprCount);
            let target = null;
            switch (instruction.$) {
                case 'jump': case 'jumpIfFalse': target = instruction._0; break;
                case 'shortCircuit': target = instruction._1; break;
                default: break;
            }
            if (target !== null && (target <= pc || target > n)) invalidJump = true;
            code.push(instruction);
        }
        if (invalidJump) throw r.fail('bad jump target');
        exprs.push(new Expr(code));
    }

    const actionCount = r.uint(limits.maxExprs);
    const actions = [];
    for (let a = 0; a < actionCount; a++) {
        const sawV7 = { value: false };
        const ops = decodeOps(r, stateCount, exprCount, functions.length, actionCount, version, 0, sawV7);
        actions.push(new Action(ops, false, sawV7.value));
    }

    const nodeCount = r.uint(limits.maxNodes);
    const nodes = [];
    const propertyLists = new PropListPool(Math.min(nodeCount, r.bytes.length - r.pos));
    const recentLists = new RecentPropLists();
    let matchesUntilCaching = nodeCount >= RecentPropLists.minimumNodes ? RecentPropLists.minimumMatches : -1;
    for (let i = 0; i < nodeCount; i++) {
        const kind = NodeKind.fromRaw(r.u8());
        if (kind === null) throw r.fail('bad node kind');
        const locals = r.u8();
        const propsStart = r.pos;
        const pc = r.uint(64);
        const bucket = pc > 0 && matchesUntilCaching === 0 ? recentLists.bucket(r, propsStart) : null;
        let props;
        const cached = bucket !== null ? recentLists.read(r, propsStart, bucket) : null;
        if (cached !== null) {
            props = cached;
        } else {
            const remainingValues = r.remainingValues;
            const decoded = { props: [] };
            for (let p = 0; p < pc; p++) {
                const keyLow = r.u8();
                const tag = r.u8();
                const keyHigh = tag >> PropKey.valueTagBits;
                if (!(keyHigh === 0 || version >= 9)) throw r.fail('bad prop tag');
                const key = PropKey.fromRaw((keyHigh << 8) | keyLow);
                if (key === null) throw r.fail('bad prop key');
                let value;
                switch (tag & PropKey.valueTagMask) {
                    case 0: value = PropValue.constant(r.value()); break;
                    case 1: value = PropValue.expr(r.index32(exprCount)); break;
                    case 2: value = PropValue.binding(r.index32(stateCount)); break;
                    case 3: value = PropValue.action(r.index32(actionCount)); break;
                    default: throw r.fail('bad prop tag');
                }
                decoded.props.push(new Prop(key, value));
            }
            if (pc !== 0 && propertyLists.share(r.bytes, propsStart, r.pos, decoded) && matchesUntilCaching > 0) {
                matchesUntilCaching -= 1;
            }
            if (bucket !== null) {
                recentLists.remember(decoded.props, propsStart, r.pos - propsStart, remainingValues - r.remainingValues, bucket);
            }
            props = decoded.props;
        }
        const cc = r.uint(nodeCount);
        let children = new NodeChildren();
        if (cc > 0) {
            const first = r.index32(nodeCount);
            let n = 1;
            let next = first;
            while (n < cc) {
                const c = r.index32(nodeCount);
                next = (next + 1) | 0;
                if (c !== next || n >= 65535) {
                    const list = [];
                    for (let k = 0; k < n; k++) list.push(first + k);
                    list.push(c);
                    n += 1;
                    while (n < cc) {
                        list.push(r.index32(nodeCount));
                        n += 1;
                    }
                    children = new NodeChildren(list);
                    break;
                }
                n += 1;
            }
            if (children.isEmpty) children = NodeChildren.init$run$count(first, n);
        }
        nodes.push(new Node(kind, props, children, locals));
    }
    const root = r.index32(Math.max(nodeCount, 1));
    const handlers = [];
    if (version >= 3) {
        const handlerCount = r.uint(256);
        for (let h = 0; h < handlerCount; h++) {
            const name = r.string();
            if (!validName(name, 64, false)) throw r.fail('bad handler name');
            const parameters = r.uint(16);
            handlers.push(new Handler(name, parameters, r.index32(actionCount)));
        }
    }
    const sources = [];
    let meta = new LoomRecord();
    if (version >= 4) {
        const sourceCount = r.uint(64);
        for (let s = 0; s < sourceCount; s++) {
            const slot = r.index32(stateCount);
            const fn = r.index32(functions.length);
            const n = r.uint(16);
            const args = [];
            for (let a = 0; a < n; a++) args.push(r.index32(exprCount));
            sources.push(new Source(slot, fn, args));
        }
        const m = r.value();
        if (m.k !== K.record) throw r.fail('bad meta');
        if (!(m.v.count <= 64)) throw r.fail('too much meta');
        meta = m.v;
    }
    const vectors = [];
    if (version >= 5) {
        const vectorCount = r.uint(4096);
        let nodesLeft = limits.vectors.maxNodes;
        let pointsLeft = limits.vectors.maxPoints;
        for (let i = 0; i < vectorCount; i++) {
            const v = LoomVector.decode$_(r);
            nodesLeft -= v.content.nodes.length + v.content.clipNodes.length;
            pointsLeft -= v.content.pointCount;
            if (!(nodesLeft >= 0 && pointsLeft >= 0)) throw r.fail('vectors over limit');
            vectors.push(v);
        }
    }
    if (version >= 7 && r.pos < r.bytes.length) {
        const exclusiveCount = r.uint(actionCount);
        for (let i = 0; i < exclusiveCount; i++) {
            const idx = r.index32(actionCount);
            actions[idx] = new Action(actions[idx].ops, true, true);
        }
    }
    if (!(nodeCount > 0)) throw r.fail('no nodes');
    if (!(r.pos === r.bytes.length)) throw r.fail('trailing bytes');
    validateTree(nodes, root, limits.maxDepth);
    return new Document(title, state, exprs, actions, nodes, root, functions, handlers, sources, meta, vectors);
}

function validName(name, limit, dot) {
    let ascii = true, dotted = false, n = 0;
    for (let i = 0; i < name.length; i++) {
        const b = name.charCodeAt(i);
        n += 1;
        if (b >= 0x80) { ascii = false; break; }
        if ((b >= 0x61 && b <= 0x7a) || (b >= 0x41 && b <= 0x5a) || (b >= 0x30 && b <= 0x39) || b === 0x5f) continue;
        if (b === 0x2e && dot) { dotted = true; continue; }
        return false;
    }
    if (ascii) return n > 0 && n <= limit && (!dot || dotted);
    const chars = characters(name);
    if (!(name.length !== 0 && characterCount(name) <= limit && (!dot || chars.includes('.')))) return false;
    return chars.every(c => letterRE.test(c) || numberRE.test(c) || c === '_' || (dot && c === '.'));
}

function validateTree(nodes, root, maxDepth) {
    const seen = new Array(nodes.length).fill(false);
    const stack = [[root, 0]];
    seen[root] = true;
    while (stack.length > 0) {
        const [n, depth] = stack.pop();
        for (const c of nodes[n].children) {
            if (seen[c]) throw new DecodeError('node graph is not a tree', c);
            if (!(depth + 1 <= maxDepth)) throw new DecodeError('tree too deep', c);
            seen[c] = true;
            stack.push([c, depth + 1]);
        }
    }
}

function decodeInstr(r, stateCount, functionCount, exprCount) {
    const tag = r.u8();
    switch (tag) {
        case 0: return Instr.push(r.value());
        case 1: return Instr.slot(r.index32(stateCount));
        case 2: return Instr.local(r.uint(255));
        case 3: return Instr.field(LoomFieldSite.make(r.string()));
        case 4: return Instr.index;
        case 5: {
            const op = UnaryOp.fromRaw(r.u8());
            if (op === null) throw r.fail('bad unary');
            return Instr.unary(op);
        }
        case 6: {
            const op = BinaryOp.fromRaw(r.u8());
            if (op === null) throw r.fail('bad binary');
            return Instr.binary(op);
        }
        case 7: return Instr.jump(r.uint(4096));
        case 8: return Instr.jumpIfFalse(r.uint(4096));
        case 9: {
            const fn = Builtin.fromRaw(r.u8());
            if (fn === null || !(r.version >= 7 || !fn.requiresVersion7) || !(r.version >= 8 || !fn.requiresVersion8)) throw r.fail('bad builtin');
            return Instr.call(fn, r.u8());
        }
        case 10: return Instr.concat(r.uint(4096));
        case 11: return Instr.makeList(r.uint(4096));
        case 12: {
            const n = r.uint(256);
            const keys = [];
            for (let i = 0; i < n; i++) keys.push(r.string());
            return Instr.makeRecord(r.literal(keys));
        }
        case 13: {
            const index = r.index32(functionCount);
            const argc = r.u8();
            if (!(argc <= 16)) throw r.fail('too many arguments');
            return Instr.host(index, argc);
        }
        case 14: {
            const f = r.index32(exprCount);
            const argc = r.u8();
            if (!(argc <= 64)) throw r.fail('too many arguments');
            return Instr.apply(f, argc);
        }
        case 15: {
            const op = EachOp.fromRaw(r.u8());
            if (op === null || !(r.version >= 7 || op !== EachOp.groupBy)) throw r.fail('bad each op');
            const f = r.index32(exprCount);
            return Instr.each(op, f, r.u8());
        }
        case 16:
            if (r.version >= 8) {
                const n = r.u8();
                if (!(n <= 64)) throw r.fail('frame too large');
                return Instr.frame(n);
            }
            break;
        case 17:
            if (r.version >= 8) {
                const l = r.u8();
                if (!(l < 64)) throw r.fail('bad store');
                return Instr.store(l);
            }
            break;
        case 18:
            if (r.version >= 10) {
                const op = BinaryOp.fromRaw(r.u8());
                if (op === null || !op.shortCircuits) throw r.fail('bad short circuit');
                return Instr.shortCircuit(op, r.uint(4096));
            }
            break;
        default: break;
    }
    throw r.fail('bad instr');
}

function decodeOps(r, stateCount, exprCount, functionCount, actionCount, version, depth, sawV7) {
    if (!(depth < 16)) throw r.fail('actions too deep');
    const n = r.uint(1024);
    r.chargeInstructions(n);
    const ops = [];
    const nested = () => decodeOps(r, stateCount, exprCount, functionCount, actionCount, version, depth + 1, sawV7);
    for (let i = 0; i < n; i++) {
        switch (r.u8()) {
            case 0: { const slot = r.index32(stateCount); ops.push(ActionOp.set(slot, r.index32(exprCount))); break; }
            case 1: { const slot = r.index32(stateCount); ops.push(ActionOp.append(slot, r.index32(exprCount))); break; }
            case 2: { const slot = r.index32(stateCount); ops.push(ActionOp.remove(slot, r.index32(exprCount))); break; }
            case 3: ops.push(ActionOp.toggle(r.index32(stateCount))); break;
            case 4: {
                const name = r.string();
                const c = r.uint(64);
                const args = [];
                for (let a = 0; a < c; a++) args.push(r.index32(exprCount));
                ops.push(ActionOp.emit(name, args));
                break;
            }
            case 5: {
                const slot = r.index32(stateCount);
                const index = r.index32(exprCount);
                const field = r.string();
                ops.push(ActionOp.setField(slot, index, field, r.index32(exprCount)));
                break;
            }
            case 6: {
                const d = r.uint(60_000);
                ops.push(ActionOp.animate(d, nested()));
                break;
            }
            case 7: {
                const c = r.index32(exprCount);
                const t = nested();
                const o = nested();
                ops.push(ActionOp.ifElse(c, t, o));
                break;
            }
            case 8: {
                const f = r.index32(functionCount);
                const c = r.uint(16);
                const args = [];
                for (let a = 0; a < c; a++) args.push(r.index32(exprCount));
                ops.push(ActionOp.host(f, args));
                break;
            }
            case 9: ops.push(ActionOp.bind(r.index32(exprCount))); break;
            case 10: { const index = r.uint(255); ops.push(ActionOp.setLocal(index, r.index32(exprCount))); break; }
            case 11: {
                const slot = r.index32(stateCount);
                const index = r.index32(exprCount);
                ops.push(ActionOp.setIndex(slot, index, r.index32(exprCount)));
                break;
            }
            case 12: {
                if (!(r.version >= 7)) throw r.fail('bad action op');
                const kind = LoomTimerKind.fromRaw(r.u8());
                if (kind === null) throw r.fail('bad timer kind');
                const delay = r.index32(exprCount);
                const key = r.uint(exprCount);
                if ((key > 0) !== (kind === LoomTimerKind.debounce || kind === LoomTimerKind.throttle)) throw r.fail('bad timer key');
                let target;
                switch (r.u8()) {
                    case 0: target = LoomTimerTarget.discard; break;
                    case 1: target = LoomTimerTarget.bind; break;
                    case 2: target = LoomTimerTarget.local(r.uint(255)); break;
                    case 3: target = LoomTimerTarget.state(r.index32(stateCount)); break;
                    default: throw r.fail('bad timer target');
                }
                const inner = nested();
                ops.push(ActionOp.timer(kind, key === 0 ? null : key - 1, delay, target, inner));
                break;
            }
            case 13:
                if (!(r.version >= 7)) throw r.fail('bad action op');
                ops.push(ActionOp.cancelTimer(r.index32(exprCount)));
                break;
            case 14: {
                if (!(version >= 7)) throw r.fail('bad action op');
                sawV7.value = true;
                const f = r.index32(functionCount);
                const argc = r.uint(16);
                const args = [];
                for (let a = 0; a < argc; a++) args.push(r.index32(exprCount));
                const rawTimeout = r.uint(exprCount);
                const timeout = rawTimeout === 0 ? -1 : rawTimeout - 1;
                const rawResult = r.uint(LoomRuntimeLimits.actionLocals);
                const resultLocal = rawResult === 0 ? -1 : rawResult - 1;
                const rawResume = r.uint(actionCount);
                const resume = rawResume === 0 ? -1 : rawResume - 1;
                const rawCatch = r.uint(LoomRuntimeLimits.actionLocals);
                const catchLocal = rawCatch === 0 ? -1 : rawCatch - 1;
                const rawError = r.uint(actionCount);
                const onError = rawError === 0 ? -1 : rawError - 1;
                ops.push(ActionOp.awaitHost(f, args, timeout, resultLocal, resume, catchLocal, onError));
                break;
            }
            case 15:
                if (!(version >= 7)) throw r.fail('bad action op');
                sawV7.value = true;
                ops.push(ActionOp.jump(r.index32(actionCount)));
                break;
            case 16: {
                if (!(version >= 8)) throw r.fail('bad action op');
                const mode = r.u8();
                const count = r.uint(8);
                if (!(mode <= 1 && count >= 2)) throw r.fail('bad await group');
                sawV7.value = true;
                const branches = [];
                for (let b = 0; b < count; b++) {
                    const fn = r.index32(functionCount);
                    const argc = r.uint(16);
                    const args = [];
                    for (let a = 0; a < argc; a++) args.push(r.index32(exprCount));
                    branches.push(new LoomAwaitBranch(fn, args));
                }
                const timeout = r.uint(exprCount) - 1;
                const result = r.uint(LoomRuntimeLimits.actionLocals) - 1;
                const resume = r.uint(actionCount) - 1;
                const errorLocal = r.uint(LoomRuntimeLimits.actionLocals) - 1;
                const onError = r.uint(actionCount) - 1;
                ops.push(ActionOp.awaitGroup(mode === 1, branches, timeout, result, resume, errorLocal, onError));
                break;
            }
            default: throw r.fail('bad action op');
        }
    }
    return ops;
}

export function install() {
    Object.assign(Document.prototype, { encoded, encoded$formatVersion });
    Object.assign(Document, {
        BinaryPrefix,
        Summary,
        init$data$limits,
        init$binaryPrefix,
        summary,
        prepareBinaryPrefix,
        validName,
        validateTree,
        decodeInstr,
        decodeOps,
        encode,
        encode$_$_: encode,
        encode$_$_$Instr: encodeInstr,
        encode$_$_$ActionOp: encodeOps,
    });
}
