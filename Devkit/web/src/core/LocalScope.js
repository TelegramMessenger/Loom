import { K, Value } from './Value.js';
import { LazyEdit } from './LazyEdit.js';
import { eq } from './swift.js';

let emptyScope = null;

export class LocalScope {
    static get empty() {
        if (emptyScope === null) emptyScope = LocalScope.make$capacity(0);
        return emptyScope;
    }

    constructor(capacity) {
        this.values = new Array(Math.max(0, capacity)).fill(Value.null);
        this.used = this.values.length;
    }

    static make$capacity(capacity) {
        return new LocalScope(capacity);
    }

    static make$_(values) {
        const list = Array.isArray(values) ? values : Array.from(values);
        const s = LocalScope.make$capacity(list.length);
        s.assign(list);
        return s;
    }

    get startIndex() { return 0; }
    get endIndex() { return this.used; }
    get count() { return this.used; }
    get length() { return this.used; }
    get isEmpty() { return this.used === 0; }
    get first() { return this.used > 0 ? this.values[0] : null; }
    get last() { return this.used > 0 ? this.values[this.used - 1] : null; }

    get(i) { return this.values[i]; }

    *[Symbol.iterator]() {
        for (let i = 0; i < this.used; i++) yield this.values[i];
    }

    set(i, v) {
        if (!(i >= 0 && i < this.values.length)) return;
        this.values[i] = v;
    }

    setCount(n) {
        this.used = Math.max(0, Math.min(n, this.values.length));
    }

    withValues(body) {
        return body(this.values.slice(0, this.used));
    }

    assign(source, start = 0) {
        let i = Math.max(0, start);
        const n = this.values.length;
        for (const v of source) {
            if (!(i < n)) break;
            this.values[i] = v;
            i += 1;
        }
    }

    adopt(source) {
        const n = source.length;
        let same = this.used === n;
        if (same) {
            for (let i = 0; i < n; i++) {
                const a = this.values[i], b = source[i];
                if (a.k === K.list && b.k === K.list) {
                    if (!LazyEdit.sameListStorage(a.v, b.v) && !eq(a.v, b.v)) { same = false; break; }
                } else if (!a.equals(b)) {
                    same = false;
                    break;
                }
            }
        }
        if (same) return false;
        this.assign(source);
        this.setCount(n);
        return true;
    }

    copyPrefix(outer, count) {
        if (outer === this) return;
        const source = outer.values;
        const m = Math.min(count, outer.count, source.length);
        const n = Math.max(0, Math.min(count, this.values.length));
        let i = 0;
        while (i < Math.min(n, m)) {
            this.values[i] = source[i];
            i += 1;
        }
        while (i < n) {
            this.values[i] = Value.null;
            i += 1;
        }
    }
}
