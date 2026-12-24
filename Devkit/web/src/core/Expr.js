import { U64, splitMix64Unit } from './u64.js';
import { K, Value, SlotSet } from './Value.js';
import { LoomFieldSite, LoomRecordLiteral, LoomShape } from './Record.js';
import { LoomRuntimeLimits } from './Limits.js';
import { VMStack, VMLocals, ValueBuffer, bufferAt } from './VMStack.js';
import { LoomEvaluationProbe } from './Profiler.js';
import { LoomText } from './TextBuiltins.js';
import { LoomRegex } from './LoomRegex.js';
import { ColorRef } from './Style.js';
import {
    Int32, intExactly, addExact, subExact, mulExact, utf8, fromUTF8, utf8Count, characters, characterCount,
    prefix, compareStrings, sortBy, eq, rounded, format, hashString, hashCombine,
} from './swift.js';

export class UnaryOp {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return UnaryOp.allCases[n] ?? null; }
}
UnaryOp.not = new UnaryOp('not', 0);
UnaryOp.neg = new UnaryOp('neg', 1);
UnaryOp.allCases = Object.freeze([UnaryOp.not, UnaryOp.neg]);

export class BinaryOp {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return BinaryOp.allCases[n] ?? null; }
    get shortCircuits() { return this === BinaryOp.and || this === BinaryOp.or || this === BinaryOp.coalesce; }
}
BinaryOp.allCases = Object.freeze(['add', 'sub', 'mul', 'div', 'mod', 'eq', 'ne', 'lt', 'le', 'gt', 'ge', 'and', 'or', 'coalesce']
    .map((name, i) => (BinaryOp[name] = new BinaryOp(name, i))));

const BUILTIN_NAMES = [
    'count', 'str', 'upper', 'lower', 'min', 'max', 'abs', 'round', 'floor', 'ceil', 'fixed', 'contains', 'join', 'l10n', 'plural', 'range', 'first', 'last', 'sum', 'sort', 'reverse', 'slice', 'filterEq', 'keys', 'trim', 'isEmpty', 'hex', 'compact', 'utf16', 'color', 'hsl', 'substring', 'padStart', 'padEnd', 'sin', 'cos', 'tan', 'atan2', 'pow', 'sqrt', 'random',
    'unique', 'zip', 'chunk', 'split', 'replace', 'startsWith', 'endsWith', 'format', 'clamp', 'regexMatches',
    'sha256', 'uuid', 'base64', 'base64Decode', 'formatNumber', 'formatCurrency', 'formatDate', 'relativeDate', 'formatFileSize', 'formatDuration', 'l10nPlural',
    'jsonParse', 'jsonEncode', 'jsonDecode', 'dateParse', 'dateFormat', 'dateDayRange',
    'mergeRecord', 'regexExtract', 'regexFindAll', 'parseInt', 'parseDouble',
    'removeAt', 'indexOf', 'oklch', 'oklchToRGB', 'log',
    'darker', 'lighter', 'mix',
    'dateParts', 'shortTime', 'uses12HourClock', 'datePattern', 'formatPercent', 'currencyName', 'formatUnits',
    'mixColors',
    'bitAnd', 'bitOr', 'bitXor', 'shiftLeft', 'shiftRight', 'wrapMul', 'hash32',
    'splitWhitespace', 'codepoints', 'fromCodepoints', 'emojiStripSkinTone', 'emojiWithSkinTone', 'emojiNormalize',
    'formatCompactNumber',
    'formatDatePattern',
    'textRuns',
    'capitalize', 'symbolAvailable', 'imageSize',
    'percentEncode',
    'placeDisc',
    'luma',
    'entries',
];

export class Builtin {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return Builtin.allCases[n] ?? null; }
    get isInternal() { return this === Builtin.entries; }

    static named(name) {
        switch (name) {
            case 'count': case 'len': return Builtin.count;
            case 'str': case 'string': return Builtin.str;
            case 'upper': return Builtin.upper;
            case 'lower': return Builtin.lower;
            case 'min': return Builtin.min;
            case 'max': return Builtin.max;
            case 'abs': return Builtin.abs;
            case 'round': return Builtin.round;
            case 'floor': return Builtin.floor;
            case 'ceil': return Builtin.ceil;
            case 'fixed': return Builtin.fixed;
            case 'contains': return Builtin.contains;
            case 'join': return Builtin.join;
            case 'l10n': case 'tr': return Builtin.l10n;
            case 'plural': return Builtin.plural;
            case 'range': return Builtin.range;
            case 'first': return Builtin.first;
            case 'last': return Builtin.last;
            case 'sum': return Builtin.sum;
            case 'sort': case 'sorted': return Builtin.sort;
            case 'reverse': case 'reversed': return Builtin.reverse;
            case 'slice': return Builtin.slice;
            case 'filterEq': case 'where': return Builtin.filterEq;
            case 'keys': return Builtin.keys;
            case 'trim': return Builtin.trim;
            case 'isEmpty': return Builtin.isEmpty;
            case 'hex': return Builtin.hex;
            case 'compact': return Builtin.compact;
            case 'utf16': case 'length': return Builtin.utf16;
            case 'color': case 'colour': return Builtin.color;
            case 'hsl': case 'hsla': return Builtin.hsl;
            case 'substring': case 'substr': return Builtin.substring;
            case 'padStart': return Builtin.padStart;
            case 'padEnd': return Builtin.padEnd;
            case 'sin': return Builtin.sin;
            case 'cos': return Builtin.cos;
            case 'tan': return Builtin.tan;
            case 'atan2': return Builtin.atan2;
            case 'pow': return Builtin.pow;
            case 'sqrt': return Builtin.sqrt;
            case 'random': return Builtin.random;
            case '$mergeRecord': return Builtin.mergeRecord;
            case '$removeAt': return Builtin.removeAt;
            case '$entries': return Builtin.entries;
            default: return Builtin.standardNames?.get(name) ?? null;
        }
    }
}
Builtin.allCases = Object.freeze(BUILTIN_NAMES.map((name, i) => (Builtin[name] = new Builtin(name, i))));

export class EachOp {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return EachOp.allCases[n] ?? null; }

    static named(name) {
        switch (name) {
            case 'map': return EachOp.map;
            case 'filter': return EachOp.filter;
            case 'sum': return EachOp.sum;
            case 'sortBy': return EachOp.sortBy;
            case 'any': return EachOp.any;
            case 'all': return EachOp.all;
            case 'count': case 'len': return EachOp.count;
            case 'first': case 'find': return EachOp.find;
            case 'findIndex': return EachOp.findIndex;
            case 'minBy': return EachOp.minBy;
            case 'maxBy': return EachOp.maxBy;
            case 'reduce': return EachOp.reduce;
            case 'groupBy': return EachOp.groupBy;
            default: return null;
        }
    }

    get frame() { return this === EachOp.reduce ? 3 : 2; }
}
EachOp.allCases = Object.freeze(['map', 'filter', 'sum', 'sortBy', 'any', 'all', 'count', 'find', 'findIndex', 'minBy', 'maxBy', 'reduce', 'groupBy']
    .map((name, i) => (EachOp[name] = new EachOp(name, i))));

function enumEquals(a, b) {
    if (a === b) return true;
    if (a === null || b === null || typeof a !== 'object' || typeof b !== 'object') return eq(a, b);
    if (a.$ === undefined || b.$ === undefined) return eq(a, b);
    if (a.$ !== b.$) return false;
    for (const key of ['_0', '_1', '_2']) {
        if (!enumEquals(a[key] ?? null, b[key] ?? null)) return false;
    }
    return true;
}

function enumHash(x) {
    if (x === null || x === undefined) return 0;
    if (typeof x === 'number') return hashString(String(x));
    if (typeof x === 'string') return hashString(x);
    if (typeof x.$ === 'string') {
        let h = hashString(x.$);
        for (const key of ['_0', '_1', '_2']) if (key in x) h = hashCombine(h, enumHash(x[key]));
        return h;
    }
    if (typeof x.hash === 'function') return x.hash();
    if (typeof x.rawValue === 'number') return x.rawValue;
    return 0;
}

export const Instr = Object.freeze({
    push: v => ({ $: 'push', _0: v }),
    slot: s => ({ $: 'slot', _0: s }),
    local: l => ({ $: 'local', _0: l }),
    field: site => ({ $: 'field', _0: typeof site === 'string' ? LoomFieldSite.make(site) : site }),
    index: Object.freeze({ $: 'index' }),
    unary: op => ({ $: 'unary', _0: op }),
    binary: op => ({ $: 'binary', _0: op }),
    jump: t => ({ $: 'jump', _0: t }),
    jumpIfFalse: t => ({ $: 'jumpIfFalse', _0: t }),
    shortCircuit: (op, t) => ({ $: 'shortCircuit', _0: op, _1: t }),
    call: (fn, argc) => ({ $: 'call', _0: fn, _1: argc }),
    concat: n => ({ $: 'concat', _0: n }),
    makeList: n => ({ $: 'makeList', _0: n }),
    makeRecord: literal => ({ $: 'makeRecord', _0: Array.isArray(literal) ? new LoomRecordLiteral(literal) : literal }),
    host: (index, argc) => ({ $: 'host', _0: index, _1: argc }),
    apply: (f, argc) => ({ $: 'apply', _0: f, _1: argc }),
    each: (op, f, base) => ({ $: 'each', _0: op, _1: f, _2: base }),
    frame: n => ({ $: 'frame', _0: n }),
    store: n => ({ $: 'store', _0: n }),
    localField: (l, site) => ({ $: 'localField', _0: l, _1: site }),
    localIndex: (l, k) => ({ $: 'localIndex', _0: l, _1: k }),
    equals: (a, b) => enumEquals(a, b),
    hash: i => enumHash(i),
});

export class Operand {
    constructor($, _0, _1) {
        this.$ = $;
        this._0 = _0;
        if (_1 !== undefined) this._1 = _1;
    }

    static constant(v) { return new Operand('constant', v); }
    static slot(s) { return new Operand('slot', s); }
    static slotField(s, f) { return new Operand('slotField', s, f); }
    static local(l) { return new Operand('local', l); }
    static localField(l, f) { return new Operand('localField', l, f); }

    isLoopInvariant(base) {
        switch (this.$) {
            case 'slot': case 'constant': return true;
            case 'local': return this._0 < base;
            default: return false;
        }
    }

    static init$_(i) {
        switch (i.$) {
            case 'push': return Operand.constant(i._0);
            case 'slot': return Operand.slot(i._0);
            case 'local': return Operand.local(i._0);
            default: return null;
        }
    }

    value$_$_(slots, scope) {
        const steps = { value: 0 };
        return scope.withValues(locals => this.value$_$_$_(slots, locals, steps));
    }

    value$_$_$_(slots, locals, steps) {
        switch (this.$) {
            case 'constant': return this._0;
            case 'slot': {
                const s = this._0;
                return s >= 0 && s < slots.length ? slots[s] : Value.null;
            }
            case 'slotField': {
                const s = this._0;
                if (!(s >= 0 && s < slots.length)) return Value.null;
                const base = slots[s];
                const v = this._1.readValue(base);
                if (v !== null) return v;
                return chargedField(base, this._1, steps);
            }
            case 'local': return bufferAt(locals, this._0) ?? Value.null;
            case 'localField': {
                const base = bufferAt(locals, this._0);
                if (base === null) return Value.null;
                const v = this._1.readValue(base);
                if (v !== null) return v;
                return chargedField(base, this._1, steps);
            }
        }
        return Value.null;
    }

    equals(o) { return enumEquals(this, o); }
    hash() { return enumHash(this); }
}

export const FastPath = Object.freeze({
    none: Object.freeze({ $: 'none' }),
    operand: o => ({ $: 'operand', _0: o }),
    binary: (a, b, op) => ({ $: 'binary', _0: a, _1: b, _2: op }),
    equals: (a, b) => enumEquals(a, b),
});

export class SlotField {
    constructor(slot, name) {
        this.slot = slot;
        this.name = name;
    }
    clone() { return new SlotField(this.slot, this.name); }
    equals(o) { return o instanceof SlotField && o.slot === this.slot && o.name === this.name; }
    hash() { return hashCombine(hashString(this.name), this.slot); }
}

function containsField(fields, field) {
    for (const f of fields) if (f.equals(field)) return true;
    return false;
}

export class ExprFieldDeps {
    constructor(whole, fields) {
        this.whole = whole;
        this.fields = fields;
    }
    equals(o) { return this === o || (o instanceof ExprFieldDeps && this.whole.equals(o.whole) && eq(this.fields, o.fields)); }
    hash() {
        let h = this.whole.hash();
        for (const f of this.fields) h = hashCombine(h, f.hash());
        return h;
    }
}

const INT_MAX = Number.MAX_SAFE_INTEGER;

export class Expr {
    constructor(code) {
        this.fast = FastPath.none;
        this.usesLocals = false;
        this.calls = false;
        this.compiles = false;
        this.iterates = false;
        this.refinable = false;
        this.code = code;
        this.exec = [];
        const deps = new SlotSet();
        const whole = new SlotSet();
        const fields = [];
        let usesLocals = false;
        let calls = false;
        let compiles = false;
        let iterates = false;
        let applies = false;
        for (let n = 0; n < code.length; n++) {
            const i = code[n];
            switch (i.$) {
                case 'slot':
                    deps.insert(i._0);
                    if (n + 1 < code.length && code[n + 1].$ === 'field') {
                        const field = new SlotField(i._0, code[n + 1]._0.name);
                        if (!containsField(fields, field)) fields.push(field);
                    } else {
                        whole.insert(i._0);
                    }
                    break;
                case 'local': usesLocals = true; break;
                case 'apply':
                    calls = true;
                    applies = true;
                    break;
                case 'each':
                    calls = true;
                    iterates = true;
                    break;
                case 'makeRecord': case 'makeList': case 'index': compiles = true; break;
                default: break;
            }
        }
        this.depSet = deps;
        this.fieldInfo = whole.equals(deps) && fields.length === 0 ? null : new ExprFieldDeps(whole, fields);
        this.usesLocals = usesLocals;
        this.calls = calls;
        this.iterates = iterates;
        this.compiles = calls || (compiles && code.length >= 6);
        this.refinable = applies && !whole.isEmpty;
        this.fast = Expr.fastPath(code);
    }

    clone() {
        const e = Object.create(Expr.prototype);
        e.fast = this.fast;
        e.usesLocals = this.usesLocals;
        e.calls = this.calls;
        e.compiles = this.compiles;
        e.iterates = this.iterates;
        e.refinable = this.refinable;
        e.code = this.code;
        e.exec = this.exec;
        e.depSet = this.depSet;
        e.fieldInfo = this.fieldInfo;
        return e;
    }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof Expr)) return false;
        if (this.usesLocals !== o.usesLocals || this.calls !== o.calls || this.compiles !== o.compiles || this.refinable !== o.refinable) return false;
        if (!enumEquals(this.fast, o.fast) || !this.depSet.equals(o.depSet)) return false;
        if ((this.fieldInfo === null) !== (o.fieldInfo === null) || (this.fieldInfo !== null && !this.fieldInfo.equals(o.fieldInfo))) return false;
        if (this.code.length !== o.code.length || this.exec.length !== o.exec.length) return false;
        for (let i = 0; i < this.code.length; i++) if (!enumEquals(this.code[i], o.code[i])) return false;
        for (let i = 0; i < this.exec.length; i++) if (!enumEquals(this.exec[i], o.exec[i])) return false;
        return true;
    }

    hash() {
        let h = hashCombine(this.depSet.hash(), this.code.length);
        for (const i of this.code) h = hashCombine(h, enumHash(i));
        return h;
    }

    get deps() { return this.depSet; }
    set deps(newValue) {
        const whole = this.wholeDeps, fields = this.fieldDeps;
        this.depSet = newValue;
        this.setFieldInfo(whole, fields);
    }

    get wholeDeps() { return this.fieldInfo !== null ? this.fieldInfo.whole : this.depSet; }
    set wholeDeps(newValue) { this.setFieldInfo(newValue, this.fieldDeps); }

    get fieldDeps() { return this.fieldInfo !== null ? this.fieldInfo.fields : EMPTY_FIELDS; }
    set fieldDeps(newValue) { this.setFieldInfo(this.wholeDeps, newValue); }

    setFieldInfo(whole, fields) {
        this.fieldInfo = whole.equals(this.depSet) && fields.length === 0 ? null : new ExprFieldDeps(whole, fields);
    }

    get selector() {
        const fast = this.fast;
        if (fast.$ !== 'binary' || !(fast._2 === BinaryOp.eq || fast._2 === BinaryOp.ne)) return null;
        const a = fast._0, b = fast._1;
        let s, k;
        if (a.$ === 'slot') {
            s = a._0;
            k = b;
        } else if (b.$ === 'slot') {
            s = b._0;
            k = a;
        } else {
            return null;
        }
        switch (k.$) {
            case 'local': case 'localField': return { slot: s, key: k };
            default: return null;
        }
    }

    fusing() {
        const e = this.clone();
        e.exec = Expr.fused(this.code);
        return e;
    }

    static fused(code) {
        let fusable = false;
        let jumps = false;
        for (let n = 0; n < code.length; n++) {
            switch (code[n].$) {
                case 'jump': case 'jumpIfFalse': case 'shortCircuit':
                    jumps = true;
                    break;
                case 'local':
                    if (n + 1 < code.length && code[n + 1].$ === 'field') fusable = true;
                    else if (n + 2 < code.length && code[n + 2].$ === 'index') fusable = true;
                    break;
                default:
                    break;
            }
        }
        if (!fusable) return [];
        let targets = [];
        if (jumps) {
            targets = new Array(code.length + 1).fill(false);
            for (const i of code) {
                let t = null;
                switch (i.$) {
                    case 'jump': case 'jumpIfFalse': t = i._0; break;
                    case 'shortCircuit': t = i._1; break;
                    default: break;
                }
                if (t !== null && t >= 0 && t <= code.length) targets[t] = true;
            }
        }
        const isTarget = i => jumps && targets[i];
        const out = [];
        const map = jumps ? new Array(code.length + 1).fill(0) : [];
        let i = 0;
        let changed = false;
        while (i < code.length) {
            if (jumps) map[i] = out.length;
            const c = code[i];
            if (c.$ === 'local' && i + 1 < code.length && !isTarget(i + 1)) {
                const l = c._0;
                const next = code[i + 1];
                if (next.$ === 'field') {
                    out.push(Instr.localField(l, next._0));
                    if (jumps) map[i + 1] = out.length - 1;
                    i += 2;
                    changed = true;
                    continue;
                }
                if (i + 2 < code.length && !isTarget(i + 2) && next.$ === 'push' && next._0.k === K.int && code[i + 2].$ === 'index') {
                    const k = next._0.v;
                    if (k >= 0 && k <= Int32.max) {
                        out.push(Instr.localIndex(l, k));
                        if (jumps) {
                            map[i + 1] = out.length - 1;
                            map[i + 2] = out.length - 1;
                        }
                        i += 3;
                        changed = true;
                        continue;
                    }
                }
            }
            out.push(c);
            i += 1;
        }
        if (!changed) return [];
        if (!jumps) return out;
        map[code.length] = out.length;
        const target = t => (t >= 0 && t < map.length ? map[t] : out.length);
        for (let j = 0; j < out.length; j++) {
            const x = out[j];
            switch (x.$) {
                case 'jump': out[j] = Instr.jump(target(x._0)); break;
                case 'jumpIfFalse': out[j] = Instr.jumpIfFalse(target(x._0)); break;
                case 'shortCircuit': out[j] = Instr.shortCircuit(x._0, target(x._1)); break;
                default: break;
            }
        }
        return out;
    }

    static scanCalls(code, visit) {
        let lowest = INT_MAX;
        for (const instruction of code) {
            switch (instruction.$) {
                case 'local': lowest = Math.min(lowest, instruction._0); break;
                case 'apply': visit(instruction._0, null); break;
                case 'each': visit(instruction._1, instruction._2); break;
                default: break;
            }
        }
        return lowest;
    }

    callees() {
        const out = [];
        Expr.scanCalls(this.code, (index, base) => { out.push({ index, base }); });
        return out;
    }

    get lowestLocal() { return Expr.scanCalls(this.code, () => {}); }

    static link(exprs) {
        const first = exprs.findIndex(e => e.calls);
        if (first < 0) return;
        Expr.linkCallers(exprs, first);
    }

    static linkCallers(exprs, first) {
        const callers = [];
        const edges = [];
        let readsLaterCaller = false;
        for (let i = first; i < exprs.length; i++) {
            if (!exprs[i].calls) continue;
            const lowest = Expr.scanCalls(exprs[i].code, (index, base) => {
                const f = index;
                if (!(f >= 0 && f < exprs.length)) return;
                if (f > i && exprs[f].calls) readsLaterCaller = true;
                edges.push({ index, base });
            });
            callers.push({ index: i, end: edges.length, lowest });
        }
        const captured = new Map();
        for (let round = 0; round <= VM.callDepthLimit; round++) {
            let changed = false;
            let start = 0;
            for (const { index: i, end, lowest: direct } of callers) {
                const deps = exprs[i].deps.clone();
                const whole = exprs[i].wholeDeps.clone();
                const fields = exprs[i].fieldDeps.slice();
                const previous = captured.has(i) ? captured.get(i) : direct;
                let lowest = previous;
                let refinable = exprs[i].refinable;
                for (let e = start; e < end; e++) {
                    const { index, base } = edges[e];
                    const f = index;
                    deps.formUnion(exprs[f].deps);
                    whole.formUnion(exprs[f].wholeDeps);
                    for (const field of exprs[f].fieldDeps) if (!containsField(fields, field)) fields.push(field);
                    if (base !== null) {
                        const local = captured.has(f) ? captured.get(f) : exprs[f].lowestLocal;
                        if (local < base) lowest = Math.min(lowest, local);
                    }
                    if (exprs[f].refinable) refinable = true;
                }
                start = end;
                const ex = exprs[i];
                if (!deps.equals(ex.deps) || !whole.equals(ex.wholeDeps) || fields.length !== ex.fieldDeps.length || refinable !== ex.refinable) {
                    ex.depSet = deps;
                    ex.setFieldInfo(whole, fields);
                    ex.refinable = refinable;
                    changed = true;
                }
                if (lowest !== previous) {
                    captured.set(i, lowest);
                    changed = true;
                }
                if (lowest !== INT_MAX && !ex.usesLocals) ex.usesLocals = true;
            }
            if (!changed || !readsLaterCaller) break;
        }
    }

    static operand(code, i, end) {
        if (!(i.value < end)) return null;
        const c = code[i.value];
        if (c.$ === 'local' && i.value + 1 < end && code[i.value + 1].$ === 'field') {
            const f = code[i.value + 1]._0;
            i.value += 2;
            return Operand.localField(c._0, f);
        }
        if (c.$ === 'slot' && i.value + 1 < end && code[i.value + 1].$ === 'field') {
            const f = code[i.value + 1]._0;
            i.value += 2;
            return Operand.slotField(c._0, f);
        }
        const o = Operand.init$_(c);
        if (o === null) return null;
        i.value += 1;
        return o;
    }

    static fastPath(code) {
        if (!(code.length <= 5)) return FastPath.none;
        const i = { value: 0 };
        const o = Expr.operand(code, i, code.length);
        if (o !== null && i.value === code.length) return FastPath.operand(o);
        const last = code.length > 0 ? code[code.length - 1] : null;
        if (last === null || last.$ !== 'binary') return FastPath.none;
        const op = last._0;
        const end = code.length - 1;
        i.value = 0;
        const a = Expr.operand(code, i, end);
        if (a === null) return FastPath.none;
        const b = Expr.operand(code, i, end);
        if (b === null || i.value !== end) return FastPath.none;
        return FastPath.binary(a, b, op);
    }
}

const EMPTY_FIELDS = Object.freeze([]);

export class LoomSeedObserver {
    seed(value) {}
}

function processEnvironment(name) {
    const env = globalThis.process?.env;
    return env ? env[name] ?? null : null;
}

export class LoomEnvironmentDefaults {
    static get locale() {
        const name = processEnvironment('LOOM_LOCALE');
        if (!name) return new Intl.DateTimeFormat().resolvedOptions().locale;
        return name;
    }

    static get timeZone() {
        const current = () => new Intl.DateTimeFormat().resolvedOptions().timeZone;
        const name = processEnvironment('LOOM_TIMEZONE');
        if (!name) return current();
        try {
            new Intl.DateTimeFormat('en-US', { timeZone: name });
            return name;
        } catch {
            return current();
        }
    }
}

export class LoomEnvironment {
    get loomLocale() { return LoomEnvironmentDefaults.locale; }
    get loomTimeZone() { return LoomEnvironmentDefaults.timeZone; }
    formatted(key, args) { return null; }
    host(index, args) { return Value.null; }
    imageSize(name) { return null; }
    drawsSymbol(name) { return null; }
}

export class DefaultEnvironment extends LoomEnvironment {
    constructor(strings = new Map()) {
        super();
        this.strings = strings instanceof Map ? strings : new Map(Object.entries(strings));
    }

    localized(key) { return this.strings.get(key) ?? key; }
}

function envFormatted(env, key, args) {
    if (typeof env.formatted !== 'function') return null;
    return env.formatted(key, args) ?? null;
}

function envHost(env, index, args) {
    if (typeof env.host !== 'function') return Value.null;
    return env.host(index, args) ?? Value.null;
}

function membershipKey(value) {
    switch (value.k) {
        case K.int: return value;
        case K.double: {
            const number = value.v;
            if (!Number.isFinite(number)) return null;
            const integer = intExactly(number);
            if (integer !== null) return Value.int(integer);
            return value;
        }
        case K.string: return utf8Count(value.v) <= 128 ? value : null;
        default: return null;
    }
}

export const ListMembership = Object.freeze({
    inactive: Object.freeze({ $: 'inactive' }),
    first: Object.freeze({ $: 'first' }),
    seen: (items, site) => Object.freeze({ $: 'seen', _0: items, _1: site }),
    indexed: (items, keys) => Object.freeze({ $: 'indexed', _0: items, _1: keys }),

    lookup(holder, collection, needle, site) {
        const self = holder.membership;
        if (self.$ === 'inactive') return null;
        if (collection.k !== K.list) return null;
        const items = collection.v;
        if (!(items.length >= 32 && items.length <= 512)) return null;
        const target = membershipKey(needle);
        if (target === null) return null;
        switch (self.$) {
            case 'first':
                holder.membership = ListMembership.seen(items, site);
                return null;
            case 'seen': {
                if (!(self._1 === site && items === self._0)) {
                    holder.membership = ListMembership.inactive;
                    return null;
                }
                const keys = new Set();
                for (const item of items) {
                    const key = membershipKey(item);
                    if (key === null) {
                        holder.membership = ListMembership.inactive;
                        return null;
                    }
                    keys.add(key.key);
                }
                holder.membership = ListMembership.indexed(items, keys);
                return Value.bool(keys.has(target.key));
            }
            case 'indexed':
                if (items !== self._0) {
                    holder.membership = ListMembership.inactive;
                    return null;
                }
                return Value.bool(self._1.has(target.key));
        }
        return null;
    }
});

const STACK_LIMIT = 256;
const STEP_LIMIT = 100_000;
const COLLECTION_LIMIT = 100_000;
const CALL_DEPTH_LIMIT = 32;
const TAIL_DEPTH_LIMIT = 96;
const TAIL_DEPTH_UNIT = 128;
const STRING_LIMIT = 1 << 20;

function bytes32(s) { return s.length <= 10 ? 0 : utf8Count(s) >> 5; }
function fitsBytes(s, limit) { return s.length * 3 <= limit || utf8Count(s) <= limit; }

function isSimple(s) { return !/[^\x00-\x7e]|\r\n/.test(s); }
function charCount(s) { return isSimple(s) ? s.length : characterCount(s); }
function charList(s) { return isSimple(s) ? s.split('') : characters(s); }

function lowercased(s) {
    if (!/[^\x00-\x7f]/.test(s)) return s.toLowerCase();
    let out = '';
    for (const ch of s) out += ch.toLowerCase();
    return out;
}
function uppercased(s) { return s.toUpperCase(); }

function cPow(x, y) {
    if (x === 1) return 1;
    if (x === -1 && (y === Infinity || y === -Infinity)) return 1;
    return Math.pow(x, y);
}

function bitLength(x) {
    if (x <= 0) return 0;
    return x < 4294967296 ? 32 - Math.clz32(x) : Math.floor(Math.log2(x)) + 1;
}

function cost(v) {
    switch (v.k) {
        case K.list: return v.v.length;
        case K.record: return v.v.count;
        case K.spans: return v.v.count;
        case K.string: return bytes32(v.v);
        default: return 0;
    }
}

function size(v) {
    switch (v.k) {
        case K.string: return bytes32(v.v);
        case K.list: return v.v.length >> 4;
        case K.record: return v.v.count >> 4;
        case K.spans: return v.v.count >> 4;
        default: return 0;
    }
}

function decides(op, left) {
    switch (op) {
        case BinaryOp.and: return !left.isTruthy;
        case BinaryOp.or: return left.isTruthy;
        case BinaryOp.coalesce: return left.k !== K.null;
        default: return false;
    }
}

function binaryCost(op, a, b) {
    switch (op) {
        case BinaryOp.and: case BinaryOp.or: case BinaryOp.coalesce: case BinaryOp.sub: case BinaryOp.mul: case BinaryOp.div: case BinaryOp.mod:
            return 0;
        case BinaryOp.add:
            if (a.k === K.string || b.k === K.string) return 0;
            return size(a) + size(b);
        default:
            return size(a) + size(b);
    }
}

function chargedField(base, site, steps) {
    if (base.k === K.string) steps.value += utf8Count(base.v) >> 5;
    return fieldNamed(base, site.name);
}

function costCall(fn, args) {
    switch (fn) {
        case Builtin.dateParse: case Builtin.dateFormat: case Builtin.dateDayRange:
            return 256;
        case Builtin.first: case Builtin.last: case Builtin.isEmpty: case Builtin.abs: case Builtin.round: case Builtin.floor:
        case Builtin.ceil: case Builtin.fixed: case Builtin.hex: case Builtin.compact:
            return 0;
        case Builtin.regexMatches: case Builtin.regexExtract: case Builtin.regexFindAll: {
            if (!(args.length >= 2)) return 0;
            const text = args[0].asString, pattern = args[1].asString;
            if (text === null || pattern === null) return 0;
            return LoomRegex.evaluationCost(utf8Count(text), pattern);
        }
        case Builtin.count:
            if (args.length > 0 && args[0].k === K.string) return utf8Count(args[0].v) >> 5;
            return 0;
        case Builtin.range: {
            const lo = args.length > 1 ? (args[0].asInt ?? 0) : 0;
            const hi = args.length > 1 ? (args[1].asInt ?? 0) : (args.length > 0 ? (args[0].asInt ?? 0) : 0);
            if (!(hi > lo)) return 0;
            const length = subExact(hi, lo);
            return (length === null ? COLLECTION_LIMIT : Math.min(length, COLLECTION_LIMIT)) >> 4;
        }
        case Builtin.entries:
            if (args.length > 0 && args[0].k === K.record) return args[0].v.count;
            return 0;
        case Builtin.sort: case Builtin.keys: {
            const n = args.length > 0 ? size(args[0]) : 0;
            return n * Math.max(1, bitLength(n * 16));
        }
        default: {
            let total = 0;
            for (const a of args) total += size(a);
            return total;
        }
    }
}

function string(s) {
    return fitsBytes(s, STRING_LIMIT) ? Value.string(s) : Value.null;
}

function admitted(v) {
    return LoomRuntimeLimits.admits(v) ? v : Value.null;
}

function pop(stack, base) {
    return stack.count > base ? stack.removeLast() : Value.null;
}

function operandValue(o, slots, locals, stack, steps) {
    switch (o.$) {
        case 'constant': return o._0;
        case 'slot': {
            const s = o._0;
            return s >= 0 && s < slots.length ? slots[s] : Value.null;
        }
        case 'slotField': {
            const s = o._0;
            if (!(s >= 0 && s < slots.length)) return Value.null;
            const base = slots[s];
            const v = o._1.readValue(base);
            if (v !== null) return v;
            return chargedField(base, o._1, steps);
        }
        case 'local': return locals.at(o._0, stack) ?? Value.null;
        case 'localField': {
            const base = locals.at(o._0, stack);
            if (base === null) return Value.null;
            const v = o._1.readValue(base);
            if (v !== null) return v;
            return chargedField(base, o._1, steps);
        }
    }
    return Value.null;
}

function runBuffer(expr, slots, locals, env, program, depth, steps) {
    const fast = expr.fast;
    switch (fast.$) {
        case 'operand':
            steps.value += 1;
            return fast._0.value$_$_$_(slots, locals, steps);
        case 'binary': {
            steps.value += 1;
            const x = fast._0.value$_$_$_(slots, locals, steps), y = fast._1.value$_$_$_(slots, locals, steps);
            steps.value += binaryCost(fast._2, x, y);
            return binary(fast._2, x, y);
        }
        default: break;
    }
    const owner = VMStack.current;
    const stack = owner.take();
    try {
        return interpretFrom(expr, 0, slots, VMLocals.init$_(locals), env, program, depth, steps, stack);
    } finally {
        owner.give(stack);
    }
}

function runLocals(expr, slots, locals, env, program, depth, steps, stack) {
    const fast = expr.fast;
    switch (fast.$) {
        case 'operand':
            steps.value += 1;
            return operandValue(fast._0, slots, locals, stack, steps);
        case 'binary': {
            steps.value += 1;
            const x = operandValue(fast._0, slots, locals, stack, steps), y = operandValue(fast._1, slots, locals, stack, steps);
            steps.value += binaryCost(fast._2, x, y);
            return binary(fast._2, x, y);
        }
        default: break;
    }
    return interpretFrom(expr, 0, slots, locals, env, program, depth, steps, stack);
}

function interpretOwned(expr, slots, locals, env, program, depth, steps, owner) {
    const stack = owner.take();
    try {
        return interpretFrom(expr, 0, slots, VMLocals.init$_(locals), env, program, depth, steps, stack);
    } finally {
        owner.give(stack);
    }
}

function interpretFrom(expr, start, slots, entryLocals, env, program, depth, steps, stack) {
    const NIL = Value.null;
    const entry = stack.count;
    let bottom = entry;
    try {
        let locals = entryLocals;
        let pc = start;
        const code = expr.exec.length === 0 ? expr.code : expr.exec;
        while (pc >= 0 && pc < code.length) {
            steps.value += 1;
            if (steps.value > STEP_LIMIT || stack.count - bottom > STACK_LIMIT) {
                stack.probe?.fault(steps.value > STEP_LIMIT ? LoomEvaluationProbe.Fault.instructionLimit : LoomEvaluationProbe.Fault.stackLimit, stack);
                return NIL;
            }
            const ins = code[pc];
            switch (ins.$) {
                case 'push':
                    stack.append(ins._0);
                    break;
                case 'slot': {
                    const s = ins._0;
                    stack.append(s >= 0 && s < slots.length ? slots[s] : NIL);
                    break;
                }
                case 'local':
                    stack.append(locals.at(ins._0, stack) ?? NIL);
                    break;
                case 'localField': {
                    steps.value += 1;
                    const base = locals.at(ins._0, stack);
                    if (base !== null) {
                        const v = ins._1.readValue(base);
                        stack.append(v !== null ? v : chargedField(base, ins._1, steps));
                    } else {
                        stack.append(NIL);
                    }
                    break;
                }
                case 'localIndex': {
                    steps.value += 2;
                    const base = locals.at(ins._0, stack);
                    if (base !== null) {
                        const v = base.listElement(ins._1);
                        if (v !== null) {
                            stack.append(v);
                        } else {
                            if (base.k === K.string) steps.value += utf8Count(base.v) >> 5;
                            stack.append(subscriptValue(base, Value.int(ins._1)));
                        }
                    } else {
                        stack.append(NIL);
                    }
                    break;
                }
                case 'field': {
                    const site = ins._0;
                    const base = pop(stack, bottom);
                    if (base.k === K.record) {
                        stack.append(site.read(base.v));
                    } else {
                        if (base.k === K.string) steps.value += utf8Count(base.v) >> 5;
                        stack.append(fieldNamed(base, site.name));
                    }
                    break;
                }
                case 'index': {
                    const i = pop(stack, bottom);
                    const base = pop(stack, bottom);
                    if (base.k === K.string) steps.value += utf8Count(base.v) >> 5;
                    stack.append(subscriptValue(base, i));
                    break;
                }
                case 'unary': {
                    const v = pop(stack, bottom);
                    if (ins._0 === UnaryOp.not) {
                        stack.append(Value.bool(!v.isTruthy));
                    } else if (v.k === K.int) {
                        stack.append(Value.int(0 - v.v));
                    } else {
                        stack.append(Value.double(-(v.asDouble ?? 0)));
                    }
                    break;
                }
                case 'binary': {
                    const op = ins._0;
                    const b = pop(stack, bottom);
                    const a = pop(stack, bottom);
                    steps.value += binaryCost(op, a, b);
                    stack.append(binary(op, a, b));
                    break;
                }
                case 'jump':
                    pc = ins._0;
                    continue;
                case 'jumpIfFalse': {
                    const v = pop(stack, bottom);
                    if (!v.isTruthy) {
                        pc = ins._0;
                        continue;
                    }
                    break;
                }
                case 'shortCircuit': {
                    const v = pop(stack, bottom);
                    if (decides(ins._0, v)) {
                        stack.append(v);
                        pc = ins._1;
                        continue;
                    }
                    break;
                }
                case 'call': {
                    const fn = ins._0;
                    const n = Math.min(ins._1, stack.count - bottom);
                    if (n === 1 && (fn === Builtin.lower || fn === Builtin.upper)) {
                        const value = stack.removeLast();
                        steps.value += size(value);
                        stack.append(steps.value > STEP_LIMIT ? NIL : LoomText.changeCase(fn, value));
                        break;
                    }
                    if (n === 2 && fn === Builtin.contains) {
                        const text = stack.get(stack.count - 2);
                        if (text.k === K.string) {
                            const part = stack.removeLast();
                            stack.removeLast();
                            steps.value += (utf8Count(text.v) >> 5) + size(part);
                            stack.append(steps.value > STEP_LIMIT ? NIL : Value.bool(LoomText.contains(text.v, part.text)));
                            break;
                        }
                    }
                    let r;
                    {
                        const args = stack.top(n);
                        steps.value += costCall(fn, args);
                        let member = null;
                        if (steps.value > STEP_LIMIT) {
                            r = NIL;
                        } else if (fn === Builtin.contains && n === 2 && (member = ListMembership.lookup(stack, args[0], args[1], pc)) !== null) {
                            r = member;
                        } else {
                            r = call(fn, args, env);
                        }
                    }
                    stack.removeLast$_(n);
                    stack.append(r);
                    break;
                }
                case 'host': {
                    const n = Math.min(ins._1, stack.count - bottom);
                    const args = stack.popArray(n);
                    stack.append(env !== null && env !== undefined ? envHost(env, ins._0, args) : NIL);
                    break;
                }
                case 'apply': {
                    const f = ins._0;
                    const n = Math.min(ins._1, stack.count - bottom);
                    const tail = pc === code.length - 1;
                    if (!((tail ? Math.floor(depth / TAIL_DEPTH_UNIT) < TAIL_DEPTH_LIMIT : depth % TAIL_DEPTH_UNIT < CALL_DEPTH_LIMIT) && f >= 0 && f < program.length)) {
                        stack.probe?.fault(LoomEvaluationProbe.Fault.callDepth, stack, f, stack.count - n, n);
                        stack.removeLast$_(n);
                        stack.append(NIL);
                        break;
                    }
                    const callee = program[f];
                    const base = stack.count - n;
                    stack.probe?.enter(f, base, n);
                    let r;
                    const head = callee.code.length > 0 ? callee.code[0] : null;
                    if (head !== null && head.$ === 'frame') {
                        const frameSize = Math.max(n, head._0);
                        stack.appendNulls(frameSize - n);
                        r = interpretFrom(callee, 1, slots, VMLocals.init$frame$size(base, frameSize), env, program, depth + (tail ? TAIL_DEPTH_UNIT : 1), steps, stack);
                    } else {
                        r = runLocals(callee, slots, VMLocals.init$frame$size(base, n), env, program, depth + (tail ? TAIL_DEPTH_UNIT : 1), steps, stack);
                    }
                    stack.probe?.leave();
                    stack.trim(base);
                    steps.value += 1 + cost(r);
                    if (steps.value > STEP_LIMIT) return NIL;
                    stack.append(r);
                    break;
                }
                case 'each': {
                    const op = ins._0, f = ins._1, frameBase = ins._2;
                    const initial = op === EachOp.reduce ? pop(stack, bottom) : NIL;
                    const source = pop(stack, bottom);
                    if (!(depth % TAIL_DEPTH_UNIT < CALL_DEPTH_LIMIT && f >= 0 && f < program.length)) {
                        stack.probe?.fault(LoomEvaluationProbe.Fault.callDepth, stack, f);
                        stack.append(NIL);
                        break;
                    }
                    stack.probe?.enter(f, -1, 0);
                    const rows = op === EachOp.sortBy ? source.asList : null;
                    const body = program[f];
                    let r;
                    const fast = body.fast;
                    if ((op === EachOp.map || rows !== null) && source.k === K.list
                        && fast.$ === 'operand' && fast._0.$ === 'localField' && fast._0._0 === frameBase) {
                        r = mappedFields(source.v, fast._0._1, steps);
                    } else {
                        r = each(rows === null ? op : EachOp.map, source, initial, body, frameBase, slots, locals, env, program, depth, steps, stack);
                    }
                    stack.probe?.leave();
                    if (r === null) return NIL;
                    if (rows !== null && r.k === K.list) {
                        stack.append(sortedItems(rows, r.v));
                    } else {
                        stack.append(r);
                    }
                    break;
                }
                case 'frame': {
                    const frameSize = ins._0;
                    const count = locals.count;
                    if (locals.isFrame && count >= frameSize) break;
                    const base = stack.count;
                    let i = 0;
                    while (i < count) {
                        stack.append(locals.at(i, stack) ?? NIL);
                        i += 1;
                    }
                    stack.appendNulls(frameSize - count);
                    locals = VMLocals.init$frame$size(base, stack.count - base);
                    bottom = stack.count;
                    break;
                }
                case 'store': {
                    const index = ins._0;
                    const v = pop(stack, bottom);
                    if (locals.isFrame && index < locals.size) stack.set(locals.base + index, v);
                    break;
                }
                case 'concat': {
                    const n = Math.min(ins._0, stack.count - bottom);
                    let s = '';
                    let sBytes = 0;
                    let fits = true;
                    for (const v of stack.suffix(n)) {
                        if (!fits) break;
                        const t = v.text;
                        const tBytes = utf8Count(t);
                        fits = sBytes + tBytes <= STRING_LIMIT;
                        if (fits) {
                            s += t;
                            sBytes += tBytes;
                        }
                    }
                    stack.removeLast$_(n);
                    steps.value += sBytes >> 5;
                    stack.append(fits ? Value.string(s) : NIL);
                    break;
                }
                case 'makeRecord': {
                    const literal = ins._0;
                    let made;
                    if (literal.keys.length <= stack.count - bottom) {
                        made = Value.record(literal.make(stack.popArray(literal.keys.length), 0));
                    } else {
                        const n = stack.count - bottom;
                        const r = new Map();
                        const keys = literal.keys.slice(literal.keys.length - Math.min(n, literal.keys.length));
                        const values = stack.suffix(n);
                        const pairs = Math.min(keys.length, values.length);
                        for (let j = 0; j < pairs; j++) r.set(keys[j], values[j]);
                        stack.removeLast$_(n);
                        made = Value.record(r);
                    }
                    const nodes = LoomRuntimeLimits.consumed(made);
                    steps.value += nodes >> 4;
                    stack.append(nodes <= LoomRuntimeLimits.valueNodes ? made : NIL);
                    break;
                }
                case 'makeList': {
                    const n = Math.min(ins._0, stack.count - bottom);
                    const l = stack.popArray(n);
                    const made = Value.list(l);
                    const nodes = LoomRuntimeLimits.consumed(made);
                    steps.value += nodes >> 4;
                    stack.append(nodes <= LoomRuntimeLimits.valueNodes ? made : NIL);
                    break;
                }
                default:
                    break;
            }
            pc += 1;
        }
        return stack.count > bottom ? stack.get(stack.count - 1) : NIL;
    } finally {
        stack.trim(entry);
    }
}

function sortedItems(items, keys) {
    if (keys.length > 0 && keys[0].k === K.int && keys[keys.length - 1].k === K.int) {
        const ranks = [];
        for (let i = 0; i < keys.length; i++) {
            const key = keys[i];
            if (key.k !== K.int) break;
            ranks.push([key.v, i]);
        }
        if (ranks.length === keys.length) {
            ranks.sort((a, b) => (a[0] !== b[0] ? (a[0] < b[0] ? -1 : 1) : a[1] - b[1]));
            return Value.list(ranks.map(r => items[r[1]]));
        }
    }
    const order = sortBy(keys.map((_, i) => i), (a, b) => precedes(keys[a], keys[b], a < b));
    return Value.list(order.map(i => items[i]));
}

function mappedFields(items, site, steps) {
    const result = [];
    for (const item of items) {
        const read = site.readValue(item);
        const value = read !== null ? read : chargedField(item, site, steps);
        steps.value += 2 + cost(value);
        if (!(steps.value <= STEP_LIMIT)) return null;
        result.push(value);
    }
    return Value.list(result);
}

function each(op, source, initial, body, base, slots, locals, env, program, depth, steps, stack) {
    const NIL = Value.null;
    let list = null, record = null;
    switch (source.k) {
        case K.list: list = source.v; break;
        case K.record:
            if (op === EachOp.sortBy) {
                const entries = source.v;
                const shape = VM.entryShape;
                list = entries.values.map((v, i) => shape.make(Value.string(entries.shape.keys[i]), v));
            } else {
                record = source.v;
            }
            break;
        default: list = []; break;
    }
    const itemCount = list !== null ? list.length : record.count;
    const itemAt = list !== null ? i => list[i] : i => VM.entryShape.make(Value.string(record.shape.keys[i]), record.values[i]);
    const frame = stack.count;
    const outerMembership = stack.membership;
    stack.membership = itemCount >= 32 ? ListMembership.first : ListMembership.inactive;
    try {
        const kept = Math.min(base, locals.count);
        let j = 0;
        while (j < kept) {
            stack.append(locals.at(j, stack) ?? NIL);
            j += 1;
        }
        stack.appendNulls(base - kept);
        const x = frame + base + (op === EachOp.reduce ? 1 : 0);
        if (op === EachOp.reduce) stack.append(initial);
        stack.append(NIL);
        stack.append(NIL);
        const view = VMLocals.init$frame$size(frame, stack.count - frame);
        const out = [];
        let acc = op === EachOp.sum ? Value.int(0) : NIL;
        let best = NIL;
        let hits = 0;
        const keyed = [];
        const grouped = new Map();
        const itemLocal = x - frame;
        let itemField = null;
        let operation = null;
        let right = NIL;
        const fast = body.fast;
        if (fast.$ === 'operand' && fast._0.$ === 'localField' && fast._0._0 === itemLocal) {
            itemField = fast._0._1;
        } else if (fast.$ === 'binary' && fast._0.$ === 'localField' && fast._0._0 === itemLocal && fast._1.isLoopInvariant(base)) {
            itemField = fast._0._1;
            operation = fast._2;
            right = operandValue(fast._1, slots, view, stack, steps);
        } else if (fast.$ === 'binary' && fast._0.$ === 'local' && fast._0._0 === itemLocal && fast._1.isLoopInvariant(base)) {
            operation = fast._2;
            right = operandValue(fast._1, slots, view, stack, steps);
        }
        for (let i = 0; i < itemCount; i++) {
            const item = itemAt(i);
            let r;
            if (itemField !== null) {
                steps.value += 1;
                const read = itemField.readValue(item);
                const field = read !== null ? read : chargedField(item, itemField, steps);
                if (operation !== null) {
                    steps.value += binaryCost(operation, field, right);
                    r = binary(operation, field, right);
                } else {
                    r = field;
                }
            } else if (operation !== null) {
                steps.value += 1 + binaryCost(operation, item, right);
                r = binary(operation, item, right);
            } else {
                stack.set(x, item);
                stack.set(x + 1, Value.int(i));
                r = runLocals(body, slots, view, env, program, depth + 1, steps, stack);
            }
            steps.value += 1 + cost(r);
            if (steps.value > STEP_LIMIT) return null;
            switch (op) {
                case EachOp.map: out.push(r); break;
                case EachOp.filter: if (r.isTruthy) out.push(item); break;
                case EachOp.sum: acc = binary(BinaryOp.add, acc, r); break;
                case EachOp.sortBy: keyed.push([r, i]); break;
                case EachOp.any: if (r.isTruthy) return Value.true; break;
                case EachOp.all: if (!r.isTruthy) return Value.false; break;
                case EachOp.count: if (r.isTruthy) hits += 1; break;
                case EachOp.find: if (r.isTruthy) return item; break;
                case EachOp.findIndex: if (r.isTruthy) return Value.int(i); break;
                case EachOp.minBy: case EachOp.maxBy: {
                    let better = false;
                    if (best.k !== K.null) {
                        const c = compare(r, best);
                        better = c !== null && (op === EachOp.minBy ? c < 0 : c > 0);
                    }
                    if (r.k !== K.null && (best.k === K.null || better)) {
                        best = r;
                        acc = item;
                    }
                    break;
                }
                case EachOp.reduce: stack.set(x - 1, r); break;
                case EachOp.groupBy: {
                    steps.value += cost(item);
                    if (!(steps.value <= STEP_LIMIT)) return null;
                    if (r.k === K.list || r.k === K.record || r.k === K.null) return NIL;
                    const key = r.text;
                    let group = grouped.get(key);
                    if (group === undefined) grouped.set(key, (group = []));
                    group.push(item);
                    break;
                }
            }
        }
        switch (op) {
            case EachOp.map: case EachOp.filter: return Value.list(out);
            case EachOp.sum: case EachOp.minBy: case EachOp.maxBy: return acc;
            case EachOp.sortBy:
                sortBy(keyed, (a, b) => precedes(a[0], b[0], a[1] < b[1]));
                return Value.list(keyed.map(k => itemAt(k[1])));
            case EachOp.any: return Value.false;
            case EachOp.all: return Value.true;
            case EachOp.count: return Value.int(hits);
            case EachOp.find: return NIL;
            case EachOp.findIndex: return Value.int(-1);
            case EachOp.reduce: return stack.at(x - 1) ?? NIL;
            case EachOp.groupBy: {
                const fields = new Map();
                for (const [key, items] of grouped) fields.set(key, Value.list(items));
                return admitted(Value.record(fields));
            }
        }
        return NIL;
    } finally {
        stack.membership = outerMembership;
        stack.trim(frame);
    }
}

function toInt(d) {
    if (!(Number.isFinite(d) && Math.abs(d) < 9.2e18)) return Value.double(d);
    const i = intExactly(Math.trunc(d));
    return i === null ? Value.double(d) : Value.int(i);
}

let entryShape = null;

function recordEntries(record) {
    const shape = VM.entryShape;
    const keys = record.shape.keys, values = record.values;
    const out = new Array(values.length);
    for (let i = 0; i < values.length; i++) out[i] = shape.make(Value.string(keys[i]), values[i]);
    return out;
}

function entries(value) {
    if (value.k !== K.record) return value;
    return Value.list(recordEntries(value.v));
}

function fieldSite(base, site) {
    if (base.k === K.record) return site.read(base.v);
    return fieldNamed(base, site.name);
}

function fieldNamed(base, name) {
    switch (base.k) {
        case K.record: return base.v.get(name) ?? Value.null;
        case K.list: {
            const l = base.v;
            switch (name) {
                case 'count': return Value.int(l.length);
                case 'first': return l.length > 0 ? l[0] : Value.null;
                case 'last': return l.length > 0 ? l[l.length - 1] : Value.null;
                case 'isEmpty': return Value.bool(l.length === 0);
                default: return Value.null;
            }
        }
        case K.string: {
            const s = base.v;
            switch (name) {
                case 'count': return fitsBytes(s, STRING_LIMIT) ? Value.int(charCount(s)) : Value.null;
                case 'isEmpty': return Value.bool(s.length === 0);
                case 'upper': return string(uppercased(s));
                case 'lower': return string(lowercased(s));
                default: return Value.null;
            }
        }
        default: return Value.null;
    }
}

function subscriptValue(base, i) {
    switch (base.k) {
        case K.list: {
            const l = base.v;
            const n = i.asInt;
            if (n === null || !(n >= 0 && n < l.length)) return Value.null;
            return l[n];
        }
        case K.record:
            return base.v.get(i.text) ?? Value.null;
        case K.string: {
            const s = base.v;
            const n = i.asInt;
            if (n === null || n < 0) return Value.null;
            if (isSimple(s)) return n < s.length ? Value.string(s[n]) : Value.null;
            const chars = characters(s);
            return n < chars.length ? Value.string(chars[n]) : Value.null;
        }
        default:
            return Value.null;
    }
}

function numeric(a, b, i, d) {
    if (a.k === K.int && b.k === K.int) {
        const r = i(a.v, b.v);
        return r === null ? Value.double(d(a.v, b.v)) : Value.int(r);
    }
    const x = a.asDouble, y = b.asDouble;
    if (x === null || y === null) return Value.null;
    return Value.double(d(x, y));
}

function precedes(a, b, earlier) {
    if (a.k === K.int && b.k === K.int) return earlier ? a.v <= b.v : a.v < b.v;
    if (a.k === K.string && b.k === K.string) {
        const c = compareStrings(a.v, b.v);
        return earlier ? c <= 0 : c < 0;
    }
    const order = sortOrder(a, b);
    return order === 0 ? earlier : order < 0;
}

function sortOrder(a, b) {
    const c = compare(a, b);
    return c !== null ? c : (a.k === K.null ? 1 : 0) - (b.k === K.null ? 1 : 0);
}

function compare(a, b) {
    if (a.k === K.string && b.k === K.string) {
        const c = compareStrings(a.v, b.v);
        return c < 0 ? -1 : c > 0 ? 1 : 0;
    }
    if (a.k === K.int && b.k === K.int) return a.v < b.v ? -1 : a.v > b.v ? 1 : 0;
    if (a.k === K.int && b.k === K.double) return integerDoubleOrder(a.v, b.v);
    if (a.k === K.double && b.k === K.int) return 0 - integerDoubleOrder(b.v, a.v);
    const x = a.asDouble, y = b.asDouble;
    if (x === null || y === null) return null;
    return x < y ? -1 : x > y ? 1 : 0;
}

function integerDoubleOrder(integer, number) {
    const r = integer;
    if (r < number) return -1;
    if (r > number) return 1;
    if (r === number) {
        const exact = intExactly(number);
        if (exact === null) return -1;
        return integer < exact ? -1 : integer > exact ? 1 : 0;
    }
    return 0;
}

function equal(a, b) {
    if (a.equals(b)) return true;
    if (a.k === K.int && b.k === K.double) return intExactly(b.v) === a.v;
    if (a.k === K.double && b.k === K.int) return intExactly(a.v) === b.v;
    return false;
}

function binary(op, a, b) {
    const ak = a.k, bk = b.k;
    if (ak === K.int && bk === K.int) {
        const r = integers(op, a.v, b.v);
        if (r !== null) return r;
    } else if (ak === K.double && bk === K.double) {
        const r = doubles(op, a.v, b.v);
        if (r !== null) return r;
    } else if (ak === K.int && bk === K.double) {
        const r = mixedComparison(op, a.v, b.v, true) ?? doubles(op, a.v, b.v);
        if (r !== null) return r;
    } else if (ak === K.double && bk === K.int) {
        const r = mixedComparison(op, b.v, a.v, false) ?? doubles(op, a.v, b.v);
        if (r !== null) return r;
    }
    return mixed(op, a, b);
}

function mixedComparison(op, integer, number, integerFirst) {
    switch (op) {
        case BinaryOp.eq: return Value.bool(intExactly(number) === integer);
        case BinaryOp.ne: return Value.bool(intExactly(number) !== integer);
        case BinaryOp.lt: {
            const o = integerDoubleOrder(integer, number);
            return Value.bool(integerFirst ? o < 0 : o > 0);
        }
        case BinaryOp.le: {
            const o = integerDoubleOrder(integer, number);
            return Value.bool(integerFirst ? o <= 0 : o >= 0);
        }
        case BinaryOp.gt: {
            const o = integerDoubleOrder(integer, number);
            return Value.bool(integerFirst ? o > 0 : o < 0);
        }
        case BinaryOp.ge: {
            const o = integerDoubleOrder(integer, number);
            return Value.bool(integerFirst ? o >= 0 : o <= 0);
        }
        default: return null;
    }
}

function doubles(op, x, y) {
    switch (op) {
        case BinaryOp.add: return Value.double(x + y);
        case BinaryOp.sub: return Value.double(x - y);
        case BinaryOp.mul: return Value.double(x * y);
        case BinaryOp.div: return y !== 0 ? Value.double(x / y) : Value.null;
        case BinaryOp.lt: return Value.bool(x < y);
        case BinaryOp.le: return Value.bool(!(x > y));
        case BinaryOp.gt: return Value.bool(x > y);
        case BinaryOp.ge: return Value.bool(!(x < y));
        case BinaryOp.eq: return Value.bool(x === y);
        case BinaryOp.ne: return Value.bool(x !== y);
        default: return null;
    }
}

function integers(op, x, y) {
    switch (op) {
        case BinaryOp.add: {
            const r = addExact(x, y);
            return r === null ? null : Value.int(r);
        }
        case BinaryOp.sub: {
            const r = subExact(x, y);
            return r === null ? null : Value.int(r);
        }
        case BinaryOp.mul: {
            const r = mulExact(x, y);
            return r === null ? null : Value.int(r);
        }
        case BinaryOp.mod:
            return y === 0 ? Value.null : Value.int((x % y) + 0);
        case BinaryOp.eq: return Value.bool(x === y);
        case BinaryOp.ne: return Value.bool(x !== y);
        case BinaryOp.lt: return Value.bool(x < y);
        case BinaryOp.le: return Value.bool(x <= y);
        case BinaryOp.gt: return Value.bool(x > y);
        case BinaryOp.ge: return Value.bool(x >= y);
        case BinaryOp.and: return Value.int(x !== 0 ? y : x);
        case BinaryOp.or: return Value.int(x !== 0 ? x : y);
        case BinaryOp.coalesce: return Value.int(x);
        case BinaryOp.div: return null;
    }
    return null;
}

const plus = (x, y) => x + y;
const minus = (x, y) => x - y;
const times = (x, y) => x * y;

function mixed(op, a, b) {
    switch (op) {
        case BinaryOp.add:
            if (a.k === K.string) return joined(a.v, b.text);
            if (b.k === K.string) return joined(a.text, b.v);
            if (a.k === K.list && b.k === K.list && a.v.length + b.v.length <= COLLECTION_LIMIT) return admitted(Value.list(a.v.concat(b.v)));
            return numeric(a, b, addExact, plus);
        case BinaryOp.sub: return numeric(a, b, subExact, minus);
        case BinaryOp.mul: return numeric(a, b, mulExact, times);
        case BinaryOp.div: {
            if (a.k === K.int && b.k === K.int) {
                const x = a.v, y = b.v;
                if (y === 0) return Value.null;
                if (x % y === 0) return Value.int(Math.trunc(x / y) + 0);
            }
            const x = a.asDouble, y = b.asDouble;
            if (x === null || y === null || y === 0) return Value.null;
            return Value.double(x / y);
        }
        case BinaryOp.mod: {
            if (a.k === K.int && b.k === K.int) {
                if (b.v === 0) return Value.null;
                return Value.int((a.v % b.v) + 0);
            }
            const x = a.asDouble, y = b.asDouble;
            if (x === null || y === null || y === 0) return Value.null;
            return Value.double(x % y);
        }
        case BinaryOp.eq: return Value.bool(equal(a, b));
        case BinaryOp.ne: return Value.bool(!equal(a, b));
        case BinaryOp.lt: return Value.bool((compare(a, b) ?? 0) < 0);
        case BinaryOp.le: {
            const c = compare(a, b);
            return Value.bool(c !== null ? c <= 0 : false);
        }
        case BinaryOp.gt: return Value.bool((compare(a, b) ?? 0) > 0);
        case BinaryOp.ge: {
            const c = compare(a, b);
            return Value.bool(c !== null ? c >= 0 : false);
        }
        case BinaryOp.and: return a.isTruthy ? b : a;
        case BinaryOp.or: return a.isTruthy ? a : b;
        case BinaryOp.coalesce: return a.k === K.null ? b : a;
    }
    return Value.null;
}

function joined(a, b) {
    if ((a.length + b.length) * 3 > STRING_LIMIT && utf8Count(a) + utf8Count(b) > STRING_LIMIT) return Value.null;
    return Value.string(a + b);
}

function fill(fmt, values) {
    if (!fitsBytes(fmt, STRING_LIMIT)) return null;
    const bytes = utf8(fmt);
    const outParts = [];
    let outCount = 0;
    let next = 0;

    const number = from => {
        let j = from, n = 0;
        while (j < bytes.length && j - from < 3 && bytes[j] >= 48 && bytes[j] <= 57) {
            n = n * 10 + (bytes[j] - 48);
            j += 1;
        }
        return j > from ? { value: n, end: j } : null;
    };

    const conversion = from => {
        let j = from;
        while (j < bytes.length && j - from < 2 && bytes[j] === 0x6c) j += 1;
        if (!(j < bytes.length && (bytes[j] === 0x64 || (j === from && bytes[j] === 0x40)))) return null;
        return j + 1;
    };

    const replacement = i => {
        if (bytes[i] === 0x25 && i + 1 < bytes.length) {
            if (bytes[i + 1] === 0x25) return { text: '%', end: i + 2 };
            if (next < values.length) {
                const end = conversion(i + 1);
                if (end !== null) {
                    const value = values[next];
                    next += 1;
                    return { text: value, end };
                }
            }
            const num = number(i + 1);
            if (num !== null && num.end < bytes.length && bytes[num.end] === 0x24) {
                const end = conversion(num.end + 1);
                if (end !== null && num.value >= 1 && num.value <= values.length) return { text: values[num.value - 1], end };
            }
        } else if (bytes[i] === 0x7b) {
            const num = number(i + 1);
            if (num !== null && num.end < bytes.length && bytes[num.end] === 0x7d && num.value < values.length) {
                return { text: values[num.value], end: num.end + 1 };
            }
        }
        return null;
    };

    let literalStart = 0;
    let i = 0;
    while (i < bytes.length) {
        const match = replacement(i);
        if (match === null) {
            i += 1;
            continue;
        }
        const literal = bytes.subarray(literalStart, i);
        const text = utf8(match.text);
        if (!(outCount + literal.length + text.length <= STRING_LIMIT)) return null;
        outParts.push(literal, text);
        outCount += literal.length + text.length;
        i = match.end;
        literalStart = i;
    }
    if (literalStart === 0) return fmt;
    const tail = bytes.subarray(literalStart);
    if (!(outCount + tail.length <= STRING_LIMIT)) return null;
    outParts.push(tail);
    outCount += tail.length;
    const out = new Uint8Array(outCount);
    let at = 0;
    for (const part of outParts) {
        out.set(part, at);
        at += part.length;
    }
    return fromUTF8(out);
}

function precedesASCII(lhs, rhs, upper) {
    const converted = byte => {
        if (upper) return byte >= 97 && byte <= 122 ? byte - 32 : byte;
        return byte >= 65 && byte <= 90 ? byte + 32 : byte;
    };
    const prefixLimit = 32;
    for (let k = 0; k < prefixLimit; k++) {
        if (k >= lhs.length || k >= rhs.length) return lhs.length < rhs.length;
        const a = lhs.charCodeAt(k), b = rhs.charCodeAt(k);
        if (a === b) continue;
        const x = converted(a), y = converted(b);
        if (x !== y) return x < y;
    }
    if (upper) return compareStrings(uppercased(lhs), uppercased(rhs)) < 0;
    return compareStrings(lowercased(lhs), lowercased(rhs)) < 0;
}

function contains(a0, a1) {
    switch (a0.k) {
        case K.list: {
            const items = a0.v;
            if (a1.k === K.int) {
                const target = a1.v;
                return Value.bool(items.some(item => (item.k === K.int || item.k === K.double) && item.v === target));
            }
            return Value.bool(items.some(v => equal(v, a1)));
        }
        case K.string: return Value.bool(LoomText.contains(a0.v, a1.text));
        case K.record: return Value.bool(a0.v.get(a1.text) !== null);
        default: return Value.false;
    }
}

function splitMix(seed) { return splitMix64Unit(U64.ofInt(seed)); }

function call(fn, args, env) {
    const NIL = Value.null;
    const a0 = args.length > 0 ? args[0] : NIL;
    const a1 = args.length > 1 ? args[1] : NIL;
    switch (fn) {
        case Builtin.count:
            switch (a0.k) {
                case K.list: return Value.int(a0.v.length);
                case K.string: return Value.int(charCount(a0.v));
                case K.record: return Value.int(a0.v.count);
                case K.spans: return Value.int(a0.v.count);
                default: return Value.int(0);
            }
        case Builtin.utf16: return Value.int(a0.text.length);
        case Builtin.str: return string(a0.text);
        case Builtin.upper: return LoomText.upper(a0);
        case Builtin.lower: return LoomText.lower(a0);
        case Builtin.min: case Builtin.max: {
            const vs = (args.length === 1 ? (a0.asList ?? []) : args).filter(v => v.k !== K.null);
            if (vs.length === 0) return NIL;
            let result = vs[0];
            for (let i = 1; i < vs.length; i++) {
                const e = vs[i];
                if (fn === Builtin.min ? (compare(e, result) ?? 0) < 0 : (compare(result, e) ?? 0) < 0) result = e;
            }
            return result;
        }
        case Builtin.abs:
            if (a0.k === K.int) return Value.int(Math.abs(a0.v));
            {
                const d = a0.asDouble;
                return d === null ? NIL : Value.double(Math.abs(d));
            }
        case Builtin.round: case Builtin.floor: case Builtin.ceil: {
            if (a0.k === K.int) return a0;
            const number = a0.asDouble;
            if (number === null) return NIL;
            if (fn === Builtin.floor) return toInt(Math.floor(number));
            if (fn === Builtin.ceil) return toInt(Math.ceil(number));
            return toInt(rounded(number));
        }
        case Builtin.fixed: {
            const digits = Math.max(0, Math.min(10, a1.asInt ?? 0));
            if (a0.k === K.int) {
                const fraction = digits === 0 ? '' : '.' + '0'.repeat(digits);
                return Value.string(String(a0.v) + fraction);
            }
            return Value.string(format(`%.${digits}f`, a0.asDouble ?? 0));
        }
        case Builtin.contains:
            return contains(a0, a1);
        case Builtin.join: {
            const separator = args.length > 1 ? a1.text : ', ';
            const separatorBytes = utf8Count(separator);
            let out = '';
            let outBytes = 0;
            const list = a0.asList ?? [];
            for (let i = 0; i < list.length; i++) {
                const t = list[i].text;
                const addedBytes = utf8Count(t) + (i > 0 ? separatorBytes : 0);
                if (!(outBytes + addedBytes <= STRING_LIMIT)) return NIL;
                if (i > 0) out += separator;
                out += t;
                outBytes += addedBytes;
            }
            return Value.string(out);
        }
        case Builtin.l10n: {
            const hasEnv = env !== null && env !== undefined;
            if (args.length > 1 && hasEnv) {
                const s = envFormatted(env, a0.text, args.slice(1));
                if (s !== null) return string(s);
            }
            const fmt = hasEnv ? env.localized(a0.text) : a0.text;
            if (args.length === 1) return string(fmt);
            const values = args.slice(1).map(v => v.text);
            const filled = fill(fmt, values);
            return filled === null ? NIL : Value.string(filled);
        }
        case Builtin.plural: {
            const n = a0.asInt ?? 0;
            const forms = args.slice(1);
            if (forms.length === 0) return NIL;
            const magnitude = Math.abs(n);
            const n10 = magnitude % 10, n100 = magnitude % 100;
            let idx;
            if (forms.length >= 3) {
                idx = n10 === 1 && n100 !== 11 ? 0 : (n10 >= 2 && n10 <= 4 && !(n100 >= 12 && n100 <= 14) ? 1 : 2);
            } else {
                idx = magnitude === 1 ? 0 : forms.length - 1;
            }
            const form = forms[idx].text;
            const formBytes = utf8Count(form);
            if (!(formBytes <= STRING_LIMIT)) return NIL;
            const number = String(n);
            let marks = 0;
            for (let i = 0; i < form.length; i++) if (form.charCodeAt(i) === 35) marks += 1;
            const extraBytes = marks * (number.length - 1);
            if (!(extraBytes <= STRING_LIMIT - formBytes)) return NIL;
            return Value.string(form.split('#').join(number));
        }
        case Builtin.range: {
            const lo = args.length > 1 ? (a0.asInt ?? 0) : 0;
            const hi = args.length > 1 ? (a1.asInt ?? 0) : (a0.asInt ?? 0);
            if (!(hi > lo)) return Value.list([]);
            const span = subExact(hi, lo);
            const n = span === null ? COLLECTION_LIMIT : Math.min(span, COLLECTION_LIMIT);
            const out = new Array(n);
            for (let i = 0; i < n; i++) out[i] = Value.int(lo + i);
            return Value.list(out);
        }
        case Builtin.first: {
            const l = a0.asList;
            return l !== null && l.length > 0 ? l[0] : NIL;
        }
        case Builtin.last: {
            const l = a0.asList;
            return l !== null && l.length > 0 ? l[l.length - 1] : NIL;
        }
        case Builtin.sum: {
            if (args.length > 1) {
                let items;
                switch (a0.k) {
                    case K.list: items = a0.v; break;
                    case K.record: items = recordEntries(a0.v); break;
                    default: return Value.int(0);
                }
                const site = LoomFieldSite.make(a1.text);
                let result = Value.int(0);
                for (const value of items) result = binary(BinaryOp.add, result, fieldSite(value, site));
                return result;
            }
            const list = a0.asList;
            if (list === null) return Value.int(0);
            let total = 0;
            for (let index = 0; index < list.length; index++) {
                const item = list[index];
                if (item.k === K.int) {
                    const nextTotal = addExact(total, item.v);
                    if (nextTotal !== null) {
                        total = nextTotal;
                        continue;
                    }
                }
                let result = binary(BinaryOp.add, Value.int(total), item);
                let next = index + 1;
                if (result.k === K.double) {
                    let sum = result.v;
                    while (next < list.length) {
                        const v = list[next];
                        if (v.k === K.double) sum += v.v;
                        else if (v.k === K.int) sum += v.v;
                        else break;
                        next += 1;
                    }
                    result = Value.double(sum);
                }
                for (let k = next; k < list.length; k++) result = binary(BinaryOp.add, result, list[k]);
                return result;
            }
            return Value.int(total);
        }
        case Builtin.sort: {
            const l = a0.asList;
            if (l === null) return NIL;
            if (!(args.length > 1)) return Value.list(sortBy(l.slice(), (a, b) => sortOrder(a, b) < 0));
            const site = LoomFieldSite.make(a1.text);
            if ((site.name === 'upper' || site.name === 'lower') && l.some(v => v.asString !== null)) {
                if (l.every(v => v.k === K.string && v.v.length <= STRING_LIMIT && !/[^\x00-\x7f]/.test(v.v))) {
                    const upper = site.name === 'upper';
                    return Value.list(sortBy(l.slice(), (a, b) => (a.k === K.string && b.k === K.string ? precedesASCII(a.v, b.v, upper) : false)));
                }
                return Value.list(sortBy(l.slice(), (a, b) => sortOrder(fieldSite(a, site), fieldSite(b, site)) < 0));
            }
            const keys = l.map(v => fieldSite(v, site));
            const order = sortBy(l.map((_, i) => i), (a, b) => sortOrder(keys[a], keys[b]) < 0);
            return Value.list(order.map(i => l[i]));
        }
        case Builtin.reverse:
            if (a0.k === K.string) return string(charList(a0.v).reverse().join(''));
            return Value.list((a0.asList ?? []).slice().reverse());
        case Builtin.slice: {
            const l = a0.asList;
            if (l === null) return NIL;
            const from = Math.max(0, Math.min(l.length, a1.asInt ?? 0));
            const to = args.length > 2 ? Math.max(from, Math.min(l.length, args[2].asInt ?? l.length)) : l.length;
            return Value.list(l.slice(from, to));
        }
        case Builtin.filterEq: {
            const l = a0.asList;
            if (l === null || !(args.length >= 3)) return a0;
            const site = LoomFieldSite.make(a1.text);
            const target = args[2];
            return Value.list(l.filter(v => equal(fieldSite(v, site), target)));
        }
        case Builtin.keys:
            if (a0.k === K.record) return Value.list(a0.v.keys.map(k => Value.string(k)));
            return Value.list([]);
        case Builtin.trim: return LoomText.trim(a0);
        case Builtin.isEmpty: return Value.bool(!a0.isTruthy);
        case Builtin.hex: {
            const i = a0.asInt ?? 0;
            return Value.string(i.toString(16));
        }
        case Builtin.compact: {
            const n = a0.asDouble ?? 0;
            const absn = Math.abs(n);
            if (absn >= 999_950_000) return Value.string(format('%.1fB', n / 1_000_000_000));
            if (absn >= 999_950) return Value.string(format('%.1fM', n / 1_000_000));
            if (absn >= 10_000) return Value.string(format('%.1fK', n / 1000));
            return Value.string(Value.double(n).text);
        }
        case Builtin.color:
            return colorValue(args);
        case Builtin.hsl: {
            const n = args.map(v => v.asDouble ?? 0);
            if (!(n.length >= 3)) return NIL;
            return Value.string(ColorRef.rgba(ColorRef.hsl(n[0], n[1], n[2], n.length > 3 ? n[3] : 1)).string);
        }
        case Builtin.substring:
            return Value.string(LoomText.substring(a0.text, Math.max(0, a1.asInt ?? 0), args.length > 2 ? args[2].asInt : null));
        case Builtin.padStart: case Builtin.padEnd: {
            const s = a0.text;
            const pad = args.length > 2 ? args[2].text : ' ';
            const width = Math.max(0, Math.min(a1.asInt ?? 0, STRING_LIMIT));
            const missing = width - charCount(s);
            if (!(missing > 0) || pad.length === 0) return Value.string(s);
            const padCount = charCount(pad);
            const repetitions = Math.trunc(missing / padCount);
            const tail = prefix(pad, missing % padCount);
            const padBytes = utf8Count(pad);
            if (!(repetitions <= Math.trunc(STRING_LIMIT / padBytes) && repetitions * padBytes + utf8Count(tail) + utf8Count(s) <= STRING_LIMIT)) return NIL;
            const filler = pad.repeat(repetitions) + tail;
            return Value.string(fn === Builtin.padStart ? filler + s : s + filler);
        }
        case Builtin.sin: { const x = a0.asDouble; return x === null ? NIL : Value.double(Math.sin(x)); }
        case Builtin.cos: { const x = a0.asDouble; return x === null ? NIL : Value.double(Math.cos(x)); }
        case Builtin.tan: { const x = a0.asDouble; return x === null ? NIL : Value.double(Math.tan(x)); }
        case Builtin.atan2: {
            const y = a0.asDouble, x = a1.asDouble;
            if (y === null || x === null) return NIL;
            return Value.double(Math.atan2(y, x));
        }
        case Builtin.sqrt: {
            const x = a0.asDouble;
            if (x === null || !(x >= 0)) return NIL;
            return Value.double(Math.sqrt(x));
        }
        case Builtin.pow: {
            if (a0.k === K.int && a1.k === K.int) {
                const power = VM.integerPower(a0.v, a1.v);
                if (power !== null) return Value.int(power);
            }
            const x = a0.asDouble, y = a1.asDouble;
            if (x === null || y === null) return NIL;
            const r = cPow(x, y);
            return Number.isFinite(r) ? Value.double(r) : NIL;
        }
        case Builtin.random: {
            if (env !== null && env !== undefined && typeof env.seed === 'function') env.seed(a0.asInt ?? 0);
            const unit = splitMix(a0.asInt ?? 0);
            const n = a1.asInt;
            if (n !== null && args.length > 1 && n > 0) return Value.int(Math.trunc(unit * n));
            return Value.double(unit);
        }
        default:
            return VM.standardCall(fn, args, env);
    }
}

function colorValue(args) {
    if (args.length === 0) return Value.null;
    const base = ColorRef.operand(args[0]);
    if (base === null) return Value.null;
    let c = base;
    let rest = args.slice(1);
    if (rest.length > 0 && rest[0].k === K.string) {
        let dark = ColorRef.operand(rest[0]);
        if (dark === null) return Value.null;
        let light = base;
        if (light.$ === 'themed') light = light._0;
        if (dark.$ === 'themed') dark = dark._1;
        c = ColorRef.themed(light, dark);
        rest = rest.slice(1);
    }
    if (rest.length > 0 && rest[0].k === K.list) {
        const fixed = rest[0].v;
        const alpha = fixed.length > 0 ? fixed[0].asDouble : null;
        if (alpha === null) return Value.null;
        const made = ColorRef.withAlpha(c, alpha);
        if (made === null) return Value.null;
        c = made;
    } else if (rest.length > 0) {
        const o = rest[0].asDouble;
        if (o !== null) c = ColorRef.withOpacity(c, o);
    }
    const s = c.string;
    return ColorRef.fits(s) ? Value.string(s) : Value.null;
}

export class VM {
    static stackLimit = STACK_LIMIT;
    static stepLimit = STEP_LIMIT;
    static collectionLimit = COLLECTION_LIMIT;
    static callDepthLimit = CALL_DEPTH_LIMIT;
    static tailDepthLimit = TAIL_DEPTH_LIMIT;
    static tailDepthUnit = TAIL_DEPTH_UNIT;
    static stringLimit = STRING_LIMIT;

    static eval$_$slots$locals$env$program(expr, slots, locals, env, program = []) {
        const steps = { value: 0 };
        return runBuffer(expr, slots, new ValueBuffer(locals), env, program, 0, steps);
    }

    static eval$_$slots$locals$env$program$work(expr, slots, locals, env, program = [], work) {
        const steps = { value: 0 };
        try {
            return runBuffer(expr, slots, new ValueBuffer(locals), env, program, 0, steps);
        } finally {
            work.value += steps.value;
        }
    }

    static eval$_$slots$locals$env$program$work$stack(expr, slots, locals, env, program, work, stack) {
        const steps = { value: 0 };
        try {
            return runLocals(expr, slots, VMLocals.init$_(new ValueBuffer(locals)), env, program, 0, steps, stack);
        } finally {
            work.value += steps.value;
        }
    }

    static eval$_$slots$locals$env$program$work$allowance(expr, slots, locals, env, program, work, allowance) {
        const start = STEP_LIMIT - Math.max(STEP_LIMIT, allowance);
        const steps = { value: start };
        try {
            return runBuffer(expr, slots, new ValueBuffer(locals), env, program, 0, steps);
        } finally {
            work.value += steps.value - start;
        }
    }

    static eval$_$slots$locals$env$program$work$allowance$stack(expr, slots, locals, env, program, work, allowance, stack) {
        const start = STEP_LIMIT - Math.max(STEP_LIMIT, allowance);
        const steps = { value: start };
        try {
            return runLocals(expr, slots, VMLocals.init$_(new ValueBuffer(locals)), env, program, 0, steps, stack);
        } finally {
            work.value += steps.value - start;
        }
    }

    static cost$_(v) { return cost(v); }
    static cost$_$_(fn, args) { return costCall(fn, args); }
    static size(v) { return size(v); }
    static decides(op, left) { return decides(op, left); }
    static binaryCost(op, a, b) { return binaryCost(op, a, b); }
    static chargedField(base, site, steps) { return chargedField(base, site, steps); }
    static string(s) { return string(s); }
    static admitted(v) { return admitted(v); }

    static run$_$_$_$_$_$_$_(expr, slots, locals, env, program, depth, steps) {
        return runBuffer(expr, slots, locals, env, program, depth, steps);
    }
    static run$_$_$_$_$_$_$_$_(expr, slots, locals, env, program, depth, steps, stack) {
        return runLocals(expr, slots, locals, env, program, depth, steps, stack);
    }

    static operand(o, slots, locals, stack, steps) { return operandValue(o, slots, locals, stack, steps); }

    static pop(stack, base) { return pop(stack, base); }

    static interpret$_$_$_$_$_$_$_$_(expr, slots, locals, env, program, depth, steps, owner) {
        return interpretOwned(expr, slots, new ValueBuffer(locals), env, program, depth, steps, owner);
    }
    static interpret$_$from$_$_$_$_$_$_$_(expr, start, slots, entryLocals, env, program, depth, steps, stack) {
        return interpretFrom(expr, start, slots, entryLocals, env, program, depth, steps, stack);
    }

    static sortedItems(items, keys) { return sortedItems(items, keys); }
    static each(op, source, initial, body, base, slots, locals, env, program, depth, steps, stack) {
        return each(op, source, initial, body, base, slots, locals, env, program, depth, steps, stack);
    }
    static toInt(d) { return toInt(d); }

    static get entryShape() {
        if (entryShape === null) entryShape = LoomShape.builder(['key', 'value']);
        return entryShape;
    }

    static entries(value) { return entries(value); }

    static field(base, siteOrName) {
        return typeof siteOrName === 'string' ? fieldNamed(base, siteOrName) : fieldSite(base, siteOrName);
    }

    static subscriptValue(base, i) { return subscriptValue(base, i); }
    static numeric(a, b, i, d) { return numeric(a, b, i, d); }
    static precedes(a, b, earlier) { return precedes(a, b, earlier); }
    static sortOrder(a, b) { return sortOrder(a, b); }
    static compare(a, b) { return compare(a, b); }
    static integerDoubleOrder(integer, number) { return integerDoubleOrder(integer, number); }
    static equal(a, b) { return equal(a, b); }
    static binary(op, a, b) { return binary(op, a, b); }
    static doubles(op, x, y) { return doubles(op, x, y); }
    static integers(op, x, y) { return integers(op, x, y); }
    static mixed(op, a, b) { return mixed(op, a, b); }
    static joined(a, b) { return joined(a, b); }
    static fill(fmt, values) { return fill(fmt, values); }
    static contains(a0, a1) { return contains(a0, a1); }
    static call(fn, args, env) { return call(fn, args, env); }
    static colorValue(args) { return colorValue(args); }
}
