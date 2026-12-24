import { Value } from './Value.js';
import { eq, Int32 } from './swift.js';
import { VM } from './Expr.js';
import { LoomListOp } from './ListOps.js';
import { LoomRuntime } from './Runtime.js';

function insertAll(array, at, items) {
    if (items.length === 0) return;
    if (items.length < 4096) {
        array.splice(at, 0, ...items);
        return;
    }
    const tail = array.splice(at);
    for (const x of items) array.push(x);
    for (const x of tail) array.push(x);
}

function replaceContents(target, source) {
    target.length = 0;
    for (const x of source) target.push(x);
}

export class LoomReversedListIndex {
    constructor(keys = []) {
        this.count = keys.length;
        this.base = 0;
        this.indices = [];
        this.sparse = new Map();
        if (keys.length === 0) return;
        const first = keys[0];
        let lower = first;
        let upper = first;
        for (const key of keys) {
            if (key < lower) lower = key;
            if (key > upper) upper = key;
        }
        if (this.count < Int32.max && upper - lower >= 0 && upper - lower < this.count * 2 + 64) {
            this.base = lower;
            this.indices = new Array(upper - lower + 1).fill(-1);
            keys.forEach((key, index) => { this.indices[key - lower] = index; });
        } else {
            keys.forEach((key, index) => { this.sparse.set(key, index); });
        }
    }

    clone() {
        const c = new LoomReversedListIndex();
        c.count = this.count;
        c.base = this.base;
        c.indices = this.indices.slice();
        c.sparse = new Map(this.sparse);
        return c;
    }

    get(key) {
        let orderIndex;
        if (this.indices.length === 0) {
            const stored = this.sparse.get(key);
            if (stored === undefined) return null;
            orderIndex = stored;
        } else {
            const offset = key - this.base;
            if (!(offset >= 0 && offset < this.indices.length)) return null;
            const stored = this.indices[offset];
            if (!(stored >= 0)) return null;
            orderIndex = stored;
        }
        return this.count - 1 - orderIndex;
    }

    applyInsert(insertionIndex, inserted, tail, total) {
        if (!(this.count > 0 && total < Int32.max && total === this.count + inserted.length && insertionIndex >= 0
            && insertionIndex === this.count - tail.length)) return false;
        if (this.indices.length === 0) {
            inserted.forEach((key, offset) => { this.sparse.set(key, insertionIndex + offset); });
            tail.forEach((key, offset) => { this.sparse.set(key, insertionIndex + inserted.length + offset); });
            this.count = total;
            return true;
        }
        const base = this.base;
        let neededUpper = base + (this.indices.length - 1);
        for (const key of inserted) {
            if (key < base) return false;
            if (key > neededUpper) neededUpper = key;
        }
        const newSpan = (neededUpper - base) + 1;
        if (!(newSpan > 0 && newSpan < total * 2 + 64 && tail.every(k => k - base >= 0 && k - base < this.indices.length))) return false;
        while (this.indices.length < newSpan) this.indices.push(-1);
        inserted.forEach((key, offset) => { this.indices[key - base] = insertionIndex + offset; });
        tail.forEach((key, offset) => { this.indices[key - base] = insertionIndex + inserted.length + offset; });
        this.count = total;
        return true;
    }

    applyRemove(removalIndex, removed, tail, total) {
        if (!(total >= 0 && total === this.count - removed.length && removalIndex === total - tail.length && removalIndex >= 0)) return false;
        if (!(total > 0)) {
            Object.assign(this, new LoomReversedListIndex());
            return true;
        }
        if (this.indices.length === 0) {
            for (const key of removed) this.sparse.delete(key);
            tail.forEach((key, offset) => { this.sparse.set(key, removalIndex + offset); });
            this.count = total;
            return true;
        }
        const base = this.base;
        if (!(this.indices.length <= total * 2 + 64 && tail.every(k => k - base >= 0 && k - base < this.indices.length))) return false;
        for (const key of removed) {
            const offset = key - base;
            if (offset >= 0 && offset < this.indices.length) this.indices[offset] = -1;
        }
        tail.forEach((key, offset) => { this.indices[key - base] = removalIndex + offset; });
        this.count = total;
        return true;
    }
}

const patchLimit = 16;

export class LoomListPatch {
    static limit = patchLimit;

    constructor(start, removing, inserting, updates) {
        this.start = start;
        this.removed = removing;
        this.inserted = inserting;
        this.updates = updates;
    }

    apply(rows) {
        for (const update of this.updates) rows[update.oldPos] = update.value;
        if (this.removed !== 0 || this.inserted.length !== 0) {
            rows.splice(this.start, this.removed);
            insertAll(rows, this.start, this.inserted);
        }
    }

    operations$order$rows(order, rows) {
        const start = this.start, removed = this.removed, inserted = this.inserted;
        const count = rows.length - removed + inserted.length;
        if (!(rows.length === order.length && count > 0 && rows.length !== 0 && count <= VM.collectionLimit
            && start >= 0 && removed >= 0 && start <= rows.length - removed && removed + inserted.length <= patchLimit)) return null;
        const ops = [];
        for (let index = start + removed - 1; index >= start; index--) {
            ops.push(LoomListOp.remove(Value.int(order[index]), index));
        }
        inserted.forEach((value, offset) => { ops.push(LoomListOp.insert(start + offset, value)); });
        for (const update of this.updates) {
            if (!(update.oldPos >= 0 && update.oldPos < rows.length && order[update.oldPos] === update.key
                && update.newPos >= 0 && update.newPos < count)) return null;
            if (rows[update.oldPos].equals(update.value)) continue;
            if (!(ops.length < patchLimit)) return null;
            ops.push(LoomListOp.update(Value.int(update.key), update.value, update.newPos));
        }
        return ops;
    }

    static operations$from$keys$to$keys$sameOrder(old, before, rows, after, sameOrder) {
        const common = Math.min(old.length, rows.length);
        const delta = rows.length - old.length;
        if (!(old.length === before.length && rows.length === after.length && rows.length <= VM.collectionLimit
            && (sameOrder ? delta === 0 : (common > 0 && delta !== 0 && Math.abs(delta) <= patchLimit)))) return null;
        let start = common;
        if (!sameOrder) {
            start = 0;
            while (start < common && before[start] === after[start]) start += 1;
        }
        const updates = [];
        for (let i = 0; i < rows.length; i++) {
            if (!(i < start || i >= start + Math.max(0, delta))) continue;
            const previous = i < start ? i : i - delta;
            if (before[previous] !== after[i]) return null;
            if (!old[previous].equals(rows[i])) {
                if (!(updates.length + Math.abs(delta) < patchLimit)) return null;
                updates.push({ oldPos: previous, newPos: i, key: after[i], value: rows[i] });
            }
        }
        const patch = new LoomListPatch(start, Math.max(0, -delta), rows.slice(start, start + Math.max(0, delta)), updates);
        return patch.operations$order$rows(before, old);
    }
}

export class LoomListChange {
    constructor(sourceCount, head, shift, positions) {
        this.sourceCount = sourceCount;
        this.head = head;
        this.shift = shift;
        this.positions = positions;
    }

    static init$from$to$prefixLimit$invalidated$sameKey$unchanged(previousCount, count, prefixLimit, invalidated, sameKey, unchanged) {
        if (!(previousCount >= 0 && count > 0 && prefixLimit >= 0)) return null;
        const delta = count - previousCount;
        const common = Math.min(count, previousCount);
        if (!(Math.abs(delta) <= 16)) return null;
        let start = 0;
        if (delta !== 0) {
            while (start < common && start < 32 && sameKey(start, start)) start += 1;
            if (!(start < 32 || start === common)) return null;
        }
        const result = new Set();
        for (let i = 0; i < common; i++) {
            const current = i < start ? i : i + Math.max(0, delta);
            const previous = i < start ? i : i + Math.max(0, -delta);
            if (unchanged(current, previous)) continue;
            if (!(result.size < 64 && sameKey(current, previous))) return null;
            result.add(current);
        }
        if (Math.max(count, previousCount) > prefixLimit && start < prefixLimit) {
            const lower = Math.max(start, prefixLimit + Math.min(delta, 0));
            const upper = Math.min(count, prefixLimit + Math.max(delta, 0));
            for (let k = lower; k < upper; k++) result.add(k);
        }
        for (const index of invalidated) {
            if (!(index >= 0 && index < previousCount)) return null;
            if (index < start) {
                result.add(index);
            } else if (index >= start - Math.min(delta, 0)) {
                result.add(index + delta);
            }
        }
        if (!(result.size <= 64)) return null;
        const positions = [...result].filter(p => p < start || p >= start + delta).sort((a, b) => a - b);
        return new LoomListChange(previousCount, start, delta, positions);
    }

    previousIndex(index) {
        return index < this.head ? index : index - this.shift;
    }

    applyReversed(order, positions, keys, retiring) {
        const shift = this.shift;
        if (shift > 0) {
            const start = order.length - this.head;
            insertAll(order, start, keys);
            if (!positions.applyInsert(start, order.slice(start, start + shift), order.slice(start + shift), order.length)) {
                Object.assign(positions, new LoomReversedListIndex(order));
            }
        } else if (shift < 0) {
            const end = order.length - this.head;
            const start = end + shift;
            for (let index = start; index < end; index++) retiring(order[index]);
            const updated = positions.applyRemove(start, order.slice(start, end), order.slice(end), order.length + shift);
            order.splice(start, end - start);
            if (!updated) Object.assign(positions, new LoomReversedListIndex(order));
        }
    }
}

export class LoomReversedTableBatch {
    constructor(count, order, rows, change = null, invalidating = null, row) {
        invalidating ??= () => {};
        this.previousCount = rows.length;
        const keys = [];
        const values = [];
        const modified = [];
        let lower, upper;
        if (change !== null && change !== undefined && change.sourceCount === rows.length && order.length === rows.length
            && count - rows.length === change.shift) {
            this.change = change;
            for (let p = change.positions.length - 1; p >= 0; p--) {
                const index = change.positions[p];
                const old = rows.length - 1 - change.previousIndex(index);
                invalidating(order[old]);
                const result = row(index);
                modified.push({ oldPos: old, newPos: count - 1 - index, key: result.key, value: result.value });
            }
            lower = change.head;
            upper = change.head + Math.max(0, change.shift);
        } else {
            this.change = null;
            lower = 0;
            upper = count;
        }
        for (let index = upper - 1; index >= lower; index--) {
            const result = row(index);
            keys.push(result.key);
            values.push(result.value);
        }
        this.keys = keys;
        this.values = values;
        if (this.change !== null) {
            const c = this.change;
            this.changesOrder = c.shift !== 0;
            const patch = new LoomListPatch(rows.length - c.head + Math.min(0, c.shift), Math.max(0, -c.shift), values, modified);
            this.patch = patch;
            this.operations = patch.operations$order$rows(order, rows);
        } else {
            this.changesOrder = !eq(keys, order);
            this.patch = null;
            this.operations = LoomListPatch.operations$from$keys$to$keys$sameOrder(rows, order, values, keys, !this.changesOrder);
        }
    }

    install(order, positions, retiring = null) {
        retiring ??= () => {};
        if (!this.changesOrder) return;
        if (this.change !== null) {
            this.change.applyReversed(order, positions, this.keys, retiring);
        } else {
            replaceContents(order, this.keys);
            Object.assign(positions, new LoomReversedListIndex(this.keys));
        }
    }

    replacement(rows) {
        if (this.patch === null) return this.values;
        if (rows.length !== this.previousCount) return null;
        const result = rows.slice();
        this.patch.apply(result);
        return result;
    }

    get completeRows() { return this.patch === null ? this.values : null; }
}

function publishList(slot, updates, count, fallback) {
    if (count <= VM.collectionLimit && updates !== null && updates !== undefined && this.applyListOps$_$_(slot, updates)) {
        const applied = this.value(slot)?.asList ?? null;
        if (applied !== null && applied.length === count) return { rows: applied, incremental: true };
    }
    const rows = fallback();
    this.set$_$_(slot, Value.list(rows));
    return { rows, incremental: false };
}

export function install() {
    Object.assign(LoomRuntime.prototype, { publishList });
}
