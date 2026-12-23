import { Value, K } from './Value.js';
import { eq, hashString, hashCombine, idiv } from './swift.js';
import { VM, Builtin } from './Expr.js';
import { PropKey } from './Document.js';
import { LazyEdit } from './LazyEdit.js';
import { LoomRuntime } from './Runtime.js';

export class LoomListOps {
    static enabled = true;
    static offMain = false;
}

export class LoomListOp {
    constructor($, payload) {
        this.$ = $;
        Object.assign(this, payload);
    }

    static insert(at, record) { return new LoomListOp('insert', { at, record }); }
    static update(key, record, at = null) { return new LoomListOp('update', { key, record, at }); }
    static patch(key, fields, at = null) { return new LoomListOp('patch', { key, fields, at }); }
    static remove(key, at = null) { return new LoomListOp('remove', { key, at }); }
    static move(key, to, from = null) { return new LoomListOp('move', { key, to, from }); }

    get changesStructure() {
        switch (this.$) {
            case 'insert': case 'remove': case 'move': return true;
            default: return false;
        }
    }

    equals(o) {
        if (!(o instanceof LoomListOp) || o.$ !== this.$) return false;
        switch (this.$) {
            case 'insert': return this.at === o.at && this.record.equals(o.record);
            case 'update': return this.key.equals(o.key) && this.record.equals(o.record) && this.at === o.at;
            case 'patch': return this.key.equals(o.key) && eq(this.fields, o.fields) && this.at === o.at;
            case 'remove': return this.key.equals(o.key) && this.at === o.at;
            case 'move': return this.key.equals(o.key) && this.to === o.to && this.from === o.from;
        }
        return false;
    }
}

export class LoomKeyedListSlot {
    constructor(slot, slotName, field, keyPath, isLazy, extractor) {
        this.slot = slot;
        this.slotName = slotName;
        this.field = field;
        this.keyPath = keyPath;
        this.isLazy = isLazy;
        this.extractor = extractor;
    }

    clone() { return new LoomKeyedListSlot(this.slot, this.slotName, this.field, this.keyPath, this.isLazy, this.extractor); }

    equals(o) {
        return o instanceof LoomKeyedListSlot && o.slot === this.slot && o.slotName === this.slotName && o.field === this.field
            && eq(o.keyPath, this.keyPath) && o.isLazy === this.isLazy && o.extractor.equals(this.extractor);
    }

    hash() {
        let h = hashCombine(hashString(this.slotName), this.slot);
        h = hashString(this.field ?? '\u0000nil', h);
        if (this.keyPath !== null) for (const k of this.keyPath) h = hashString(k, h);
        h = hashCombine(h, this.isLazy ? 1 : 0);
        return hashCombine(h, this.extractor.hash());
    }
}

export class ListTarget {
    constructor(slot, field) {
        this.slot = slot;
        this.field = field;
    }

    static from(expr, slotLimit = null) {
        const fast = expr.fast;
        if (fast.$ !== 'operand') return null;
        const operand = fast._0;
        let target;
        switch (operand.$) {
            case 'slot': target = new ListTarget(operand._0, null); break;
            case 'slotField': target = new ListTarget(operand._0, operand._1.name); break;
            default: return null;
        }
        if (slotLimit !== null && slotLimit !== undefined && (target.slot < 0 || target.slot >= slotLimit)) return null;
        return target;
    }

    matches(slot, fields) {
        if (this.slot !== slot) return false;
        if (fields === null || fields === undefined || this.field === null) return true;
        return fields.includes(this.field);
    }

    clone() { return new ListTarget(this.slot, this.field); }
    equals(o) { return o instanceof ListTarget && o.slot === this.slot && o.field === this.field; }
    hash() { return hashString(this.field ?? '\u0000nil', hashCombine(0x811c9dc5, this.slot)); }
    get key() { return this.field === null ? `${this.slot}` : `${this.slot}.${this.field}`; }
}

export class ResolvedListOp {
    static insert(at, item) { return { $: 'insert', at, item }; }
    static remove(at) { return { $: 'remove', at }; }
    static move(from, to, key) { return { $: 'move', from, to, key }; }
    static update(at, item, changedFields) { return { $: 'update', at, item, changedFields }; }
}

class ListReconciliation {
    constructor(element, applied, items) {
        this.element = element;
        this.applied = applied;
        this.items = items;
    }
}

export class PendingListOpBatch {
    static ListReconciliation = ListReconciliation;

    constructor(oldCount, ops, structural, rekeyedLists, reconciledLists = new Map(), activeItems = null) {
        this.oldCount = oldCount;
        this.ops = ops;
        this.structural = structural;
        this.rekeyedLists = rekeyedLists;
        this.reconciledLists = reconciledLists;
        this.activeItems = activeItems;
    }

    clone() {
        return new PendingListOpBatch(this.oldCount, this.ops.slice(), this.structural, new Set(this.rekeyedLists),
            new Map(this.reconciledLists), this.activeItems);
    }

    get hasReconciledLists() {
        for (const r of this.reconciledLists.values()) if (r.element.element != null) return true;
        return false;
    }

    recordReconciliation(list, items = null) {
        this.reconciledLists.set(list, new ListReconciliation(list.link, this.ops.length, items));
    }

    reconciliation(list) {
        const reconciliation = this.reconciledLists.get(list);
        if (reconciliation === undefined || reconciliation.element.element !== list) return null;
        return reconciliation;
    }
}

export class ListKeyExtractor {
    constructor($, payload) {
        this.$ = $;
        if (payload) Object.assign(this, payload);
    }

    static identity = Object.freeze(new ListKeyExtractor('identity'));
    static field(site) { return new ListKeyExtractor('field', { _0: site }); }
    static fieldPath(sites) { return new ListKeyExtractor('fieldPath', { _0: sites }); }
    static expr(x, base, itemOnly = true) { return new ListKeyExtractor('expr', { _0: x, _1: base, itemOnly }); }
    static constant(v) { return new ListKeyExtractor('constant', { _0: v }); }

    static readField(item, site) {
        if (item.k === K.record) return site.read(item.v);
        return VM.field(item, site.name);
    }

    static readFieldPath(item, sites) {
        let current = item;
        for (const site of sites) current = ListKeyExtractor.readField(current, site);
        return current;
    }

    key(item, index, evaluate) {
        switch (this.$) {
            case 'identity': return item;
            case 'field': return ListKeyExtractor.readField(item, this._0);
            case 'fieldPath': return ListKeyExtractor.readFieldPath(item, this._0);
            case 'expr': {
                const base = this._1;
                const locals = new Array(base + 2).fill(Value.null);
                locals[base] = item;
                locals[base + 1] = Value.int(index);
                return evaluate(this._0, locals);
            }
            case 'constant': return this._0;
        }
        return Value.null;
    }

    pureKey(item, exprs, locals) {
        switch (this.$) {
            case 'identity': return item;
            case 'field': return ListKeyExtractor.readField(item, this._0);
            case 'fieldPath': return ListKeyExtractor.readFieldPath(item, this._0);
            case 'expr': {
                const base = this._1;
                if (locals.length <= base) {
                    locals.length = base + 1;
                    locals.fill(Value.null);
                }
                locals[base] = item;
                return VM.eval$_$slots$locals$env$program(exprs[this._0], [], locals.slice(), null, exprs);
            }
            case 'constant': return this._0;
        }
        return Value.null;
    }

    get keyPath() {
        switch (this.$) {
            case 'identity': return [];
            case 'field': return [this._0.name];
            case 'fieldPath': return this._0.map(s => s.name);
            default: return null;
        }
    }

    static fieldPathSites(expr, base) {
        const code = expr.code;
        if (!(code.length >= 3 && code[0].$ === 'local' && code[0]._0 === base)) return null;
        const sites = [];
        for (let idx = 1; idx < code.length; idx++) {
            if (code[idx].$ !== 'field') return null;
            sites.push(code[idx]._0);
        }
        return sites;
    }

    static from(node, exprs) {
        const base = node.locals;
        const keyProp = node.prop(PropKey.key);
        if (keyProp === null) return ListKeyExtractor.identity;
        switch (keyProp.$) {
            case 'constant': return ListKeyExtractor.constant(keyProp._0);
            case 'expr': {
                const x = keyProp._0;
                const ex = exprs[x];
                const fast = ex.fast;
                if (fast.$ === 'operand' && fast._0.$ === 'local' && fast._0._0 === base) return ListKeyExtractor.identity;
                if (fast.$ === 'operand' && fast._0.$ === 'localField' && fast._0._0 === base) return ListKeyExtractor.field(fast._0._1);
                const sites = ListKeyExtractor.fieldPathSites(ex, base);
                if (sites !== null) return ListKeyExtractor.fieldPath(sites);
                return ListKeyExtractor.expr(x, base, ListKeyExtractor.usesOnlyItem(ex, base));
            }
            default: return ListKeyExtractor.identity;
        }
    }

    static pure(node, exprs) {
        const keyProp = node.prop(PropKey.key);
        if (keyProp === null || keyProp.$ !== 'expr') return null;
        const x = keyProp._0;
        if (!(x >= 0 && x < exprs.length)) return null;
        const base = node.locals;
        const ex = exprs[x];
        const fast = ex.fast;
        if (fast.$ === 'operand' && fast._0.$ === 'local' && fast._0._0 === base) return ListKeyExtractor.identity;
        if (fast.$ === 'operand' && fast._0.$ === 'localField' && fast._0._0 === base) return ListKeyExtractor.field(fast._0._1);
        const sites = ListKeyExtractor.fieldPathSites(ex, base);
        if (sites !== null) return ListKeyExtractor.fieldPath(sites);
        return ListKeyExtractor.usesOnlyItem(ex, base) ? ListKeyExtractor.expr(x, base) : null;
    }

    static usesOnlyItem(ex, base) {
        if (!(ex.deps.isEmpty && !ex.calls && ex.code.length !== 0)) return false;
        let usesItem = false;
        for (const instr of ex.code) {
            switch (instr.$) {
                case 'local':
                    if (instr._0 !== base) return false;
                    usesItem = true;
                    break;
                case 'slot': case 'host': case 'apply': case 'each':
                    return false;
                case 'call': {
                    const fn = instr._0;
                    if (fn.requiresEnvironment || fn === Builtin.plural || fn === Builtin.random) return false;
                    break;
                }
                default:
                    break;
            }
        }
        return usesItem;
    }

    equals(o) {
        if (!(o instanceof ListKeyExtractor) || o.$ !== this.$) return false;
        switch (this.$) {
            case 'identity': return true;
            case 'field': return this._0.equals(o._0);
            case 'fieldPath': return eq(this._0, o._0);
            case 'expr': return this._0 === o._0 && this._1 === o._1 && this.itemOnly === o.itemOnly;
            case 'constant': return this._0.equals(o._0);
        }
        return false;
    }

    hash() {
        let h = hashString(this.$);
        switch (this.$) {
            case 'field': return hashCombine(h, this._0.hash());
            case 'fieldPath': for (const s of this._0) h = hashCombine(h, s.hash()); return h;
            case 'expr': return hashCombine(hashCombine(hashCombine(h, this._0), this._1), this.itemOnly ? 1 : 0);
            case 'constant': return hashCombine(h, this._0.hash());
        }
        return h;
    }
}

const splitSize = 128 * 2;

export class ChunkedKeyIndex {
    static blockSize = 128;

    constructor(items, key = (item, _) => item) {
        this.blocks = [];
        this.locations = new Map();
        this.hasOriginalLayout = true;
        this.nextBlockId = 0;
        this.duplicateCounts = new Map();
        this.needsIndexRepair = false;
        const n = items.length;
        if (n === 0) return;
        let i = 0;
        while (i < n) {
            const end = Math.min(n, i + ChunkedKeyIndex.blockSize);
            const id = this.nextBlockId;
            this.nextBlockId += 1;
            const slice = [];
            let j = i;
            while (j < end) {
                const k = key(items[j], j);
                slice.push(k);
                this.register(k, id * splitSize + (j - i));
                j += 1;
            }
            this.blocks.push({ id, keys: slice });
            i = end;
        }
    }

    get hasDuplicates() { return this.duplicateCounts.size !== 0; }

    index(key) {
        if (this.hasDuplicates) return null;
        if (this.needsIndexRepair) {
            this.locations.clear();
            for (const block of this.blocks) {
                block.keys.forEach((k, offset) => this.locations.set(k.key, block.id * splitSize + offset));
            }
            this.needsIndexRepair = false;
        }
        const location = this.locations.get(key.key);
        if (location === undefined) return null;
        const locBlock = idiv(location, splitSize), locOffset = location % splitSize;
        if (this.hasOriginalLayout) return locBlock * ChunkedKeyIndex.blockSize + locOffset;
        let offset = 0;
        let i = 0;
        while (i < this.blocks.length) {
            const block = this.blocks[i];
            if (block.id === locBlock) {
                if (locOffset < block.keys.length && block.keys[locOffset].equals(key)) return offset + locOffset;
                let j = 0;
                while (j < block.keys.length) {
                    if (block.keys[j].equals(key)) return offset + j;
                    j += 1;
                }
                return null;
            }
            offset += block.keys.length;
            i += 1;
        }
        return null;
    }

    register(key, location) {
        const k = key.key;
        const had = this.locations.has(k);
        this.locations.set(k, location);
        if (had) this.duplicateCounts.set(k, (this.duplicateCounts.get(k) ?? 1) + 1);
    }

    unregister(key) {
        const k = key.key;
        const count = this.duplicateCounts.get(k);
        if (count === undefined) {
            this.locations.delete(k);
            return;
        }
        if (count === 2) {
            this.duplicateCounts.delete(k);
            this.needsIndexRepair = true;
        } else {
            this.duplicateCounts.set(k, count - 1);
        }
    }

    insert(key, index) {
        this.hasOriginalLayout = false;
        const blocks = this.blocks;
        if (blocks.length === 0) {
            const id = this.nextBlockId;
            this.nextBlockId += 1;
            blocks.push({ id, keys: [key] });
            this.register(key, id * splitSize);
            return;
        }
        let remaining = index;
        let bi = 0;
        while (bi + 1 < blocks.length && remaining > blocks[bi].keys.length) {
            remaining -= blocks[bi].keys.length;
            bi += 1;
        }
        const pos = Math.max(0, Math.min(blocks[bi].keys.length, remaining));
        const bid = blocks[bi].id;
        blocks[bi].keys.splice(pos, 0, key);
        this.register(key, bid * splitSize + pos);
        if (blocks[bi].keys.length >= splitSize) this.split(bi);
    }

    locate(index) {
        if (index < 0) return null;
        const blocks = this.blocks;
        if (this.hasOriginalLayout) {
            const block = idiv(index, ChunkedKeyIndex.blockSize);
            const offset = index % ChunkedKeyIndex.blockSize;
            if (!(block < blocks.length && offset < blocks[block].keys.length)) return null;
            return { block, offset };
        }
        let remaining = index;
        let bi = 0;
        while (bi < blocks.length && remaining >= blocks[bi].keys.length) {
            remaining -= blocks[bi].keys.length;
            bi += 1;
        }
        if (bi >= blocks.length) return null;
        return { block: bi, offset: remaining };
    }

    removeKey(index) {
        const location = this.locate(index);
        if (location === null) return null;
        this.hasOriginalLayout = false;
        const removed = this.blocks[location.block].keys.splice(location.offset, 1)[0];
        this.unregister(removed);
        if (this.blocks[location.block].keys.length === 0 && this.blocks.length > 1) this.blocks.splice(location.block, 1);
        return removed;
    }

    remove(index) { this.removeKey(index); }

    move(from, to) {
        const key = this.removeKey(from);
        if (key === null) return;
        this.insert(key, to);
    }

    replace(index, newKey) {
        const location = this.locate(index);
        if (location === null) return;
        const block = this.blocks[location.block];
        const oldKey = block.keys[location.offset];
        if (oldKey.equals(newKey)) return;
        block.keys[location.offset] = newKey;
        this.unregister(oldKey);
        this.register(newKey, block.id * splitSize + location.offset);
    }

    split(bi) {
        const keys = this.blocks[bi].keys;
        const mid = idiv(keys.length, 2);
        const tail = keys.slice(mid);
        keys.length = mid;
        const newId = this.nextBlockId;
        this.nextBlockId += 1;
        this.blocks.splice(bi + 1, 0, { id: newId, keys: tail });
        tail.forEach((key, offset) => this.locations.set(key.key, newId * splitSize + offset));
    }
}

function partitionPoint(lowerBound, upperBound, belongsBefore) {
    let lower = lowerBound;
    let upper = upperBound;
    while (lower < upper) {
        const middle = lower + idiv(upper - lower, 2);
        if (belongsBefore(middle)) lower = middle + 1; else upper = middle;
    }
    return lower;
}

class MovePlanner {
    constructor(removed, moved) {
        const indices = [];
        for (const index of removed) if (moved.has(index)) indices.push(index);
        this.oldIndices = indices;
        this.pending = [];
        for (let i = 0; i <= indices.length; i++) this.pending.push(i & -i);
        this.shifts = new Array(this.pending.length).fill(0);
    }

    static prefix(tree, end) {
        let index = end;
        let total = 0;
        while (index > 0) {
            total += tree[index];
            index -= index & -index;
        }
        return total;
    }

    static add(delta, tree, position) {
        let index = position + 1;
        while (index < tree.length) {
            tree[index] += delta;
            index += index & -index;
        }
    }

    place(oldIndex, newIndex, alreadyPlaced, removed) {
        const oldIndices = this.oldIndices;
        let from = null;
        if (oldIndex !== null) {
            const mover = partitionPoint(0, oldIndices.length, i => oldIndices[i] < oldIndex);
            if (mover < oldIndices.length && oldIndices[mover] === oldIndex) {
                const excluded = partitionPoint(0, removed.length, i => removed[i] < oldIndex);
                from = oldIndex - excluded + mover + MovePlanner.prefix(this.shifts, mover + 1);
                MovePlanner.add(-1, this.pending, mover);
                MovePlanner.add(-1, this.shifts, mover + 1);
            }
        }
        const keptRank = newIndex - alreadyPlaced - 1;
        const deletedBefore = partitionPoint(0, removed.length, index => removed[index] - index <= keptRank);
        const predecessor = keptRank + deletedBefore;
        const cutoff = partitionPoint(0, oldIndices.length, i => oldIndices[i] <= predecessor);
        const target = newIndex + MovePlanner.prefix(this.pending, cutoff);
        MovePlanner.add(1, this.shifts, cutoff);
        return { from, to: target };
    }
}

function idKey(x) {
    return x !== null && typeof x === 'object' && 'key' in x ? x.key : x;
}

export class LoomListMerge {
    static Result = class Result {
        constructor(removed, inserted, updated) {
            this.removed = removed;
            this.inserted = inserted;
            this.updated = updated;
        }
    };

    static DiffValuesOutcome = class DiffValuesOutcome {
        static unchanged = Object.freeze({ $: 'unchanged' });
        static ops(ops) { return { $: 'ops', _0: ops }; }
        static fallbackFull = Object.freeze({ $: 'fallbackFull' });
    };

    static mergeSorted(left, right, id, isEqual, comesBefore, allUpdated = false, assumeLeftSorted = false) {
        const lp = left, rp = right;
        const nl = lp.length;
        const nr = rp.length;
        const removed = [];
        const inserted = [];
        const updated = [];
        let i = 0;
        let j = 0;
        let checkedL = 0;
        let checkedR = 0;
        while (i < nl || j < nr) {
            if (!assumeLeftSorted && i > checkedL && i < nl) {
                if (comesBefore(lp[i], lp[i - 1])) return null;
                checkedL = i;
            }
            if (j > checkedR && j < nr) {
                if (comesBefore(rp[j], rp[j - 1])) return null;
                checkedR = j;
            }
            if (i < nl && j < nr) {
                if (eq(id(lp[i]), id(rp[j]))) {
                    if (allUpdated || !isEqual(lp[i], rp[j])) updated.push({ newIndex: j, item: rp[j], oldIndex: i });
                    i += 1;
                    j += 1;
                } else if (comesBefore(lp[i], rp[j]) || !comesBefore(rp[j], lp[i])) {
                    removed.push(i);
                    i += 1;
                } else {
                    inserted.push({ newIndex: j, item: rp[j], oldIndex: null });
                    j += 1;
                }
            } else if (i < nl) {
                removed.push(i);
                i += 1;
            } else {
                inserted.push({ newIndex: j, item: rp[j], oldIndex: null });
                j += 1;
            }
        }
        if (inserted.length <= 2) {
            for (const row of inserted) {
                const target = id(row.item);
                let found = null;
                for (let idx = nl - 1; idx >= 0; idx--) {
                    if (eq(id(lp[idx]), target)) { found = idx; break; }
                }
                row.oldIndex = found;
            }
        } else if (inserted.length <= idiv(nl, 32)) {
            const matches = new Map();
            for (const row of inserted) matches.set(idKey(id(row.item)), -1);
            let remaining = matches.size;
            for (let idx = nl - 1; idx >= 0; idx--) {
                const k = idKey(id(lp[idx]));
                if (matches.get(k) === -1) {
                    matches.set(k, idx);
                    remaining -= 1;
                    if (remaining === 0) break;
                }
            }
            for (const row of inserted) {
                const old = matches.get(idKey(id(row.item)));
                if (old !== undefined && old >= 0) row.oldIndex = old;
            }
        } else if (nl > 0) {
            const previousIndices = new Map();
            for (let idx = 0; idx < nl; idx++) previousIndices.set(idKey(id(lp[idx])), idx);
            for (const row of inserted) row.oldIndex = previousIndices.get(idKey(id(row.item))) ?? null;
        }
        return new LoomListMerge.Result(removed, inserted, updated);
    }

    static mergeKeyed(left, right, id, isEqual, allUpdated = false) {
        const lp = left, rp = right;
        const nl = lp.length;
        const nr = rp.length;
        const oldIndexById = new Map();
        let i = 0;
        while (i < nl) {
            oldIndexById.set(idKey(id(lp[i])), i);
            i += 1;
        }

        const matchedOld = new Array(nr).fill(-1);
        const keptOldIndices = [];
        let j = 0;
        let end = nr;
        let oldEnd = nl;
        if (oldIndexById.size === nl) {
            while (j < nl && j < nr && eq(id(lp[j]), id(rp[j]))) {
                matchedOld[j] = j;
                keptOldIndices.push(j);
                j += 1;
            }
            while (end > j && oldEnd > j && eq(id(lp[oldEnd - 1]), id(rp[end - 1]))) {
                oldEnd -= 1;
                end -= 1;
                matchedOld[end] = oldEnd;
            }
        }
        while (j < end) {
            const oldIdx = oldIndexById.get(idKey(id(rp[j])));
            if (oldIdx !== undefined) {
                matchedOld[j] = oldIdx;
                keptOldIndices.push(oldIdx);
            }
            j += 1;
        }

        if (end < nr) for (let k = oldEnd; k < nl; k++) keptOldIndices.push(k);
        const lis = LoomListMerge.longestIncreasingSubsequence(keptOldIndices);
        const keepAll = lis.length === nl;
        const stayOld = new Array(nl).fill(keepAll);
        const removed = [];
        if (!keepAll) {
            for (const oldIdx of lis) stayOld[oldIdx] = true;
            for (let idx = 0; idx < nl; idx++) if (!stayOld[idx]) removed.push(idx);
        }
        const inserted = [];
        const updated = [];
        for (let jj = 0; jj < nr; jj++) {
            const oldIdx = matchedOld[jj];
            if (oldIdx >= 0 && stayOld[oldIdx]) {
                if (allUpdated || !isEqual(lp[oldIdx], rp[jj])) updated.push({ newIndex: jj, item: rp[jj], oldIndex: oldIdx });
            } else {
                inserted.push({ newIndex: jj, item: rp[jj], oldIndex: oldIdx >= 0 ? oldIdx : null });
            }
        }
        return new LoomListMerge.Result(removed, inserted, updated);
    }

    static longestIncreasingSubsequence(values) {
        const n = values.length;
        if (n <= 0) return [];
        let split = -1;
        for (let k = 1; k < n; k++) {
            if (values[k - 1] >= values[k]) { split = k; break; }
        }
        if (split < 0) return values;
        const dropEarlier = split === 1 || values[split - 2] < values[split];
        let last = values[dropEarlier ? split : split - 1];
        let next = split + 1;
        while (next < n && last < values[next]) {
            last = values[next];
            next += 1;
        }
        if (next === n) {
            const kept = values.slice();
            kept.splice(dropEarlier ? split - 1 : split, 1);
            return kept;
        }

        const tails = [];
        const tailIndices = [];
        const prev = new Array(n).fill(-1);
        for (let i = 0; i < n; i++) {
            const v = values[i];
            const count = tails.length;
            if (count === 0 || tails[count - 1] < v) {
                if (count > 0) prev[i] = tailIndices[count - 1];
                tails.push(v);
                tailIndices.push(i);
                continue;
            }
            let hi = count - 1;
            let lo = 0;
            while (lo < hi) {
                const mid = (lo + hi) >> 1;
                if (tails[mid] < v) lo = mid + 1; else hi = mid;
            }
            if (lo > 0) prev[i] = tailIndices[lo - 1];
            tails[lo] = v;
            tailIndices[lo] = i;
        }
        if (tailIndices.length === 0) return [];
        let k = tailIndices[tailIndices.length - 1];
        let pos = tails.length - 1;
        while (pos >= 0) {
            tails[pos] = values[k];
            k = prev[k];
            pos -= 1;
        }
        return tails;
    }

    static ops$from$left$key$record$patch(result, left, key, record, patch = null) {
        return LoomListMerge.ops$from$left$indexOffset$key$record$patch(result, left, 0, key, record, patch);
    }

    static ops$from$left$indexOffset$key$record$patch(result, left, indexOffset = 0, key, record, patch = null) {
        if (result.removed.length === 0 && result.inserted.length === 0 && result.updated.length === 0) return [];
        const lp = left;
        const removedSet = new Set(result.removed);

        const movedOld = new Set();
        for (const { oldIndex } of result.inserted) {
            if (oldIndex !== null && removedSet.has(oldIndex)) movedOld.add(oldIndex);
        }

        const pureDeletes = [];
        for (const r of result.removed) if (!movedOld.has(r)) pureDeletes.push(r);

        const ops = [];

        for (let i = pureDeletes.length - 1; i >= 0; i--) {
            const r = pureDeletes[i];
            ops.push(LoomListOp.remove(key(lp[r]), r + indexOffset));
        }

        const planner = movedOld.size === 0 ? null : new MovePlanner(result.removed, movedOld);
        const movedUpdates = [];

        result.inserted.forEach((insertion, placed) => {
            const newIdx = insertion.newIndex, item = insertion.item, previousIndex = insertion.oldIndex;
            const oldIdx = previousIndex !== null && movedOld.delete(previousIndex) ? previousIndex : null;
            const placement = planner !== null
                ? planner.place(oldIdx, newIdx, placed, result.removed)
                : { from: null, to: newIdx };
            const from = placement.from, target = placement.to;
            if (oldIdx !== null && from !== null) {
                if (from !== target) {
                    ops.push(LoomListOp.move(key(lp[oldIdx]), target + indexOffset, from + indexOffset));
                }
                movedUpdates.push({ newIndex: newIdx, item, oldIdx });
            } else {
                ops.push(LoomListOp.insert(target + indexOffset, record(item)));
            }
        });

        const appendUpdate = (newIdx, item, oldIdx) => {
            const k = key(item);
            const op = patch !== null ? patch(lp[oldIdx], item, k, newIdx + indexOffset) : null;
            if (op !== null && op !== undefined) {
                ops.push(op);
            } else {
                const oldRec = record(lp[oldIdx]);
                const newRec = record(item);
                const diffed = LoomListMerge.diffUpdateOp(k, oldRec, newRec, newIdx + indexOffset);
                if (diffed !== null) ops.push(diffed);
            }
        };

        for (const { newIndex, item, oldIdx } of movedUpdates) appendUpdate(newIndex, item, oldIdx);
        for (const { newIndex, item, oldIndex } of result.updated) appendUpdate(newIndex, item, oldIndex);

        return ops;
    }

    static diffUpdateOp(key, old, nw, index) {
        if (LazyEdit.same(old, nw)) return null;
        if (old.k === K.record && nw.k === K.record) {
            const oldRec = old.v, newRec = nw.v;
            if (oldRec.sameStorage(newRec)) return null;
            const changed = LoomRuntime.changedKeys(oldRec, newRec);
            if (changed.length === 0) return null;
            if (changed.length <= 12 && changed.length * 2 < newRec.count) {
                const fields = new Map();
                let allPresent = true;
                for (const f of changed) {
                    const v = newRec.get(f);
                    if (v !== null) {
                        fields.set(f, v);
                    } else {
                        allPresent = false;
                        break;
                    }
                }
                if (allPresent) return LoomListOp.patch(key, fields, index);
            }
        }
        return LoomListOp.update(key, nw, index);
    }

    static diff(left, right, id, isEqual, comesBefore = null, key, record, patch = null) {
        let merged = null;
        if (comesBefore !== null && comesBefore !== undefined) merged = LoomListMerge.mergeSorted(left, right, id, isEqual, comesBefore);
        if (merged === null) merged = LoomListMerge.mergeKeyed(left, right, id, isEqual);
        return LoomListMerge.ops$from$left$key$record$patch(merged, left, key, record, patch);
    }

    static sameElementShape(a, b) {
        if (a.k === K.record && b.k === K.record) return a.v.shape === b.v.shape;
        if (a.k === K.record || b.k === K.record) return false;
        return true;
    }

    static diffValues(old, nw, extractor, exprs) {
        const Outcome = LoomListMerge.DiffValuesOutcome;
        if (LazyEdit.sameListStorage(old, nw)) return Outcome.unchanged;
        const m = old.length;
        const n = nw.length;
        if (m === 0 && n === 0) return Outcome.unchanged;
        if (m === 0 || n === 0) return Outcome.fallbackFull;

        const limit = Math.min(m, n);
        let start = 0;
        while (start < limit && LazyEdit.same(old[start], nw[start])) start += 1;
        if (start === m && start === n) return Outcome.unchanged;

        let oldEnd = m;
        let newEnd = n;
        while (oldEnd > start && newEnd > start && LazyEdit.same(old[oldEnd - 1], nw[newEnd - 1])) {
            oldEnd -= 1;
            newEnd -= 1;
        }

        const midOld = oldEnd - start;
        const midNew = newEnd - start;

        if (midOld === 0) return LoomListMerge.diffPureInsert(nw, start, newEnd, n);

        const evalLocals = [];

        if (midNew === 0) return LoomListMerge.diffPureRemove(old, start, oldEnd, m, extractor, exprs, evalLocals);

        if (midOld === midNew) {
            const outcome = LoomListMerge.diffInPlace(old, nw, start, oldEnd, m, extractor, exprs, evalLocals);
            if (outcome !== null) return outcome;
        }

        return LoomListMerge.diffKeyedMiddle(old, nw, start, oldEnd, newEnd, extractor, exprs, evalLocals);
    }

    static diffPureInsert(nw, start, newEnd, totalNew) {
        const midNew = newEnd - start;
        if (midNew * 2 > totalNew) return LoomListMerge.DiffValuesOutcome.fallbackFull;
        const out = [];
        let j = start;
        while (j < newEnd) {
            out.push(LoomListOp.insert(j, nw[j]));
            j += 1;
        }
        return LoomListMerge.DiffValuesOutcome.ops(out);
    }

    static diffPureRemove(old, start, oldEnd, totalOld, extractor, exprs, evalLocals) {
        const midOld = oldEnd - start;
        if (midOld * 2 > totalOld) return LoomListMerge.DiffValuesOutcome.fallbackFull;
        const out = [];
        let i = oldEnd - 1;
        while (i >= start) {
            const k = extractor.pureKey(old[i], exprs, evalLocals);
            out.push(LoomListOp.remove(k, i));
            i -= 1;
        }
        return LoomListMerge.DiffValuesOutcome.ops(out);
    }

    static diffInPlace(old, nw, start, end, totalOld, extractor, exprs, evalLocals) {
        const Outcome = LoomListMerge.DiffValuesOutcome;
        const out = [];
        let changedCount = 0;
        let i = start;
        while (i < end) {
            const a = old[i];
            const b = nw[i];
            if (!LazyEdit.same(a, b)) {
                const ka = extractor.pureKey(a, exprs, evalLocals);
                const kb = extractor.pureKey(b, exprs, evalLocals);
                if (!ka.equals(kb)) return null;
                if (!LoomListMerge.sameElementShape(a, b)) return Outcome.fallbackFull;
                changedCount += 1;
                if (changedCount * 2 > totalOld) return Outcome.fallbackFull;
                const op = LoomListMerge.diffUpdateOp(ka, a, b, i);
                if (op !== null) out.push(op);
            }
            i += 1;
        }
        return out.length === 0 ? Outcome.unchanged : Outcome.ops(out);
    }

    static diffKeyedMiddle(old, nw, start, oldEnd, newEnd, extractor, exprs, evalLocals) {
        const Outcome = LoomListMerge.DiffValuesOutcome;
        const m = old.length;
        const n = nw.length;
        const midOld = oldEnd - start;
        const midNew = newEnd - start;

        const oldIndexByKey = new Map();
        let i = 0;
        while (i < midOld) {
            const k = extractor.pureKey(old[start + i], exprs, evalLocals).key;
            if (oldIndexByKey.has(k)) return Outcome.fallbackFull;
            oldIndexByKey.set(k, i);
            i += 1;
        }

        const unmatched = 0, matched = 1, retained = 2;
        const matches = new Array(midOld).fill(unmatched);
        const insertedKeys = new Set();
        const matchedOld = new Array(midNew).fill(-1);
        const keptOldIndices = [];
        let j = 0;
        while (j < midNew) {
            const k = extractor.pureKey(nw[start + j], exprs, evalLocals).key;
            const oldIdx = oldIndexByKey.get(k);
            if (oldIdx !== undefined) {
                if (matches[oldIdx] !== unmatched) return Outcome.fallbackFull;
                matches[oldIdx] = matched;
                matchedOld[j] = oldIdx;
                keptOldIndices.push(oldIdx);
            } else {
                const fresh = !insertedKeys.has(k);
                insertedKeys.add(k);
                if (!fresh || insertedKeys.size > idiv(n, 2)) return Outcome.fallbackFull;
            }
            j += 1;
        }

        const lis = LoomListMerge.longestIncreasingSubsequence(keptOldIndices);
        const removalCount = midOld - lis.length;
        const insertionCount = midNew - lis.length;
        const updateLimit = Math.min(idiv(m, 2) - removalCount, idiv(n, 2) - insertionCount);
        if (!(updateLimit >= 0)) return Outcome.fallbackFull;
        for (const oldIdx of lis) matches[oldIdx] = retained;

        const removed = [];
        i = 0;
        while (i < midOld) {
            if (matches[i] !== retained) removed.push(i);
            i += 1;
        }

        const inserted = [];
        const updated = [];
        j = 0;
        while (j < midNew) {
            const oldIdx = matchedOld[j];
            const newItem = nw[start + j];
            if (oldIdx >= 0 && matches[oldIdx] === retained) {
                const oldItem = old[start + oldIdx];
                if (!LazyEdit.same(oldItem, newItem)) {
                    if (!(updated.length < updateLimit && LoomListMerge.sameElementShape(oldItem, newItem))) return Outcome.fallbackFull;
                    updated.push({ newIndex: j, item: newItem, oldIndex: oldIdx });
                }
            } else {
                if (oldIdx >= 0 && !LoomListMerge.sameElementShape(old[start + oldIdx], newItem)) return Outcome.fallbackFull;
                inserted.push({ newIndex: j, item: newItem, oldIndex: oldIdx >= 0 ? oldIdx : null });
            }
            j += 1;
        }

        const result = new LoomListMerge.Result(removed, inserted, updated);
        const built = LoomListMerge.ops$from$left$indexOffset$key$record$patch(
            result,
            old.slice(start, oldEnd),
            start,
            x => extractor.pureKey(x, exprs, evalLocals),
            x => x,
        );
        return built.length === 0 ? Outcome.unchanged : Outcome.ops(built);
    }
}

export class ListGap {
    static tailShiftsPerMove = 16;

    static isWorthMoving(start, index, count) {
        return Math.abs(index - start) <= 1 + idiv(count - start, ListGap.tailShiftsPerMove);
    }
}

export function moveGap(array, gap, index, placeholder) {
    if (index === gap.lowerBound) return;
    const count = gap.upperBound - gap.lowerBound;
    let moving = placeholder, t;
    if (index < gap.lowerBound) {
        for (let position = gap.lowerBound - 1; position >= index; position--) {
            t = array[position]; array[position] = moving; moving = t;
            t = array[position + count]; array[position + count] = moving; moving = t;
        }
    } else {
        for (let position = gap.lowerBound; position < index; position++) {
            t = array[position + count]; array[position + count] = moving; moving = t;
            t = array[position]; array[position] = moving; moving = t;
        }
    }
}

function insertContents(array, at, items) {
    if (items.length < 4096) { array.splice(at, 0, ...items); return; }
    const tail = array.splice(at);
    for (const x of items) array.push(x);
    for (const x of tail) array.push(x);
}

export function growGap(array, gap, index, placeholder) {
    moveGap(array, gap, index < gap.lowerBound ? index + 1 : index, placeholder);
}

export function insert$_$atEach$placeholder(array, elements, indices, placeholder) {
    if (indices.length === 0) return;
    const first = indices[0];
    if (indices.every((x, i) => x === first + i)) { insertContents(array, first, elements); return; }
    if (indices.every(x => x === first)) { insertContents(array, first, elements.slice().reverse()); return; }
    insertContents(array, first, new Array(indices.length).fill(placeholder));
    let gap = { lowerBound: first, upperBound: first + indices.length };
    const n = Math.min(elements.length, indices.length);
    for (let i = 0; i < n; i++) {
        const index = indices[i];
        moveGap(array, gap, index, placeholder);
        array[index] = elements[i];
        gap = { lowerBound: index + 1, upperBound: index + (gap.upperBound - gap.lowerBound) };
    }
}

export class LoomUnfairLock {
    lock() {}
    unlock() {}
}

export class LoomSlotDelta {
    constructor(fieldPatches, listOps) {
        this.fieldPatches = fieldPatches;
        this.listOps = listOps;
    }

    clone() { return new LoomSlotDelta(this.fieldPatches.slice(), this.listOps.slice()); }
}

export class LoomSlotDelivery {
    static unchanged = Object.freeze({ $: 'unchanged' });
    static full(value) { return { $: 'full', _0: value }; }
    static delta(delta) { return { $: 'delta', _0: delta }; }
}

export class LoomOffMainListDiffer {
    static diffSlot(old, nw, targets, exprs) {
        if (targets.length === 1 && targets[0].field === null) {
            if (!(old.k === K.list && nw.k === K.list)) {
                return LazyEdit.same(old, nw) ? LoomSlotDelivery.unchanged : LoomSlotDelivery.full(nw);
            }
            const outcome = LoomListMerge.diffValues(old.v, nw.v, targets[0].extractor, exprs);
            switch (outcome.$) {
                case 'unchanged': return LoomSlotDelivery.unchanged;
                case 'fallbackFull': return LoomSlotDelivery.full(nw);
                case 'ops': return LoomSlotDelivery.delta(new LoomSlotDelta([], [{ field: null, ops: outcome._0 }]));
            }
        }

        if (!(old.k === K.record && nw.k === K.record)) {
            return LazyEdit.same(old, nw) ? LoomSlotDelivery.unchanged : LoomSlotDelivery.full(nw);
        }
        const oldRec = old.v, newRec = nw.v;
        if (oldRec.sameStorage(newRec)) return LoomSlotDelivery.unchanged;
        if (oldRec.shape !== newRec.shape) return LoomSlotDelivery.full(nw);

        const fieldPatches = [];
        const listOps = [];
        let hadKeyedOps = false;
        let hadKeyedFallback = false;

        const keys = oldRec.shape.keys;
        const oldVals = oldRec.values;
        const newVals = newRec.values;
        let i = 0;
        while (i < oldVals.length) {
            const a = oldVals[i];
            const b = newVals[i];
            if (!LazyEdit.same(a, b)) {
                const name = keys[i];
                const target = targets.find(t => t.field === name);
                if (target !== undefined) {
                    if (!(a.k === K.list && b.k === K.list)) return LoomSlotDelivery.full(nw);
                    const outcome = LoomListMerge.diffValues(a.v, b.v, target.extractor, exprs);
                    switch (outcome.$) {
                        case 'unchanged':
                            break;
                        case 'ops':
                            listOps.push({ field: name, ops: outcome._0 });
                            hadKeyedOps = true;
                            break;
                        case 'fallbackFull':
                            fieldPatches.push({ field: name, value: b });
                            hadKeyedFallback = true;
                            break;
                    }
                } else {
                    fieldPatches.push({ field: name, value: b });
                }
            }
            i += 1;
        }

        if (fieldPatches.length === 0 && listOps.length === 0) return LoomSlotDelivery.unchanged;
        if (hadKeyedFallback && !hadKeyedOps) return LoomSlotDelivery.full(nw);
        return LoomSlotDelivery.delta(new LoomSlotDelta(fieldPatches, listOps));
    }
}
