import { Int, Int32, repeating, range as indexRange, eq, utf8Count, idiv, doubleText, Range } from './swift.js';
import { Value, K, SlotSet } from './Value.js';
import { LoomFieldSite } from './Record.js';
import { DispatchQueue, DispatchWorkItem, DispatchTime, now as uptime } from './dispatch.js';
import { LoomRuntime, Element, Dirty, LayoutBoundary, UpdateResult } from './Runtime.js';
import { LocalReadSummary, LocalRecordChange } from './Runtime3.js';
import { ListTarget, ListKeyExtractor, ChunkedKeyIndex, ResolvedListOp, PendingListOpBatch, LoomListOps, ListGap, growGap, insert$_$atEach$placeholder } from './ListOps.js';
import { LazyEdit } from './LazyEdit.js';
import { LoomRuntimeLimits } from './Limits.js';
import { VM, Operand } from './Expr.js';
import { VMValues } from './VMStack.js';
import { PointerCensus } from './ElementStyle.js';
import { LoomSearch } from './LoomTextCache.js';
import { LocalScope } from './LocalScope.js';
import { NodeKind, PropKey, LoomAwaitBranch } from './Document.js';
import { LoomTrust, LoomCall, LoomCallToken, LoomCallError, LoomCallResult } from './Library.js';
import { LoomExclusiveKey, LoomPendingAwait, LoomAsyncGroup } from './AsyncRuntime.js';
import { LoomActionTimers, LoomTimerKind, LoomTimerTarget } from './ActionTimers.js';
import { LayoutEngine, SavedMeasures } from './Layout.js';
import { LazyRowResources, LoomLazyRowLifetime } from './LazyRowResources.js';

export function listTargetKey(t) {
    if (t.key !== undefined) return t.key;
    return t.field === null || t.field === undefined ? `${t.slot}` : `${t.slot}.${t.field}`;
}

function listTargetFromKey(k) {
    const dot = k.indexOf('.');
    return dot < 0 ? new ListTarget(Number(k), null) : new ListTarget(Number(k.slice(0, dot)), k.slice(dot + 1));
}

function sameTarget(a, b) {
    return a.slot === b.slot && (a.field ?? null) === (b.field ?? null);
}

function enumCall(Type, self, name, ...args) {
    const f = self[name];
    return typeof f === 'function' ? f.apply(self, args) : Type[name](self, ...args);
}

function scopeArray(scope) {
    if (typeof scope[Symbol.iterator] === 'function') return Array.from(scope);
    const out = [];
    for (let i = 0; i < scope.count; i++) out.push(scope.get(i));
    return out;
}
function scopeGet(scope, i) { return scope.get(i); }
function scopeCount(scope) { return scope.count; }

function childArray(children) { return Array.isArray(children) ? children : children.array; }

function tuple2(t, a, b) { return Array.isArray(t) ? t : [t[a], t[b]]; }

function entriesOf(d) { return d instanceof Map ? d : Object.entries(d); }
function dictIsEmpty(d) { return d instanceof Map ? d.size === 0 : Object.keys(d).length === 0; }

function resultPayload(r) { return r._0; }

function caseName(c) { return c.name ?? String(c); }

function belowApp(rt) { return rt.trust.rawValue < LoomTrust.app.rawValue; }
function isApp(rt) { return rt.trust === LoomTrust.app; }

function exclusiveRemove(set, k) { set.delete(k.key); }

function savedMeasures(x) { return SavedMeasures.init$_(x); }

function firstValue(map) {
    for (const v of map.values()) return v;
    return undefined;
}

const PATCH_MISSING = -1;
const PATCH_AMBIGUOUS = -2;

export class ListPatchIndex {
    constructor(ops, list, keyOf) {
        this.matches = new Map();
        if (ops === undefined) return;
        for (const op of ops) {
            switch (op.$) {
                case 'update': case 'patch': this.matches.set(op.key.key, PATCH_MISSING); break;
                default: break;
            }
        }
        for (let index = 0; index < list.length; index++) {
            const key = keyOf(list[index], index).key;
            const m = this.matches.get(key);
            if (m === PATCH_MISSING) this.matches.set(key, index);
            else if (m !== undefined && m >= 0) this.matches.set(key, PATCH_AMBIGUOUS);
        }
    }

    clone() { const c = new ListPatchIndex(); c.matches = new Map(this.matches); return c; }
    equals(o) { return o instanceof ListPatchIndex && eq(this.matches, o.matches); }

    index(key, scan) {
        const m = this.matches.get(key.key);
        if (m !== undefined && m >= 0) return m;
        if (m === PATCH_AMBIGUOUS) return scan();
        return null;
    }

    replace(old, new_, index) {
        if (old.equals(new_)) return;
        const o = this.matches.get(old.key);
        if (o !== undefined && o >= 0) this.matches.set(old.key, PATCH_MISSING);
        const n = this.matches.get(new_.key);
        if (n === PATCH_MISSING) this.matches.set(new_.key, index);
        else if (n !== undefined && n >= 0) this.matches.set(new_.key, PATCH_AMBIGUOUS);
    }
}

export class AsyncStepResult {
    static finished = Object.freeze({ $: 'finished' });
    static jump(target) { return { $: 'jump', _0: target }; }
    static suspended = Object.freeze({ $: 'suspended' });
    static aborted = Object.freeze({ $: 'aborted' });
}

export class ValueChange {
    constructor(element, action, old, new_) {
        this.element = element;
        this.action = action;
        this.old = old;
        this.new = new_;
    }
    clone() { return new ValueChange(this.element, this.action, this.old, this.new); }
    equals(o) { return o instanceof ValueChange && o.element === this.element && o.action === this.action && o.old.equals(this.old) && o.new.equals(this.new); }
}

export class ParentLayoutChange {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static none = new ParentLayoutChange('none', 0);
    static placement = new ParentLayoutChange('placement', 1);
    static visibility = new ParentLayoutChange('visibility', 2);
    static allCases = [ParentLayoutChange.none, ParentLayoutChange.placement, ParentLayoutChange.visibility];

    recordBeforeApplying(key, element) {
        switch (key) {
            case PropKey.hidden:
                return ParentLayoutChange.visibility;
            case PropKey.alignSelf: case PropKey.grow: case PropKey.priority: case PropKey.maxWidth: case PropKey.maxHeight:
            case PropKey.margin: case PropKey.marginH: case PropKey.marginV: case PropKey.marginTop: case PropKey.marginBottom:
            case PropKey.marginLeading: case PropKey.marginTrailing:
            case PropKey.width: case PropKey.height: case PropKey.minHeight: case PropKey.maskContent: case PropKey.pixelSnap: case PropKey.counter:
                return this === ParentLayoutChange.none ? ParentLayoutChange.placement : this;
            case PropKey.minWidth:
                return element.layoutParentKind !== NodeKind.vstack && this === ParentLayoutChange.none ? ParentLayoutChange.placement : this;
            default:
                return this;
        }
    }
    toString() { return this.name; }
}

export function initRuntime2Fields(rt) {
    rt._handlerNames = null;
    rt.isHandlingDirectInput = false;
    rt.userActions = 0;
    rt.userActionUptime = 0;
    rt.running = false;
    rt.actionSteps = 0;
    rt.vmStack = new VMValues();
    rt.search = new LoomSearch();
    rt._callCancelAwaits = null;
    rt._callSend = null;
    rt.valueChanges = [];
    rt.geometryTargets = [];
}

const methods = {
    applyRecordFields(slot, patches) {
        if (!(slot >= 0 && slot < this.slots.length && patches.length > 0)) return false;
        const slotVal = this.slots[slot];
        if (slotVal.k !== K.record) return false;
        const rec = slotVal.v.clone();
        const changedKeysList = [];
        for (const patch of patches) {
            const [field, value] = tuple2(patch, 'field', 'value');
            const existing = rec.get(field);
            if (existing !== null && LazyEdit.same(existing, value)) continue;
            rec.set(field, value);
            changedKeysList.push(field);
        }
        if (changedKeysList.length === 0) return false;
        this.slots[slot] = Value.record(rec);
        const mainState = this.offMainMain;
        if (mainState != null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);
        const wasClean = this.changedSlots.isEmpty;
        if (this.changedSlots.contains(slot)) {
            const pending = this.changedFields.get(slot);
            if (pending !== undefined) {
                const merged = pending.slice();
                for (const f of changedKeysList) if (!merged.includes(f)) merged.push(f);
                this.changedFields.set(slot, merged);
            }
        } else {
            this.changedFields.set(slot, changedKeysList);
        }
        this.invalidateListState(slot, changedKeysList);
        this.noteChangedSlot(slot);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
        return true;
    },

    set$slot$_(slot, value) {
        if (this.isPreparingLazyRowResource || !(slot >= 0 && slot < this.slots.length)) return false;
        let size = null;
        if (belowApp(this)) {
            if (this.running && this.lastActionError != null) return false;
            const available = this.remainingStateBytes + this.slotSizes[slot];
            const measured = LoomRuntimeLimits.externalSize(value, available);
            if (measured === null) {
                if (this.running) this.lastActionError = 'state memory limit';
                return false;
            }
            size = measured;
        }
        let fields;
        const current = this.slots[slot];
        if (current.k === K.record && value.k === K.record) {
            if (current.v.sameStorage(value.v)) return false;
            const keys = LoomRuntime.changedKeys(current.v, value.v);
            if (keys.length === 0) return false;
            fields = keys;
        } else if (current.k === K.list && value.k === K.list) {
            if (LazyEdit.sameListStorage(current.v, value.v)) return false;
            if (eq(current.v, value.v)) return false;
            fields = null;
        } else {
            if (current.equals(value)) return false;
            fields = null;
        }
        if (size !== null) {
            this.remainingStateBytes += this.slotSizes[slot] - size;
            this.slotSizes[slot] = size;
        }
        const mainState = this.offMainMain;
        if (mainState != null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);
        const wasClean = this.changedSlots.isEmpty;
        if (this.changedSlots.contains(slot)) {
            const pending = fields !== null ? this.changedFields.get(slot) : undefined;
            if (fields !== null && pending !== undefined) {
                const merged = pending.slice();
                for (const f of fields) if (!merged.includes(f)) merged.push(f);
                this.changedFields.set(slot, merged);
            } else {
                this.changedFields.delete(slot);
            }
        } else if (fields !== null) {
            this.changedFields.set(slot, fields);
        } else {
            this.changedFields.delete(slot);
        }
        this.invalidateListState(slot, fields);
        this.slots[slot] = value;
        this.noteChangedSlot(slot);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
        return true;
    },

    invalidateListState(slot, fields) {
        if (this.pendingListOps.size > 0) {
            const drop = [...this.pendingListOps.keys()].filter(k => listTargetFromKey(k).matches(slot, fields));
            for (const k of drop) {
                this.pendingListOps.delete(k);
                this.clearBoundListValues(listTargetFromKey(k));
            }
        }
        if (this.keyIndices.size > 0) {
            const drop = [...this.keyIndices.keys()].filter(k => listTargetFromKey(k).matches(slot, fields));
            for (const k of drop) this.keyIndices.delete(k);
        }
    },

    clearBoundListValues(target) {
        const bound = this.boundLists.get(listTargetKey(target));
        if (bound === undefined) return;
        for (const fe of bound.values()) {
            const binding = this.forEachBinding(fe.node);
            if (binding !== null && binding.itemsValueIndex < fe.values.length) fe.setValue(binding.itemsValueIndex, Value.null);
        }
    },

    setBoundListValues(target, value) {
        const bound = this.boundLists.get(listTargetKey(target));
        if (bound === undefined) return;
        for (const fe of bound.values()) {
            const binding = this.forEachBinding(fe.node);
            if (binding !== null && binding.itemsValueIndex < fe.values.length) fe.setValue(binding.itemsValueIndex, value);
        }
    },

    forEachBinding(nodeId) {
        if (this.forEachBindings.has(nodeId)) return this.forEachBindings.get(nodeId);
        const node = this.nodes[nodeId];
        let found = null;
        if (node.kind === NodeKind.forEach) {
            let slot = 0;
            for (const p of node.props) {
                switch (p.value.$) {
                    case 'expr': {
                        if (p.key === PropKey.items) {
                            const target = ListTarget.from(this.exprs[p.value._0]);
                            if (target != null) found = { target, itemsValueIndex: slot };
                        }
                        slot += 1;
                        break;
                    }
                    case 'binding':
                        slot += 1;
                        break;
                    default:
                        break;
                }
            }
        }
        this.forEachBindings.set(nodeId, found);
        return found;
    },

    keyExtractor(target) {
        const tk = listTargetKey(target);
        const known = this.listKeyExtractors.get(tk);
        if (known !== undefined) return known;
        const bound = this.boundLists.get(tk);
        let fe;
        if (bound !== undefined) for (const x of bound.values()) if (fe === undefined || x.node < fe.node) fe = x;
        if (fe !== undefined) {
            const result = ListKeyExtractor.from(this.nodes[fe.node], this.exprs);
            this.listKeyExtractors.set(tk, result);
            return result;
        }
        let found = null;
        for (let idx = 0; idx < this.nodes.length; idx++) {
            const node = this.nodes[idx];
            if (node.kind !== NodeKind.forEach) continue;
            const binding = this.forEachBinding(idx);
            if (binding === null || !sameTarget(binding.target, target)) continue;
            found = ListKeyExtractor.from(node, this.exprs);
            break;
        }
        const result = found ?? ListKeyExtractor.field(LoomFieldSite.make('id'));
        this.listKeyExtractors.set(tk, result);
        return result;
    },

    setListSnapshot(slotName, previous, next, changedRows) {
        if (this.isPreparingLazyRowResource) return false;
        const slot = this.document.slot(slotName);
        if (slot == null) return false;
        const value = Value.list(next);
        const target = new ListTarget(slot, null);
        const tk = listTargetKey(target);
        const current = this.slots[slot].asList;
        const lists = this.boundLists.get(tk);
        if (!(isApp(this) && LoomListOps.enabled && !this.changedSlots.contains(slot)
            && current !== null && LazyEdit.sameListStorage(current, previous)
            && current.length === next.length && changedRows.lowerBound >= 0 && changedRows.upperBound <= next.length
            && lists !== undefined && lists.size > 0 && this.lazyRowResources == null)) {
            return this.set$slot$_(slot, value);
        }

        const ops = [];
        for (let index = changedRows.lowerBound; index < changedRows.upperBound; index++) {
            const old = current[index], new_ = next[index];
            if (LazyEdit.same(old, new_)) continue;
            for (const list of lists.values()) {
                const node = this.nodes[list.node];
                if (this.rowKeyNeedsEval(node)) return this.set$slot$_(slot, value);
                const locals = this.rowLocals(list, node, old, index);
                const key = this.rowKey$_$locals$item(node, locals, old);
                locals[locals.length - 2] = new_;
                if (!key.equals(this.rowKey$_$locals$item(node, locals, new_))) return this.set$slot$_(slot, value);
            }
            let fields;
            if (old.k === K.record && new_.k === K.record) {
                const keys = LoomRuntime.changedKeys(old.v, new_.v);
                if (keys.length === 0) continue;
                fields = keys;
            } else {
                if (old.equals(new_)) continue;
                fields = null;
            }
            ops.push(ResolvedListOp.update(index, new_, fields));
        }
        if (ops.length === 0) return false;

        const wasClean = this.changedSlots.isEmpty;
        const mainState = this.offMainMain;
        if (mainState != null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);
        this.slots[slot] = value;
        this.keyIndices.delete(tk);
        this.setBoundListValues(target, value);
        this.pendingListOps.set(tk, new PendingListOpBatch(current.length, ops, false, new Set()));
        this.noteChangedSlot(slot);
        if (current.length >= LazyEdit.discardMinimum) LazyEdit.discard(current);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
        return true;
    },

    applyListOps$_$_(slotName, ops) {
        const s = this.document.slot(slotName);
        if (s == null) return false;
        return this.applyListOps$slot$field$_(s, null, ops);
    },

    applyListOps$_$field$_(slotName, field, ops) {
        const s = this.document.slot(slotName);
        if (s == null) return false;
        return this.applyListOps$slot$field$_(s, field, ops);
    },

    applyListOps$slot$field$_(slot, field = null, ops) {
        if (field === undefined) field = null;
        if (this.isPreparingLazyRowResource || !(slot >= 0 && slot < this.slots.length) || ops.length === 0) return false;
        const target = new ListTarget(slot, field);
        const tk = listTargetKey(target);
        let fieldPending = true;
        if (field !== null) {
            const cf = this.changedFields.get(slot);
            if (cf !== undefined) fieldPending = cf.includes(field);
        }
        const needsFullReconcile = this.changedSlots.contains(slot) && !this.pendingListOps.has(tk) && fieldPending;
        const extractor = this.keyExtractor(target);
        if (extractor.$ === 'expr' && (needsFullReconcile || !extractor.itemOnly)) {
            return this.applyListOpsWithExpressionKey(slot, field, extractor, ops);
        }
        if (!needsFullReconcile) this.clearBoundListValues(target);
        const slotVal = this.slots[slot];
        let recHolder = null;
        let fieldIdx = -1;
        let list;
        if (field !== null) {
            const index = slotVal.k === K.record ? slotVal.v.shape.index(field) : null;
            if (index === null) {
                if (!needsFullReconcile && slotVal.k === K.record) {
                    const v = slotVal.v.get(field);
                    if (v !== null) this.setBoundListValues(target, v);
                }
                return false;
            }
            const rec = slotVal.v.clone();
            const taken = rec.takeList(index);
            if (taken === null) {
                if (!needsFullReconcile) {
                    const v = rec.get(field);
                    if (v !== null) this.setBoundListValues(target, v);
                }
                return false;
            }
            this.slots[slot] = Value.null;
            recHolder = rec;
            fieldIdx = index;
            list = taken.slice();
        } else {
            if (slotVal.k !== K.list) {
                if (!needsFullReconcile) this.setBoundListValues(target, this.slots[slot]);
                return false;
            }
            this.slots[slot] = Value.null;
            list = slotVal.v.slice();
        }

        const oldCount = list.length;
        let keyIndex = this.keyIndices.get(tk) ?? null;
        const originalRows = new Map();
        let originalList = null;
        let contentOnly = false;
        let patchIndex = null;
        if (needsFullReconcile) {
            let inserts = false, removes = false, moves = false;
            for (const op of ops) {
                switch (op.$) {
                    case 'insert': inserts = true; break;
                    case 'remove': removes = true; break;
                    case 'move': moves = true; break;
                    default: break;
                }
            }
            contentOnly = !moves && !inserts && !removes;
            if (moves || (inserts && removes)) originalList = list.slice();
        }
        const itemKey = (item, index) => enumCall(ListKeyExtractor, extractor, 'key', item, index, (x, locals) => this.eval(x, locals));
        const scanFor = key => {
            for (let i = 0; i < list.length; i++) if (itemKey(list[i], i).equals(key)) return i;
            return null;
        };
        const findIndex = (key, hint) => {
            if (hint != null && hint >= 0 && hint < list.length && itemKey(list[hint], hint).equals(key)) return hint;
            if (needsFullReconcile) {
                if (ops.length === 1) return scanFor(key);
                if (contentOnly) {
                    if (patchIndex === null) patchIndex = new ListPatchIndex(ops, list, itemKey);
                    return patchIndex.index(key, () => scanFor(key));
                }
            }
            if (keyIndex === null) {
                const built = new ChunkedKeyIndex(list, itemKey);
                keyIndex = built;
                if (!needsFullReconcile) this.keyIndices.set(tk, built);
            }
            const idx = keyIndex.index(key);
            if (idx != null && idx < list.length && itemKey(list[idx], idx).equals(key)) return idx;
            if (keyIndex.hasDuplicates === true) {
                for (let i = 0; i < list.length; i++) if (itemKey(list[i], i).equals(key)) return i;
            }
            return null;
        };

        const resolved = [];
        let structural = false;
        const rekeyedLists = new Set();
        const resourceLists = new Map();
        if (this.lazyRowResources != null) {
            const bound = this.boundLists.get(tk);
            if (bound !== undefined) for (const [id, l] of bound) if (this.lazyRowResources.bindings.get(id) != null) resourceLists.set(id, l);
        }
        const checkResourceKey = (old, new_, index) => {
            for (const [id, l] of resourceLists) {
                if (rekeyedLists.has(id)) continue;
                const node = this.nodes[l.node];
                if (this.rowKeyNeedsEval(node)) continue;
                const locals = this.rowLocals(l, node, old, index);
                const oldKey = this.rowKey$_$locals$item(node, locals, old);
                locals[locals.length - 2] = new_;
                if (!this.rowKey$_$locals$item(node, locals, new_).equals(oldKey)) rekeyedLists.add(id);
            }
        };

        try {
            let nextOp = 0;
            while (nextOp < ops.length) {
                const op = ops[nextOp];
                nextOp += 1;
                switch (op.$) {
                    case 'insert': {
                        const record = op.record;
                        if (list.length >= VM.collectionLimit) continue;
                        const idx = Math.max(0, Math.min(list.length, op.at));
                        if (!needsFullReconcile) resolved.push(ResolvedListOp.insert(idx, record));
                        structural = true;
                        keyIndex?.insert(itemKey(record, idx), idx);
                        if (!(nextOp < ops.length && ops[nextOp].$ === 'insert' && list.length + 1 < VM.collectionLimit
                            && ListGap.isWorthMoving(idx + 1, Math.max(0, Math.min(list.length + 1, ops[nextOp].at)), list.length + 1))) {
                            list.splice(idx, 0, record);
                            continue;
                        }
                        const records = [record], indices = [idx];
                        let gapStart = idx + 1;
                        while (nextOp < ops.length && list.length + records.length < VM.collectionLimit && ops[nextOp].$ === 'insert') {
                            const item = ops[nextOp].record;
                            const next = Math.max(0, Math.min(list.length + records.length, ops[nextOp].at));
                            if (!ListGap.isWorthMoving(gapStart, next, list.length + records.length)) break;
                            records.push(item);
                            indices.push(next);
                            gapStart = next + 1;
                            if (!needsFullReconcile) resolved.push(ResolvedListOp.insert(next, item));
                            keyIndex?.insert(itemKey(item, next), next);
                            nextOp += 1;
                        }
                        insert$_$atEach$placeholder(list, records, indices, Value.null);
                        break;
                    }
                    case 'remove': {
                        const idx = findIndex(op.key, op.at);
                        if (idx === null) continue;
                        if (!needsFullReconcile) resolved.push(ResolvedListOp.remove(idx));
                        structural = true;
                        keyIndex?.remove(idx);
                        let gap = new Range(idx, idx + 1);
                        while (nextOp < ops.length && ops[nextOp].$ === 'remove') {
                            const key = ops[nextOp].key, at = ops[nextOp].at;
                            const remaining = list.length - gap.count;
                            const next = at ?? keyIndex?.index(key) ?? null;
                            if (next === null || !(next >= 0) || !(next < remaining)
                                || !ListGap.isWorthMoving(gap.lowerBound, next, remaining)) break;
                            const position = next < gap.lowerBound ? next : next + gap.count;
                            if (!itemKey(list[position], next).equals(key)) break;
                            growGap(list, gap, next, Value.null);
                            gap = new Range(next, next + gap.count + 1);
                            if (!needsFullReconcile) resolved.push(ResolvedListOp.remove(next));
                            keyIndex?.remove(next);
                            nextOp += 1;
                        }
                        list.splice(gap.lowerBound, gap.count);
                        break;
                    }
                    case 'move': {
                        const src = findIndex(op.key, op.from);
                        if (src === null || !(list.length > 1)) continue;
                        const dst = Math.max(0, Math.min(list.length - 1, op.to));
                        if (src === dst) continue;
                        const moved = list.splice(src, 1)[0];
                        list.splice(dst, 0, moved);
                        keyIndex?.move(src, dst);
                        if (!needsFullReconcile) resolved.push(ResolvedListOp.move(src, dst, op.key));
                        structural = true;
                        break;
                    }
                    case 'update': {
                        const record = op.record;
                        const idx = findIndex(op.key, op.at);
                        if (idx === null) continue;
                        const old = list[idx];
                        if (LazyEdit.same(old, record)) continue;
                        let changedKeysList = null;
                        if (!needsFullReconcile && old.k === K.record && record.k === K.record) {
                            const keys = LoomRuntime.changedKeys(old.v, record.v);
                            if (keys.length === 0) continue;
                            changedKeysList = keys;
                        }
                        checkResourceKey(old, record, idx);
                        if (needsFullReconcile && !structural && originalList === null && !originalRows.has(idx)) originalRows.set(idx, old);
                        list[idx] = record;
                        keyIndex?.replace(idx, itemKey(record, idx));
                        patchIndex?.replace(itemKey(old, idx), itemKey(record, idx), idx);
                        if (!needsFullReconcile) resolved.push(ResolvedListOp.update(idx, record, changedKeysList));
                        break;
                    }
                    case 'patch': {
                        const fields = op.fields;
                        if (dictIsEmpty(fields)) continue;
                        const idx = findIndex(op.key, op.at);
                        if (idx === null) continue;
                        const old = list[idx];
                        if (old.k !== K.record) continue;
                        const rec = old.v.clone();
                        const changedKeysList = [];
                        for (const [k, v] of entriesOf(fields)) {
                            const cur = rec.get(k);
                            if (cur !== null && LazyEdit.same(cur, v)) continue;
                            rec.set(k, v);
                            changedKeysList.push(k);
                        }
                        if (changedKeysList.length === 0) continue;
                        const updated = Value.record(rec);
                        checkResourceKey(old, updated, idx);
                        if (needsFullReconcile && !structural && originalList === null && !originalRows.has(idx)) originalRows.set(idx, old);
                        list[idx] = updated;
                        keyIndex?.replace(idx, itemKey(updated, idx));
                        patchIndex?.replace(itemKey(old, idx), itemKey(updated, idx), idx);
                        if (!needsFullReconcile) resolved.push(ResolvedListOp.update(idx, updated, changedKeysList));
                        break;
                    }
                    default:
                        break;
                }
            }
        } catch (error) {
            this.slots[slot] = slotVal;
            throw error;
        }

        let applied;
        if (!needsFullReconcile) {
            applied = resolved.length > 0;
        } else if (originalList !== null) {
            applied = !eq(list, originalList);
        } else {
            applied = structural;
            if (!applied) for (const [i, v] of originalRows) if (!list[i].equals(v)) { applied = true; break; }
        }

        const newListVal = Value.list(list);
        let newSlot;
        if (recHolder !== null) {
            recHolder.putValue(newListVal, fieldIdx);
            newSlot = Value.record(recHolder);
        } else {
            newSlot = newListVal;
        }
        this.slots[slot] = newSlot;
        if (!needsFullReconcile) this.setBoundListValues(target, newListVal);

        if (!applied) return false;
        const mainState = this.offMainMain;
        if (mainState != null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);

        if (needsFullReconcile) {
            this.invalidateListState(slot, field !== null ? [field] : null);
            return true;
        }

        const existing = this.pendingListOps.get(tk);
        if (existing !== undefined) {
            this.pendingListOps.delete(tk);
            for (const r of resolved) existing.ops.push(r);
            for (const id of rekeyedLists) existing.rekeyedLists.add(id);
            if (structural) existing.structural = true;
            this.pendingListOps.set(tk, existing);
        } else {
            this.pendingListOps.set(tk, new PendingListOpBatch(oldCount, resolved, structural, rekeyedLists));
        }

        const wasClean = this.changedSlots.isEmpty;
        if (field !== null) {
            if (this.changedSlots.contains(slot)) {
                const pending = this.changedFields.get(slot);
                if (pending !== undefined) {
                    if (!pending.includes(field)) this.changedFields.set(slot, [...pending, field]);
                }
            } else {
                this.changedFields.set(slot, [field]);
            }
        } else {
            this.changedFields.delete(slot);
        }
        this.noteChangedSlot(slot);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
        return true;
    },

    applyListOpsWithExpressionKey(slot, field, extractor, ops) {
        let list;
        if (field !== null) {
            const cur = this.slots[slot].k === K.record ? this.slots[slot].v.get(field)?.asList ?? null : null;
            if (cur === null) return false;
            list = cur.slice();
        } else {
            const cur = this.slots[slot].asList;
            if (cur === null) return false;
            list = cur.slice();
        }
        const itemKey = (item, index) => enumCall(ListKeyExtractor, extractor, 'key', item, index, (x, locals) => this.eval(x, locals));
        let patchIndex = null;
        let scanned = 0;
        let considerIndex = isApp(this) && list.length > 0;
        let remaining = ops.length;
        const indexedKey = (item, index) => {
            const key = itemKey(item, index);
            switch (key.k) {
                case K.int: case K.string: return key;
                default: return Value.null;
            }
        };
        const canIndex = () => {
            if (extractor.$ !== 'expr' || this.exprs[extractor._0].fast.$ === 'none') return false;
            return ops.every(op => (op.$ === 'patch' || op.$ === 'update') && (op.key.k === K.string || op.key.k === K.int));
        };
        const scanFor = key => {
            for (let i = 0; i < list.length; i++) if (itemKey(list[i], i).equals(key)) return i;
            return null;
        };
        const findIndex = (key, hint) => {
            if (hint != null && hint >= 0 && hint < list.length && itemKey(list[hint], hint).equals(key)) return hint;
            if (considerIndex && scanned >= 2 * list.length && remaining > 0) {
                considerIndex = false;
                if (canIndex()) patchIndex = new ListPatchIndex(ops, list, indexedKey);
            }
            if (patchIndex !== null) return patchIndex.index(key, () => scanFor(key));
            const match = scanFor(key);
            scanned += match !== null ? match + 1 : list.length;
            return match;
        };
        let applied = false;
        for (const op of ops) {
            remaining -= 1;
            switch (op.$) {
                case 'insert': {
                    if (list.length >= VM.collectionLimit) continue;
                    list.splice(Math.max(0, Math.min(list.length, op.at)), 0, op.record);
                    applied = true;
                    break;
                }
                case 'remove': {
                    const idx = findIndex(op.key, op.at);
                    if (idx === null) continue;
                    list.splice(idx, 1);
                    applied = true;
                    break;
                }
                case 'move': {
                    const src = findIndex(op.key, op.from);
                    if (src === null || !(list.length > 1)) continue;
                    const dst = Math.max(0, Math.min(list.length - 1, op.to));
                    if (src === dst) continue;
                    list.splice(dst, 0, list.splice(src, 1)[0]);
                    applied = true;
                    break;
                }
                case 'update': {
                    const idx = findIndex(op.key, op.at);
                    if (idx === null || LazyEdit.same(list[idx], op.record)) continue;
                    patchIndex?.replace(op.key, indexedKey(op.record, idx), idx);
                    list[idx] = op.record;
                    applied = true;
                    break;
                }
                case 'patch': {
                    if (dictIsEmpty(op.fields)) continue;
                    const idx = findIndex(op.key, op.at);
                    if (idx === null || list[idx].k !== K.record) continue;
                    const rec = list[idx].v.clone();
                    let changed = false;
                    for (const [k, v] of entriesOf(op.fields)) {
                        const cur = rec.get(k);
                        if (cur !== null && LazyEdit.same(cur, v)) continue;
                        rec.set(k, v);
                        changed = true;
                    }
                    if (changed) {
                        patchIndex?.replace(op.key, indexedKey(Value.record(rec), idx), idx);
                        list[idx] = Value.record(rec);
                        applied = true;
                    }
                    break;
                }
                default:
                    break;
            }
        }
        if (!applied) return false;
        if (field !== null && this.slots[slot].k === K.record) {
            const rec = this.slots[slot].v.clone();
            rec.set(field, Value.list(list));
            return this.set$slot$_(slot, Value.record(rec));
        }
        return this.set$slot$_(slot, Value.list(list));
    },

    affected(ex, x, changed) {
        if (!ex.deps.intersects(changed)) return false;
        if (!this.fieldsKnown) return true;
        if (ex.wholeDeps.intersects(changed)) return !ex.refinable || this.refinedAffected(x, changed);
        return this.fieldsAffected(ex, changed);
    },

    refinedAffected(x, changed) {
        if (this.refinedDeps.length !== this.exprs.length) this.refinedDeps = repeating(null, this.exprs.length);
        if (!(x >= 0 && x < this.refinedDeps.length)) return true;
        let deps = this.refinedDeps[x];
        if (deps == null) {
            deps = this.argumentReads.slotDeps(x);
            this.refinedDeps[x] = deps;
        }
        if (deps.whole.intersects(changed)) return true;
        for (const f of deps.fields) {
            if (!changed.contains(f.slot)) continue;
            if (!(f.slot < this.flushFields.length)) return true;
            const keys = this.flushFields[f.slot];
            if (keys == null) return true;
            if (keys.includes(f.name)) return true;
        }
        return false;
    },

    localAffected(ex, x) {
        if (!ex.usesLocals) return false;
        if (this.localPatchLocal < 0) return true;
        if (this.localPatchRecords.length === 0) return this.localPatchMatches(ex);
        return this.recordPatchMatches(x);
    },

    localReads(x) {
        if (this.localReadSummaries.length !== this.exprs.length) this.localReadSummaries = repeating(null, this.exprs.length);
        if (!(x >= 0 && x < this.localReadSummaries.length)) return new LocalReadSummary(null);
        const known = this.localReadSummaries[x];
        if (known != null) return known;
        const summary = new LocalReadSummary(this.argumentReads.localReads(x));
        this.localReadSummaries[x] = summary;
        return summary;
    },

    recordPatchMatches(x) {
        const reads = this.localReads(x).reads;
        if (reads == null) return true;
        for (const entry of reads) {
            const [local, read] = tuple2(entry, 'local', 'reads');
            if (this.localPatchWhole.contains(local)) return true;
            if (local === this.localPatchLocal) {
                if (read.touches(this.localPatchFields)) return true;
                continue;
            }
            for (const change of this.localPatchRecords) {
                if (change.local === local && read.touches(change.keys)) return true;
            }
        }
        return false;
    },

    notePatchedLocal(local, old, new_) {
        if (!this.localPatchWhole.contains(local) && old.k === K.record && new_.k === K.record) {
            const keys = LoomRuntime.changedKeys(old.v, new_.v);
            const k = this.localPatchRecords.findIndex(c => c.local === local);
            if (k >= 0) {
                const change = this.localPatchRecords[k];
                for (const key of keys) if (!change.keys.includes(key)) change.keys.push(key);
            } else {
                this.localPatchRecords.push(new LocalRecordChange(local, keys, old));
            }
            return;
        }
        this.localPatchRecords = this.localPatchRecords.filter(c => c.local !== local);
        this.localPatchWhole.insert(local);
    },

    operandMatchesLocalPatch(op) {
        switch (op.$) {
            case 'local':
                return op._0 === this.localPatchLocal || this.localPatchWhole.contains(op._0);
            case 'localField':
                if (this.localPatchWhole.contains(op._0)) return true;
                return op._0 === this.localPatchLocal && this.localPatchFields.includes(op._1.name);
            default:
                return false;
        }
    },

    localPatchMatches(ex) {
        const fast = ex.fast;
        switch (fast.$) {
            case 'operand': return this.operandMatchesLocalPatch(fast._0);
            case 'binary': return this.operandMatchesLocalPatch(fast._0) || this.operandMatchesLocalPatch(fast._1);
            default: return this.codeMatchesLocalPatch(ex.code, 0);
        }
    },

    codeMatchesLocalPatch(code, depth) {
        const count = code.length;
        for (let n = 0; n < count; n++) {
            const ins = code[n];
            switch (ins.$) {
                case 'local': {
                    const idx = ins._0;
                    if (this.localPatchWhole.contains(idx)) return true;
                    if (idx === this.localPatchLocal) {
                        if (n + 1 < count && code[n + 1].$ === 'field') {
                            if (this.localPatchFields.includes(code[n + 1]._0.name)) return true;
                        } else {
                            return true;
                        }
                    }
                    break;
                }
                case 'each': {
                    const f = ins._1, base = ins._2;
                    if (depth < 8 && f < this.exprs.length && (this.localPatchLocal < base || !this.localPatchWhole.isEmpty)) {
                        if (this.codeMatchesLocalPatch(this.exprs[f].code, depth + 1)) return true;
                    }
                    break;
                }
                default:
                    break;
            }
        }
        return false;
    },

    fieldsAffected(ex, changed) {
        for (const f of ex.fieldDeps) {
            if (!changed.contains(f.slot)) continue;
            if (!(f.slot < this.flushFields.length)) return true;
            const keys = this.flushFields[f.slot];
            if (keys == null) return true;
            if (keys.includes(f.name)) return true;
        }
        return false;
    },

    hasHandler(name) {
        return this.handlerNames.has(name);
    },

    handle(name, args = [], directInput = false) {
        if (this.isPreparingLazyRowResource) return false;
        const h = this.document.handlers.find(x => x.name === name);
        if (h === undefined) return false;
        const handlerArgs = args.slice(0, h.parameters).concat(repeating(Value.null, Math.max(0, h.parameters - args.length)));
        this.perform(h.action, null, handlerArgs, directInput);
        return true;
    },

    perform(action, element, args = [], directInput = false) {
        if (this.isPreparingLazyRowResource || !(action >= 0 && action < this.document.actions.length)) return;
        this.traceInput?.('input', String(action), [Value.string(element?.style.id ?? ''), ...args]);
        const previous = this.isHandlingDirectInput;
        this.isHandlingDirectInput = directInput;
        if (directInput) {
            this.userActions += 1;
            this.userActionUptime = uptime();
        }
        try {
            this.performNow(action, element ?? null, args);
        } finally {
            this.isHandlingDirectInput = previous;
        }
    },

    debugHandler(action, args) {
        return false;
    },

    performNow(action, element, args) {
        const act = this.document.actions[action];
        let locals = element != null ? scopeArray(element.scope) : [];
        if (!this.dropsArguments(action, element)) locals = locals.concat(args);
        if (act.isAsync) {
            this.performAsync(action, element, locals);
            return;
        }
        this.runTurn(act.ops, locals);
    },

    dropsArguments(action, element) {
        if (element == null || element.storedStyle.onTap !== action) return false;
        return element.storedStyle.onChange !== action && !element.storedStyle.tapPoint;
    },

    runTurn(ops, locals) {
        this.meterEnter();
        try {
            const outer = this.running;
            if (!outer) {
                this.running = true;
                this.actionSteps = 0;
                if (belowApp(this)) this.beginRestrictedAction();
            }
            this.run(ops, locals.slice());
            if (!outer) this.running = false;
        } finally {
            this.meterLeave();
        }
    },

    beginRestrictedAction() {
        this.actionWorkStart = this.work;
        this.lastActionError = null;
    },

    actionCanProceed() {
        if (isApp(this)) return this.actionSteps <= LoomRuntime.actionStepLimit;
        if (this.exceeded != null) this.lastActionError = this.exceeded;
        if (this.actionSteps > LoomRuntime.actionStepLimit || this.work - this.actionWorkStart > LoomRuntimeLimits.actionWork) {
            this.lastActionError = 'action instruction limit';
        }
        return this.lastActionError == null;
    },

    eval(e, locals) {
        if (locals instanceof LocalScope) return locals.withValues(b => this.eval$_$_$ValueBuffer(e, b));
        return this.eval$_$_$ValueBuffer(e, locals);
    },

    eval$_$_(e, locals) {
        return this.eval(e, locals);
    },

    eval$_$_$LocalScope(e, scope) {
        return scope.withValues(b => this.eval$_$_$ValueBuffer(e, b));
    },

    eval$_$_$Array(e, locals) {
        return this.eval$_$_$ValueBuffer(e, locals);
    },

    eval$_$_$ValueBuffer(e, locals) {
        this.storedStats.evaluations += 1;
        if (belowApp(this)) {
            if (this.exceeded != null || (this.running && !this.actionCanProceed())) return Value.null;
            if (!this.running && this.work - this.frameWorkStart > LoomRuntimeLimits.frameWork) {
                this.exceeded = 'frame instruction limit';
                return Value.null;
            }
            if (this.work >= this.nextCheck) {
                this.nextCheck = this.work + 65536;
                if (this.meterExpired) {
                    this.exceeded = `evaluation ran longer than ${doubleText(LoomRuntimeLimits.evaluationSeconds)} s`;
                    return Value.null;
                }
            }
            const i = e;
            if (!(i >= 0 && i < this.exprs.length)) return Value.null;
            const before = this.work;
            const value = this.runKernel(i, locals, VM.stepLimit);
            if (value != null) {
                if (this.running) {
                    if (!this.actionCanProceed()) return Value.null;
                }
                return value;
            }
            this.noteInterpreted(i);
            const spent = { value: 0 };
            const stack = this.vmStack;
            this.vmStack = new VMValues();
            const program = this.fusedExprs.length === 0 ? this.exprs : this.fusedExprs;
            const result = VM.eval$_$slots$locals$env$program$work$stack(program[i], this.slots, locals, this.hostEnvironment ?? this.environment, program, spent, stack);
            this.vmStack = stack;
            this.work += spent.value;
            if (this.running) {
                if (this.work - before > VM.stepLimit) this.lastActionError = 'expression instruction limit';
                if (!this.actionCanProceed()) return Value.null;
            }
            return result;
        }
        const i = e;
        if (!(i >= 0 && i < this.exprs.length)) return Value.null;
        if (this.storedStats.evaluations > LoomRuntime.treeWarm) {
            if (this.treeState.length === 0) this.treeState = repeating(0, this.exprs.length);
            const state = this.treeState[i];
            if (state === LoomRuntime.treeReady) {
                const t = this.trees[i];
                if (t != null) return this.runTree(t, locals);
            }
            if (state < LoomRuntime.treeAfter) {
                this.setTreeState(i, state + 1);
            } else if (state === LoomRuntime.treeAfter) {
                const t = this.buildTree(i);
                if (t != null) return this.runTree(t, locals);
                this.fuse(i);
            }
        }
        const steps = { value: 1 };
        let fast = null;
        const path = this.exprs[i].fast;
        switch (path.$) {
            case 'operand':
                fast = enumCall(Operand, path._0, 'value$_$_$_', this.slots, locals, steps);
                break;
            case 'binary': {
                const x = enumCall(Operand, path._0, 'value$_$_$_', this.slots, locals, steps);
                const y = enumCall(Operand, path._1, 'value$_$_$_', this.slots, locals, steps);
                steps.value += VM.binaryCost(path._2, x, y);
                fast = VM.binary(path._2, x, y);
                break;
            }
            default:
                fast = null;
        }
        if (fast !== null) {
            this.work += steps.value;
            return fast;
        }
        const work = { value: this.work };
        const searched = this.search.eval(i, this.slots, locals, this.exprs, work);
        this.work = work.value;
        if (searched != null) return searched;
        const value = this.runKernel(i, locals, LoomRuntimeLimits.appExpressionSteps);
        if (value != null) return value;
        this.noteInterpreted(i);
        const spent = { value: 0 };
        const stack = this.vmStack;
        this.vmStack = new VMValues();
        const program = this.fusedExprs.length === 0 ? this.exprs : this.fusedExprs;
        const result = VM.eval$_$slots$locals$env$program$work$allowance$stack(program[i], this.slots, locals, this.hostEnvironment ?? this.environment, program, spent, LoomRuntimeLimits.appExpressionSteps, stack);
        this.vmStack = stack;
        this.work += spent.value;
        return result;
    },

    listCount(slot) {
        const v = this.slots[slot];
        return v.k === K.list ? v.v.length : null;
    },

    listItem(slot, index) {
        const v = this.slots[slot];
        if (v.k !== K.list) return null;
        const i = index.asInt;
        if (i === null || i < 0 || i >= v.v.length) return null;
        return [i, v.v[i]];
    },

    appendItem(slot, evaluate) {
        const count = this.listCount(slot);
        if (count === null) {
            const item = evaluate();
            const l = [item];
            if (this.admitsEdit(item, () => Value.list(l))) this.set$slot$_(slot, Value.list(l));
            return;
        }
        if (count >= VM.collectionLimit) return;
        const item = evaluate();
        this.editList(slot, item, null, item, l => { l.push(item); });
    },

    removeItem(slot, index) {
        const found = this.listItem(slot, index);
        if (found === null) return;
        const [i, old] = found;
        this.editList(slot, Value.null, old, null, l => { l.splice(i, 1); });
    },

    editItem(slot, index, written, edit) {
        const found = this.listItem(slot, index);
        if (found === null) return;
        const [i, old] = found;
        const item = { value: old };
        if (!edit(item) || item.value.equals(old)) return;
        const changed = item.value;
        this.editList(slot, written, old, changed, l => { l[i] = changed; });
    },

    checkedCopy(slot, mutate) {
        const v = this.slots[slot];
        if (v.k !== K.list) return [];
        const l = v.v.slice();
        mutate(l);
        return l;
    },

    editList(slot, written, removed, added, mutate) {
        if (this.isPreparingLazyRowResource || !(slot >= 0 && slot < this.slots.length) || this.listCount(slot) === null) return;
        let size = 0;
        if (belowApp(this)) {
            if (this.running && this.lastActionError != null) return;
            const before = removed !== null ? LoomRuntimeLimits.itemSize(removed) ?? 0 : 0;
            const after = added !== null ? LoomRuntimeLimits.itemSize(added) : 0;
            if (after === null) {
                if (this.running) this.lastActionError = 'state memory limit';
                return;
            }
            size = this.slotSizes[slot] - before + after;
            if (!(size <= this.remainingStateBytes + this.slotSizes[slot])) {
                if (this.running) this.lastActionError = 'state memory limit';
                return;
            }
        }
        if (added !== null && (belowApp(this) || written.isCollection)) {
            const nodes = LoomRuntimeLimits.itemNodes(added);
            if (removed !== null) {
                if (nodes > LoomRuntimeLimits.itemNodes(removed)) {
                    if (!LoomRuntimeLimits.admits(Value.list(this.checkedCopy(slot, mutate)))) return;
                }
            } else {
                if (!(nodes < LoomRuntimeLimits.valueNodes && LoomRuntimeLimits.consumed(this.slots[slot]) <= LoomRuntimeLimits.valueNodes - nodes)) return;
            }
        }
        const value = this.slots[slot];
        if (value.k !== K.list) return;
        const l = value.v.slice();
        mutate(l);
        if (belowApp(this)) {
            this.remainingStateBytes += this.slotSizes[slot] - size;
            this.slotSizes[slot] = size;
        }
        const mainState = this.offMainMain;
        if (mainState != null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);
        const wasClean = this.changedSlots.isEmpty;
        this.changedFields.delete(slot);
        this.invalidateListState(slot, null);
        this.slots[slot] = Value.list(l);
        this.noteChangedSlot(slot);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
    },

    admitsEdit(written, result) {
        if (!belowApp(this) && !written.isCollection) return true;
        return LoomRuntimeLimits.admits(result());
    },

    runScheduled(ops, locals) {
        const previous = this.isHandlingDirectInput;
        this.isHandlingDirectInput = false;
        try {
            this.runTurn(ops, locals);
            this.delegate?.loomRuntimeNeedsFlush(this);
        } finally {
            this.isHandlingDirectInput = previous;
        }
    },

    schedule(kind, key, delay, target, ops, locals) {
        let result = { $: 'rejected' };
        const seconds = this.eval(delay, locals).asDouble;
        const name = key != null ? this.eval(key, locals).asString : null;
        if (seconds !== null && (key == null || (name !== null ? utf8Count(name) : Int.max) <= 128)
            && !this.retiredForTimers && (isApp(this) || LoomRuntimeLimits.admits(Value.list(locals.slice())))) {
            const scheduler = this.actionTimers ?? new LoomActionTimers(this.actionTimerClock ?? null);
            const snapshot = locals.slice();
            result = scheduler.schedule(kind, name, seconds, this.trust, handle => {
                const capture = snapshot.slice();
                enumCall(LoomTimerTarget, target, 'storeLocally', handle, capture);
                this.traceInput?.('timer', caseName(kind), [Value.double(seconds), Value.string(name ?? '')]);
                this.runScheduled(ops, capture);
            });
            if (result.$ === 'scheduled' && this.actionTimers == null) {
                this.actionTimers = scheduler;
                this.delegate?.loomRuntimeWillScheduleActions?.(this);
            }
        }
        let handle;
        switch (result.$) {
            case 'scheduled':
                handle = resultPayload(result);
                break;
            case 'rejected':
                if (belowApp(this)) this.lastActionError = 'timer limit';
                handle = Value.null;
                break;
            case 'suppressed':
                if (target.$ === 'bind') locals.push(Value.null);
                return;
        }
        if (target.$ === 'state') this.set$slot$_(target._0, handle);
        enumCall(LoomTimerTarget, target, 'storeLocally', handle, locals);
        if (kind === LoomTimerKind.throttle && !handle.isNull) {
            this.run(ops, locals);
        }
    },

    apply(op, locals) {
        switch (op.$) {
            case 'set':
                this.assign(op.slot, op.expr, locals);
                break;
            case 'append':
                this.appendItem(op.slot, () => this.eval(op.expr, locals));
                break;
            case 'remove':
                this.removeItem(op.slot, this.eval(op.index, locals));
                break;
            case 'toggle':
                this.set$slot$_(op.slot, Value.bool(!this.slots[op.slot].isTruthy));
                break;
            case 'emit': {
                const name = op.name;
                const values = op.args.map(a => this.eval(a, locals));
                const h = this.handlerDepth < 8 ? this.document.handlers.find(x => x.name === name) : undefined;
                if (h !== undefined) {
                    this.handlerDepth += 1;
                    const handlerArgs = values.slice(0, h.parameters).concat(repeating(Value.null, Math.max(0, h.parameters - values.length)));
                    const handlerAction = this.document.actions[h.action];
                    if (!this.debugHandler(h.action, handlerArgs)) {
                        if (handlerAction.isAsync) {
                            this.performAsync(h.action, null, handlerArgs);
                        } else {
                            const handlerLocals = handlerArgs.slice();
                            this.run(handlerAction.ops, handlerLocals);
                        }
                    }
                    this.handlerDepth -= 1;
                } else {
                    this.actionEffects += 1;
                    this.delegate?.loomRuntime(this, name, values);
                }
                break;
            }
            case 'setField': {
                const s = op.slot, f = op.field;
                const newValue = this.eval(op.expr, locals);
                const index = this.eval(op.index, locals);
                const target = this.listCount(s) !== null ? Value.null : this.slots[s];
                switch (target.k) {
                    case K.null:
                        this.editItem(s, index, newValue, item => {
                            if (item.value.k !== K.record) return false;
                            const r = item.value.v.clone();
                            item.value = Value.null;
                            r.set(f, newValue);
                            item.value = Value.record(r);
                            return true;
                        });
                        break;
                    case K.record: {
                        const r = target.v.clone();
                        const indexExpr = op.index;
                        if (!(indexExpr >= 0 && indexExpr < this.exprs.length)) break;
                        const code = this.exprs[indexExpr].code;
                        if (index.k === K.null && code.length === 1 && code[0].$ === 'push' && code[0]._0.k === K.null) {
                            r.set(f, newValue);
                        } else {
                            const key = index.text;
                            const found = r.get(key);
                            if (found == null || found.k !== K.record) break;
                            const item = found.v.clone();
                            item.set(f, newValue);
                            r.set(key, Value.record(item));
                        }
                        if (!this.admitsEdit(newValue, () => Value.record(r))) break;
                        this.set$slot$_(s, Value.record(r));
                        break;
                    }
                    default:
                        break;
                }
                break;
            }
            case 'timer':
                this.schedule(op.kind, op.key ?? null, op.delay, op.target, op.ops, locals);
                break;
            case 'cancelTimer':
                this.actionTimers?.cancel(this.eval(op.expr, locals));
                break;
            case 'setIndex': {
                const s = op.slot;
                const newValue = this.eval(op.expr, locals);
                const index = this.eval(op.index, locals);
                const target = this.listCount(s) !== null ? Value.null : this.slots[s];
                switch (target.k) {
                    case K.null:
                        this.editItem(s, index, newValue, item => {
                            item.value = newValue;
                            return true;
                        });
                        break;
                    case K.record: {
                        const r = target.v.clone();
                        r.set(index.text, newValue);
                        if (!(r.count <= VM.collectionLimit && this.admitsEdit(newValue, () => Value.record(r)))) break;
                        this.set$slot$_(s, Value.record(r));
                        break;
                    }
                    default:
                        break;
                }
                break;
            }
            case 'setLocal':
                this.setLocal(locals, op.index, this.eval(op.expr, locals));
                break;
            case 'host': {
                const f = op.function;
                if (!(f < this.hostActions.length)) break;
                const body = this.hostActions[f];
                if (body == null) break;
                const values = op.args.map(a => this.eval(a, locals));
                if (!this.actionCanProceed()) break;
                this.actionEffects += 1;
                body(values, new LoomCall(0, this.delegate ?? null, Value.null, null, this.trust, null, this.callCancelAwaits, null, this.callSend));
                break;
            }
            case 'animate': case 'ifElse': case 'bind': case 'awaitHost': case 'awaitGroup': case 'jump':
                break;
        }
    },

    run(ops, locals) {
        if (!(locals.length <= LoomRuntimeLimits.actionLocals)) return;
        const scope = locals.length;
        try {
            for (const op of ops) {
                this.actionSteps += 1;
                if (!this.actionCanProceed()) return;
                switch (op.$) {
                    case 'animate': {
                        const requested = this.pendingAnimation, effects = this.actionEffects;
                        this.pendingAnimation = Math.max(requested, op.duration / 1000);
                        this.run(op.ops, locals);
                        if (this.actionEffects === effects) this.pendingAnimation = requested;
                        break;
                    }
                    case 'ifElse':
                        this.run(this.eval(op.cond, locals).isTruthy ? op.then : op.otherwise, locals);
                        break;
                    case 'bind':
                        if (!(locals.length < LoomRuntimeLimits.actionLocals)) return;
                        locals.push(this.eval(op.expr, locals));
                        break;
                    case 'jump':
                        this.runAsyncTrampoline(op.action, locals, null);
                        break;
                    default:
                        this.apply(op, locals);
                }
            }
        } finally {
            if (locals.length > scope) locals.length = scope;
        }
    },

    setLocal(locals, index, value) {
        const idx = index;
        if (!(idx >= 0 && idx < LoomRuntimeLimits.actionLocals)) return;
        if (idx < locals.length) {
            locals[idx] = value;
        } else {
            while (locals.length < idx) locals.push(Value.null);
            locals.push(value);
        }
    },

    performAsync(action, element, initialLocals) {
        if (!(action < this.document.actions.length)) return;
        if (!(initialLocals.length <= LoomRuntimeLimits.actionLocals && this.asyncState?.closed !== true && this.replacement == null)) return;
        const act = this.document.actions[action];
        let key;
        if (act.exclusive) {
            const k = new LoomExclusiveKey(action, element?.link ?? null);
            const state = this.ensureAsyncState();
            if (state.activeExclusive.has(k.key)) return;
            state.activeExclusive.set(k.key, k);
            key = k;
        } else {
            key = null;
        }
        const locals = initialLocals.slice();
        this.runAsyncTrampoline(action, locals, key);
    },

    runAsyncTrampoline(startAction, locals, exclusiveKey, debugEntry = false) {
        this.meterEnter();
        const outer = this.running;
        if (!outer) {
            this.running = true;
            this.actionSteps = 0;
            if (belowApp(this)) this.beginRestrictedAction();
        }
        try {
            let current = startAction;
            while (current >= 0 && current < this.document.actions.length) {
                if (this.asyncState?.closed === true || this.replacement != null) {
                    if (exclusiveKey != null && this.asyncState != null) exclusiveRemove(this.asyncState.activeExclusive, exclusiveKey);
                    return;
                }
                if (isApp(this) && this.compiledTiers) this.runLoopKernel(current, locals);
                const step = this.runAsyncOps(this.document.actions[current].ops, locals, exclusiveKey);
                switch (step.$) {
                    case 'jump':
                        this.actionSteps += 1;
                        if (!this.actionCanProceed()) {
                            if (exclusiveKey != null && this.asyncState != null) exclusiveRemove(this.asyncState.activeExclusive, exclusiveKey);
                            return;
                        }
                        current = step._0;
                        break;
                    case 'suspended':
                        return;
                    default:
                        if (exclusiveKey != null && this.asyncState != null) exclusiveRemove(this.asyncState.activeExclusive, exclusiveKey);
                        return;
                }
            }
            if (exclusiveKey != null && this.asyncState != null) exclusiveRemove(this.asyncState.activeExclusive, exclusiveKey);
        } finally {
            if (!outer) this.running = false;
            this.meterLeave();
        }
    },

    runAsyncOps(ops, locals, exclusiveKey) {
        for (const op of ops) {
            this.actionSteps += 1;
            if (!this.actionCanProceed()) return AsyncStepResult.aborted;
            switch (op.$) {
                case 'animate': {
                    const requested = this.pendingAnimation, effects = this.actionEffects;
                    this.pendingAnimation = Math.max(requested, op.duration / 1000);
                    const base = locals.length;
                    const r = this.runAsyncOps(op.ops, locals, exclusiveKey);
                    if (this.actionEffects === effects) this.pendingAnimation = requested;
                    if (r.$ !== 'finished') return r;
                    if (locals.length > base) locals.length = base;
                    break;
                }
                case 'ifElse': {
                    const base = locals.length;
                    const r = this.runAsyncOps(this.eval(op.cond, locals).isTruthy ? op.then : op.otherwise, locals, exclusiveKey);
                    if (r.$ !== 'finished') return r;
                    if (locals.length > base) locals.length = base;
                    break;
                }
                case 'bind':
                    if (!(locals.length < LoomRuntimeLimits.actionLocals)) return AsyncStepResult.aborted;
                    locals.push(this.eval(op.expr, locals));
                    break;
                case 'jump':
                    return AsyncStepResult.jump(op.action);
                case 'awaitHost':
                    return this.dispatchAwait([new LoomAwaitBranch(op.function, op.args)], null, op.timeout, op.resultLocal, op.resume,
                        op.catchLocal, op.onError, locals, exclusiveKey);
                case 'awaitGroup':
                    return this.dispatchAwait(op.branches, op.race, op.timeout, op.resultLocal, op.resume,
                        op.catchLocal, op.onError, locals, exclusiveKey);
                default:
                    this.apply(op, locals);
            }
        }
        return AsyncStepResult.finished;
    },

    dispatchAwait(branches, race, timeout, resultLocal, resume, catchLocal, onError, locals, exclusiveKey) {
        const failNow = message => {
            if (onError >= 0) {
                if (catchLocal >= 0) this.setLocal(locals, catchLocal, Value.string(message));
                return AsyncStepResult.jump(onError);
            }
            return AsyncStepResult.aborted;
        };
        const args = branches.map(b => b.args.map(a => this.eval(a, locals)));
        if (!this.actionCanProceed()) return AsyncStepResult.aborted;
        if (belowApp(this) && LoomRuntimeLimits.externalSize(Value.list(locals.slice()), 1 << 20) === null) return failNow('limit');
        const state = this.ensureAsyncState();
        const maxSeconds = LoomRuntimeLimits.maxAwaitTimeout(this.trust);
        let seconds;
        if (timeout >= 0) {
            const tv = this.eval(timeout, locals);
            if (tv.k === K.null) {
                seconds = Math.min(state.defaultAwaitTimeout, maxSeconds);
            } else {
                const d = tv.asDouble;
                if (d !== null && Number.isFinite(d) && d > 0) {
                    seconds = Math.min(d, maxSeconds);
                } else {
                    return failNow('timeout');
                }
            }
        } else {
            seconds = Math.min(state.defaultAwaitTimeout, maxSeconds);
        }
        if (!(Number.isFinite(seconds) && seconds > 0)) return failNow('timeout');
        const bodies = [];
        for (const branch of branches) {
            const index = branch.function;
            if (!(index >= 0 && index < state.hostAsyncAllowed.length && state.hostAsyncAllowed[index])) return failNow('denied');
            const body = index >= 0 && index < state.hostAsync.length ? state.hostAsync[index] : null;
            if (body == null) return failNow('unimplemented');
            bodies.push(body);
        }
        if (!(!state.closed && this.replacement == null && this.actionCanProceed())) return AsyncStepResult.aborted;
        if (!(branches.length > 0 && state.pendingCost + branches.length <= LoomRuntimeLimits.maxPendingAwaits(this.trust))) return failNow('limit');
        if (!state.takeRateToken(this.trust, branches.length)) return failNow('rate');

        const callId = state.nextCallId;
        state.nextCallId += 1;
        const token = new LoomCallToken(result => {
            this.enqueueAsyncCompletion(callId, result, false);
        });
        const cont = new LoomPendingAwait(callId, token, locals.slice(), resultLocal, resume, catchLocal, onError, exclusiveKey ?? null, branches.length);
        const waivable = !belowApp(this);
        const expire = () => {
            if ((waivable && token.waivesTimeout) || !token.claimTimeout()) return;
            this.enqueueAsyncCompletion(callId, LoomCallResult.failure(new LoomCallError(Value.string('timeout'))), true);
        };
        state.pending.set(callId, cont);
        const cancel = this.developerAwaitClock?.(Math.min(seconds, 3600), expire) ?? null;
        if (cancel != null) {
            cont.cancelTimer = cancel;
        } else {
            const delay = Math.trunc(Math.min(seconds, 3600) * 1e9) / 1e9;
            const timer = new DispatchWorkItem(expire);
            cont.cancelTimer = () => { timer.cancel(); };
            DispatchQueue.main.asyncAfter(DispatchTime.now() + delay, timer);
        }

        const group = race != null ? new LoomAsyncGroup(token, race, branches.length) : null;
        for (let index = 0; index < bodies.length; index++) {
            if (index > 0 && token.isCancelled) break;
            const branchToken = group?.tokens[index] ?? token;
            const call = new LoomCall(callId, this.delegate ?? null, Value.null, null, this.trust, branchToken, null, null, (name, values) => {
                DispatchQueue.main.async(() => {
                    if (branchToken.isCancelled) return;
                    this.handle(name, values);
                });
            });
            bodies[index](args[index], call);
        }
        return AsyncStepResult.suspended;
    },

    enqueueAsyncCompletion(id, result, immediateOnMain) {
        const state = this.asyncState;
        if (state == null) return;
        const shouldSchedule = state.enqueue(id, result);
        if (immediateOnMain) {
            this.drainAsyncCompletions();
        } else if (shouldSchedule) {
            DispatchQueue.main.async(() => this.drainAsyncCompletions());
        }
    },

    drainAsyncCompletions() {
        const previous = this.isHandlingDirectInput;
        this.isHandlingDirectInput = false;
        try {
            const state = this.asyncState;
            if (state == null || state.closed || this.replacement != null) return;
            let processed = 0;
            while (processed < 4096) {
                const batch = state.takeCompleted();
                if (batch.length === 0) break;
                for (const entry of batch) {
                    const [callId, result] = tuple2(entry, 'id', 'result');
                    if (state.closed || this.replacement != null) return;
                    const cont = state.pending.get(callId);
                    if (cont === undefined) continue;
                    state.pending.delete(callId);
                    cont.stopTimer();
                    processed += 1;
                    let checked = result;
                    if (result.$ === 'success' && belowApp(this) && LoomRuntimeLimits.externalSize(resultPayload(result), 1 << 20) === null) {
                        checked = LoomCallResult.failure(new LoomCallError(Value.string('limit')));
                    } else if (result.$ === 'failure' && belowApp(this) && LoomRuntimeLimits.externalSize(resultPayload(result).value, 1 << 20) === null) {
                        checked = LoomCallResult.failure(new LoomCallError(Value.string('limit')));
                    }
                    if (checked.$ === 'success') {
                        if (cont.resultLocal >= 0) this.setLocal(cont.locals, cont.resultLocal, resultPayload(checked));
                        this.runAsyncTrampoline(cont.resume, cont.locals, cont.exclusiveKey, true);
                    } else {
                        const err = resultPayload(checked);
                        if (cont.onError >= 0) {
                            if (cont.catchLocal >= 0) this.setLocal(cont.locals, cont.catchLocal, err.value);
                            this.runAsyncTrampoline(cont.onError, cont.locals, cont.exclusiveKey, true);
                        } else if (cont.exclusiveKey != null) {
                            exclusiveRemove(state.activeExclusive, cont.exclusiveKey);
                        }
                    }
                }
            }
            if (processed > 0) {
                this.delegate?.loomRuntimeNeedsFlush(this);
            }
            const more = state.completed.length > 0 && !state.closed;
            if (more && !state.drainScheduled) {
                state.drainScheduled = true;
                DispatchQueue.main.async(() => this.drainAsyncCompletions());
            }
        } finally {
            this.isHandlingDirectInput = previous;
        }
    },

    writeBinding(element, value, newValue = null) {
        const slot = element.storedStyle.binding;
        if (slot == null) return;
        this.set$slot$_(slot, value);
        const a = element.storedStyle.onChange;
        if (a != null) this.perform(a, element, [newValue ?? value]);
    },

    writeChartRange(element, range) {
        const value = Value.list([Value.double(range.lowerBound), Value.double(range.upperBound)]);
        const slot = element.storedStyle.chartRangeBinding;
        if (slot != null) {
            this.set$slot$_(slot, value);
        }
        const a = element.storedStyle.onChange;
        if (a != null) this.perform(a, element, [value]);
    },

    writeChartVisible(element, ids) {
        const value = Value.list(ids.map(id => Value.string(id)));
        const slot = element.storedStyle.chartVisibleBinding;
        if (slot != null) {
            this.set$slot$_(slot, value);
        }
        const a = element.storedStyle.onChange;
        if (a != null) this.perform(a, element, [value]);
    },

    performChartZoom(element, x, index) {
        const a = element.storedStyle.onZoom;
        if (a == null) return;
        this.perform(a, element, [Value.double(x), Value.int(index)]);
    },

    performChartZoomOut(element) {
        const a = element.storedStyle.onZoomOut;
        if (a == null) return;
        this.perform(a, element, []);
    },

    noteValueChange(e, dynamicIndex, old, new_) {
        const plan = this.propPlan(e.node).dynamic;
        let rank = 0;
        for (let k = 0; k < Math.min(dynamicIndex, plan.length); k++) if (plan[k].key === PropKey.changeOf) rank += 1;
        for (const p of this.nodes[e.node].props) {
            if (p.key !== PropKey.onChangeOf) continue;
            if (p.value.$ !== 'action') continue;
            if (rank === 0) {
                this.valueChanges.push(new ValueChange(e, p.value._0, old, new_));
                return;
            }
            rank -= 1;
        }
    },

    runValueChanges() {
        let pass = 0;
        while (this.valueChanges.length > 0 && pass < 8) {
            pass += 1;
            const batch = this.valueChanges;
            this.valueChanges = [];
            for (const change of batch) {
                if (!this.isInTree(change.element)) continue;
                this.perform(change.action, change.element, [change.new, change.old]);
            }
            this.applyChangedSlots();
        }
        this.valueChanges = [];
    },

    isInTree(e) {
        let top = e;
        while (top.parent != null) top = top.parent;
        return top === this.root;
    },

    applyChangedSlots() {
        if (this.sourcesStarted && !this.changedSlots.isEmpty && this.sourceDeps.intersects(this.changedSlots)) {
            let pass = 0;
            while (pass < 8 && this.refreshSources(this.changedSlots.clone())) pass += 1;
        }
        if (!this.changedSlots.isEmpty) {
            const changed = this.changedSlots;
            this.changedSlots = new SlotSet();
            if (this.changedFields.size > 0) {
                if (this.flushFields.length !== this.slots.length) this.flushFields = repeating(null, this.slots.length);
                for (const [slot, keys] of this.changedFields) if (slot < this.flushFields.length) this.flushFields[slot] = keys;
                this.fieldsKnown = true;
                this.changedFields.clear();
            }
            if (this.pendingListOps.size > 0) {
                const flushing = this.pendingListOps;
                this.pendingListOps = this.flushListOps;
                this.flushListOps = flushing;
                this.hasFlushListOps = true;
                for (const [tk, batch] of this.flushListOps) {
                    if (!batch.hasReconciledLists) continue;
                    const target = listTargetFromKey(tk);
                    let source = this.slots[target.slot];
                    if (target.field != null && source.k === K.record) source = source.v.get(target.field) ?? Value.null;
                    if (source.k === K.list) batch.activeItems = source.v;
                }
            }
            const saved = this.beginMarks();
            const outerChanges = this.activeSlotChanges;
            this.activeSlotChanges = outerChanges.clone();
            this.activeSlotChanges.formUnion(changed);
            this.update(this.root, changed, false);
            this.runSelectors(changed);
            this.activeSlotChanges = outerChanges;
            this.discardParkedLazyRows$reading(changed);
            if (this.hasFlushListOps) {
                this.hasFlushListOps = false;
                this.flushListOps.clear();
            }
            if (this.fieldsKnown) {
                this.fieldsKnown = false;
                for (let i = 0; i < this.flushFields.length; i++) if (this.flushFields[i] != null) this.flushFields[i] = null;
            }
            this.markEpoch = saved;
            if (this.boundaries.length > 0) this.handOffBoundaries();
        }
    },

    flush() {
        if (this.isPreparingLazyRowResource) return new UpdateResult();
        this.storedStats.flushes += 1;
        if (belowApp(this)) this.frameWorkStart = this.work;
        this.meterEnter();
        try {
            this.applyChangedSlots();
            if (this.valueChanges.length > 0) this.runValueChanges();
            const result = this.pending;
            this.pending = new UpdateResult();
            result.animation = this.pendingAnimation;
            if (this.pendingAnimationCurve != null && result.animation > 0) {
                const curve = this.pendingAnimationCurve.clone();
                curve.duration = result.animation;
                result.animationCurve = curve;
            }
            this.pendingAnimation = 0;
            this.pendingAnimationCurve = null;
            return result;
        } finally {
            this.meterLeave();
        }
    },

    beginMarks() {
        const saved = this.markEpoch;
        if (this.markCounter >= 0x7fffffff) {
            this.markCounter = 0;
            const reset = e => {
                e.markStamp = 0;
                for (const c of e.children) reset(c);
            };
            if (this.root != null) reset(this.root);
            this.boundaryEpoch = 0;
        }
        this.markCounter += 1;
        this.markEpoch = this.markCounter;
        return saved;
    },

    mark(e, d, parentChange = ParentLayoutChange.none, sameRowOrder = false, paint = Element.otherPaint) {
        if ((d & Dirty.paint) !== 0) e.storedPaintKinds = ((e.dirty & Dirty.paint) !== 0 ? e.storedPaintKinds : 0) | paint;
        if ((e.dirty & ~Dirty.moved) === 0) this.notePendingChanged(e);
        e.dirty = e.dirty | d;
        e.styleStamp = (e.styleStamp + 1) % 0x100000000;
        if (e.styleStamp === 0xffffffff) e.styleStamp = 0;
        const layout = (d & Dirty.layout) !== 0 || (d & Dirty.children) !== 0;
        if (layout) {
            this.pending.needsLayout = true;
            if ((d & Dirty.children) !== 0 && !sameRowOrder) {
                this.pending.changesChildren = true;
                if (e.isLazy) e.lazyState.invalidateCreatedRange();
            }
            if ((d & Dirty.children) !== 0 || parentChange === ParentLayoutChange.visibility) {
                if ((d & Dirty.children) !== 0 || e.layoutParentKind === NodeKind.fits) this.hierarchyGeneration += 1;
                if ((d & Dirty.children) !== 0 && this.scrollTargetBranches.has(e.node)) this.scrollTargetGeneration += 1;
                e.cachedLayoutChildren = null;
                let q = e.parent;
                while (q != null) {
                    q.cachedLayoutChildren = null;
                    if (!q.kind.isTransparent) break;
                    q = q.parent;
                }
            }
        }
        const epoch = this.markEpoch;
        if (epoch === 0) {
            if (layout) e.needsLayout = true;
            let t = e;
            while (t != null) {
                t.touched = true;
                t.cullPlain = 0;
                if (layout) {
                    t.measuredFor = null;
                    t.subtreeNeedsLayout = true;
                }
                t = t.parent;
            }
            return;
        }
        const full = epoch * 2 + 1;
        if (layout) {
            if (this.boundaries.length < LayoutBoundary.limit) {
                this.markLayout(e, full, parentChange !== ParentLayoutChange.none);
                e.needsLayout = true;
                return;
            }
            e.needsLayout = true;
        }
        const want = layout ? full : epoch * 2;
        let t = e;
        while (t != null) {
            const stamp = t.markStamp;
            if (stamp === full || stamp === want) break;
            t.touched = true;
            t.cullPlain = 0;
            if (layout) {
                t.measuredFor = null;
                t.subtreeNeedsLayout = true;
            }
            t.markStamp = want;
            t = t.parent;
        }
    },

    markLayout(e, full, skipChild) {
        let x = e;
        let skip = skipChild;
        while (true) {
            if (x.markStamp === full && !skip) return;
            x.touched = true;
            x.cullPlain = 0;
            const saved = !skip && LoomRuntime.mayBeLayoutBoundary(x) ? savedMeasures(x) : null;
            x.measuredFor = null;
            x.subtreeNeedsLayout = true;
            x.markStamp = full;
            if (x.layoutHeld && !skip && !e.isScrolled(x)) return;
            skip = false;
            const up = x.parent;
            if (up == null) return;
            if (saved !== null && this.acceptBoundary(x, up, full)) {
                this.boundaries.push(new LayoutBoundary(x, saved));
                return;
            }
            x = up;
        }
    },

    acceptBoundary(c, above, full) {
        const cached = this.boundaryEpoch === full;
        let y = above;
        let via = null;
        while (y.kind.isTransparent) {
            if (y.markStamp === full) return false;
            if (cached && y === this.boundaryVia) return this.boundaryAllowed(c);
            const up = y.parent;
            if (up == null) return false;
            y.touched = true;
            via = y;
            y = up;
        }
        if (cached && y === this.boundaryParent) return this.boundaryAllowed(c);
        if (!(!y.needsLayout && y.measuredFor != null && y.markStamp !== full)) return false;
        const first = y.layoutChildren[0] ?? null;
        if (LoomRuntime.readsBaselines(y) || (first === c && LoomRuntime.baselineReachable(y))) return false;
        this.boundaryEpoch = full;
        this.boundaryParent = y;
        this.boundaryVia = via;
        this.boundaryFirst = first === c ? null : first;
        const touchedOnly = full - 1;
        let u = y;
        while (u != null) {
            const st = u.markStamp;
            if (st === full || st === touchedOnly) break;
            u.touched = true;
            u.markStamp = touchedOnly;
            u = u.parent;
        }
        return true;
    },

    boundaryAllowed(c) {
        if (c === this.boundaryFirst) {
            const p = this.boundaryParent;
            if (p != null && LoomRuntime.baselineReachable(p)) return false;
            this.boundaryFirst = null;
        }
        return true;
    },

    handOffBoundaries() {
        this.boundaryEpoch = 0;
        this.boundaryParent = null;
        this.boundaryVia = null;
        this.boundaryFirst = null;
        const r = this.root;
        if (r == null) {
            this.boundaries = [];
            return;
        }
        if (r.boundaryCount + this.boundaries.length > LayoutBoundary.limit) {
            const all = [];
            r.takeBoundaries(all);
            for (const b of this.boundaries) all.push(b);
            this.boundaries = [];
            for (const b of all) {
                let p = b.element.parent;
                while (p != null) {
                    p.measuredFor = null;
                    p.subtreeNeedsLayout = true;
                    p = p.parent;
                }
            }
            return;
        }
        r.adoptBoundaries(this.boundaries);
        this.boundaries = [];
    },

    clearDirty(e) { e.dirty = 0; },

    registerScrollTarget(element) {
        let parent = element.parent;
        while (parent != null) {
            if (parent.kind === NodeKind.conditional || parent.kind === NodeKind.forEach) {
                this.scrollTargetBranches.add(parent.node);
            }
            parent = parent.parent;
        }
    },

    instantiate(index, scope, parent) {
        const node = this.nodes[index];
        const e = new Element(index, node.kind, node.kind === NodeKind.bind ? LocalScope.make$capacity(node.locals + node.props.length) : scope);
        e.parent = parent;
        if (e.kind === NodeKind.scroll) this.registerScrollTarget(e);
        e.dirty = Dirty.created | Dirty.paint | Dirty.layout;
        this.storedStats.elements += 1;
        this.liveElements += 1;
        if (this.liveElements > this.maximumElements && belowApp(this) && this.exceeded == null) this.exceeded = `more than ${this.maximumElements} elements`;
        if (!this.isBuildingInitialTree) this.notePendingChanged(e);
        if (node.kind === NodeKind.bind) {
            this.evaluateBind(e, node, scope, null, false);
        } else {
            this.evaluateProps(e, node, null);
        }
        if (node.kind === NodeKind.forEach) {
            const binding = this.forEachBinding(index);
            if (binding !== null) {
                const tk = listTargetKey(binding.target);
                let bound = this.boundLists.get(tk);
                if (bound === undefined) {
                    bound = new Map();
                    this.boundLists.set(tk, bound);
                }
                bound.set(e, e);
            }
        }
        if (childArray(node.children).length > 0 || node.kind === NodeKind.conditional || node.kind === NodeKind.forEach) {
            if (this.exceeded == null || isApp(this)) this.buildChildren(e, node);
        }
        this.recomputeSubtree(e);
        return e;
    },

    canAddElement() {
        if (!(belowApp(this) && this.liveElements >= this.maximumElements)) return true;
        if (this.exceeded == null) this.exceeded = `more than ${this.maximumElements} elements`;
        return false;
    },

    buildElements(elements, build) {
        if (isApp(this)) return Array.from(elements, x => build(x));
        const result = [];
        for (const element of elements) {
            if (!this.canAddElement()) break;
            result.push(build(element));
        }
        return result;
    },

    buildChildren(e, node) {
        switch (node.kind) {
            case NodeKind.conditional: {
                const cond = this.structuralValue(e, node, PropKey.condition).isTruthy;
                const kids = childArray(node.children);
                const branch = cond ? (kids.length > 0 ? kids[0] : null) : (kids.length > 1 ? kids[1] : null);
                e.key = Value.bool(cond);
                const children = branch !== null ? (this.nodes[branch].kind === NodeKind.group ? childArray(this.nodes[branch].children) : [branch]) : [];
                e.children = this.buildElements(children, c => this.instantiate(c, e.scope, e));
                break;
            }
            case NodeKind.forEach: {
                const items = this.rawItems(e, node);
                this.recordListReconciliation(e, items);
                const parentKind = e.layoutParent?.kind;
                if (this.lazyAllowed && (parentKind === NodeKind.list || parentKind === NodeKind.hlist)) {
                    e.lazyRows = repeating(null, items.length);
                    e.rowHeights = this.hintedHeights(e, items);
                    e.children = [];
                    this.registerLazyList(e);
                    const sticky = this.stickyTemplate(e.node, node).deps;
                    const merged = e.deps.clone();
                    merged.formUnion(sticky);
                    e.deps = merged;
                    this.refreshSticky(e, node, items);
                } else {
                    const rows = this.eager(items, node).map((item, i) => [i, item]);
                    e.children = this.buildElements(rows, ([i, item]) => this.makeRow(e, node, item, i));
                }
                break;
            }
            default:
                e.children = this.buildElements(childArray(node.children), c => this.instantiate(c, e.scope, e));
        }
    },

    hasHeightHint(e) {
        return this.rowHeightHint != null || this.nodes[e.node].prop(PropKey.rowHeight) != null;
    },

    storedRowHeight(value) {
        const height = value.asFiniteDouble;
        if (height === null || !(height >= 0 && height <= Int32.max)) return 0;
        return LayoutEngine.stored(height);
    },

    directRowField(node, prop) {
        if (!isApp(this) || this.profiler != null || prop == null || prop.$ !== 'expr') return null;
        const x = prop._0;
        if (!(x >= 0 && x < this.exprs.length)) return null;
        const fast = this.exprs[x].fast;
        if (fast.$ !== 'operand' || fast._0.$ !== 'localField') return null;
        if (fast._0._0 !== node.locals) return null;
        return fast._0._1;
    },

    rowFieldValue(item, field) {
        const value = field.readValue(item);
        if (value !== null) return value;
        const steps = { value: 0 };
        return VM.chargedField(item, field, steps);
    },

    hintedHeights(e, items) {
        const node = this.nodes[e.node];
        const p = node.prop(PropKey.rowHeight);
        switch (p?.$) {
            case 'constant':
                return repeating(this.storedRowHeight(p._0), items.length);
            case 'expr': {
                const x = p._0;
                const field = this.directRowField(node, p);
                if (field !== null) {
                    return items.map(item => this.storedRowHeight(this.rowFieldValue(item, field)));
                }
                const locals = this.rowLocals(e, node, Value.null, 0);
                return items.map(item => {
                    locals[node.locals] = item;
                    return this.storedRowHeight(this.eval(x, locals));
                });
            }
            default: {
                const hint = this.rowHeightHint;
                if (hint == null) return repeating(0, items.length);
                return items.map(item => {
                    const h = hint(e, item);
                    return h != null ? LayoutEngine.stored(h) : 0;
                });
            }
        }
    },

    hintedHeight(e, item) {
        const node = this.nodes[e.node];
        const p = node.prop(PropKey.rowHeight);
        switch (p?.$) {
            case 'constant': return this.storedRowHeight(p._0);
            case 'expr': return this.storedRowHeight(this.eval(p._0, this.rowLocals(e, node, item, 0)));
            default: {
                const h = this.rowHeightHint?.(e, item);
                return h != null ? LayoutEngine.stored(h) : 0;
            }
        }
    },

    rowHeightInputsChanged(e, node, changed, localsChanged) {
        const p = node.prop(PropKey.rowHeight);
        if (!e.isLazy || p?.$ !== 'expr') return false;
        const x = p._0;
        return this.refreshing || (localsChanged && node.locals > 0) || this.affected(this.exprs[x], x, changed);
    },

    refreshRowHeights(e, node, changed, localsChanged, items = null) {
        if (!this.rowHeightInputsChanged(e, node, changed, localsChanged)) return;
        e.rowHeights = this.hintedHeights(e, items ?? this.forEachItems(e, node));
        e.offsetsValid = false;
        this.mark(e, Dirty.layout);
    },

    rowTextSources(fe, range) {
        const lazyRows = fe.lazyRows;
        if (lazyRows == null) return null;
        const node = this.nodes[fe.node];
        const source = this.structuralValue(fe, node, PropKey.items);
        const count = this.itemCount$of(source);
        const order = this.displayOrder(fe, count);
        const rows = [];
        const clamped = range.clamped(new Range(0, Math.min(count, lazyRows.length)));
        for (let i = clamped.lowerBound; i < clamped.upperBound; i++) {
            if (lazyRows[i] != null) continue;
            const value = this.item(source, order !== null ? order[i] : i);
            if (value === null) continue;
            rows.push(this.rowLocals(fe, node, value, i));
        }
        return { slots: this.slots.slice(), rows };
    },

    rowKeys(fe) {
        if (!fe.isLazy) return [];
        const node = this.nodes[fe.node];
        return this.forEachItems(fe, node).map((item, index) => this.rowKey$_$locals$item(node, this.rowLocals(fe, node, item, index), item));
    },

    rowKey$of(row) {
        const fe = row.parent;
        if (fe == null || !fe.isLazy || scopeCount(row.scope) < 2) return null;
        return this.rowKey$_$scope$item(this.nodes[fe.node], row.scope, scopeGet(row.scope, scopeCount(row.scope) - 2));
    },

    lazyIndex(key, fe, hint = null) {
        if (!fe.isLazy) return null;
        const rows = fe.lazyRows;
        if (rows == null) return null;
        if (hint != null && hint >= 0 && hint < rows.length && rows[hint] != null) {
            const k = this.rowKey$of(rows[hint]);
            if (k !== null && k.equals(key)) return hint;
        }
        for (const r of fe.children) {
            const k = this.rowKey$of(r);
            if (k === null || !k.equals(key)) continue;
            const n = scopeCount(r.locals);
            return n > 0 ? scopeGet(r.locals, n - 1).asInt : null;
        }
        const node = this.nodes[fe.node];
        const items = this.forEachItems(fe, node);
        for (let i = 0; i < items.length; i++) {
            if (!(rows.length > i && rows[i] == null)) continue;
            const item = items[i];
            if (this.rowKey$_$locals$item(node, this.rowLocals(fe, node, item, i), item).equals(key)) return i;
        }
        return null;
    },

    textExpr(e) { return this.contentExpr(PropKey.text, e); },

    spansExpr(e) { return this.contentExpr(PropKey.spans, e); },

    contentExpr(key, e) {
        if (e.kind !== NodeKind.text) return null;
        const p = this.nodes[e.node].prop(key);
        if (p == null || p.$ !== 'expr') return null;
        return this.exprs[p._0];
    },

    eager(items, node, rows = 0) {
        if (!belowApp(this)) return items;
        const room = rows + idiv(Math.max(0, this.maximumElements - this.liveElements), 1 + childArray(node.children).length);
        if (!(items.length > room)) return items;
        if (this.exceeded == null) this.exceeded = `more than ${this.maximumElements} elements`;
        return items.slice(0, room);
    },

    forEachItem(e, node, i) {
        const v = this.structuralValue(e, node, PropKey.items);
        let at = i;
        if (this.pendingListOps.size > 0) {
            const binding = this.forEachBinding(e.node);
            const batch = binding !== null ? this.pendingListOps.get(listTargetKey(binding.target)) : undefined;
            if (batch !== undefined) {
                const applied = batch.reconciliation(e)?.applied ?? 0;
                const mapped = LoomRuntime.indexAfter(i, applied === 0 ? batch.ops : batch.ops.slice(applied));
                if (mapped === null) return null;
                at = mapped;
            }
        }
        const order = e.displayOrder;
        if (order != null) {
            if (order.length !== this.itemCount$of(v)) {
                e.displayOrder = null;
                return this.item(v, i);
            }
            if (!(i >= 0 && i < order.length)) return null;
            at = order[i];
        }
        return this.item(v, at);
    },

    item(v, i) {
        if (i < 0) return null;
        if (v.k === K.list) return i < v.v.length ? v.v[i] : null;
        if (v.k === K.record) return i < v.v.count ? VM.entryShape.make(Value.string(v.v.shape.keys[i]), v.v.values[i]) : null;
        const n = v.asInt;
        if (n !== null && n > 0) return i < Math.min(n, VM.collectionLimit) ? Value.int(i) : null;
        return null;
    },

    itemCount$of(v) {
        if (v.k === K.list) return v.v.length;
        if (v.k === K.record) return v.v.count;
        const n = v.asInt;
        if (n !== null && n > 0) return Math.min(n, VM.collectionLimit);
        return 0;
    },

    rawItems(e, node) {
        const v = VM.entries(this.structuralValue(e, node, PropKey.items));
        if (v.k === K.list) return v.v;
        const n = v.asInt;
        if (n !== null && n > 0) return indexRange(0, Math.min(n, VM.collectionLimit)).map(i => Value.int(i));
        return [];
    },

    displayOrder(e, count) {
        const order = e.displayOrder;
        if (order == null) return null;
        if (order.length !== count) {
            e.displayOrder = null;
            return null;
        }
        return order;
    },

    itemsInDisplayOrder(e, items) {
        const order = this.displayOrder(e, items.length);
        return order !== null ? order.map(i => items[i]) : items;
    },

    forEachItems(e, node) {
        return this.itemsInDisplayOrder(e, this.rawItems(e, node));
    },

    recordListReconciliation(e, items) {
        if (!(this.hasFlushListOps || this.pendingListOps.size !== 0)) return;
        const target = this.forEachBinding(e.node)?.target;
        if (target == null) return;
        const tk = listTargetKey(target);
        this.pendingListOps.get(tk)?.recordReconciliation(e);
        this.flushListOps.get(tk)?.recordReconciliation(e, items);
    },

    itemCount$_(e) {
        if (e.kind !== NodeKind.forEach) return 0;
        return this.itemCount$of(this.structuralValue(e, this.nodes[e.node], PropKey.items));
    },

    moveRow(e, from, to) {
        if (this.isPreparingLazyRowResource || e.kind !== NodeKind.forEach || from === to) return false;
        const node = this.nodes[e.node];
        const count = this.itemCount$of(this.structuralValue(e, node, PropKey.items));
        if (!(from >= 0 && to >= 0 && from < count && to < count)) return false;
        const order = e.displayOrder != null ? e.displayOrder.slice() : indexRange(0, count);
        order.splice(to, 0, order.splice(from, 1)[0]);
        e.displayOrder = order.length === count && order.every((x, i) => x === i) ? null : order;
        if (e.isLazy || e.children.length !== count) {
            const items = this.rawItems(e, node);
            this.recordListReconciliation(e, items);
            this.reconcile(e, node, new SlotSet(), false, this.itemsInDisplayOrder(e, items));
            this.recomputeUp(e);
            return true;
        }
        const rows = e.children.slice();
        rows.splice(to, 0, rows.splice(from, 1)[0]);
        e.children = rows;
        for (let k = Math.min(from, to); k <= Math.max(from, to); k++) {
            const row = rows[k];
            const last = scopeCount(row.scope) - 1;
            if (last < 0 || scopeGet(row.scope, last).equals(Value.int(k))) continue;
            row.scope.set(last, Value.int(k));
            for (const c of row.children) {
                this.update(c, new SlotSet(), true);
            }
            this.recomputeSubtree(row);
        }
        this.mark(e, Dirty.children);
        this.recomputeUp(e);
        return true;
    },

    performMove(e, from, to) {
        if (this.isPreparingLazyRowResource || e.kind !== NodeKind.forEach) return;
        const a = e.storedStyle.onMove;
        if (a == null || !(a < this.document.actions.length)) return;
        const base = this.nodes[e.node].locals;
        const locals = scopeArray(e.locals).slice(0, base);
        while (locals.length < base) locals.push(Value.null);
        locals.push(Value.int(from), Value.int(to));
        if (this.document.actions[a].isAsync) {
            this.performAsync(a, e, locals);
        } else {
            this.runTurn(this.document.actions[a].ops, locals);
        }
    },

    rowLocals(e, node, item, index) {
        const base = node.locals;
        const l = scopeArray(e.locals).slice(0, base);
        while (l.length < base) l.push(Value.null);
        l.push(item);
        l.push(Value.int(index));
        return l;
    },

    rowKey$_$locals$item(node, locals, item) {
        const p = node.prop(PropKey.key);
        if (p == null) return item;
        switch (p.$) {
            case 'expr': return this.plainRowKey(node, p._0, item) ?? this.eval(p._0, typeof locals === 'function' ? locals() : locals);
            case 'constant': return p._0;
            default: return item;
        }
    },

    rowKey$_$scope$item(node, scope, item) {
        const p = node.prop(PropKey.key);
        if (p == null) return item;
        switch (p.$) {
            case 'expr': return this.plainRowKey(node, p._0, item) ?? this.eval(p._0, scope);
            case 'constant': return p._0;
            default: return item;
        }
    },

    plainRowKey(node, x, item) {
        if (belowApp(this) || this.profiler != null || x < 0 || x >= this.exprs.length) return null;
        const fast = this.exprs[x].fast;
        if (fast.$ === 'operand') {
            const o = fast._0;
            if (o.$ === 'local' && o._0 === node.locals) return item;
            if (o.$ === 'localField' && o._0 === node.locals) return this.rowFieldValue(item, o._1);
            return null;
        }
        if (fast.$ === 'none') {
            const code = this.exprs[x].code;
            if (!(code.length === 4 && code[0].$ === 'push' && code[0]._0.k === K.string
                && code[1].$ === 'local' && code[1]._0 === node.locals
                && code[2].$ === 'field' && code[3].$ === 'concat' && code[3]._0 === 2)) return null;
            return VM.joined(code[0]._0.v, this.rowFieldValue(item, code[2]._0).text);
        }
        return null;
    },

    rowScope(e, node, item, index) {
        const base = node.locals;
        const scope = LocalScope.make$capacity(base + 2);
        scope.copyPrefix(e.scope, base);
        scope.set(base, item);
        scope.set(base + 1, Value.int(index));
        return scope;
    },

    makeRow(e, node, item, index, resources = null) {
        const scope = this.rowScope(e, node, item, index);
        const row = new Element(e.node, NodeKind.group, scope);
        row.parent = e;
        row.key = this.rowKey$_$scope$item(node, scope, item);
        this.storedStats.elements += 1;
        this.liveElements += 1;
        if (resources != null) {
            const binding = resources.bindings.get(e);
            if (binding != null && isApp(this) && this.lazyAllowed) {
                const lifetime = new LoomLazyRowLifetime(row.key);
                resources.live.set(row, new LazyRowResources.Lease(lifetime, binding.retire));
                resources.preparing = true;
                binding.prepare(lifetime, item);
                resources.preparing = false;
            }
        }
        row.children = this.buildElements(childArray(node.children), c => this.instantiate(c, scope, row));
        this.recomputeSubtree(row);
        return row;
    },

    pruneGeometryTargets() {
        this.geometryTargets = this.geometryTargets.filter(t => t.element != null);
    },

    updateLoadMore(e, value) {
        const wasInactive = e.storedStyle.loadMore.k === K.null;
        const inactive = value.k === K.null;
        e.updateStyle(s => { s.loadMore = value; });
        if (wasInactive !== inactive) {
            if (!inactive) this.registerScrollTarget(e);
            this.scrollTargetGeneration += 1;
        }
    },

    updateTooltip(e, value) {
        const wasEmpty = e.storedStyle.tooltip.length === 0;
        const text = value.text;
        e.updateStyle(s => { s.tooltip = text; });
        if (wasEmpty !== (text.length === 0)) this.realizedTooltipCount += wasEmpty ? 1 : -1;
    },

    countPointerCensus(old, census) {
        if (census === old) return;
        for (let i = 0; i < this.pointerCensusCounts.length; i++) {
            const flag = 1 << i;
            this.pointerCensusCounts[i] += ((census & flag) !== 0 ? 1 : 0) - ((old & flag) !== 0 ? 1 : 0);
        }
    },

    applyProp(e, i, key, v, initial, dirty, inherited, parentChange, census) {
        if (!initial && e.values[i].equals(v)) return;
        if (!initial && this.pendingAnimation > 0) this.willChange?.(e);
        if (!initial && key === PropKey.changeOf) this.noteValueChange(e, i, e.values[i], v);
        if (e.values.length > 0) e.setValue(i, v);
        if (!initial && key === PropKey.id && e.kind === NodeKind.scroll) this.scrollTargetGeneration += 1;
        const kind = e.kind;
        if (key === PropKey.loadMore) {
            this.updateLoadMore(e, v);
            if (!initial) dirty.value |= Dirty.paint;
        } else if (key === PropKey.scrollBinding || key === PropKey.geometryBinding) {
            e.updateStyle(s => { s.apply(key, v); });
        } else if (key === PropKey.tooltip) {
            this.updateTooltip(e, v);
            if (!initial) dirty.value |= Dirty.paint;
        } else if (key === PropKey.busy) {
            if (v.isTruthy !== e.storedStyle.busy) {
                e.updateStyle(s => { s.apply(key, v); });
                this.busyGeneration += 1;
                if (v.isTruthy) this.hasBeenBusy = true;
                if (!initial) dirty.value |= Dirty.paint;
            }
        } else if (key === PropKey.condition || key === PropKey.items || key === PropKey.key || key === PropKey.rowHeight
            || key === PropKey.changeOf || key === PropKey.onChangeOf) {
            return;
        } else if (key === PropKey.binding) {
            e.updateStyle(s => { s.apply(PropKey.value, v); });
            if (kind === NodeKind.textField || kind === NodeKind.text) {
                e.updateStyle(s => { s.apply(PropKey.text, v); });
                dirty.value |= Dirty.paintLayout;
            } else if (kind.isFieldInput) {
                e.updateStyle(s => { s.apply(PropKey.text, v); });
                dirty.value |= Dirty.paint;
            } else {
                dirty.value |= this.hasPagers && e.isPager ? Dirty.paintLayout : Dirty.paint;
            }
        } else if (key === PropKey.value && this.hasPagers && e.isPager) {
            e.updateStyle(s => { s.apply(PropKey.value, v); });
            if (!initial) dirty.value |= Dirty.paintLayout;
        } else if (key === PropKey.svg) {
            const index = v.asInt ?? -1;
            const vectors = this.document.vectors;
            e.updateStyle(s => { s.vector = index >= 0 && index < vectors.length ? vectors[index] : null; });
            dirty.value |= Dirty.paintLayout;
        } else if (key === PropKey.opacity) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.opacity;
        } else if (key === PropKey.anchor && kind === NodeKind.scroll) {
            const wasBottom = e.anchorsBottom;
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= wasBottom === e.anchorsBottom ? Dirty.paint : Dirty.paintLayout;
        } else if (key === PropKey.spacing && (kind === NodeKind.hlist || (kind === NodeKind.list && !e.storedStyle.gridMode))) {
            e.updateStyle(s => { s.apply(key, v); });
            for (const rows of this.lazyLists) {
                if (rows.layoutParent !== e) continue;
                rows.reflowFrom = 0;
                rows.reflowThrough = Int.max;
            }
            dirty.value |= Dirty.paintLayout;
        } else if (key === PropKey.value && kind === NodeKind.image) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= e.storedStyle.checkmark.length === 0 ? Dirty.paint : Dirty.transform;
        } else if (key === PropKey.image && kind === NodeKind.image && e.storedStyle.width != null && e.storedStyle.height != null) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.paint;
        } else if (key === PropKey.value && kind === NodeKind.slider && e.storedStyle.linear.k !== K.null) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.transform;
        } else if (key === PropKey.linear && kind === NodeKind.slider && e.storedStyle.linear.k !== K.null && v.k !== K.null) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.transform;
        } else if (key === PropKey.playback && kind === NodeKind.slider && e.storedStyle.linear.k !== K.null) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.transform;
        } else if (key === PropKey.chartRange && (kind === NodeKind.chart || kind === NodeKind.chartPreview)) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.transform;
        } else if (key === PropKey.cube) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= Dirty.transform;
        } else if (key === PropKey.transform || key === PropKey.rotation3D) {
            const old = key === PropKey.transform ? e.style.transform : e.style.rotation3D;
            if (!initial) {
                if (old.k !== K.null && v.k !== K.null && kind !== NodeKind.scene3D) {
                    dirty.value |= Dirty.transform;
                } else {
                    dirty.value |= key.affectsLayout ? Dirty.paintLayout : Dirty.paint;
                    parentChange.value = parentChange.value.recordBeforeApplying(key, e);
                }
            }
            e.updateStyle(s => { s.apply(key, v); });
        } else if (key === PropKey.scale || key === PropKey.scaleX || key === PropKey.scaleY || key === PropKey.rotation
            || key === PropKey.offsetX || key === PropKey.offsetY) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) dirty.value |= key.affectsLayout ? Dirty.paintLayout : Dirty.transform;
        } else if (key === PropKey.font || key === PropKey.fontSize || key === PropKey.fontWeight || key === PropKey.monospaced
            || key === PropKey.fontDesign || key === PropKey.fontFeatures || key === PropKey.lineHeight || key === PropKey.lineHeightPoints
            || key === PropKey.foreground) {
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) {
                dirty.value |= key.affectsLayout ? Dirty.paintLayout : Dirty.paint;
                inherited.value = true;
            }
        } else {
            if (census.value === null) census.value = PointerCensus.of(e);
            if (!initial) {
                dirty.value |= key.affectsLayout ? Dirty.paintLayout : Dirty.paint;
                parentChange.value = parentChange.value.recordBeforeApplying(key, e);
            }
            e.updateStyle(s => { s.apply(key, v); });
            if (!initial) this.reapplyOverlapping(e, key, i);
        }
    },

    reapplyOverlapping(e, key, index) {
        const overlapping = key.overlapping;
        if (overlapping.length === 0) return;
        let slot = -1;
        for (const p of this.nodes[e.node].props) {
            let value;
            switch (p.value.$) {
                case 'action': continue;
                case 'constant': value = p.value._0; break;
                default:
                    slot += 1;
                    value = e.values[slot];
                    if (slot === index) continue;
            }
            if (slot >= index && overlapping.includes(p.key)) e.updateStyle(s => { s.apply(p.key, value); });
        }
    },

    updateProps(e, changed, localsChanged) {
        const plan = this.propPlan(e.node).dynamic;
        const censusBefore = { value: null };
        let dirty = 0;
        let paint = 0;
        const inherited = { value: false };
        const parentChange = { value: ParentLayoutChange.none };
        let k = 0;
        while (k < plan.length) {
            const d = plan[k];
            const i = k;
            k += 1;
            let v;
            if (d.binding) {
                if (!changed.contains(d.source)) continue;
                v = this.slots[d.source];
                if (d.key === PropKey.chartRange) e.updateStyle(s => { s.chartRangeBinding = d.source; });
                else if (d.key === PropKey.chartVisible) e.updateStyle(s => { s.chartVisibleBinding = d.source; });
                else e.storedStyle.binding = d.source;
            } else {
                const x = d.source;
                const ex = this.exprs[x];
                if (!(this.refreshing || (localsChanged && this.localAffected(ex, x)) || this.affected(ex, x, changed))) continue;
                if (localsChanged) {
                    const sel = ex.selector;
                    if (sel != null && ex.deps.isOnly(sel.slot)) this.refreshSelectors(e, sel.slot);
                }
                v = this.eval(x, e.locals);
            }
            const step = { value: 0 };
            this.applyProp(e, i, d.key, v, false, step, inherited, parentChange, censusBefore);
            if ((step.value & Dirty.paint) !== 0) {
                paint |= d.key === PropKey.shader ? Element.shaderPaint
                    : d.key === PropKey.background ? Element.backgroundPaint
                        : d.key === PropKey.text && e.kind === NodeKind.text ? Element.textPaint : Element.otherPaint;
            }
            dirty |= step.value;
        }
        if (dirty !== 0) {
            this.mark(e, dirty, parentChange.value, false, paint === 0 ? Element.otherPaint : paint);
            if (inherited.value && e.children.length > 0) {
                e.forEachDescendant(d => {
                    if (d.kind === NodeKind.text || d.kind === NodeKind.image || d.kind === NodeKind.textField || d.kind === NodeKind.segments
                        || d.kind === NodeKind.svg || d.kind === NodeKind.glassWave) this.mark(d, Dirty.paint | Dirty.layout);
                });
            }
        }
        if (censusBefore.value !== null) this.countPointerCensus(censusBefore.value, PointerCensus.of(e));
    },
};

const statics = {
    changedKeys(old, new_) {
        if (old.sameStorage(new_)) return [];
        const keys = [];
        if (old.shape === new_.shape) {
            const a = old.values, b = new_.values;
            for (let i = 0; i < a.length; i++) if (!LazyEdit.same(a[i], b[i])) keys.push(old.shape.keys[i]);
            return keys;
        }
        for (const [k, v] of old) {
            const n = new_.get(k);
            if (n === null || !LazyEdit.same(v, n)) keys.push(k);
        }
        for (const [k] of new_) if (old.get(k) === null) keys.push(k);
        return keys;
    },

    mayBeLayoutBoundary(x) {
        if (x.needsLayout || x.kind.isTransparent || x.storedStyle.hidden || x.storedStyle.layoutBox != null
            || x.kind === NodeKind.fits || x.bit(Element.widenedBit)) return false;
        const parentKind = x.layoutParentKind;
        switch (parentKind) {
            case NodeKind.vstack: case NodeKind.hstack: case NodeKind.button: return true;
            case NodeKind.zstack: return !LoomRuntime.belowWidenedZStack(x) || LayoutEngine.intrinsic(x, 0);
            default: return false;
        }
    },

    belowWidenedZStack(x) {
        let p = x.layoutParent;
        let depth = 0;
        while (p != null && p.kind === NodeKind.zstack && depth < 4) {
            if (p.bit(Element.widenedBit)) return true;
            p = p.layoutParent;
            depth += 1;
        }
        return false;
    },

    readsBaselines(p) {
        return (p.kind === NodeKind.hstack || p.kind === NodeKind.hlist || p.kind === NodeKind.button) && p.baselineAligned;
    },

    baselineReachable(e) {
        let x = e;
        while (true) {
            const q = x.layoutParent;
            if (q == null) break;
            switch (q.kind) {
                case NodeKind.hstack: case NodeKind.hlist: case NodeKind.button:
                    if (q.baselineAligned) return true;
                    break;
                case NodeKind.vstack: case NodeKind.zstack: case NodeKind.group: case NodeKind.list:
                    break;
                case NodeKind.fits: {
                    const c = q.layoutChildren;
                    if (!(q.fitsChoice < c.length && c[q.fitsChoice] === x)) return false;
                    x = q;
                    continue;
                }
                default:
                    return false;
            }
            if (q.layoutChildren[0] !== x) return false;
            x = q;
        }
        return false;
    },

    indexAfter(index, ops) {
        let i = index;
        for (const op of ops) {
            switch (op.$) {
                case 'remove':
                    if (i === op.at) return null;
                    if (i > op.at) i -= 1;
                    break;
                case 'insert':
                    if (i >= op.at) i += 1;
                    break;
                case 'move':
                    if (i === op.from) {
                        i = op.to;
                    } else {
                        if (i > op.from) i -= 1;
                        if (i >= op.to) i += 1;
                    }
                    break;
                default:
                    break;
            }
        }
        return i;
    },
};

export function install() {
    Object.assign(LoomRuntime.prototype, methods);
    Object.assign(LoomRuntime, statics);
    LoomRuntime.actionStepLimit = 100_000;
    LoomRuntime.ListPatchIndex = ListPatchIndex;
    LoomRuntime.AsyncStepResult = AsyncStepResult;
    LoomRuntime.ValueChange = ValueChange;
    LoomRuntime.ParentLayoutChange = ParentLayoutChange;

    Object.defineProperty(LoomRuntime.prototype, 'handlerNames', {
        configurable: true,
        get() {
            if (this._handlerNames == null) this._handlerNames = new Set(this.document.handlers.map(h => h.name));
            return this._handlerNames;
        },
    });
    Object.defineProperty(LoomRuntime.prototype, 'callCancelAwaits', {
        configurable: true,
        get() {
            if (this._callCancelAwaits == null) this._callCancelAwaits = () => { this.cancelPendingAwaits(); };
            return this._callCancelAwaits;
        },
    });
    Object.defineProperty(LoomRuntime.prototype, 'callSend', {
        configurable: true,
        get() {
            if (this._callSend == null) {
                this._callSend = (name, values) => { DispatchQueue.main.async(() => { this.handle(name, values); }); };
            }
            return this._callSend;
        },
    });
    Object.defineProperty(LoomRuntime.prototype, 'hasPendingChanges', {
        configurable: true,
        get() {
            return !this.changedSlots.isEmpty || this.pending.needsLayout || this.pending.changed.length > 0 || this.valueChanges.length > 0;
        },
    });
}
