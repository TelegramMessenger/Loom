import { eq, hashString, hashCombine, Int, Int32 } from './swift.js';
import { SlotSet } from './Value.js';
import { VM, EachOp, ExprFieldDeps, SlotField } from './Expr.js';

export class LoomReads {
    constructor(whole = false, fields = []) {
        this.whole = whole;
        this.fields = fields;
    }

    static fieldLimit = 48;
    static get everything() { return new LoomReads(true); }

    clone() { return new LoomReads(this.whole, this.fields.slice()); }

    add(name) {
        if (this.whole || this.fields.includes(name)) return false;
        if (!(this.fields.length < LoomReads.fieldLimit)) {
            this.whole = true;
            this.fields = [];
            return true;
        }
        this.fields.push(name);
        return true;
    }

    formUnion(other) {
        if (this.whole) return false;
        if (other.whole) {
            this.whole = true;
            this.fields = [];
            return true;
        }
        let changed = false;
        for (const name of other.fields) if (this.add(name)) changed = true;
        return changed;
    }

    touches(keys) {
        if (this.whole) return true;
        for (const key of keys) if (this.fields.includes(key)) return true;
        return false;
    }

    equals(o) { return o instanceof LoomReads && o.whole === this.whole && eq(o.fields, this.fields); }
    hash() {
        let h = hashCombine(0x811c9dc5, this.whole ? 1 : 0);
        for (const f of this.fields) h = hashString(f, h);
        return h;
    }
}

export class LoomPushUse {
    constructor(reads = new LoomReads(), calls = []) {
        this.reads = reads;
        this.calls = calls;
    }

    clone() { return new LoomPushUse(this.reads.clone(), this.calls.slice()); }
}

export class LoomReadFlow {
    static depthLimit = 8;

    static uses(code) {
        const count = code.length;
        const uses = [];
        for (let i = 0; i < count; i++) uses.push(new LoomPushUse());
        const pending = new Map();
        let stack = [];
        let live = true;

        const escape = tag => { if (tag >= 0) uses[tag].reads = LoomReads.everything; };
        const pop = () => (stack.length > 0 ? stack.pop() : -1);
        const merged = (a, b) => {
            if (a.length !== b.length) {
                for (const t of a) escape(t);
                for (const t of b) escape(t);
                return new Array(Math.max(a.length, b.length)).fill(-1);
            }
            const out = a.slice();
            for (let k = 0; k < out.length; k++) {
                if (out[k] !== b[k]) {
                    escape(out[k]);
                    escape(b[k]);
                    out[k] = -1;
                }
            }
            return out;
        };
        const send = (target, state) => {
            const existing = pending.get(target);
            pending.set(target, existing !== undefined ? merged(existing, state) : state);
        };

        let pc = 0;
        while (pc < count) {
            const incoming = pending.get(pc);
            if (incoming !== undefined) {
                pending.delete(pc);
                stack = live ? merged(stack, incoming) : incoming;
            } else if (!live) {
                stack = [];
            }
            live = true;
            const instr = code[pc];
            switch (instr.$) {
                case 'push':
                    stack.push(-1);
                    break;
                case 'slot': case 'local':
                    stack.push(pc);
                    break;
                case 'field': {
                    const t = pop();
                    if (t >= 0) uses[t].reads.add(instr._0.name);
                    stack.push(-1);
                    break;
                }
                case 'localField': case 'localIndex':
                    stack.push(-1);
                    break;
                case 'index': case 'binary':
                    escape(pop());
                    escape(pop());
                    stack.push(-1);
                    break;
                case 'unary':
                    escape(pop());
                    stack.push(-1);
                    break;
                case 'jump': {
                    const target = instr._0;
                    if (!(target > pc)) return null;
                    send(target, stack);
                    live = false;
                    break;
                }
                case 'jumpIfFalse': {
                    const target = instr._0;
                    if (!(target > pc)) return null;
                    escape(pop());
                    send(target, stack.slice());
                    break;
                }
                case 'shortCircuit': {
                    const target = instr._1;
                    if (!(target > pc)) return null;
                    escape(pop());
                    send(target, stack.concat([-1]));
                    break;
                }
                case 'call': case 'host': {
                    const argc = instr._1;
                    for (let i = 0; i < argc; i++) escape(pop());
                    stack.push(-1);
                    break;
                }
                case 'concat': case 'makeList': {
                    const n = instr._0;
                    for (let i = 0; i < n; i++) escape(pop());
                    stack.push(-1);
                    break;
                }
                case 'makeRecord': {
                    const n = instr._0.keys.length;
                    for (let i = 0; i < n; i++) escape(pop());
                    stack.push(-1);
                    break;
                }
                case 'apply': {
                    const callee = instr._0, argc = instr._1;
                    let position = argc - 1;
                    while (position >= 0) {
                        const t = pop();
                        if (t >= 0) uses[t].calls.push({ callee, position, argc });
                        position -= 1;
                    }
                    stack.push(-1);
                    break;
                }
                case 'each':
                    escape(pop());
                    if (instr._0 === EachOp.reduce) escape(pop());
                    stack.push(-1);
                    break;
                case 'frame':
                    break;
                case 'store':
                    escape(pop());
                    break;
            }
            pc += 1;
        }
        const atEnd = pending.get(count);
        if (atEnd !== undefined) {
            pending.delete(count);
            for (const t of atEnd) escape(t);
        }
        for (const state of pending.values()) for (const t of state) escape(t);
        for (const t of stack) escape(t);
        return uses;
    }
}

function everythingRow(count) {
    const row = [];
    for (let i = 0; i < count; i++) row.push(LoomReads.everything);
    return row;
}

export class LoomArgumentReads {
    constructor(exprs) {
        this.exprs = exprs;
        this.arity = new Map();
        this.direct = new Map();
        this.delegations = new Map();
        this.resolved = new Map();
        this.slotDepsMemo = new Map();
        this.slotDepsVisiting = new Set();
    }

    reads(callee, argc, position) {
        if (!(position >= 0 && position < argc)) return LoomReads.everything;
        const table = this.table(callee, argc);
        if (table === null || !(position < table.length)) return LoomReads.everything;
        return table[position];
    }

    table(callee, argc) {
        const done = this.resolved.get(callee);
        if (done !== undefined) return done.length === argc ? done : null;
        const order = [];
        const queue = [[callee, argc]];
        let failed = false;
        while (queue.length > 0) {
            const [f, n] = queue.pop();
            const known = this.arity.get(f);
            if (known !== undefined) {
                if (known !== n) failed = true;
                continue;
            }
            if (this.resolved.has(f)) continue;
            if (!(f >= 0 && f < this.exprs.length && order.length < 512)) {
                failed = true;
                break;
            }
            this.arity.set(f, n);
            order.push(f);
            const [reads, delegated] = this.analyse(f, n);
            this.direct.set(f, reads);
            this.delegations.set(f, delegated);
            for (const d of delegated) {
                const resolvedCallee = this.resolved.get(d.callee);
                if (resolvedCallee !== undefined) {
                    if (resolvedCallee.length <= d.position) failed = true;
                } else {
                    queue.push([d.callee, d.argc]);
                }
            }
        }
        if (failed) {
            for (const f of order) this.resolved.set(f, everythingRow(this.arity.get(f) ?? 0));
            return this.resolved.get(callee) ?? null;
        }
        const current = new Map();
        for (const f of order) {
            const row = this.direct.get(f);
            if (row !== undefined) current.set(f, row);
        }
        let rounds = 0;
        let changed = true;
        while (changed) {
            changed = false;
            rounds += 1;
            if (rounds > VM.callDepthLimit + 2) {
                for (const f of order) current.set(f, everythingRow(this.arity.get(f) ?? 0));
                break;
            }
            for (const f of order) {
                const stored = current.get(f);
                if (stored === undefined) continue;
                const row = stored.map(r => r.clone());
                for (const d of this.delegations.get(f) ?? []) {
                    if (!(d.param < row.length)) continue;
                    const other = current.get(d.callee) ?? this.resolved.get(d.callee);
                    const inherited = other !== undefined && d.position < other.length ? other[d.position] : LoomReads.everything;
                    if (row[d.param].formUnion(inherited)) changed = true;
                }
                current.set(f, row);
            }
        }
        for (const f of order) {
            const row = current.get(f);
            if (row !== undefined) this.resolved.set(f, row); else this.resolved.delete(f);
            this.direct.delete(f);
            this.delegations.delete(f);
        }
        const result = this.resolved.get(callee);
        return result !== undefined && result.length === argc ? result : null;
    }

    static visitKey(index, limit) {
        return index * 4294967296 + Math.min(limit, Int32.max);
    }

    analyse(f, argc) {
        let reads = [];
        for (let i = 0; i < argc; i++) reads.push(new LoomReads());
        const delegated = [];
        const seen = new Set();
        const exprs = this.exprs;
        const visit = (index, limit, depth) => {
            if (!(depth < LoomReadFlow.depthLimit && index >= 0 && index < exprs.length)) {
                for (let k = 0; k < reads.length; k++) reads[k] = LoomReads.everything;
                return;
            }
            const key = LoomArgumentReads.visitKey(index, limit);
            if (seen.has(key)) return;
            seen.add(key);
            const code = exprs[index].code;
            const uses = LoomReadFlow.uses(code);
            if (uses === null) {
                for (let k = 0; k < Math.min(limit, argc); k++) reads[k] = LoomReads.everything;
                return;
            }
            for (let pc = 0; pc < code.length; pc++) {
                const instruction = code[pc];
                switch (instruction.$) {
                    case 'local': {
                        const l = instruction._0;
                        if (!(l < limit && l < argc)) break;
                        const use = uses[pc];
                        reads[l].formUnion(use.reads);
                        for (const call of use.calls) delegated.push({ param: l, callee: call.callee, position: call.position, argc: call.argc });
                        break;
                    }
                    case 'store': {
                        const l = instruction._0;
                        if (l < limit && l < argc) reads[l] = LoomReads.everything;
                        break;
                    }
                    case 'localField': {
                        const l = instruction._0;
                        if (l < limit && l < argc) reads[l].add(instruction._1.name);
                        break;
                    }
                    case 'localIndex': {
                        const l = instruction._0;
                        if (l < limit && l < argc) reads[l] = LoomReads.everything;
                        break;
                    }
                    case 'each':
                        visit(instruction._1, Math.min(limit, instruction._2), depth + 1);
                        break;
                    default:
                        break;
                }
            }
        };
        visit(f, argc, 0);
        return [reads, delegated];
    }

    localReads(index) {
        const out = [];
        const note = (local, reads) => {
            const k = out.findIndex(e => e.local === local);
            if (k >= 0) {
                out[k].reads.formUnion(reads);
            } else {
                out.push({ local, reads: reads.clone() });
            }
        };
        const seen = new Set();
        const exprs = this.exprs;
        const visit = (index, limit, depth) => {
            if (!(depth < LoomReadFlow.depthLimit && index >= 0 && index < exprs.length)) return false;
            const key = LoomArgumentReads.visitKey(index, limit);
            if (seen.has(key)) return true;
            seen.add(key);
            const code = exprs[index].code;
            const uses = LoomReadFlow.uses(code);
            if (uses === null) return false;
            for (let pc = 0; pc < code.length; pc++) {
                const instruction = code[pc];
                switch (instruction.$) {
                    case 'local': {
                        const l = instruction._0;
                        if (!(l < limit)) break;
                        const reads = uses[pc].reads.clone();
                        for (const call of uses[pc].calls) {
                            if (reads.whole) continue;
                            reads.formUnion(this.reads(call.callee, call.argc, call.position));
                        }
                        note(l, reads);
                        break;
                    }
                    case 'localField': {
                        const l = instruction._0;
                        if (!(l < limit)) break;
                        const reads = new LoomReads();
                        reads.add(instruction._1.name);
                        note(l, reads);
                        break;
                    }
                    case 'localIndex': {
                        const l = instruction._0;
                        if (l < limit) note(l, LoomReads.everything);
                        break;
                    }
                    case 'store': {
                        const l = instruction._0;
                        if (l < limit) note(l, LoomReads.everything);
                        break;
                    }
                    case 'each':
                        if (!visit(instruction._1, Math.min(limit, instruction._2), depth + 1)) return false;
                        break;
                    default:
                        break;
                }
            }
            return true;
        };
        if (!visit(index, Int.max, 0)) return null;
        return out;
    }

    slotDeps(index) {
        const exprs = this.exprs;
        if (!(index >= 0 && index < exprs.length)) return new ExprFieldDeps(new SlotSet(), []);
        const ex = exprs[index];
        const known = this.slotDepsMemo.get(index);
        if (known !== undefined) return known;
        const fallback = new ExprFieldDeps(ex.wholeDeps, ex.fieldDeps);
        if (!ex.refinable || !(this.slotDepsVisiting.size < LoomReadFlow.depthLimit * 4) || this.slotDepsVisiting.has(index)) return fallback;
        this.slotDepsVisiting.add(index);
        const uses = LoomReadFlow.uses(ex.code);
        if (uses === null) return fallback;
        try {
            const whole = new SlotSet();
            const fields = [];
            const add = (slot, name) => {
                if (!fields.some(f => f.slot === slot && f.name === name)) fields.push(new SlotField(slot, name));
            };
            const code = ex.code;
            for (let pc = 0; pc < code.length; pc++) {
                const instruction = code[pc];
                switch (instruction.$) {
                    case 'slot': {
                        const s = instruction._0;
                        const read = uses[pc].reads.clone();
                        for (const call of uses[pc].calls) {
                            if (read.whole) continue;
                            read.formUnion(this.reads(call.callee, call.argc, call.position));
                        }
                        if (read.whole) {
                            whole.insert(s);
                        } else {
                            for (const name of read.fields) add(s, name);
                        }
                        break;
                    }
                    case 'apply': case 'each': {
                        const f = instruction.$ === 'apply' ? instruction._0 : instruction._1;
                        if (!(f >= 0 && f < exprs.length)) break;
                        const inner = this.slotDeps(f);
                        whole.formUnion(inner.whole);
                        for (const field of inner.fields) add(field.slot, field.name);
                        break;
                    }
                    default:
                        break;
                }
            }
            const result = new ExprFieldDeps(whole, fields);
            this.slotDepsMemo.set(index, result);
            return result;
        } finally {
            this.slotDepsVisiting.delete(index);
        }
    }
}
