import { Int, intExactly, doubleText, repeating, Range, ClosedRange, eq, wrapAdd } from './swift.js';
import { Value, K, SlotSet } from './Value.js';
import { LoomRuntime, Dirty, LoomGeometryTarget, LoomLazyRowMove, RevealRowLookup } from './Runtime.js';
import { ParentLayoutChange, listTargetKey } from './Runtime2.js';
import { PropKey, NodeKind } from './Document.js';
import { VM, BinaryOp, EachOp, LoomEnvironmentDefaults } from './Expr.js';
import { LazyEdit } from './LazyEdit.js';
import { ListTarget, ListKeyExtractor, ListGap, growGap, insert$_$atEach$placeholder } from './ListOps.js';
import { ListProjection } from './ListProjection.js';
import { RowKeyQueues } from './RowKeyQueues.js';
import { LayoutEngine } from './Layout.js';
import { LoomRuntimeLimits } from './Limits.js';
import { LoomTrust } from './Library.js';
import { LoomRegex } from './LoomRegex.js';
import { PointerCensus } from './ElementStyle.js';

function kids(children) { return Array.isArray(children) ? children : Array.from(children); }

function vmEvalCounting(expr, slots, locals, work) {
    return VM.eval$_$slots$locals$env$program$work(expr, slots, locals, null, [], work);
}

const belowApp = rt => rt.trust !== LoomTrust.app;
const sameBits = (a, b) => Object.is(a, b);
function spliced(a, lo, hi, middle) { return a.slice(0, lo).concat(middle, a.slice(hi)); }
const copySlotSet = s => s.clone();
const copyRecords = records => records.map(r => r.clone());
function insertNew(set, x) {
    if (set.has(x)) return false;
    set.add(x);
    return true;
}
const isText = d => d.kind === NodeKind.text || d.kind === NodeKind.image || d.kind === NodeKind.textField || d.kind === NodeKind.segments
    || d.kind === NodeKind.svg || d.kind === NodeKind.glassWave;

class RowTemplate {
    constructor() {
        this.reads = new SlotSet();
        this.scoped = false;
    }
}

class OuterLocalChanges {
    constructor(values) {
        this.outer = Array.from(values);
        this.seen = repeating(Value.null, this.outer.length);
        this.known = repeating(false, this.outer.length);
        this.differs = this.known.slice();
    }

    apply(scope) {
        const touched = new SlotSet();
        const count = Math.min(this.outer.length, scope.count);
        let k = 0;
        while (k < count) {
            const old = scope.get(k);
            if (!LazyEdit.identical(old, this.outer[k])) {
                let changed;
                if (this.known[k] && LazyEdit.identical(this.seen[k], old)) {
                    changed = this.differs[k];
                } else {
                    changed = !LazyEdit.same(old, this.outer[k]);
                    this.seen[k] = old;
                    this.known[k] = true;
                    this.differs[k] = changed;
                }
                scope.set(k, this.outer[k]);
                if (changed) touched.insert(k);
            }
            k += 1;
        }
        return touched;
    }
}

class StickyTemplate {
    constructor() {
        this.hasSticky = false;
        this.hasSection = false;
        this.deps = new SlotSet();
        this.expressions = [];
        this.readsIndex = false;
        this.neighbours = null;
    }
    get hasHeaders() { return this.hasSticky || this.hasSection; }
}

class StickyNeighbours {
    constructor() {
        this.reach = 1;
        this.otherDeps = new SlotSet();
    }
}

const RevealPlan = Object.freeze({
    view: (prop, children) => ({ $: 'view', _0: prop, _1: children }),
    conditional: (prop, children) => ({ $: 'conditional', _0: prop, _1: children }),
    bind: (i, required, children) => ({ $: 'bind', _0: i, _1: required, _2: children }),
    loop: (i, items, children) => ({ $: 'loop', _0: i, _1: items, _2: children }),
    none: Object.freeze({ $: 'none' }),
});

function patched(s, p, oldEnd, newEnd, middle) {
    const lower = x => {
        let a = 0, b = s.length;
        while (a < b) {
            const m = Math.trunc((a + b) / 2);
            if (s[m] < x) a = m + 1; else b = m;
        }
        return a;
    };
    const lo = lower(p), hi = lower(oldEnd);
    const delta = newEnd - oldEnd;
    if (delta === 0 || hi === s.length) {
        let same = hi - lo === middle.length;
        for (let k = 0; same && k < middle.length; k++) if (s[lo + k] !== middle[k]) same = false;
        if (same) return s;
    }
    const out = s.slice(0, lo);
    for (const x of middle) out.push(x);
    if (delta === 0) {
        for (let k = hi; k < s.length; k++) out.push(s[k]);
    } else {
        for (let k = hi; k < s.length; k++) out.push(s[k] + delta);
    }
    return out;
}

class StickyRows {
    constructor(sticky = [], sections = [], fixed = []) {
        this.sticky = sticky;
        this.sections = sections;
        this.fixed = fixed;
    }

    appendHeader(index, sticky) {
        this.sections.push(index);
        this.sticky.push(index);
        if (sticky.equals(Value.string('fixed'))) this.fixed.push(index);
    }

    replace(range, middle, newEnd) {
        this.sticky = patched(this.sticky, range.lowerBound, range.upperBound, newEnd, middle.sticky);
        this.sections = patched(this.sections, range.lowerBound, range.upperBound, newEnd, middle.sections);
        this.fixed = patched(this.fixed, range.lowerBound, range.upperBound, newEnd, middle.fixed);
    }

    reverse(range) {
        const mirrored = indices => indices.slice().reverse().map(i => range.lowerBound + (range.upperBound - 1 - i));
        this.sticky = mirrored(this.sticky);
        this.sections = mirrored(this.sections);
        this.fixed = mirrored(this.fixed);
    }

    move(from, to) {
        const moved = new StickyRows(this.sticky.includes(from) ? [to] : [],
            this.sections.includes(from) ? [to] : [],
            this.fixed.includes(from) ? [to] : []);
        this.replace(new Range(from, from + 1), new StickyRows(), from);
        this.replace(new Range(to, to), moved, to + 1);
    }
}

class EditedRows {
    constructor(reach) {
        this.reach = reach;
        this.ranges = [];
    }

    replace(old, newEnd) {
        if (!(this.reach > 0)) return;
        const delta = newEnd - old.upperBound;
        for (let i = 0; i < this.ranges.length; i++) {
            const range = this.ranges[i];
            const lower = range.lowerBound < old.lowerBound ? range.lowerBound : range.lowerBound >= old.upperBound ? range.lowerBound + delta : old.lowerBound;
            const upper = range.upperBound <= old.lowerBound ? range.upperBound : range.upperBound >= old.upperBound ? range.upperBound + delta : newEnd;
            this.ranges[i] = new Range(lower, Math.max(lower, upper));
        }
        this.ranges.push(new Range(old.lowerBound, newEnd));
        if (this.ranges.length > 32) {
            this.ranges = [this.ranges.reduce((a, b) => new Range(Math.min(a.lowerBound, b.lowerBound), Math.max(a.upperBound, b.upperBound)), this.ranges[0])];
        }
    }

    neighbourhoods(count) {
        const merged = [];
        const sorted = this.ranges.slice().sort((a, b) => (a.lowerBound < b.lowerBound ? -1 : b.lowerBound < a.lowerBound ? 1 : 0));
        for (const range of sorted) {
            const near = new Range(range.lowerBound - this.reach, range.upperBound + this.reach).clamped(new Range(0, count));
            const last = merged.length > 0 ? merged[merged.length - 1] : null;
            if (last !== null && near.lowerBound <= last.upperBound) {
                merged[merged.length - 1] = new Range(last.lowerBound, Math.max(last.upperBound, near.upperBound));
            } else if (!near.isEmpty) {
                merged.push(near);
            }
        }
        return merged;
    }
}

export function initRuntime3Fields(rt) {
    rt.lastRowInputs = null;
    rt.rowTemplates = new Map();
    rt.stickyTemplates = new Map();
    rt.headerlessConditionals = new Set();
    rt.headerBindings = new Map();
    rt.indexReaders = new Map();
    rt.indexActionReaders = new Map();
}

const methods = {
    evaluateProps(e, node, changed, localsChanged = false) {
        const initial = changed == null;
        changed = changed ?? new SlotSet();
        let censusBefore = initial ? 0 : null;
        let i = -1;
        let slot = -1;
        if (initial && node.props.length !== 0) {
            const plan = this.initialPropPlan(e.node);
            if (plan.dynamic.length !== 0) e.values = repeating(Value.null, plan.dynamic.length);
            e.deps = copySlotSet(plan.deps);
            e.usesLocals = plan.usesLocals;
            e.mayPaint = plan.mayPaint;
            for (const selector of plan.selectors) {
                this.register(e, selector.slot, selector.key.value$_$_(this.slots, e.locals));
            }
            if (plan.staticStyle != null) {
                i = this.shareStaticStyle(e, plan);
                const first = node.props[0].value;
                if (first.$ === 'expr') {
                    const text = this.eval$_$_$LocalScope(first._0, e.locals);
                    slot = 0;
                    e.setValue(slot, text);
                    e.storedStyle.text = text.text;
                }
            }
        }
        let dirty = 0;
        let inherited = false;
        let parentChange = ParentLayoutChange.none;
        const props = node.props;
        let registeredGeometry = false;
        while (i + 1 < props.length) {
            i += 1;
            const p = props[i];
            const pv = p.value;
            let v;
            if (pv.$ === 'action') {
                if (initial) {
                    const a = pv._0;
                    switch (p.key) {
                        case PropKey.onChange: e.updateStyle(s => { s.onChange = a; }); break;
                        case PropKey.onMenu: e.updateStyle(s => { s.onMenu = a; }); break;
                        case PropKey.onLink: e.updateStyle(s => { s.onLink = a; }); break;
                        case PropKey.onTextAction: e.updateStyle(s => { s.onTextAction = a; }); break;
                        case PropKey.onDrag: e.updateStyle(s => { s.onDrag = a; }); break;
                        case PropKey.onMove: e.updateStyle(s => { s.onMove = a; }); break;
                        case PropKey.onReveal: e.updateStyle(s => { s.onReveal = a; }); break;
                        case PropKey.onLongPress: e.updateStyle(s => { s.onLongPress = a; }); break;
                        case PropKey.onSwipe: e.updateStyle(s => { s.onSwipe = a; }); break;
                        case PropKey.onRemove: e.updateStyle(s => { s.onRemove = a; }); break;
                        case PropKey.onFocus: e.updateStyle(s => { s.onFocus = a; }); break;
                        case PropKey.onHover:
                            e.updateStyle(s => { s.onHover = a; });
                            this.hoverHandlers = true;
                            break;
                        case PropKey.onScrub:
                            e.updateStyle(s => { s.onScrub = a; });
                            this.scrubHandlers = true;
                            break;
                        case PropKey.onPage: e.updateStyle(s => { s.onPage = a; }); break;
                        case PropKey.onDrop:
                            e.updateStyle(s => { s.onDrop = a; });
                            this.dropTargets = true;
                            break;
                        case PropKey.onDropHover:
                            e.updateStyle(s => { s.onDropHover = a; });
                            this.dropTargets = true;
                            break;
                        case PropKey.onAccessibilityAction: e.updateStyle(s => { s.onAccessibilityAction = a; }); break;
                        case PropKey.onAccessibilityPress: e.updateStyle(s => { s.onAccessibilityPress = a; }); break;
                        case PropKey.onAccessibilityAdjust: e.updateStyle(s => { s.onAccessibilityAdjust = a; }); break;
                        case PropKey.onDoubleTap: e.updateStyle(s => { s.onDoubleTap = a; }); break;
                        case PropKey.onMagnify:
                            e.updateStyle(s => { s.onMagnify = a; });
                            this.pinchHandlers = true;
                            break;
                        case PropKey.onRotate:
                            e.updateStyle(s => { s.onRotate = a; });
                            this.pinchHandlers = true;
                            break;
                        case PropKey.onPress:
                            e.updateStyle(s => { s.onPress = a; });
                            this.pressHandlers = true;
                            break;
                        case PropKey.onScroll:
                            e.updateStyle(s => { s.onScroll = a; });
                            this.scrollHandlers = true;
                            break;
                        case PropKey.onLook:
                            e.updateStyle(s => { s.onLook = a; });
                            this.lookHandlers = true;
                            break;
                        case PropKey.onZoom: e.updateStyle(s => { s.onZoom = a; }); break;
                        case PropKey.onZoomOut: e.updateStyle(s => { s.onZoomOut = a; }); break;
                        case PropKey.onAppear: e.updateStyle(s => { s.onAppear = a; }); break;
                        case PropKey.onFlight: e.updateStyle(s => { s.onFlight = a; }); break;
                        case PropKey.onDisappear: e.updateStyle(s => { s.onDisappear = a; }); break;
                        case PropKey.onChangeOf: break;
                        default: e.storedStyle.onTap = a;
                    }
                }
                continue;
            } else if (pv.$ === 'constant') {
                if (!initial) continue;
                v = pv._0;
            } else if (pv.$ === 'expr') {
                slot += 1;
                if (p.key === PropKey.rowHeight) continue;
                const x = pv._0;
                const ex = this.exprs[x];
                if (!(initial || this.refreshing || (localsChanged && this.localAffected(ex, x)) || this.affected(ex, x, changed))) continue;
                if (!initial && localsChanged) {
                    const sel = ex.selector;
                    if (sel != null && ex.deps.isOnly(sel.slot)) this.refreshSelectors(e, sel.slot);
                }
                v = this.eval$_$_$LocalScope(x, e.locals);
            } else {
                slot += 1;
                const s = pv._0;
                if (!(initial || changed.contains(s))) continue;
                v = this.slots[s];
                if (p.key === PropKey.chartRange) e.updateStyle(st => { st.chartRangeBinding = s; });
                else if (p.key === PropKey.chartVisible) e.updateStyle(st => { st.chartVisibleBinding = s; });
                else e.storedStyle.binding = s;
            }
            if (pv.$ !== 'constant') {
                if (!initial && e.values[slot].equals(v)) continue;
                if (!initial && p.key === PropKey.changeOf) this.noteValueChange(e, slot, e.values[slot], v);
                if (e.values.length !== 0) e.setValue(slot, v);
            }
            const key = p.key;
            const kind = e.kind;
            if (key === PropKey.loadMore) {
                this.updateLoadMore(e, v);
                if (!initial) dirty |= Dirty.paint;
            } else if (key === PropKey.scrollBinding || key === PropKey.geometryBinding) {
                e.updateStyle(s => { s.apply(key, v); });
                if (initial && !registeredGeometry) {
                    this.geometryTargets.push(new LoomGeometryTarget(e));
                    registeredGeometry = true;
                }
            } else if (key === PropKey.tooltip) {
                this.updateTooltip(e, v);
                if (!initial) dirty |= Dirty.paint;
            } else if (key === PropKey.busy) {
                if (v.isTruthy !== e.storedStyle.busy) {
                    e.updateStyle(s => { s.apply(key, v); });
                    this.busyGeneration = wrapAdd(this.busyGeneration, 1);
                    if (v.isTruthy) this.hasBeenBusy = true;
                    if (!initial) dirty |= Dirty.paint;
                }
            } else if (key === PropKey.condition || key === PropKey.items || key === PropKey.key || key === PropKey.rowHeight
                || key === PropKey.changeOf || key === PropKey.onChangeOf) {
                continue;
            } else if (key === PropKey.binding) {
                e.updateStyle(s => { s.apply(PropKey.value, v); });
                if (kind === NodeKind.textField || kind === NodeKind.text) {
                    e.updateStyle(s => { s.apply(PropKey.text, v); });
                    dirty |= Dirty.paint | Dirty.layout;
                } else if (kind.isFieldInput) {
                    e.updateStyle(s => { s.apply(PropKey.text, v); });
                    dirty |= Dirty.paint;
                } else {
                    dirty |= this.hasPagers && e.isPager ? Dirty.paint | Dirty.layout : Dirty.paint;
                }
            } else if (key === PropKey.value && this.hasPagers && e.isPager) {
                e.updateStyle(s => { s.apply(PropKey.value, v); });
                if (!initial) dirty |= Dirty.paint | Dirty.layout;
            } else if (key === PropKey.svg) {
                const index = v.asInt ?? -1;
                const vectors = this.document.vectors;
                e.updateStyle(s => { s.vector = index >= 0 && index < vectors.length ? vectors[index] : null; });
                dirty |= Dirty.paint | Dirty.layout;
            } else if (key === PropKey.opacity) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= Dirty.opacity;
            } else if (key === PropKey.value && kind === NodeKind.image) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= e.storedStyle.checkmark.length === 0 ? Dirty.paint : Dirty.transform;
            } else if (key === PropKey.value && kind === NodeKind.slider && !e.storedStyle.linear.isNull) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= Dirty.transform;
            } else if (key === PropKey.linear && kind === NodeKind.slider && !e.storedStyle.linear.isNull && !v.isNull) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= Dirty.transform;
            } else if (key === PropKey.playback && kind === NodeKind.slider && !e.storedStyle.linear.isNull) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= Dirty.transform;
            } else if (key === PropKey.cube) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= Dirty.transform;
            } else if (key === PropKey.scale || key === PropKey.scaleX || key === PropKey.scaleY || key === PropKey.rotation
                || key === PropKey.offsetX || key === PropKey.offsetY) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) dirty |= key.affectsLayout ? Dirty.paint | Dirty.layout : Dirty.transform;
            } else if (key === PropKey.font || key === PropKey.fontSize || key === PropKey.fontWeight || key === PropKey.monospaced
                || key === PropKey.fontDesign || key === PropKey.fontFeatures || key === PropKey.lineHeight || key === PropKey.lineHeightPoints
                || key === PropKey.foreground) {
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) {
                    dirty |= key.affectsLayout ? Dirty.paint | Dirty.layout : Dirty.paint;
                    inherited = true;
                }
            } else {
                if (censusBefore === null) censusBefore = PointerCensus.of(e);
                if (!initial) {
                    dirty |= key.affectsLayout ? Dirty.paint | Dirty.layout : Dirty.paint;
                    parentChange = parentChange.recordBeforeApplying(key, e);
                }
                e.updateStyle(s => { s.apply(key, v); });
                if (!initial) this.reapplyOverlapping(e, key, slot);
            }
        }
        if (!initial && dirty !== 0) {
            this.mark(e, dirty, parentChange);
            if (inherited && e.children.length !== 0) {
                e.forEachDescendant(d => {
                    if (isText(d)) this.mark(d, Dirty.paint | Dirty.layout);
                });
            }
        }
        if (censusBefore !== null) this.countPointerCensus(censusBefore, PointerCensus.of(e));
    },

    evaluateBind(e, node, outer, changed, localsChanged) {
        const initial = changed == null;
        const base = node.locals;
        const scope = e.scope;
        if (initial || localsChanged) scope.copyPrefix(outer ?? scope, base);
        if (initial) {
            e.values = repeating(Value.null, node.props.length);
            const plan = this.propPlan(e.node);
            e.deps = copySlotSet(plan.deps);
            e.usesLocals = plan.usesLocals;
        }
        let rebound = false;
        let redo = localsChanged;
        const props = node.props;
        for (let i = 0; i < props.length; i++) {
            const p = props[i];
            let v = e.values[i];
            if (p.value.$ === 'constant') {
                v = p.value._0;
            } else if (p.value.$ === 'expr') {
                const x = p.value._0;
                const ex = this.exprs[x];
                if (initial || this.refreshing || (redo && this.localAffected(ex, x)) || (changed == null ? true : this.affected(ex, x, changed))) {
                    scope.setCount(base + i);
                    v = this.eval$_$_$LocalScope(x, scope);
                }
            }
            if (!initial && !v.equals(e.values[i])) {
                rebound = true;
                redo = true;
                if (this.localPatchLocal >= 0) this.notePatchedLocal(base + i, e.values[i], v);
            }
            e.setValue(i, v);
            scope.set(base + i, v);
        }
        scope.setCount(base + props.length);
        return rebound;
    },

    notePendingChanged(e) { this.pending.changed.push(e); },

    notePendingRemoved(e) { this.pending.removed.push(e); },

    notePendingMove(move) { this.pending.lazyRowMoves.push(move); },

    selectorKey(value) {
        if (value.k !== K.double) return value;
        const integer = intExactly(value.v);
        return integer === null ? value : Value.int(integer);
    },

    register(e, slot, value) {
        if (value.k === K.double && Number.isNaN(value.v)) return;
        const key = this.selectorKey(value);
        e.selectorKeys.push({ slot, key });
        let bySlot = this.selectors.get(slot);
        if (bySlot === undefined) {
            bySlot = new Map();
            this.selectors.set(slot, bySlot);
        }
        let bucket = bySlot.get(key.key);
        if (bucket === undefined) {
            bucket = new Map();
            bySlot.set(key.key, bucket);
        }
        this.selectorCount += 1;
        bucket.set(e, { element: e, position: this.selectorCount });
        if (!this.selectorSeen.has(slot)) this.selectorSeen.set(slot, this.selectorKey(this.slots[slot]));
    },

    removeSelector(e, slot, key) {
        let bySlot = this.selectors.get(slot);
        if (bySlot === undefined) {
            bySlot = new Map();
            this.selectors.set(slot, bySlot);
        }
        const bucket = bySlot.get(key.key);
        if (bucket === undefined) return;
        bucket.delete(e);
        if (bucket.size === 0) bySlot.delete(key.key);
    },

    unregister(e, slot) {
        const keys = e.selectorKeys;
        e.selectorKeys = keys.filter(k => {
            if (k.slot !== slot) return true;
            this.removeSelector(e, slot, k.key);
            return false;
        });
    },

    refreshSelectors(e, slot) {
        this.unregister(e, slot);
        for (const selector of this.propPlan(e.node).selectors) {
            if (selector.slot !== slot) continue;
            this.register(e, slot, selector.key.value$_$_(this.slots, e.locals));
        }
    },

    unregisterSubtree(e) {
        if (this.realizedTooltipCount > 0 && e.storedStyle.tooltip.length !== 0) this.realizedTooltipCount -= 1;
        this.countPointerCensus(PointerCensus.of(e), 0);
        if (e.selectorKeys.length !== 0) {
            const keys = e.selectorKeys;
            e.selectorKeys = [];
            for (const k of keys) this.removeSelector(e, k.slot, k.key);
        }
        if (e.kind === NodeKind.forEach) {
            const binding = this.forEachBinding(e.node);
            if (binding != null) this.boundLists.get(listTargetKey(binding.target))?.delete(e);
            if (this.listProjections.size !== 0) this.takeProjection(e);
            if (e.isLazy) {
                this.retireLazyList(e);
                const i = this.lazyLists.findIndex(x => x === e);
                if (i >= 0) this.editLazyLists(lists => { lists.splice(i, 1); return lists; });
            }
        }
        this.lazyRowResources?.unregister(e);
        let count = 1;
        for (const c of e.children) count += this.unregisterSubtree(c);
        return count;
    },

    runSelectors(changed) {
        for (const slot of changed.slots) {
            const index = this.selectors.get(slot);
            if (index === undefined) continue;
            const old = this.selectorSeen.get(slot) ?? Value.null;
            const next = this.selectorKey(this.slots[slot]);
            this.selectorSeen.set(slot, next);
            const hit = [];
            for (const key of old.equals(next) ? [next] : [old, next]) {
                const bucket = index.get(key.key);
                if (bucket === undefined) continue;
                const views = [...bucket.values()].sort((a, b) => a.position - b.position);
                for (const view of views) hit.push(view.element);
            }
            for (const e of hit) {
                if (e.selectorKeys.some(k => k.slot === slot)) this.update(e, new SlotSet(slot), false, true);
            }
        }
    },

    structuralValue(e, node, key) {
        let slot = 0;
        for (const p of node.props) {
            switch (p.value.$) {
                case 'constant':
                    if (p.key === key) return p.value._0;
                    break;
                case 'expr': case 'binding':
                    if (p.key === key) return slot < e.values.length ? e.values[slot] : Value.null;
                    slot += 1;
                    break;
                case 'action':
                    if (p.key === key) return Value.null;
                    break;
            }
        }
        return Value.null;
    },

    recomputeUp(e) {
        if (belowApp(this) && (this.exceeded != null || this.meterExpired)) {
            if (this.exceeded == null) this.exceeded = `evaluation ran longer than ${doubleText(LoomRuntimeLimits.evaluationSeconds)} s`;
            return;
        }
        let p = e;
        while (p != null) {
            const x = p;
            const before = x.subtreeDeps;
            const beforeLocals = x.subtreeUsesLocals;
            if (x === e || x.kind !== NodeKind.forEach || !this.recomputeFromEdgeRows(x)) {
                this.recomputeSubtree(x);
            }
            if (x !== e && before.equals(x.subtreeDeps) && beforeLocals === x.subtreeUsesLocals) break;
            p = x.parent;
        }
    },

    rowInputs(id) {
        const last = this.lastRowInputs;
        if (last !== null && last.node === id) return { deps: last.deps, usesLocals: last.usesLocals };
        const deps = new SlotSet();
        let usesLocals = false;
        let remaining = 32;
        const collect = child => {
            const index = child;
            if (!(remaining > 0 && index >= 0 && index < this.nodes.length)) return false;
            remaining -= 1;
            const node = this.nodes[index];
            if (node.kind === NodeKind.forEach) return false;
            if (node.props.length !== 0) {
                const plan = index < this.propPlans.length ? this.propPlans[index] : null;
                if (plan == null) return false;
                deps.formUnion(plan.deps);
                usesLocals = usesLocals || plan.usesLocals;
            }
            return kids(node.children).every(collect);
        };
        if (!kids(this.nodes[id].children).every(collect)) return null;
        this.lastRowInputs = { node: id, deps, usesLocals };
        return { deps, usesLocals };
    },

    recomputeFromEdgeRows(list) {
        if (list.children.length < 32) return false;
        const first = list.children[0], last = list.children[list.children.length - 1];
        const inputs = this.rowInputs(list.node);
        if (inputs === null) return false;
        const usesLocals = list.usesLocals || first.subtreeUsesLocals || last.subtreeUsesLocals;
        if (!(usesLocals || !inputs.usesLocals)) return false;
        const deps = copySlotSet(list.deps);
        deps.formUnion(first.subtreeDeps);
        deps.formUnion(last.subtreeDeps);
        const possible = copySlotSet(deps);
        possible.formUnion(inputs.deps);
        if (!possible.equals(deps)) return false;
        list.subtreeDeps = deps;
        list.subtreeUsesLocals = usesLocals;
        return true;
    },

    addDepsUp(e, child) {
        if (belowApp(this) && (this.exceeded != null || this.meterExpired)) {
            if (this.exceeded == null) this.exceeded = `evaluation ran longer than ${doubleText(LoomRuntimeLimits.evaluationSeconds)} s`;
            return;
        }
        const d = child.subtreeDeps, u = child.subtreeUsesLocals;
        let p = e;
        while (p != null) {
            const x = p;
            const before = x.subtreeDeps;
            const beforeLocals = x.subtreeUsesLocals;
            const merged = copySlotSet(before);
            merged.formUnion(d);
            x.subtreeDeps = merged;
            x.subtreeUsesLocals = beforeLocals || u;
            if (x !== e && before.equals(x.subtreeDeps) && beforeLocals === x.subtreeUsesLocals) break;
            p = x.parent;
        }
    },

    recomputeSubtree(e) {
        const d = copySlotSet(e.deps);
        let u = e.usesLocals;
        for (const c of e.children) {
            d.formUnion(c.subtreeDeps);
            u = u || c.subtreeUsesLocals;
        }
        e.subtreeDeps = d;
        e.subtreeUsesLocals = u;
    },

    remove(e) {
        this.removeCounting(e);
    },

    removeCounting(e) {
        const count = this.unregisterSubtree(e);
        this.liveElements -= count;
        const resources = this.lazyRowResources;
        if (resources != null) {
            resources.removed(e);
            if (!resources.isActive) this.lazyRowResources = null;
        }
        e.parent = null;
        this.notePendingRemoved(e);
        return count;
    },

    update(e, changed, localsChanged, force = false) {
        if (!(this.refreshing || force || localsChanged || e.subtreeDeps.intersects(changed))) return;
        this.updateElement(e, changed, localsChanged, force);
    },

    updateElement(e, changed, localsChanged, force) {
        const own = this.refreshing || force || e.deps.intersects(changed) || (localsChanged && e.usesLocals);
        if (e.kind === NodeKind.bind) {
            const savedWhole = copySlotSet(this.localPatchWhole);
            const savedRecords = copyRecords(this.localPatchRecords);
            const fresh = this.localPatchLocal < 0 && own && !localsChanged && !this.refreshing && !force;
            if (fresh) {
                this.localPatchLocal = LoomRuntime.bindLocalsPatch;
                this.localPatchWhole = new SlotSet();
            }
            const rebound = (own || localsChanged) && this.evaluateBind(e, this.nodes[e.node], e.parent?.scope ?? null, changed, localsChanged);
            const childLocals = localsChanged || rebound;
            for (const c of e.children) this.update(c, changed, childLocals);
            this.localPatchWhole = savedWhole;
            this.localPatchRecords = savedRecords;
            if (fresh) this.localPatchLocal = -1;
            return;
        }
        const binding = this.hasFlushListOps && e.kind === NodeKind.forEach ? this.forEachBinding(e.node) : null;
        const batch = binding != null ? (this.flushListOps.get(listTargetKey(binding.target)) ?? null) : null;
        const reconciliation = batch?.reconciliation(e) ?? null;
        const applied = reconciliation?.applied ?? 0;
        let reflectedItems = null;
        if (batch !== null && applied < batch.ops.length) {
            this.updateForEachExtraProps(e, changed, localsChanged);
            const node = this.nodes[e.node];
            if (e.isLazyGrid) e.captureGridAnchor(true);
            const handled = e.isLazy
                ? applied === 0 && this.applyLazyOps(e, node, batch, changed, localsChanged)
                : applied === 0 && this.applyEagerOps(e, node, batch, changed, localsChanged);
            if (handled) return;
            e.displayOrder = null;
            const savedLocal = this.localPatchLocal;
            this.localPatchLocal = -1;
            const updatedItems = applied > 0 ? batch.activeItems : null;
            this.reconcile(e, node, changed, localsChanged, updatedItems);
            this.localPatchLocal = savedLocal;
            this.recomputeUp(e);
            return;
        } else if (batch !== null) {
            const items = reconciliation?.items ?? batch.activeItems;
            if (items != null) {
                reflectedItems = this.itemsInDisplayOrder(e, items);
                if (own) this.updateForEachExtraProps(e, changed, localsChanged);
            }
        }
        let itemsChanged = false;
        let previousItems = null;
        let precomputedEdit = null;
        let wholeList = false;
        if (own && e.kind !== NodeKind.forEach && (e.kind !== NodeKind.group || this.nodes[e.node].kind === NodeKind.group)) {
            this.updateProps(e, changed, localsChanged);
        } else if (own && e.kind === NodeKind.forEach && reflectedItems === null) {
            const node = this.nodes[e.node];
            const before = this.structuralValue(e, node, PropKey.items);
            const projected = (this.hasFlushListOps || this.listProjections.size !== 0)
                ? this.projectedList(e, before, changed, localsChanged) : null;
            if (projected !== null) {
                this.updateForEachExtraProps(e, changed, localsChanged);
                e.setValue(projected.index, projected.value);
            } else {
                this.evaluateProps(e, node, changed, localsChanged);
            }
            const after = this.structuralValue(e, node, PropKey.items);
            if (LazyEdit.identical(before, after)) {
                itemsChanged = false;
            } else if (before.k === K.list && after.k === K.list) {
                const old = before.v, next = after.v;
                if (LazyEdit.sameListStorage(old, next)) {
                    itemsChanged = false;
                } else if (e.isLazy && e.offsetsValid && e.displayOrder == null && old.length !== 0 && next.length !== 0 && e.rowCount === old.length) {
                    const edit = LazyEdit.find(old, next);
                    if (edit.oldEnd === edit.start && edit.newEnd === edit.start) {
                        itemsChanged = false;
                    } else {
                        itemsChanged = true;
                        previousItems = old;
                        if ((edit.oldEnd - edit.start) * 2 <= old.length && (edit.newEnd - edit.start) * 2 <= next.length) {
                            precomputedEdit = edit;
                        } else {
                            wholeList = true;
                        }
                    }
                } else {
                    itemsChanged = !eq(old, next);
                    if (itemsChanged) previousItems = old;
                }
            } else {
                itemsChanged = !after.equals(before);
                if (itemsChanged && before.k === K.list) previousItems = before.v;
            }
        }
        if (e.kind === NodeKind.conditional && own) {
            const node = this.nodes[e.node];
            const cond = this.structuralValue(e, node, PropKey.condition).isTruthy;
            if (!e.key.equals(Value.bool(cond))) {
                if (this.document.hasAppearanceHandlers && e.children.some(c => this.handlesAppearance(c))) e.keepRowScopes();
                for (const c of e.children) this.remove(c);
                const savedLocal = this.localPatchLocal;
                this.localPatchLocal = -1;
                this.buildChildren(e, node);
                this.localPatchLocal = savedLocal;
                this.mark(e, Dirty.children);
                this.recomputeUp(e);
                return;
            }
        } else if (e.kind === NodeKind.forEach && itemsChanged) {
            if (e.isLazyGrid) e.captureGridAnchor(true);
            const node = this.nodes[e.node];
            const ordered = e.displayOrder == null;
            e.displayOrder = null;
            const savedLocal = this.localPatchLocal;
            this.localPatchLocal = -1;
            this.reconcile(e, node, changed, localsChanged, null, ordered && !wholeList ? previousItems : null, ordered ? precomputedEdit : null);
            this.localPatchLocal = savedLocal;
            this.refreshRowHeights(e, node, changed, localsChanged);
            this.recomputeUp(e);
            if (previousItems !== null && previousItems.length >= LazyEdit.discardMinimum) LazyEdit.discard(previousItems);
            return;
        } else if (e.kind === NodeKind.forEach && e.isLazy) {
            const node = this.nodes[e.node];
            if (own) this.refreshRowHeights(e, node, changed, localsChanged, reflectedItems);
            if (e.sectionRows != null && (this.refreshing || localsChanged || this.stickyInputsChanged(e, node, changed))) {
                this.updateSticky(e, 0, false, () => { this.refreshSticky(e, node, reflectedItems ?? this.forEachItems(e, node)); });
            }
        }
        if (force || e.children.length === 0) return;
        const rows = e.kind === NodeKind.forEach;
        if (!localsChanged && !this.refreshing) {
            for (const c of e.children) {
                if (c.subtreeDeps.intersects(changed)) {
                    const before = this.stats.evaluations;
                    this.updateElement(c, changed, false, false);
                    if (rows && this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                }
            }
            return;
        }
        const outerCount = localsChanged && rows ? this.nodes[e.node].locals : -1;
        if (outerCount >= 0 && !this.refreshing && (this.localPatchLocal < 0 || this.localPatchLocal === LoomRuntime.bindLocalsPatch)) {
            this.updateRowsForOuterLocals(e, outerCount, changed);
            return;
        }
        for (const c of e.children) {
            if (outerCount >= 0 && c.kind === NodeKind.group) c.scope.copyPrefix(e.scope, outerCount);
            const before = this.stats.evaluations;
            this.updateElement(c, changed, localsChanged, false);
            if (rows && this.stats.evaluations !== before) this.stats.rowUpdates += 1;
        }
    },

    takeProjection(id) {
        const taken = this.listProjections.get(id) ?? null;
        this.listProjections.delete(id);
        return taken;
    },

    projectedList(element, before, changed, localsChanged) {
        const id = element;
        let projection = this.takeProjection(id);
        if (!(this.trust === LoomTrust.app && this.hasFlushListOps && !this.refreshing && !localsChanged)) return null;
        const dynamic = this.propPlan(element.node).dynamic;
        let offset = -1;
        for (let k = 0; k < dynamic.length; k++) {
            if (dynamic[k].key === PropKey.items && !dynamic[k].binding) { offset = k; break; }
        }
        if (offset < 0) return null;
        const prop = dynamic[offset];
        const expression = this.exprs[prop.source];
        const code = expression.code;
        if (!(code.length === 2 || code.length === 3)) return null;
        if (code[0].$ !== 'slot') return null;
        const slot = code[0]._0;
        const lastInstr = code[code.length - 1];
        if (lastInstr.$ !== 'each') return null;
        const operation = lastInstr._0, bodyIndex = lastInstr._1, base = lastInstr._2;
        if (!(operation === EachOp.filter || operation === EachOp.sortBy)) return null;

        let source = this.slots[slot];
        let field = null;
        if (code.length === 3) {
            if (!(code[1].$ === 'field' && source.k === K.record)) return null;
            const site = code[1]._0;
            source = site.read(source.v);
            field = site.name;
        }
        const target = new ListTarget(slot, field);
        const batch = this.flushListOps.get(listTargetKey(target));
        if (batch === undefined || source.k !== K.list) return null;
        const items = source.v;

        const body = this.exprs[bodyIndex];
        const plain = body.code.every(instruction => {
            switch (instruction.$) {
                case 'local': return instruction._0 === base;
                case 'slot': case 'push': case 'field': case 'unary': case 'binary': case 'jump': case 'jumpIfFalse': case 'shortCircuit': return true;
                default: return false;
            }
        });
        if (!plain) return null;
        const locals = repeating(Value.null, base + 2);
        const evaluate = item => {
            locals[base] = item;
            const steps = { value: 0 };
            const value = vmEvalCounting(body, this.slots, locals, steps);
            this.work += steps.value;
            this.stats.evaluations += 1;
            if (!(steps.value <= VM.stepLimit)) return null;
            return [value, steps.value + 1 + VM.cost$_(value)];
        };

        let result = null;
        if (projection !== null && !this.affected(body, bodyIndex, changed) && before.k === K.list) {
            const applied = projection.apply(batch, before.v, items, evaluate);
            if (applied != null && projection.sourceCount === items.length) result = applied;
        }
        if (result === null) {
            projection = ListProjection.init$operation$source$overhead$evaluate(operation, items, code.length, evaluate);
            if (projection == null) return null;
            result = projection.items(items);
        }
        this.listProjections.set(id, projection);
        return { index: offset, value: Value.list(result) };
    },

    updateForEachExtraProps(e, changed, localsChanged) {
        const plan = this.propPlan(e.node).dynamic;
        const censusBefore = { value: null };
        const dirty = { value: 0 };
        const inherited = { value: false };
        const parentChange = { value: ParentLayoutChange.none };
        let k = 0;
        while (k < plan.length) {
            const d = plan[k];
            const i = k;
            k += 1;
            if (d.key === PropKey.items || d.key === PropKey.key || d.key === PropKey.rowHeight) continue;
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
                v = this.eval$_$_$LocalScope(x, e.locals);
            }
            this.applyProp(e, i, d.key, v, false, dirty, inherited, parentChange, censusBefore);
        }
        if (dirty.value !== 0) {
            this.mark(e, dirty.value, parentChange.value);
        }
        if (censusBefore.value !== null) this.countPointerCensus(censusBefore.value, PointerCensus.of(e));
    },

    updateRowWithPatch(row, itemSlot, fields, changed) {
        const savedLocal = this.localPatchLocal;
        const savedFields = this.localPatchFields.slice();
        const savedWhole = copySlotSet(this.localPatchWhole);
        const savedRecords = copyRecords(this.localPatchRecords);
        this.localPatchRecords = [];
        if (fields != null) {
            this.localPatchLocal = itemSlot;
            this.localPatchFields = fields;
            this.localPatchWhole = new SlotSet();
        } else {
            this.localPatchLocal = -1;
        }
        const before = this.stats.evaluations;
        for (const c of row.children) this.update(c, changed, true);
        this.localPatchLocal = savedLocal;
        this.localPatchFields = savedFields;
        this.localPatchWhole = savedWhole;
        this.localPatchRecords = savedRecords;
        if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
        this.recomputeSubtree(row);
    },

    rowTemplate(id, node) {
        const cached = this.rowTemplates.get(id);
        if (cached !== undefined) return cached;
        const template = new RowTemplate();
        const limit = node.locals + 2;
        const scan = (x, depth) => {
            if (!(x >= 0 && x < this.exprs.length && depth < 16)) {
                for (let local = 0; local < limit; local++) template.reads.insert(local);
                return;
            }
            for (const instruction of this.exprs[x].code) {
                switch (instruction.$) {
                    case 'local': case 'localField': case 'localIndex': {
                        const local = instruction._0;
                        if (local >= 0 && local < limit) template.reads.insert(local);
                        break;
                    }
                    case 'each':
                        scan(instruction._1, depth + 1);
                        break;
                }
            }
        };
        const visit = childID => {
            const child = this.nodes[childID];
            if (child.kind === NodeKind.bind || child.kind === NodeKind.forEach) template.scoped = true;
            for (const prop of child.props) {
                if (prop.value.$ === 'expr') scan(prop.value._0, 0);
            }
            for (const grandchild of kids(child.children)) visit(grandchild);
        };
        for (const child of kids(node.children)) visit(child);
        this.rowTemplates.set(id, template);
        return template;
    },

    updateRowLocals(row, template, touched, changed, records = new SlotSet()) {
        if (!touched.intersects(template.reads)) {
            if (template.scoped && !touched.isEmpty) this.relocal$_$_$slots(row, row.scope, touched.slots);
            for (const c of row.children) this.update(c, changed, false);
            return false;
        }
        const savedLocal = this.localPatchLocal;
        const savedFields = this.localPatchFields.slice();
        const savedWhole = copySlotSet(this.localPatchWhole);
        const savedRecords = copyRecords(this.localPatchRecords);
        this.localPatchLocal = LoomRuntime.outerLocalsPatch;
        this.localPatchFields = [];
        if (records.isEmpty) {
            this.localPatchWhole = touched;
            this.localPatchRecords = [];
        } else {
            this.localPatchWhole = touched.subtracting(records);
        }
        for (const c of row.children) this.update(c, changed, true);
        this.localPatchLocal = savedLocal;
        this.localPatchFields = savedFields;
        this.localPatchWhole = savedWhole;
        this.localPatchRecords = savedRecords;
        return true;
    },

    recordLocalsKept(scope) {
        const kept = new SlotSet();
        for (const change of this.localPatchRecords) {
            if (change.local < scope.count && LazyEdit.identical(scope.get(change.local), change.old)) kept.insert(change.local);
        }
        return kept;
    },

    updateMatchedRow(row, template, locals, outer, changed) {
        const itemSlot = locals.length - 2;
        const scope = row.scope;
        if (!(itemSlot >= 0 && scope.count === locals.length && LazyEdit.same(scope.get(itemSlot), locals[itemSlot]))) {
            const rowChanged = scope.adopt(locals);
            for (const c of row.children) this.update(c, changed, rowChanged);
            return rowChanged;
        }
        const touched = outer.apply(scope);
        if (!LazyEdit.identical(scope.get(itemSlot), locals[itemSlot])) scope.set(itemSlot, locals[itemSlot]);
        if (!scope.get(itemSlot + 1).equals(locals[itemSlot + 1])) {
            scope.set(itemSlot + 1, locals[itemSlot + 1]);
            touched.insert(itemSlot + 1);
        }
        return this.updateRowLocals(row, template, touched, changed);
    },

    updateRowsForOuterLocals(e, base, changed) {
        const node = this.nodes[e.node];
        const outer = new OuterLocalChanges(this.rowLocals(e, node, Value.null, 0).slice(0, base));
        const template = this.rowTemplate(e.node, node);
        for (const row of e.children) {
            const before = this.stats.evaluations;
            if (row.kind === NodeKind.group && row.scope !== e.scope && row.scope.count >= base + 2) {
                const records = this.localPatchRecords.length === 0 ? new SlotSet() : this.recordLocalsKept(row.scope);
                this.updateRowLocals(row, template, outer.apply(row.scope), changed, records);
            } else {
                if (row.kind === NodeKind.group) row.scope.copyPrefix(e.scope, base);
                this.updateElement(row, changed, true, false);
            }
            if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
        }
    },

    applyLazyOps(e, node, batch, changed, localsChanged) {
        if (!(e.isLazy && e.offsetsValid && e.displayOrder == null && !localsChanged && !this.refreshing && !this.rowKeyNeedsEval(node)
            && !batch.rekeyedLists.has(e))) return false;
        const oldCount = batch.oldCount;
        if (!(oldCount > 0)) return false;
        const itemsValue = this.structuralValue(e, node, PropKey.items);
        if (itemsValue.k !== K.list || itemsValue.v.length === 0) return false;
        const items = itemsValue.v;
        const st = e.lazyState;
        if (!(st.lazyRows?.length === oldCount && st.rowHeights.length === oldCount && st.rowOffsets.length === oldCount)) return false;
        if (batch.structural && batch.ops.length * 2 > oldCount && batch.ops.length > 64) return false;

        const base = node.locals;
        const itemSlot = base;
        const indexSlot = base + 1;
        const otherChanged = !changed.isEmpty;

        if (!batch.structural) {
            this.applyStickyOps(e, node, items, batch, changed);
            const estimate = e.estimatedRowHeight > 0 ? e.estimatedRowHeight : 44;
            const rehint = (idx, item) => {
                const oldH = st.rowHeights[idx];
                const newH = this.hintedHeight(e, item);
                if (!sameBits(oldH, newH)) {
                    const oldEff = LayoutEngine.measured(oldH) ? oldH : estimate;
                    const newEff = LayoutEngine.measured(newH) ? newH : estimate;
                    st.setRowHeight(idx, newH);
                    if (oldEff !== newEff) {
                        e.reflowFrom = Math.min(e.reflowFrom, idx);
                        e.reflowThrough = Math.max(e.reflowThrough, idx);
                        this.mark(e, Dirty.layout);
                    }
                }
            };
            const op0 = batch.ops[0];
            if (batch.ops.length === 1 && op0.$ === 'update' && op0.at >= 0 && op0.at < oldCount) {
                const idx = op0.at, item = op0.item, fields = op0.changedFields;
                let touchedId = null;
                const row = st.lazyRows?.[idx] ?? null;
                if (row !== null) {
                    row.scope.set(itemSlot, item);
                    row.key = this.rowKey$_$scope$item(node, row.scope, item);
                    this.updateRowWithPatch(row, itemSlot, fields, changed);
                    if (otherChanged) touchedId = row;
                } else {
                    rehint(idx, item);
                }
                if (otherChanged) {
                    for (const r of e.children) {
                        if (r !== touchedId && r.subtreeDeps.intersects(changed)) {
                            const before = this.stats.evaluations;
                            this.updateElement(r, changed, false, false);
                            if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                        }
                    }
                }
                this.recomputeUp(e);
                return true;
            }

            const updatedFields = new Map();
            const updatedRows = [];
            for (const op of batch.ops) {
                if (!(op.$ === 'update' && op.at >= 0 && op.at < oldCount)) continue;
                const idx = op.at, item = op.item, fields = op.changedFields;
                const row = st.lazyRows?.[idx] ?? null;
                if (row !== null) {
                    row.scope.set(itemSlot, item);
                    row.key = this.rowKey$_$scope$item(node, row.scope, item);
                    if (updatedFields.has(row)) {
                        const existing = updatedFields.get(row);
                        if (existing !== null && fields != null) {
                            const merged = existing.slice();
                            for (const f of fields) if (!merged.includes(f)) merged.push(f);
                            updatedFields.set(row, merged);
                        } else {
                            updatedFields.set(row, null);
                        }
                    } else {
                        updatedFields.set(row, fields ?? null);
                        updatedRows.push(row);
                    }
                } else {
                    rehint(idx, item);
                }
            }
            for (const row of updatedRows) {
                const fields = updatedFields.get(row) ?? null;
                this.updateRowWithPatch(row, itemSlot, fields, changed);
            }
            if (otherChanged) {
                for (const row of e.children) {
                    if (!updatedFields.has(row) && row.subtreeDeps.intersects(changed)) {
                        const before = this.stats.evaluations;
                        this.updateElement(row, changed, false, false);
                        if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                    }
                }
            }
            this.recomputeUp(e);
            return true;
        }

        const oldSpan = e.realizedSpan;
        const oldFirst = oldSpan?.lowerBound ?? Int.max;
        const oldLast = oldSpan?.upperBound ?? -1;
        const estimate = e.estimatedRowHeight > 0 ? e.estimatedRowHeight : 44;

        const rowsOpt = st.lazyRows;
        st.lazyRows = null;
        if (rowsOpt == null) return false;
        let rows = rowsOpt.slice();
        let heights = st.rowHeights.slice();
        let offsets = st.rowOffsets.slice();
        st.rowHeights = [];
        st.rowOffsets = [];

        let dirtyLo = Int.max;
        let dirtyHi = -1;
        let shiftLo = Int.max;
        let shiftHi = -1;
        let insertedLo = Int.max;
        let insertedHi = -1;
        const removedStash = new Map();
        const updatedFields = new Map();
        const updatedRows = [];

        const noteRowUpdate = (row, fields) => {
            if (updatedFields.has(row)) {
                const existing = updatedFields.get(row);
                if (existing !== null && fields != null) {
                    const merged = existing.slice();
                    for (const f of fields) if (!merged.includes(f)) merged.push(f);
                    updatedFields.set(row, merged);
                } else {
                    updatedFields.set(row, null);
                }
            } else {
                updatedFields.set(row, fields ?? null);
                updatedRows.push(row);
            }
        };

        const recordRemoval = (idx, row, height) => {
            if (row != null) {
                const k = row.key.key;
                let bucket = removedStash.get(k);
                if (bucket === undefined) { bucket = []; removedStash.set(k, bucket); }
                bucket.push({ row, height });
            }
            if (dirtyHi >= idx) dirtyHi -= 1;
            dirtyLo = Math.min(dirtyLo, idx);
            dirtyHi = Math.max(dirtyHi, idx - 1);
            shiftLo = Math.min(shiftLo, idx);
            shiftHi = Int.max;
            if (insertedLo <= insertedHi) {
                if (idx < insertedLo) insertedLo -= 1;
                if (idx <= insertedHi) insertedHi -= 1;
            }
        };

        const recordInsertion = (idx, item) => {
            if (dirtyHi >= idx) dirtyHi += 1;
            dirtyLo = Math.min(dirtyLo, idx);
            dirtyHi = Math.max(dirtyHi, idx);
            shiftLo = Math.min(shiftLo, idx + 1);
            shiftHi = Int.max;
            if (removedStash.size !== 0) {
                const k = this.rowKey$_$locals$item(node, () => this.rowLocals(e, node, item, idx), item).key;
                const bucket = removedStash.get(k);
                if (bucket !== undefined && bucket.length !== 0) {
                    const match = bucket.shift();
                    if (bucket.length === 0) removedStash.delete(k);
                    match.row.scope.set(itemSlot, item);
                    shiftLo = Math.min(shiftLo, idx);
                    noteRowUpdate(match.row, null);
                    if (insertedLo <= insertedHi) {
                        if (idx <= insertedLo) insertedLo += 1;
                        if (idx <= insertedHi) insertedHi += 1;
                    }
                    return [match.row, match.height];
                }
            }
            if (insertedLo <= insertedHi) {
                if (idx <= insertedLo) insertedLo += 1;
                if (idx <= insertedHi) insertedHi += 1;
            }
            insertedLo = Math.min(insertedLo, idx);
            insertedHi = Math.max(insertedHi, idx);
            return [null, this.hintedHeight(e, item)];
        };

        const ops = batch.ops;
        let nextOp = 0;
        while (nextOp < ops.length) {
            const op = ops[nextOp];
            nextOp += 1;
            switch (op.$) {
                case 'remove': {
                    const idx = op.at;
                    recordRemoval(idx, rows[idx], heights[idx]);
                    let gap = new Range(idx, idx + 1);
                    while (nextOp < ops.length && ops[nextOp].$ === 'remove'
                        && ListGap.isWorthMoving(gap.lowerBound, ops[nextOp].at, rows.length - gap.count)) {
                        const next = ops[nextOp].at;
                        const position = next < gap.lowerBound ? next : next + gap.count;
                        recordRemoval(next, rows[position], heights[position]);
                        growGap(rows, gap, next, null);
                        growGap(heights, gap, next, 0);
                        growGap(offsets, gap, next, 0);
                        gap = new Range(next, next + gap.count + 1);
                        nextOp += 1;
                    }
                    rows.splice(gap.lowerBound, gap.count);
                    heights.splice(gap.lowerBound, gap.count);
                    offsets.splice(gap.lowerBound, gap.count);
                    break;
                }
                case 'insert': {
                    const idx = op.at, item = op.item;
                    const first = recordInsertion(idx, item);
                    const peek = nextOp < ops.length ? ops[nextOp] : null;
                    if (!(peek !== null && peek.$ === 'insert' && ListGap.isWorthMoving(idx + 1, peek.at, rows.length + 1))) {
                        rows.splice(idx, 0, first[0]);
                        heights.splice(idx, 0, first[1]);
                        offsets.splice(idx, 0, 0);
                        break;
                    }
                    const addedRows = [first[0]], addedHeights = [first[1]], indices = [idx];
                    let gapStart = idx + 1;
                    while (nextOp < ops.length && ops[nextOp].$ === 'insert'
                        && ListGap.isWorthMoving(gapStart, ops[nextOp].at, rows.length + indices.length)) {
                        const o = ops[nextOp];
                        const [row, height] = recordInsertion(o.at, o.item);
                        addedRows.push(row);
                        addedHeights.push(height);
                        indices.push(o.at);
                        gapStart = o.at + 1;
                        nextOp += 1;
                    }
                    insert$_$atEach$placeholder(rows, addedRows, indices, null);
                    insert$_$atEach$placeholder(heights, addedHeights, indices, 0);
                    insert$_$atEach$placeholder(offsets, repeating(0, indices.length), indices, 0);
                    break;
                }
                case 'move': {
                    const from = op.from, to = op.to;
                    const r = rows.splice(from, 1)[0] ?? null;
                    rows.splice(to, 0, r);
                    const h = heights.splice(from, 1)[0];
                    heights.splice(to, 0, h);
                    const o = offsets.splice(from, 1)[0];
                    offsets.splice(to, 0, o);
                    this.notePendingMove(new LoomLazyRowMove(e, op.key, r, o));
                    const lo = Math.min(from, to);
                    const hi = Math.max(from, to);
                    dirtyLo = Math.min(dirtyLo, lo);
                    dirtyHi = Math.max(dirtyHi, hi);
                    shiftLo = Math.min(shiftLo, lo);
                    shiftHi = Math.max(shiftHi, hi);
                    if (insertedLo <= insertedHi) {
                        if (from >= insertedLo && from <= insertedHi) {
                            insertedLo = Math.min(insertedLo, to);
                            insertedHi = Math.max(insertedHi, to);
                        } else {
                            if (from < insertedLo) insertedLo -= 1;
                            if (from <= insertedHi) insertedHi -= 1;
                            if (to <= insertedLo) insertedLo += 1;
                            if (to <= insertedHi) insertedHi += 1;
                        }
                    }
                    break;
                }
                case 'update': {
                    const idx = op.at, item = op.item;
                    const row = rows[idx] ?? null;
                    if (row !== null) {
                        row.scope.set(itemSlot, item);
                        row.key = this.rowKey$_$scope$item(node, row.scope, item);
                        noteRowUpdate(row, op.changedFields ?? null);
                    } else {
                        const oldH = heights[idx];
                        const newH = this.hintedHeight(e, item);
                        if (!sameBits(oldH, newH)) {
                            const oldEff = LayoutEngine.measured(oldH) ? oldH : estimate;
                            const newEff = LayoutEngine.measured(newH) ? newH : estimate;
                            heights[idx] = newH;
                            if (oldEff !== newEff) {
                                dirtyLo = Math.min(dirtyLo, idx);
                                dirtyHi = Math.max(dirtyHi, idx);
                            }
                        }
                    }
                    break;
                }
            }
        }

        const newCount = rows.length;
        st.lazyRows = rows;
        st.rowHeights = heights;
        st.rowOffsets = offsets;
        st.realizedKnown = false;

        if (removedStash.size !== 0) {
            const dead = new Set();
            for (const bucket of removedStash.values()) {
                for (const { row } of bucket) {
                    dead.add(row);
                    this.remove(row);
                }
            }
            const children = e.storedChildren.slice();
            let ci = 0;
            while (ci < children.length) {
                if (dead.has(children[ci])) {
                    children[ci] = children[children.length - 1];
                    children.pop();
                } else {
                    ci += 1;
                }
            }
            e.storedChildren = children;
        }

        if (e.children.length !== 0 && shiftLo <= shiftHi) {
            const hi = Math.min(shiftHi, newCount - 1);
            const smallShift = hi >= shiftLo && hi - shiftLo + 1 <= 4;
            const readsIndex = this.rowsReadIndex(e.node, node);
            const actionsReadIndex = !readsIndex && (smallShift || this.rowsActionsReadIndex(e.node, node));
            const stepCount = ops.length;
            let scanned = 0;
            const syncRow = idx => {
                const row = st.lazyRows?.[idx] ?? null;
                if (row === null) return;
                scanned += 1;
                if (row.scope.get(indexSlot).equals(Value.int(idx))) return;
                row.scope.set(indexSlot, Value.int(idx));
                if (readsIndex) {
                    noteRowUpdate(row, null);
                } else if (actionsReadIndex) {
                    this.relocal$_$_$count(row, row.scope, indexSlot + 1);
                }
            };
            if (hi >= shiftLo && hi - shiftLo + 1 <= e.children.length) {
                for (let idx = shiftLo; idx <= hi; idx++) syncRow(idx);
            } else {
                const bandLo = Math.max(0, Math.min(oldFirst, dirtyLo) - stepCount);
                const bandHi = Math.min(newCount - 1, Math.max(oldLast, dirtyHi) + stepCount);
                if (bandLo <= bandHi) {
                    for (let idx = bandLo; idx <= bandHi; idx++) syncRow(idx);
                }
                if (scanned < e.children.length) {
                    for (let idx = 0; idx < newCount; idx++) {
                        if (idx < bandLo || idx > bandHi) syncRow(idx);
                    }
                }
            }
        }

        for (const row of updatedRows) {
            if (row.parent !== e) continue;
            const fields = updatedFields.get(row) ?? null;
            this.updateRowWithPatch(row, itemSlot, fields, changed);
        }
        if (otherChanged) {
            for (const row of e.children) {
                if (!updatedFields.has(row) && row.subtreeDeps.intersects(changed)) {
                    const before = this.stats.evaluations;
                    this.updateElement(row, changed, false, false);
                    if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                }
            }
        }

        if (dirtyLo <= newCount) {
            e.requestReflow(dirtyLo, dirtyHi, newCount !== oldCount);
        }
        if (insertedLo <= insertedHi) {
            const span = e.realizedSpan;
            const firstMatched = span?.lowerBound ?? Int.max;
            const lastMatched = span?.upperBound ?? -1;
            const lower = Math.max(insertedLo, oldFirst === 0 ? 0 : firstMatched);
            const upper = Math.min(insertedHi, oldLast === oldCount - 1 ? Int.max : lastMatched);
            e.insertedSpan = lower <= upper ? new ClosedRange(lower, upper) : null;
        }
        this.applyStickyOps(e, node, items, batch, changed);
        this.mark(e, Dirty.children);
        this.recomputeUp(e);
        return true;
    },

    applyEagerOps(e, node, batch, changed, localsChanged) {
        if (!(!e.isLazy && e.displayOrder == null && !localsChanged && !this.refreshing && !this.rowKeyNeedsEval(node))) return false;
        if (!(e.children.length === batch.oldCount && (this.maximumElements === LoomRuntimeLimits.elements || !batch.structural))) return false;
        const itemsValue = this.structuralValue(e, node, PropKey.items);
        if (itemsValue.k !== K.list) return false;
        const items = itemsValue.v;
        if (belowApp(this) && items.length > this.eager(items, node, e.children.length).length) return false;

        const base = node.locals;
        const itemSlot = base;
        const indexSlot = base + 1;
        const otherChanged = !changed.isEmpty;

        if (!batch.structural) {
            const op0 = batch.ops[0];
            if (batch.ops.length === 1 && op0.$ === 'update' && op0.at >= 0 && op0.at < e.children.length) {
                const row = e.children[op0.at];
                row.scope.set(itemSlot, op0.item);
                row.key = this.rowKey$_$scope$item(node, row.scope, op0.item);
                this.updateRowWithPatch(row, itemSlot, op0.changedFields ?? null, changed);
                if (otherChanged) {
                    const touchedId = row;
                    for (const c of e.children) {
                        if (c !== touchedId && c.subtreeDeps.intersects(changed)) {
                            const before = this.stats.evaluations;
                            this.updateElement(c, changed, false, false);
                            if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                        }
                    }
                }
                this.recomputeUp(e);
                return true;
            }

            const updatedFields = new Map();
            const updatedRows = [];
            for (const op of batch.ops) {
                if (!(op.$ === 'update' && op.at >= 0 && op.at < e.children.length)) continue;
                const fields = op.changedFields ?? null;
                const row = e.children[op.at];
                row.scope.set(itemSlot, op.item);
                row.key = this.rowKey$_$scope$item(node, row.scope, op.item);
                if (updatedFields.has(row)) {
                    const existing = updatedFields.get(row);
                    if (existing !== null && fields !== null) {
                        const merged = existing.slice();
                        for (const f of fields) if (!merged.includes(f)) merged.push(f);
                        updatedFields.set(row, merged);
                    } else {
                        updatedFields.set(row, null);
                    }
                } else {
                    updatedFields.set(row, fields);
                    updatedRows.push(row);
                }
            }
            for (const row of updatedRows) {
                const fields = updatedFields.get(row) ?? null;
                this.updateRowWithPatch(row, itemSlot, fields, changed);
            }
            if (otherChanged) {
                for (const c of e.children) {
                    if (!updatedFields.has(c) && c.subtreeDeps.intersects(changed)) {
                        const before = this.stats.evaluations;
                        this.updateElement(c, changed, false, false);
                        if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                    }
                }
            }
            this.recomputeUp(e);
            return true;
        }

        const children = e.children.slice();
        const removedStash = new Map();
        const updatedFields = new Map();
        const insertedRows = new Set();
        const updatedRows = [];
        let shiftLo = Int.max;
        let shiftHi = -1;

        const noteRowUpdate = (row, fields) => {
            if (updatedFields.has(row)) {
                const existing = updatedFields.get(row);
                if (existing !== null && fields != null) {
                    const merged = existing.slice();
                    for (const f of fields) if (!merged.includes(f)) merged.push(f);
                    updatedFields.set(row, merged);
                } else {
                    updatedFields.set(row, null);
                }
            } else {
                updatedFields.set(row, fields ?? null);
                updatedRows.push(row);
            }
        };

        for (const op of batch.ops) {
            switch (op.$) {
                case 'remove': {
                    const idx = op.at;
                    const row = children.splice(idx, 1)[0];
                    const k = row.key.key;
                    let bucket = removedStash.get(k);
                    if (bucket === undefined) { bucket = []; removedStash.set(k, bucket); }
                    bucket.push(row);
                    shiftLo = Math.min(shiftLo, idx);
                    shiftHi = Int.max;
                    break;
                }
                case 'insert': {
                    const idx = op.at, item = op.item;
                    shiftLo = Math.min(shiftLo, idx + 1);
                    shiftHi = Int.max;
                    let matched = null;
                    if (removedStash.size !== 0) {
                        const k = this.rowKey$_$locals$item(node, () => this.rowLocals(e, node, item, idx), item).key;
                        const bucket = removedStash.get(k);
                        if (bucket !== undefined && bucket.length !== 0) {
                            matched = bucket.shift();
                            if (bucket.length === 0) removedStash.delete(k);
                        }
                    }
                    if (matched !== null) {
                        const row = matched;
                        row.scope.set(itemSlot, item);
                        children.splice(idx, 0, row);
                        shiftLo = Math.min(shiftLo, idx);
                        noteRowUpdate(row, null);
                    } else {
                        const savedLocal = this.localPatchLocal;
                        this.localPatchLocal = -1;
                        const row = this.makeRow(e, node, item, idx);
                        this.localPatchLocal = savedLocal;
                        children.splice(idx, 0, row);
                        insertedRows.add(row);
                    }
                    break;
                }
                case 'move': {
                    const moved = children.splice(op.from, 1)[0];
                    children.splice(op.to, 0, moved);
                    shiftLo = Math.min(shiftLo, Math.min(op.from, op.to));
                    shiftHi = Math.max(shiftHi, Math.max(op.from, op.to));
                    break;
                }
                case 'update': {
                    const row = children[op.at];
                    row.scope.set(itemSlot, op.item);
                    row.key = this.rowKey$_$scope$item(node, row.scope, op.item);
                    noteRowUpdate(row, op.changedFields ?? null);
                    break;
                }
            }
        }

        for (const bucket of removedStash.values()) {
            for (const row of bucket) this.remove(row);
        }

        if (shiftLo <= shiftHi && children.length !== 0) {
            const hi = Math.min(shiftHi, children.length - 1);
            const smallShift = hi >= shiftLo && hi - shiftLo + 1 <= 4;
            const readsIndex = this.rowsReadIndex(e.node, node);
            const actionsReadIndex = !readsIndex && (smallShift || this.rowsActionsReadIndex(e.node, node));
            if (shiftLo <= hi) {
                for (let idx = shiftLo; idx <= hi; idx++) {
                    const row = children[idx];
                    if (row.scope.get(indexSlot).equals(Value.int(idx))) continue;
                    row.scope.set(indexSlot, Value.int(idx));
                    if (readsIndex) {
                        noteRowUpdate(row, null);
                    } else if (actionsReadIndex) {
                        this.relocal$_$_$count(row, row.scope, indexSlot + 1);
                    }
                }
            }
        }

        e.children = children;
        for (const row of updatedRows) {
            if (row.parent !== e) continue;
            const earlierValueChanges = this.valueChanges.length;
            this.updateRowWithPatch(row, itemSlot, updatedFields.get(row) ?? null, changed);
            if (insertedRows.has(row)) this.valueChanges.splice(earlierValueChanges);
        }
        if (otherChanged) {
            for (const row of e.children) {
                if (!updatedFields.has(row) && row.subtreeDeps.intersects(changed) && !insertedRows.has(row)) {
                    const before = this.stats.evaluations;
                    this.updateElement(row, changed, false, false);
                    if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                }
            }
        }
        this.mark(e, Dirty.children);
        this.recomputeUp(e);
        return true;
    },

    reconcileLazy(e, node, items, changed, refreshHints) {
        const old = new RowKeyQueues(e.children.length);
        let reusableCount = 0;
        let oldFirst = Int.max, oldLast = -1;
        const oldCount = e.rowCount;
        const lazy = e.lazyRows ?? [];
        const oldHeights = e.rowHeights;
        for (let i = 0; i < lazy.length; i++) {
            const row = lazy[i] ?? null;
            if (row !== null) {
                old.append(row.key, [row, oldHeights[i]]);
                reusableCount += 1;
                oldFirst = Math.min(oldFirst, i);
                oldLast = i;
            }
        }
        const rows = repeating(null, items.length);
        const heights = this.hintedHeights(e, items).slice();
        const children = [];
        if (!old.isEmpty) {
            let inserted = false;
            let firstMatched = Int.max, lastMatched = -1;
            const locals = this.rowLocals(e, node, Value.null, 0);
            const itemSlot = locals.length - 2;
            const outer = new OuterLocalChanges(locals.slice(0, itemSlot));
            const template = this.rowTemplate(e.node, node);
            for (let i = 0; i < items.length; i++) {
                const item = items[i];
                locals[itemSlot] = item;
                locals[itemSlot + 1] = Value.int(i);
                const key = this.rowKey$_$locals$item(node, locals, item);
                const index = old.popFirst(key);
                if (index == null) {
                    inserted = true;
                    continue;
                }
                const [row, h] = old.payloads[index];
                const before = this.stats.evaluations;
                const rowChanged = this.updateMatchedRow(row, template, locals, outer, changed);
                if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                this.recomputeSubtree(row);
                rows[i] = row;
                if ((!refreshHints && !rowChanged) || !this.hasHeightHint(e)) heights[i] = rowChanged ? 0 : h;
                children.push(row);
                firstMatched = Math.min(firstMatched, i);
                lastMatched = i;
                if (children.length === reusableCount && i + 1 < items.length
                    && (node.prop(PropKey.key) == null || ListKeyExtractor.pure(node, this.exprs) != null)) {
                    inserted = true;
                    break;
                }
            }
            if (inserted) {
                const lower = oldFirst === 0 ? 0 : firstMatched;
                const upper = oldLast === oldCount - 1 ? Int.max : lastMatched;
                e.insertedSpan = lower <= upper ? new ClosedRange(lower, upper) : null;
            }
        }
        old.forEachRemaining(payload => { this.remove(payload[0]); });
        e.lazyRows = rows;
        e.rowHeights = heights;
        e.children = children;
        e.offsetsValid = false;
        if (items.length === 0) this.discardParkedLazyRows$_(e);
        this.refreshSticky(e, node, items);
        this.mark(e, Dirty.children);
    },

    requiredBindings(node, expressions, first) {
        const required = [];
        for (let index = node.props.length - 1; index >= 0; index--) {
            const local = node.locals + index;
            let reads = false;
            for (let k = first; k < expressions.length; k++) {
                if (this.expressionReadsLocal(expressions[k], local)) { reads = true; break; }
            }
            if (reads) {
                required.push(index);
                const pv = node.props[index].value;
                if (pv.$ === 'expr') expressions.push(pv._0);
            }
        }
        return required.reverse();
    },

    appendBindings(nd, required, bound) {
        const base = nd.locals;
        for (const index of required) {
            while (bound.length < base + index) bound.push(Value.null);
            const pv = nd.props[index].value;
            switch (pv.$) {
                case 'expr': bound.push(this.eval$_$_$Array(pv._0, bound)); break;
                case 'constant': bound.push(pv._0); break;
                default: bound.push(Value.null);
            }
        }
    },

    boundLocals(nd, locals, required) {
        if (required.length === 0) return locals;
        const base = nd.locals;
        const bound = locals.slice(0, base);
        this.appendBindings(nd, required, bound);
        return bound;
    },

    stickyTemplate(id, node) {
        const cached = this.stickyTemplates.get(id);
        if (cached !== undefined) return cached;
        const template = new StickyTemplate();
        const note = prop => {
            if (prop == null || prop.$ !== 'expr') return;
            template.expressions.push(prop._0);
        };
        const visit = childID => {
            const child = this.nodes[childID];
            if (child.kind === NodeKind.conditional || child.kind === NodeKind.group || child.kind === NodeKind.bind) {
                const first = template.expressions.length;
                let hasHeaders = false;
                for (const branch of kids(child.children)) {
                    if (visit(branch)) hasHeaders = true;
                }
                if (!hasHeaders) {
                    if (child.kind === NodeKind.conditional) this.headerlessConditionals.add(childID);
                    return false;
                }
                if (child.kind === NodeKind.conditional) note(child.prop(PropKey.condition));
                if (child.kind === NodeKind.bind) {
                    this.headerBindings.set(childID, this.requiredBindings(child, template.expressions, first));
                }
                return true;
            }
            const sticky = child.prop(PropKey.sticky);
            const section = child.prop(PropKey.section);
            if (sticky != null) template.hasSticky = true;
            if (section != null) template.hasSection = true;
            note(sticky);
            note(section);
            return sticky != null || section != null;
        };
        for (const child of kids(node.children)) visit(child);
        for (const x of template.expressions) {
            template.deps.formUnion(this.exprs[x].deps);
            template.readsIndex = template.readsIndex || this.expressionReadsLocal(x, node.locals + 1);
        }
        if (template.readsIndex) template.neighbours = this.stickyNeighbours(id, node, template.expressions);
        this.stickyTemplates.set(id, template);
        return template;
    },

    stickyNeighbours(id, node, expressions) {
        const target = this.forEachBinding(id)?.target ?? null;
        if (target === null) return null;
        const neighbours = new StickyNeighbours();
        for (const x of expressions) {
            const reach = this.neighbourReach(this.exprs[x].code, target, node.locals + 1);
            if (reach === null) return null;
            neighbours.reach = Math.max(neighbours.reach, reach);
            neighbours.otherDeps.formUnion(this.exprs[x].deps.subtracting(new SlotSet(target.slot)));
        }
        return neighbours;
    },

    neighbourReach(code, target, index) {
        const jumps = new Set();
        for (const instruction of code) {
            switch (instruction.$) {
                case 'jump': case 'jumpIfFalse': jumps.add(instruction._0); break;
                case 'shortCircuit': jumps.add(instruction._1); break;
                case 'push': case 'slot': case 'local': case 'field': case 'index': case 'unary': case 'binary': case 'call': case 'concat': break;
                default: return null;
            }
        }
        let reach = 0;
        let at = 0;
        while (at < code.length) {
            const start = at;
            const instruction = code[at];
            if (instruction.$ === 'slot' && instruction._0 === target.slot) {
                at += 1;
                if (target.field != null) {
                    if (!(at < code.length && code[at].$ === 'field' && code[at]._0.name === target.field)) return null;
                    at += 1;
                }
                if (!(at + 1 < code.length && code[at].$ === 'local' && code[at]._0 === index)) return null;
                at += 1;
                if (code[at].$ === 'index') {
                    at += 1;
                } else {
                    if (!(at + 2 < code.length)) return null;
                    const push = code[at], binary = code[at + 1], subscript = code[at + 2];
                    if (!(push.$ === 'push' && push._0.k === K.int && push._0.v >= -8 && push._0.v <= 8)) return null;
                    if (!(binary.$ === 'binary' && (binary._0 === BinaryOp.add || binary._0 === BinaryOp.sub))) return null;
                    if (subscript.$ !== 'index') return null;
                    reach = Math.max(reach, Math.abs(push._0.v));
                    at += 3;
                }
            } else if (instruction.$ === 'local' && instruction._0 === index) {
                if (!(at + 2 < code.length)) return null;
                const push = code[at + 1], binary = code[at + 2];
                if (!(push.$ === 'push' && push._0.k === K.int && push._0.v === 0)) return null;
                if (!(binary.$ === 'binary' && (binary._0 === BinaryOp.eq || binary._0 === BinaryOp.ne))) return null;
                at += 3;
            } else {
                at += 1;
            }
            if (at - start > 1) {
                for (let j = start + 1; j < at; j++) if (jumps.has(j)) return null;
            }
        }
        return reach;
    },

    stickyInputsChanged(e, node, changed) {
        const template = this.stickyTemplate(e.node, node);
        return template.deps.intersects(changed) && template.expressions.some(x => this.affected(this.exprs[x], x, changed));
    },

    revealRowField(node) {
        const children = kids(node.children);
        if (children.length !== 1) return null;
        const row = this.nodes[children[0]];
        const idProp = row.prop(PropKey.id);
        if (idProp == null || idProp.$ !== 'expr') return null;
        const expression = idProp._0;
        if (!(expression >= 0 && expression < this.exprs.length)) return null;
        const fast = this.exprs[expression].fast;
        if (!(fast.$ === 'operand' && fast._0.$ === 'localField' && fast._0._0 === node.locals)) return null;
        const field = fast._0._1;

        let remaining = 128;
        const hasSingleID = (n, depth) => {
            if (!(remaining > 0 && depth < 32 && (depth === 0 || n.prop(PropKey.id) == null))) return false;
            switch (n.kind) {
                case NodeKind.conditional: case NodeKind.forEach: case NodeKind.bind: case NodeKind.fits:
                    return false;
            }
            remaining -= 1;
            return kids(n.children).every(c => hasSingleID(this.nodes[c], depth + 1));
        };
        return hasSingleID(row, 0) ? field : null;
    },

    makeRevealRowOffsets(items, field) {
        const offsets = new Map();
        for (let index = 0; index < items.length; index++) {
            const item = items[index];
            if (item.k !== K.record) return null;
            const value = field.read(item.v);
            if (value.k === K.list || value.k === K.record) return null;
            const key = value.text;
            if (offsets.has(key)) return null;
            offsets.set(key, index);
        }
        return offsets;
    },

    revealRowOffsets(list, node, items) {
        if (!(this.trust === LoomTrust.app && !this.running && !this.hasLazyRowResources && !this.hasFlushListOps
            && this.pendingListOps.size === 0 && list.displayOrder == null && items.length >= 256 && items.length <= 65536)) return null;
        const lookup = list.revealRowLookup ?? null;
        if (lookup === null) {
            const field = this.revealRowField(node);
            list.revealRowLookup = field !== null ? RevealRowLookup.candidate(field) : RevealRowLookup.unavailable;
            return null;
        }
        switch (lookup.$) {
            case 'indexed':
                return lookup._0;
            case 'candidate': {
                const offsets = this.makeRevealRowOffsets(items, lookup._0);
                list.revealRowLookup = offsets !== null ? RevealRowLookup.indexed(offsets) : RevealRowLookup.unavailable;
                return offsets;
            }
            default:
                return null;
        }
    },

    revealPlans(children, resolveBindings) {
        const expressions = [];
        const note = prop => {
            if (prop != null && prop.$ === 'expr') expressions.push(prop._0);
        };
        const plan = (i, depth) => {
            if (!(depth < 32)) return RevealPlan.none;
            const node = this.nodes[i];
            const first = expressions.length;
            const children = kids(node.children).map(c => plan(c, depth + 1));
            const hasIDs = children.some(c => c.$ !== 'none');
            switch (node.kind) {
                case NodeKind.conditional: {
                    if (!hasIDs) return RevealPlan.none;
                    const condition = node.prop(PropKey.condition);
                    note(condition);
                    return RevealPlan.conditional(condition, children);
                }
                case NodeKind.forEach: {
                    if (!hasIDs) return RevealPlan.none;
                    const items = node.prop(PropKey.items);
                    note(items);
                    return RevealPlan.loop(i, items, children);
                }
                case NodeKind.bind: {
                    if (!hasIDs) return RevealPlan.none;
                    if (!resolveBindings) return RevealPlan.view(null, children);
                    const required = this.requiredBindings(node, expressions, first);
                    if (required.length === 0 && children.length === 1) return children[0];
                    return RevealPlan.bind(i, required, children);
                }
                default: {
                    const id = node.prop(PropKey.id);
                    if (!(id != null || hasIDs)) return RevealPlan.none;
                    note(id);
                    return RevealPlan.view(id, children);
                }
            }
        };
        const out = [];
        for (const child of kids(children)) {
            const result = plan(child, 0);
            if (result.$ !== 'none') out.push(result);
        }
        return out;
    },

    realizeRow(id, only = null) {
        if (this.isPreparingLazyRowResource) return null;
        const carries = (plan, locals) => {
            switch (plan.$) {
                case 'conditional': {
                    const condition = plan._0, children = plan._1;
                    let cond;
                    if (condition != null && condition.$ === 'constant') cond = condition._0;
                    else if (condition != null && condition.$ === 'expr') cond = this.eval$_$_$Array(condition._0, locals);
                    else cond = Value.null;
                    const branch = cond.isTruthy ? 0 : 1;
                    return branch < children.length && carries(children[branch], locals);
                }
                case 'bind': {
                    const i = plan._0, required = plan._1, children = plan._2;
                    const nd = this.nodes[i];
                    const saved = locals.length;
                    if (saved > nd.locals) {
                        const bound = this.boundLocals(nd, locals, required);
                        return children.some(c => carries(c, bound));
                    }
                    this.appendBindings(nd, required, locals);
                    const found = children.some(c => carries(c, locals));
                    locals.length = saved;
                    return found;
                }
                case 'loop': {
                    const i = plan._0, items = plan._1, children = plan._2;
                    const base = this.nodes[i].locals;
                    const row = locals.slice(0, base);
                    while (row.length < base + 2) row.push(Value.null);
                    let list;
                    if (items != null && items.$ === 'constant') list = items._0;
                    else if (items != null && items.$ === 'expr') list = this.eval$_$_$Array(items._0, row);
                    else return false;
                    const count = this.itemCount$of(list);
                    for (let index = 0; index < count; index++) {
                        row[base] = this.item(list, index) ?? Value.null;
                        row[base + 1] = Value.int(index);
                        if (children.some(c => carries(c, row))) return true;
                    }
                    return false;
                }
                case 'view': {
                    const prop = plan._0, children = plan._1;
                    if (prop != null && prop.$ === 'constant') {
                        if (prop._0.text === id) return true;
                    } else if (prop != null && prop.$ === 'expr') {
                        if (this.eval$_$_$Array(prop._0, locals).text === id) return true;
                    }
                    return children.some(c => carries(c, locals));
                }
                default:
                    return false;
            }
        };
        const lists = only != null
            ? (only.isLazy ? [only] : this.lazyForEaches.filter(fe => {
                for (let x = fe; x != null; x = x.parent) if (x === only) return true;
                return false;
            }))
            : null;
        const candidates = lists ?? this.lazyForEaches;
        const unshown = candidates.filter(fe => fe.isInactiveAlternative);
        const ordered = unshown.length === 0 ? candidates : candidates.filter(fe => !fe.isInactiveAlternative).concat(unshown);
        for (const fe of ordered) {
            const rows = fe.lazyRows;
            if (rows == null) continue;
            const node = this.nodes[fe.node];
            const items = this.forEachItems(fe, node);
            if (items.length !== rows.length) continue;
            const offsets = this.revealRowOffsets(fe, node, items);
            if (offsets !== null) {
                const index = offsets.get(id);
                if (index !== undefined && index >= 0 && index < rows.length && (rows[index] ?? null) === null) return this.realize(fe, index);
                continue;
            }
            if (items.length === 0) continue;
            const resolveBindings = (this.lazyRowResources?.bindings.get(fe) ?? null) === null;
            const plans = this.revealPlans(node.children, resolveBindings);
            if (plans.length === 0) continue;
            const locals = this.rowLocals(fe, node, Value.null, 0);
            const itemSlot = locals.length - 2;
            for (let i = 0; i < items.length; i++) {
                if ((rows[i] ?? null) !== null) continue;
                locals[itemSlot] = items[i];
                locals[itemSlot + 1] = Value.int(i);
                if (plans.some(p => carries(p, locals))) return this.realize(fe, i);
            }
        }
        return null;
    },

    stickyValue(i, locals, key = PropKey.sticky) {
        const value = p => {
            if (p != null && p.$ === 'constant') return p._0;
            if (p != null && p.$ === 'expr') return this.eval$_$_$Array(p._0, locals);
            return Value.null;
        };
        let current = i;
        while (true) {
            const nd = this.nodes[current];
            switch (nd.kind) {
                case NodeKind.conditional: {
                    if (this.headerlessConditionals.has(current)) return null;
                    const children = kids(nd.children);
                    const branch = value(nd.prop(PropKey.condition)).isTruthy
                        ? (children.length > 0 ? children[0] : null)
                        : (children.length > 1 ? children[1] : null);
                    if (branch === null) return null;
                    current = branch;
                    break;
                }
                case NodeKind.bind: {
                    const required = this.headerBindings.get(current);
                    if (required === undefined) return null;
                    const bound = this.boundLocals(nd, locals, required);
                    for (const child of kids(nd.children)) {
                        const v = this.stickyValue(child, bound, key);
                        if (v !== null) return v;
                    }
                    return null;
                }
                case NodeKind.group: {
                    for (const c of kids(nd.children)) {
                        const v = this.stickyValue(c, locals, key);
                        if (v !== null) return v;
                    }
                    return null;
                }
                default: {
                    const p = nd.prop(key);
                    if (p == null) return null;
                    return value(p);
                }
            }
        }
    },

    noteStickyRow(node, template, index, locals, rows) {
        const children = kids(node.children);
        if (template.hasSticky) {
            for (const child of children) {
                const value = this.stickyValue(child, locals);
                if (value === null) continue;
                if (value.isTruthy) {
                    rows.appendHeader(index, value);
                    return;
                }
                break;
            }
        }
        if (!template.hasSection) return;
        for (const child of children) {
            const value = this.stickyValue(child, locals, PropKey.section);
            if (value === null) continue;
            if (value.isTruthy) rows.sections.push(index);
            break;
        }
    },

    directHeaderField(node, template) {
        const children = kids(node.children);
        if (!(children.length === 1 && template.hasSticky !== template.hasSection)) return null;
        const child = this.nodes[children[0]];
        switch (child.kind) {
            case NodeKind.conditional: case NodeKind.bind: case NodeKind.group: return null;
            default: return this.directRowField(node, child.prop(template.hasSticky ? PropKey.sticky : PropKey.section));
        }
    },

    singleHeaderIndex(node) {
        let index = null;
        for (const id of kids(node.children)) {
            const child = this.nodes[id];
            switch (child.kind) {
                case NodeKind.conditional: {
                    const condition = child.prop(PropKey.condition);
                    if (!(index === null && kids(child.children).length === 1 && condition != null && condition.$ === 'expr')) return null;
                    const fast = this.exprs[condition._0].fast;
                    if (fast.$ !== 'binary' || fast._2 !== BinaryOp.eq) return null;
                    const a = fast._0, b = fast._1;
                    let slot, value;
                    if (a.$ === 'local' && b.$ === 'constant' && b._0.k === K.int) {
                        slot = a._0;
                        value = b._0.v;
                    } else if (a.$ === 'constant' && a._0.k === K.int && b.$ === 'local') {
                        slot = b._0;
                        value = a._0.v;
                    } else {
                        return null;
                    }
                    if (slot !== node.locals + 1) return null;
                    index = value;
                    break;
                }
                case NodeKind.bind: case NodeKind.group: return null;
                default:
                    if (child.prop(PropKey.sticky) != null || child.prop(PropKey.section) != null) return null;
            }
        }
        return index;
    },

    stickyRows(e, node, items, range) {
        const template = this.stickyTemplate(e.node, node);
        const rows = new StickyRows();
        const field = this.directHeaderField(node, template);
        if (field !== null) {
            for (let index = range.lowerBound; index < range.upperBound; index++) {
                const value = this.rowFieldValue(items[index], field);
                if (!value.isTruthy) continue;
                if (template.hasSticky) {
                    rows.appendHeader(index, value);
                } else {
                    rows.sections.push(index);
                }
            }
            return rows;
        }
        if (template.readsIndex && this.trust === LoomTrust.app && this.profiler == null) {
            const index = this.singleHeaderIndex(node);
            if (index !== null) {
                if (range.contains(index)) {
                    const locals = this.rowLocals(e, node, items[index], index);
                    this.noteStickyRow(node, template, index, locals, rows);
                }
                return rows;
            }
        }
        const locals = this.rowLocals(e, node, Value.null, 0);
        const itemSlot = locals.length - 2;
        for (let index = range.lowerBound; index < range.upperBound; index++) {
            locals[itemSlot] = items[index];
            locals[itemSlot + 1] = Value.int(index);
            this.noteStickyRow(node, template, index, locals, rows);
        }
        return rows;
    },

    setStickyRows(rows, e) {
        e.stickyRows = rows.sticky.length === 0 && rows.sections.length !== 0 ? null : rows.sticky;
        e.sectionRows = rows.sections;
        e.fixedStickyRows = rows.fixed;
    },

    refreshSticky(e, node, items) {
        if (!this.stickyTemplate(e.node, node).hasHeaders) return;
        this.setStickyRows(this.stickyRows(e, node, items, new Range(0, items.length)), e);
    },

    updateSticky(e, index, structural = false, update) {
        if (structural && !e.isLazyGrid) {
            update();
            return;
        }
        const oldSections = e.sectionRows;
        const oldSticky = e.stickyRows;
        const oldFixed = e.stickyFixed;
        update();
        if (!eq(e.sectionRows ?? null, oldSections ?? null)) {
            for (const row of e.children) row.invalidateLayout();
            e.reflowFrom = Math.min(e.reflowFrom, index);
            e.reflowThrough = Int.max;
            this.mark(e, Dirty.layout);
        } else if (!eq(e.stickyRows ?? null, oldSticky ?? null) || e.stickyFixed !== oldFixed) {
            this.mark(e, Dirty.paint);
        }
    },

    applyStickyOps(e, node, items, batch, changed) {
        const sections = e.sectionRows;
        if (sections == null) return;
        const template = this.stickyTemplate(e.node, node);
        let edited = null;
        if (this.stickyInputsChanged(e, node, changed) || (batch.structural && template.readsIndex)) {
            const neighbours = template.neighbours;
            if (neighbours != null && !neighbours.otherDeps.intersects(changed)) {
                edited = new EditedRows(neighbours.reach);
            }
        } else {
            edited = new EditedRows(0);
        }
        if (edited === null) {
            this.updateSticky(e, 0, batch.structural, () => { this.refreshSticky(e, node, items); });
            return;
        }

        const rows = new StickyRows(e.stickyRows ?? [], sections, e.fixedStickyRows);
        const locals = this.rowLocals(e, node, Value.null, 0);
        const itemSlot = locals.length - 2;
        let first = Int.max;
        const appendHeader = (index, item, group, position) => {
            locals[itemSlot] = item;
            locals[itemSlot + 1] = Value.int(index);
            this.noteStickyRow(node, template, position, locals, group);
        };
        const ops = batch.ops;
        let nextOp = 0;
        while (nextOp < ops.length) {
            const op = ops[nextOp];
            nextOp += 1;
            switch (op.$) {
                case 'insert': {
                    const index = op.at;
                    const inserted = new StickyRows();
                    appendHeader(index, op.item, inserted, index);
                    let end = index + 1;
                    let prepending = false;
                    while (nextOp < ops.length && ops[nextOp].$ === 'insert') {
                        const next = ops[nextOp].at;
                        if (end === index + 1) prepending = next === index;
                        if (next !== (prepending ? index : end)) break;
                        appendHeader(next, ops[nextOp].item, inserted, end);
                        end += 1;
                        nextOp += 1;
                    }
                    if (prepending) inserted.reverse(new Range(index, end));
                    rows.replace(new Range(index, index), inserted, end);
                    edited.replace(new Range(index, index), end);
                    first = Math.min(first, index);
                    break;
                }
                case 'remove': {
                    const index = op.at;
                    let lower = index, upper = index + 1;
                    while (nextOp < ops.length && ops[nextOp].$ === 'remove') {
                        const next = ops[nextOp].at;
                        if (next === lower) upper += 1;
                        else if (next === lower - 1) lower -= 1;
                        else break;
                        nextOp += 1;
                    }
                    rows.replace(new Range(lower, upper), new StickyRows(), lower);
                    edited.replace(new Range(lower, upper), lower);
                    first = Math.min(first, lower);
                    break;
                }
                case 'move': {
                    const from = op.from, to = op.to;
                    rows.move(from, to);
                    edited.replace(new Range(from, from + 1), from);
                    edited.replace(new Range(to, to), to + 1);
                    first = Math.min(first, from, to);
                    break;
                }
                case 'update': {
                    const index = op.at;
                    const updated = new StickyRows();
                    appendHeader(index, op.item, updated, index);
                    rows.replace(new Range(index, index + 1), updated, index + 1);
                    edited.replace(new Range(index, index + 1), index + 1);
                    first = Math.min(first, index);
                    break;
                }
            }
        }
        for (const range of edited.neighbourhoods(items.length)) {
            rows.replace(range, this.stickyRows(e, node, items, range), range.upperBound);
            first = Math.min(first, range.lowerBound);
        }
        this.updateSticky(e, first, batch.structural, () => { this.setStickyRows(rows, e); });
    },

    patchSticky(e, node, items, previous, edit, reach, updateHeight) {
        const sections = e.sectionRows;
        if (sections == null) return;
        const template = this.stickyTemplate(e.node, node);
        const p = edit.start, oldEnd = edit.oldEnd, newEnd = edit.newEnd;
        const rows = new StickyRows(e.stickyRows ?? [], sections, e.fixedStickyRows);
        let first = p;
        if (reach > 0) {
            const edited = new EditedRows(reach);
            if (p < oldEnd || p < newEnd) {
                rows.replace(new Range(p, oldEnd), new StickyRows(), newEnd);
                edited.replace(new Range(p, oldEnd), newEnd);
            }
            edit.forEachAlignedChange(previous, items, j => {
                first = Math.min(first, j);
                edited.replace(new Range(j, j + 1), j + 1);
                updateHeight(j);
            });
            for (const range of edited.neighbourhoods(items.length)) {
                rows.replace(range, this.stickyRows(e, node, items, range), range.upperBound);
                first = Math.min(first, range.lowerBound);
            }
        } else {
            rows.replace(new Range(p, oldEnd), this.stickyRows(e, node, items, new Range(p, newEnd)), newEnd);
            const locals = this.rowLocals(e, node, Value.null, 0);
            const itemSlot = locals.length - 2;
            edit.forEachAlignedChange(previous, items, j => {
                first = Math.min(first, j);
                locals[itemSlot] = items[j];
                locals[itemSlot + 1] = Value.int(j);
                const header = new StickyRows();
                this.noteStickyRow(node, template, j, locals, header);
                rows.replace(new Range(j, j + 1), header, j + 1);
                updateHeight(j);
            });
        }
        this.updateSticky(e, first, true, () => { this.setStickyRows(rows, e); });
    },

    reconcileLazyEdit(e, node, items, previous, changed, localsChanged, precomputed = null) {
        const m = previous.length, n = items.length;
        if (!(m > 0 && n > 0 && e.rowCount === m && e.rowHeights.length === m && e.rowOffsets.length === m && e.offsetsValid)) return false;
        const edit = precomputed ?? LazyEdit.find(previous, items);
        const p = edit.start, oldEnd = edit.oldEnd, newEnd = edit.newEnd;
        const delta = n - m;
        const base = node.locals;
        const itemSlot = base, indexSlot = base + 1;
        const outer = this.rowLocals(e, node, Value.null, 0).slice(0, base);
        const outerChanges = new OuterLocalChanges(outer);
        const template = this.rowTemplate(e.node, node);
        const keyNeedsEval = this.rowKeyNeedsEval(node);
        const kept = [];
        const middle = new RowKeyQueues(Math.max(0, Math.min(e.children.length, oldEnd - p)));
        let oldFirst = Int.max, oldLast = -1;
        const locals = this.rowLocals(e, node, Value.null, 0);
        for (const row of e.children) {
            if (row.locals.count !== indexSlot + 1) return false;
            const i = row.locals.get(indexSlot).asInt;
            if (i === null || !(i >= 0 && i < m) || (e.lazyRows?.[i] ?? null) !== row) return false;
            oldFirst = Math.min(oldFirst, i);
            oldLast = Math.max(oldLast, i);
            if (i >= p && i < oldEnd) {
                middle.append(row.key, [row, i]);
                continue;
            }
            const j = i < p ? i : i + delta;
            if (!(j >= 0 && j < n)) return false;
            if (keyNeedsEval || !LazyEdit.same(row.locals.get(itemSlot), items[j])) {
                locals[itemSlot] = items[j];
                locals[indexSlot] = Value.int(j);
                if (!this.rowKey$_$locals$item(node, locals, items[j]).equals(row.key)) return false;
            }
            kept.push([row, i, j]);
        }
        const middleRows = repeating(null, newEnd - p);
        const middleHeights = repeating(0, newEnd - p);
        let inserted = false;
        if (newEnd > p) {
            if (middle.isEmpty) {
                inserted = true;
                if (this.hasHeightHint(e)) {
                    for (let j = p; j < newEnd; j++) middleHeights[j - p] = this.hintedHeight(e, items[j]);
                }
            } else {
                for (let j = p; j < newEnd; j++) {
                    locals[itemSlot] = items[j];
                    locals[indexSlot] = Value.int(j);
                    const key = this.rowKey$_$locals$item(node, locals, items[j]);
                    const index = middle.popFirst(key);
                    if (index == null) {
                        inserted = true;
                        middleHeights[j - p] = this.hintedHeight(e, items[j]);
                        continue;
                    }
                    const [row, i] = middle.payloads[index];
                    kept.push([row, i, j]);
                    middleRows[j - p] = row;
                    const hinted = this.hasHeightHint(e) && !LazyEdit.same(row.locals.get(itemSlot), items[j]) ? this.hintedHeight(e, items[j]) : 0;
                    middleHeights[j - p] = hinted > 0 ? hinted : e.rowHeights[i];
                    if (hinted > 0) row.subtreeNeedsLayout = true;
                }
            }
        }
        middle.forEachRemaining(payload => { this.remove(payload[0]); });
        let firstMatched = Int.max, lastMatched = -1;
        const children = [];
        for (const [row, i, j] of kept) {
            firstMatched = Math.min(firstMatched, j);
            lastMatched = Math.max(lastMatched, j);
            children.push(row);
            const item = items[j];
            const before = this.stats.evaluations;
            if (!LazyEdit.same(row.locals.get(itemSlot), item)) {
                row.scope.assign(outer);
                row.scope.set(itemSlot, item);
                row.scope.set(indexSlot, Value.int(j));
                for (const c of row.children) this.update(c, changed, true);
            } else {
                const touched = outerChanges.apply(row.scope);
                if (!LazyEdit.identical(row.locals.get(itemSlot), item)) row.scope.set(itemSlot, item);
                if (i !== j) {
                    row.scope.set(indexSlot, Value.int(j));
                    touched.insert(indexSlot);
                }
                this.updateRowLocals(row, template, touched, changed);
            }
            this.recomputeSubtree(row);
            if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
        }
        const placed = e.lazyState.rowsPlaced;
        let replacedLo = Int.max, replacedHi = -1;
        if (delta === 0) {
            const current = e.lazyRows;
            if (current != null) {
                for (let j = p; j < newEnd; j++) {
                    if (middleRows[j - p] !== (current[j] ?? null)) {
                        replacedLo = Math.min(replacedLo, j);
                        replacedHi = Math.max(replacedHi, j);
                    }
                }
            }
        }
        const lazyRows = e.lazyRows;
        if (lazyRows != null) e.lazyRows = spliced(lazyRows, p, oldEnd, middleRows);
        e.rowHeights = spliced(e.rowHeights, p, oldEnd, middleHeights);
        if (delta === 0) {
            e.lazyState.rowsPlaced = placed;
        } else {
            e.rowOffsets = spliced(e.rowOffsets, p, oldEnd, repeating(0, newEnd - p));
        }
        if (newEnd > p || oldEnd > p) {
            e.requestReflow(p, newEnd - 1, delta !== 0);
        }
        const hasHeaders = e.sectionRows != null || e.stickyRows != null;
        if (hasHeaders || this.hasHeightHint(e)) {
            const state = e.lazyState;
            const updateHeight = j => {
                if (!(this.hasHeightHint(e) && (state.lazyRows?.[j] ?? null) === null)) return;
                const height = this.hintedHeight(e, items[j]);
                if (sameBits(height, state.rowHeights[j])) return;
                state.setRowHeight(j, height);
                state.reflowFrom = Math.min(state.reflowFrom, j);
                state.reflowThrough = Math.max(state.reflowThrough, j);
            };
            if (e.sectionRows != null && !this.refreshing && !localsChanged) {
                const sticky = this.stickyTemplate(e.node, node);
                const inputsChanged = this.stickyInputsChanged(e, node, changed);
                if (inputsChanged || (delta !== 0 && sticky.readsIndex)) {
                    const neighbours = sticky.neighbours;
                    if (neighbours != null && !neighbours.otherDeps.intersects(changed)) {
                        this.patchSticky(e, node, items, previous, edit, neighbours.reach, updateHeight);
                    } else {
                        this.updateSticky(e, 0, true, () => { this.refreshSticky(e, node, items); });
                        if (this.hasHeightHint(e)) edit.forEachAlignedChange(previous, items, updateHeight);
                    }
                } else {
                    this.patchSticky(e, node, items, previous, edit, 0, updateHeight);
                }
            } else {
                if (hasHeaders) {
                    this.updateSticky(e, 0, true, () => { this.refreshSticky(e, node, items); });
                }
                if (this.hasHeightHint(e)) edit.forEachAlignedChange(previous, items, updateHeight);
            }
        }
        e.children = children;
        if (inserted) {
            const lower = Math.max(p, oldFirst === 0 ? 0 : firstMatched);
            const upper = Math.min(newEnd - 1, oldLast === m - 1 ? Int.max : lastMatched);
            e.insertedSpan = lower <= upper ? new ClosedRange(lower, upper) : null;
        }
        if (delta === 0) {
            if (replacedLo <= replacedHi) e.lazyState.excludeCreated(new Range(replacedLo, replacedHi + 1));
            this.mark(e, Dirty.children, ParentLayoutChange.none, true);
        } else {
            this.mark(e, Dirty.children);
        }
        return true;
    },

    relocal$_$_$count(e, scope, count) {
        for (const c of e.children) {
            if (c.scope !== e.scope) c.scope.copyPrefix(scope, count);
            this.relocal$_$_$count(c, scope, count);
        }
    },

    relocal$_$_$slots(e, scope, slots) {
        for (const c of e.children) {
            if (c.scope !== e.scope) {
                for (const slot of slots) if (slot < scope.count) c.scope.set(slot, scope.get(slot));
            }
            this.relocal$_$_$slots(c, scope, slots);
        }
    },

    rowsActionsReadIndex(id, node) {
        const known = this.indexActionReaders.get(id);
        if (known !== undefined) return known;
        const index = node.locals + 1;
        const actions = this.document.actions;
        const readsExpr = (x, depth = 0) => {
            if (!(x < this.exprs.length)) return false;
            const ex = this.exprs[x];
            if (!ex.usesLocals) return false;
            if (!(depth < 16)) return true;
            for (const i of ex.code) {
                if (i.$ === 'local' && i._0 === index) return true;
                if (i.$ === 'each' && i._1 < this.exprs.length) {
                    if (readsExpr(i._1, depth + 1)) return true;
                }
            }
            return false;
        };
        const visited = new Set();
        const follows = target => target >= 0 && target < actions.length && insertNew(visited, target) && readsOps(actions[target].ops);
        const readsOps = ops => {
            for (const op of ops) {
                switch (op.$) {
                    case 'set': case 'append': case 'bind':
                        if (readsExpr(op.expr)) return true;
                        break;
                    case 'remove':
                        if (readsExpr(op.index)) return true;
                        break;
                    case 'emit': case 'host':
                        if (op.args.some(a => readsExpr(a))) return true;
                        break;
                    case 'setField': case 'setIndex':
                        if (readsExpr(op.index) || readsExpr(op.expr)) return true;
                        break;
                    case 'setLocal':
                        if (op.index === index || readsExpr(op.expr)) return true;
                        break;
                    case 'animate':
                        if (readsOps(op.ops)) return true;
                        break;
                    case 'ifElse':
                        if (readsExpr(op.cond) || readsOps(op.then) || readsOps(op.otherwise)) return true;
                        break;
                    case 'timer':
                        if (readsExpr(op.delay) || (op.key != null && readsExpr(op.key)) || readsOps(op.ops)) return true;
                        break;
                    case 'cancelTimer':
                        if (readsExpr(op.expr)) return true;
                        break;
                    case 'toggle':
                        break;
                    case 'awaitGroup':
                        if (op.branches.some(b => b.args.some(a => readsExpr(a))) || (op.timeout >= 0 && readsExpr(op.timeout))) return true;
                        if (follows(op.resume)) return true;
                        if (follows(op.onError)) return true;
                        break;
                    case 'awaitHost':
                        if (op.args.some(a => readsExpr(a)) || (op.timeout >= 0 && readsExpr(op.timeout))) return true;
                        if (follows(op.resume)) return true;
                        if (follows(op.onError)) return true;
                        break;
                    case 'jump':
                        if (follows(op.action)) return true;
                        break;
                }
            }
            return false;
        };
        const visit = i => {
            const nd = this.nodes[i];
            for (const p of nd.props) {
                if (p.value.$ === 'action') {
                    const a = p.value._0;
                    if (a < actions.length && readsOps(actions[a].ops)) return true;
                }
            }
            return kids(nd.children).some(c => visit(c));
        };
        const r = kids(node.children).some(c => visit(c));
        this.indexActionReaders.set(id, r);
        return r;
    },

    expressionReadsLocal(x, index, depth = 0) {
        const ex = this.exprs[x];
        if (!ex.usesLocals) return false;
        if (!(depth < 16)) return true;
        for (const instruction of ex.code) {
            if (instruction.$ === 'local' && instruction._0 === index) return true;
            if (instruction.$ === 'each') {
                const body = instruction._1, base = instruction._2;
                if (body >= 0 && body < this.exprs.length && index < base) {
                    if (this.expressionReadsLocal(body, index, depth + 1)) return true;
                }
            }
        }
        return false;
    },

    rowsReadIndex(id, node) {
        const known = this.indexReaders.get(id);
        if (known !== undefined) return known;
        const index = node.locals + 1;
        const visit = i => {
            const nd = this.nodes[i];
            for (const p of nd.props) {
                if (p.value.$ === 'expr' && this.expressionReadsLocal(p.value._0, index)) return true;
            }
            return kids(nd.children).some(c => visit(c));
        };
        const r = kids(node.children).some(c => visit(c));
        this.indexReaders.set(id, r);
        return r;
    },

    rowKeyNeedsEval(node) {
        const p = node.prop(PropKey.key);
        if (p == null) return false;
        if (p.$ !== 'expr') return false;
        const ex = this.exprs[p._0];
        const index = node.locals + 1;
        return !ex.deps.isEmpty || ex.calls || ex.code.some(i => i.$ === 'local' && i._0 === index);
    },

    reconcile(e, node, changed, localsChanged, updatedItems = null, previous = null, edit = null) {
        const updated = updatedItems ?? this.forEachItems(e, node);
        const items = e.isLazy ? updated : this.eager(updated, node, e.children.length);
        if (e.isLazy) {
            if (previous != null && this.reconcileLazyEdit(e, node, items, previous, changed, localsChanged, edit ?? null)) return;
            const refreshHints = updatedItems != null && this.rowHeightInputsChanged(e, node, changed, localsChanged);
            this.reconcileLazy(e, node, items, changed, refreshHints);
            return;
        }
        const current = e.children;
        let next = [];
        let structural = items.length !== current.length;
        let waiting = new RowKeyQueues(0);
        let inOrder = true;
        const locals = this.rowLocals(e, node, Value.null, 0);
        const itemSlot = locals.length - 2;
        const outer = new OuterLocalChanges(locals.slice(0, itemSlot));
        const template = this.rowTemplate(e.node, node);
        for (let i = 0; i < items.length; i++) {
            const item = items[i];
            locals[itemSlot] = item;
            locals[itemSlot + 1] = Value.int(i);
            const key = this.rowKey$_$locals$item(node, locals, item);
            let match = null;
            if (inOrder) {
                if (i < current.length && current[i].key.equals(key)) {
                    const row = current[i];
                    if (itemSlot === 0 && !this.refreshing && !row.subtreeDeps.intersects(changed)
                        && row.scope.count === 2 && row.scope.get(1).equals(Value.int(i)) && LazyEdit.same(row.scope.get(0), item)) {
                        if (!LazyEdit.identical(row.scope.get(0), item)) row.scope.set(0, item);
                        continue;
                    }
                    match = row;
                } else {
                    inOrder = false;
                    next = current.slice(0, i);
                    const from = Math.min(i, current.length);
                    waiting = new RowKeyQueues(current.length - from);
                    for (let k = from; k < current.length; k++) waiting.append(current[k].key, current[k]);
                }
            }
            if (!inOrder) {
                const index = waiting.popFirst(key);
                if (index != null) match = waiting.payloads[index];
            }
            if (match !== null) {
                const row = match;
                if (!structural && (i >= current.length || current[i] !== row)) structural = true;
                const before = this.stats.evaluations;
                this.updateMatchedRow(row, template, locals, outer, changed);
                if (this.stats.evaluations !== before) this.stats.rowUpdates += 1;
                this.recomputeSubtree(row);
                if (!inOrder) next.push(row);
            } else if (this.canAddElement()) {
                structural = true;
                next.push(this.makeRow(e, node, item, i));
            }
        }
        if (inOrder) {
            if (items.length < current.length) {
                for (let k = items.length; k < current.length; k++) this.remove(current[k]);
                e.children = current.slice(0, items.length);
            }
        } else {
            waiting.forEachRemaining(row => { this.remove(row); });
            e.children = next;
        }
        if (structural) this.mark(e, Dirty.children);
    },
};

export function install() {
    Object.assign(LoomRuntime.prototype, methods);
    LoomRuntime.outerLocalsPatch = Int.max;
    LoomRuntime.bindLocalsPatch = Int.max - 1;
    LoomRuntime.patched = patched;
}

export class LocalReadSummary {
    constructor(reads) {
        this.reads = reads;
    }
    clone() { return new LocalReadSummary(this.reads === null ? null : this.reads.slice()); }
    equals(o) { return o instanceof LocalReadSummary && eq(this.reads, o.reads); }
}

export class LocalRecordChange {
    constructor(local, keys, old) {
        this.local = local;
        this.keys = keys;
        this.old = old;
    }
    clone() { return new LocalRecordChange(this.local, this.keys.slice(), this.old); }
    equals(o) { return o instanceof LocalRecordChange && o.local === this.local && eq(this.keys, o.keys) && this.old.equals(o.old); }
}

export class HostEnvironment {
    constructor(inner, pure) {
        this.inner = inner;
        this.pure = pure;
        this.regexPrograms = new LoomRegex.ProgramCache();
        this.imageSizes = null;
    }

    seed(value) {
        const inner = this.inner;
        if (inner != null && typeof inner.seed === 'function') inner.seed(value);
    }

    localized(key) { return this.inner?.localized(key) ?? key; }

    get loomLocale() { return this.inner?.loomLocale ?? LoomEnvironmentDefaults.locale; }
    get loomTimeZone() { return this.inner?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone; }

    formatted(key, args) { return this.inner?.formatted?.(key, args) ?? null; }

    imageSize(name) { return this.imageSizes?.(name) ?? this.inner?.imageSize?.(name) ?? null; }
    drawsSymbol(name) { return this.inner?.drawsSymbol?.(name) ?? null; }

    host(index, args) {
        if (!(index >= 0 && index < this.pure.length)) return Value.null;
        const body = this.pure[index];
        if (body == null) return Value.null;
        return body(args);
    }
}
