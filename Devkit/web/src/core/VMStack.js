import { Value } from './Value.js';
import { ListMembership } from './Expr.js';

export class SafeBuffer {
    constructor(values) {
        return Array.from(values);
    }

    static init$_(values) {
        return Array.from(values);
    }

    static init$_$count(values, count) {
        return Array.prototype.slice.call(values, 0, Math.max(0, Math.min(count, values.length)));
    }

    static init$_$from(values, start) {
        return Array.prototype.slice.call(values, Math.max(0, Math.min(start, values.length)));
    }

    static get empty() { return []; }
}

export const ValueBuffer = SafeBuffer;

export function bufferAt(buffer, i) {
    return i >= 0 && i < buffer.length ? buffer[i] : null;
}

let currentStack = null;

export class VMStack {
    static get current() {
        if (currentStack === null) currentStack = new VMStack();
        return currentStack;
    }

    constructor() {
        this.held = new VMValues();
    }

    get count() { return this.held.count; }

    take() {
        const out = this.held;
        this.held = new VMValues();
        return out;
    }

    give(values) {
        this.held = values;
    }
}

export class VMLocals {
    constructor(outer = [], base = -1, size = 0) {
        this.outer = outer;
        this.base = base;
        this.size = size;
    }

    static init$_(outer) { return new VMLocals(outer, -1, 0); }

    static init$frame$size(base, size) { return new VMLocals(EMPTY, base, size); }

    get isFrame() { return this.base >= 0; }

    get count() { return this.base >= 0 ? this.size : this.outer.length; }

    at(l, stack) {
        if (this.base < 0) return l >= 0 && l < this.outer.length ? this.outer[l] : null;
        if (!(l >= 0 && l < this.size)) return null;
        return stack.at(this.base + l);
    }
}

const EMPTY = Object.freeze([]);

export class VMValues {
    static retainedCapacity = 4096;

    constructor() {
        this.storage = [];
        this.probe = null;
        this.membership = ListMembership.inactive;
    }

    static init$capacity(capacity) { return new VMValues(); }

    get count() { return this.storage.length; }

    append(v) { this.storage.push(v); }

    removeLast() {
        return this.storage.length > 0 ? this.storage.pop() : Value.null;
    }

    removeLast$_(n) {
        if (!(n > 0)) return;
        const k = Math.min(n, this.storage.length);
        if (k > 0) this.storage.length -= k;
    }

    get(i) {
        const v = this.at(i);
        return v === null ? Value.null : v;
    }

    at(i) {
        return i >= 0 && i < this.storage.length ? this.storage[i] : null;
    }

    set(i, v) {
        if (i >= 0 && i < this.storage.length) this.storage[i] = v;
    }

    appendNulls(n) {
        if (!(n > 0)) return;
        const s = this.storage;
        for (let k = 0; k < n; k++) s.push(Value.null);
    }

    suffix(n) {
        const s = this.storage;
        return s.slice(s.length - Math.min(s.length, Math.max(0, n)));
    }

    popArray(n) {
        if (!(n > 0)) return [];
        const s = this.storage;
        const k = Math.min(n, s.length);
        return k > 0 ? s.splice(s.length - k, k) : [];
    }

    top(n) {
        const s = this.storage;
        return s.slice(Math.max(0, Math.min(s.length - Math.max(0, n), s.length)));
    }

    trim(bottom) {
        this.removeLast$_(this.count - Math.max(0, bottom));
    }
}
