import { K } from './Value.js';
import { DispatchQueue } from './dispatch.js';

let discardQueue = null;

export class LazyEdit {
    constructor(start, oldEnd, newEnd) {
        this.start = start;
        this.oldEnd = oldEnd;
        this.newEnd = newEnd;
    }

    static discardMinimum = 512;
    static realignBudget = 64;

    static discard(items) {
        discardQueue ??= DispatchQueue.make('loom.discard');
        discardQueue.async(() => {});
    }

    static identical(a, b) {
        if (a.k !== b.k) return false;
        switch (a.k) {
            case K.record: return a.v.sameStorage(b.v);
            case K.list: return LazyEdit.sameListStorage(a.v, b.v);
            case K.spans: return a.v === b.v;
            case K.int: return a.v === b.v;
            case K.double: return Object.is(a.v, b.v);
            case K.bool: return a.v === b.v;
            case K.string: return a.v === b.v;
            case K.null: return true;
        }
        return false;
    }

    static sameListStorage(a, b) {
        if (a === b) return true;
        return a.length === 0 && b.length === 0;
    }

    static same(a, b) {
        return LazyEdit.identical(a, b) || a.equals(b);
    }

    forEachAlignedChange(old, nw, visit) {
        const matchedAtBothEnds = Math.min(this.start, old.length - this.oldEnd);
        for (let i = matchedAtBothEnds; i < this.start; i++) {
            if (!LazyEdit.same(old[i], nw[i])) visit(i);
        }
        const delta = this.newEnd - this.oldEnd;
        for (let i = this.oldEnd; i < old.length - matchedAtBothEnds; i++) {
            if (!LazyEdit.same(old[i], nw[i + delta])) visit(i + delta);
        }
    }

    static find(old, nw) {
        const m = old.length, n = nw.length;
        const limit = Math.min(m, n);
        if (!(limit > 0)) return new LazyEdit(0, m, n);
        if (m === n && LazyEdit.sameListStorage(old, nw)) return new LazyEdit(m, m, m);
        const same = (i, j) => LazyEdit.same(old[i], nw[j]);
        let front = 0, back = 0;
        let frontMiss = false, backMiss = false;
        while (front + back < limit) {
            if (!same(front, front)) { frontMiss = true; break; }
            front += 1;
            if (front + back >= limit) break;
            if (!same(m - 1 - back, n - 1 - back)) { backMiss = true; break; }
            back += 1;
        }
        const delta = n - m;
        if (frontMiss) {
            const p = front;
            let a = Math.max(0, -delta);
            let budget = LazyEdit.realignBudget;
            while (p + a < m - back && budget > 0) {
                if (same(p + a, p + a + delta)) return new LazyEdit(p, p + a, p + a + delta);
                a += 1;
                budget -= 1;
            }
            if (p + a < m - back) {
                while (p + back < limit && same(m - 1 - back, n - 1 - back)) back += 1;
            }
            return new LazyEdit(p, m - back, n - back);
        }
        if (backMiss) {
            const oldEnd = m - back, newEnd = n - back;
            let p = Math.min(oldEnd, newEnd);
            while (p > front && !same(p - 1, p - 1)) p -= 1;
            return new LazyEdit(p, oldEnd, newEnd);
        }
        return new LazyEdit(front, m - back, n - back);
    }

    clone() { return new LazyEdit(this.start, this.oldEnd, this.newEnd); }
    equals(o) { return o instanceof LazyEdit && o.start === this.start && o.oldEnd === this.oldEnd && o.newEnd === this.newEnd; }
}
