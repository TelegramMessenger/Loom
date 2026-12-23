import { Range, ClosedRange, eq, intTrunc, repeating } from './swift.js';
import { CGPoint, CGSize, CGRect } from './geometry.js';
import { Value, K, SlotSet } from './Value.js';
import { DispatchQueue } from './dispatch.js';
import { NodeKind, PropKey, Node, Prop, PropValue } from './Document.js';
import { VM, Instr, Builtin, EachOp, Expr } from './Expr.js';
import { Style, Align } from './Style.js';
import { ElementStyle, PointerCensus } from './ElementStyle.js';
import { LayoutEngine, MeasureWidthRange } from './Layout.js';
import { LocalScope } from './LocalScope.js';
import { LoomRuntimeLimits, LoomMeter } from './Limits.js';
import { LoomTraceClock } from './TraceClock.js';
import { LoomTrust, LoomCall } from './Library.js';
import { LoomAsyncState } from './AsyncRuntime.js';
import { LoomStandardLibrary } from './LoomStandardLibrary.js';
import { LoomTextMeasure } from './TextMeasure.js';
import { LoomDocumentCache, LoomDocumentScan } from './DocumentCache.js';
import { LoomListOps, LoomOffMainListDiffer } from './ListOps.js';
import { LazyEdit } from './LazyEdit.js';
import { LazyRowResources, LoomLazyRowLifetime } from './LazyRowResources.js';
import { LoomArgumentReads } from './ReadFlow.js';
import { FastTree } from './FastTree.js';
import { Kernel } from './Kernel.js';
import { KLoop, KLoopRun } from './KernelLoop.js';
import { ValueBuffer } from './VMStack.js';
import { initRuntime2Fields, listTargetKey } from './Runtime2.js';
import { initRuntime3Fields, HostEnvironment } from './Runtime3.js';

const UInt32Max = 4294967295;

function trustBelow(a, b) { return a.rawValue < b.rawValue; }

export const Dirty = Object.freeze({
    paint: 1,
    layout: 2,
    children: 4,
    created: 8,
    inserted: 16,
    opacity: 32,
    transform: 64,
    paintLayout: 3,
    moved: 128,
    motion: 32 | 64,
    unpainted: 32 | 64 | 128,
});

export const RevealRowLookup = Object.freeze({
    candidate(site) { return { $: 'candidate', _0: site }; },
    indexed(offsets) { return { $: 'indexed', _0: offsets }; },
    unavailable: Object.freeze({ $: 'unavailable' }),
});

export class ScrollState {
    constructor() {
        this.revealRowLookup = null;
        this.insetTop = 0;
        this.insetBottom = 0;
        this.contentSize = CGSize.zero;
        this.renderedRange = new Range(0, 0);
        this.createdRange = new Range(0, 0);
        this.createdLo = 0;
        this.createdHi = -1;
        this.scrollOffset = CGPoint.zero;
        this.lazyRows = null;
        this.isRegisteredLazyList = false;
        this.realizedLo = Number.MAX_SAFE_INTEGER;
        this.realizedHi = -1;
        this.realizedKnown = false;
        this.rowsPlaced = false;
        this.hasFullGridOffsets = false;
        this.placedOrigin = CGPoint.zero;
        this.placedWidth = 0;
        this.placedProposal = CGSize.zero;
        this.placeFrom = Number.MAX_SAFE_INTEGER;
        this.placeThrough = -1;
        this._rowOffsets = [];
        this._rowHeights = [];
        this.estimatedRowHeight = 0;
        this.estimatedHeaderHeight = 0;
        this.offsetsValid = false;
        this.offsetsPlaced = false;
        this._totalHeight = 0;
        this.listBase = 0;
        this.choice = 0;
        this.displayOrder = null;
        this.revealed = null;
        this.revealedWidth = 0;
        this.revealFromX = NaN;
        this.pagerOffset = 0;
        this.pagerShown = -1;
        this.pagerKeep = -1;
        this.pagerShift = 0;
        this.insertedSpan = null;
        this.reflowFrom = Number.MAX_SAFE_INTEGER;
        this.reflowThrough = -1;
        this.stickyRows = null;
        this._sectionRows = null;
        this.grid = null;
        this.gridAnchor = null;
        this.fixedStickyRows = [];
        this.pinnedRow = null;
        this.pinnedOffset = 0;
        this.boundaries = [];
        this.heldLayouts = [];
        this.measuresPages = false;
        this.sticksToBottom = true;
        this.contentLead = 0;
        this.elastic = false;
        this.resizeDeferred = false;
    }

    resetForReuse() {
        this.revealRowLookup = null;
        this.insetTop = 0;
        this.insetBottom = 0;
        this.contentSize = CGSize.zero;
        this.renderedRange = new Range(0, 0);
        this.createdRange = new Range(0, 0);
        this.createdLo = 0;
        this.createdHi = -1;
        this.scrollOffset = CGPoint.zero;
        this.realizedKnown = false;
        this.rowsPlaced = false;
        this.hasFullGridOffsets = false;
        this.placedOrigin = CGPoint.zero;
        this.placedWidth = 0;
        this.placedProposal = CGSize.zero;
        this.placeFrom = Number.MAX_SAFE_INTEGER;
        this.placeThrough = -1;
        this.rowOffsets = [];
        this.estimatedRowHeight = 0;
        this.offsetsValid = false;
        this.offsetsPlaced = false;
        this.totalHeight = 0;
        this.listBase = 0;
        this.choice = 0;
        this.displayOrder = null;
        this.revealed = null;
        this.revealedWidth = 0;
        this.revealFromX = NaN;
        this.pagerOffset = 0;
        this.pagerShown = -1;
        this.pagerKeep = -1;
        this.pagerShift = 0;
        this.insertedSpan = null;
        this.reflowFrom = Number.MAX_SAFE_INTEGER;
        this.reflowThrough = -1;
        this.stickyRows = null;
        this.sectionRows = null;
        this.grid = null;
        this.gridAnchor = null;
        this.fixedStickyRows = [];
        this.pinnedRow = null;
        this.pinnedOffset = 0;
        this.boundaries = [];
        this.heldLayouts = [];
        this.measuresPages = false;
        this.sticksToBottom = true;
        this.contentLead = 0;
        this.elastic = false;
        this.resizeDeferred = false;
    }

    get rowOffsets() { return this._rowOffsets; }
    set rowOffsets(v) { this._rowOffsets = v; this.hasFullGridOffsets = false; }
    get rowHeights() { return this._rowHeights; }
    set rowHeights(v) { this._rowHeights = v; this.hasFullGridOffsets = false; }
    get totalHeight() { return this._totalHeight; }
    set totalHeight(v) { this._totalHeight = v; this.hasFullGridOffsets = false; }
    get sectionRows() { return this._sectionRows; }
    set sectionRows(v) { this._sectionRows = v; this.hasFullGridOffsets = false; }

    setRowHeight(i, h) {
        this._rowHeights[i] = h;
        this.hasFullGridOffsets = false;
    }

    replaceRowHeights(heights) {
        this.rowHeights = heights;
    }

    invalidateCreatedRange() {
        this.createdRange = new Range(0, 0);
        this.createdLo = 0;
        this.createdHi = -1;
    }

    excludeCreated(rows) {
        const created = this.createdRange;
        if (!created.overlaps(rows)) return;
        const before = new Range(created.lowerBound, Math.max(created.lowerBound, rows.lowerBound));
        const after = new Range(Math.min(created.upperBound, rows.upperBound), created.upperBound);
        this.createdRange = before.count >= after.count ? before : after;
        this.createdLo = 0;
        this.createdHi = -1;
    }
}

class LazyRowStructure {
    constructor(overflow = false, flags = []) {
        this.overflow = overflow;
        this.flags = flags;
    }
    static get empty() { return new LazyRowStructure(); }
    clone() { return new LazyRowStructure(this.overflow, this.flags.slice()); }
    append(flag) {
        if (!this.overflow && this.flags.length >= 64) this.overflow = true;
        this.flags.push(flag);
    }
    equals(o) {
        if (this.overflow !== o.overflow || this.flags.length !== o.flags.length) return false;
        for (let i = 0; i < this.flags.length; i++) if (this.flags[i] !== o.flags[i]) return false;
        return true;
    }
}

class ParkedLazyRow {
    constructor(row, structure, elementCount) {
        this.row = row;
        this.structure = structure;
        this.elementCount = elementCount;
    }
}

export class LayoutBoundary {
    constructor(element, saved) {
        this.element = element;
        this.saved = saved;
    }
    clone() { return new LayoutBoundary(this.element, this.saved); }
}
LayoutBoundary.limit = 8192;
LayoutBoundary.keptCapacity = 256;

export class UnownedElement {
    constructor(element) { this.element = element; }
    clone() { return new UnownedElement(this.element); }
}

export class ElementLink {
    constructor(element) {
        this.target = new UnownedElement(element);
    }

    get element() { return this.target?.element ?? null; }
}

export class Element {
    constructor(node, kind, scope) {
        this.scroll = null;
        this.node = node;
        this.kind = kind;
        this.storedHitFlags = 0;
        this.storedPaintKinds = 0;
        this.cachedLayoutParentKind = undefined;
        this.styleValue = new Style();
        this.storedChildren = [];
        this.storedParent = null;
        this.storedKey = Value.null;
        this.storedDirty = Dirty.created;
        this.storedBits = Element.touchedBit;
        this.measuredRange = MeasureWidthRange.exact;
        this.storedStyleStamp = 0;
        this.scope = scope;
        this.values = [];
        this.selectorKeys = [];
        this.deps = new SlotSet();
        this.subtreeDeps = new SlotSet();
        this.storedFrame = CGRect.zero;
        this.measuredProposal = CGSize.zero;
        this.measuredSize = CGSize.zero;
        this.storedRenderObject = null;
        this.storedTextLayout = null;
        this.storedLink = null;
        this.cachedLayoutChildren = null;
        this.storedMemo = null;
        this.storedTextStamp = UInt32Max;
        this.markStamp = 0;
        this.storedTextMeasureWidth = NaN;
        this.storedCullPlain = 0;
        this.storedNeedsLayout = true;
        this.storedSubtreeNeedsLayout = true;
    }

    static withEach(elements, body) {
        for (let i = 0; i < elements.length; i++) body(elements[i]);
    }

    get fitsChoice() { return this.scroll?.choice ?? 0; }
    set fitsChoice(v) { if (v !== 0 || this.scroll !== null) this.scrollState.choice = v; }

    get contentInsetTop() {
        const r = this.storedStyle.contentInsets.asRecord;
        if (r !== null) {
            const v = r.get('top');
            const top = v == null ? null : Style.finite(v);
            if (top !== null) return top;
        }
        return this.scroll?.insetTop ?? 0;
    }
    set contentInsetTop(v) { this.scrollState.insetTop = v; }

    get contentInsetBottom() {
        const r = this.storedStyle.contentInsets.asRecord;
        if (r !== null) {
            const v = r.get('bottom');
            const bottom = v == null ? null : Style.finite(v);
            if (bottom !== null) return bottom;
        }
        return this.scroll?.insetBottom ?? 0;
    }
    set contentInsetBottom(v) { this.scrollState.insetBottom = v; }

    get hasStyleContentInsets() { return this.storedStyle.contentInsets.k === K.record; }

    get styleScrollerInsets() {
        const r = this.storedStyle.scrollerInsets.asRecord;
        if (r === null) return null;
        const top = r.get('top'), bottom = r.get('bottom');
        return { top: (top == null ? null : Style.finite(top)) ?? 0, bottom: (bottom == null ? null : Style.finite(bottom)) ?? 0 };
    }

    get anchorsBottom() { return this.kind === NodeKind.scroll && this.style.anchor.asString === 'bottom'; }
    get sticksToBottom() { return this.anchorsBottom && (this.scroll?.sticksToBottom ?? true); }
    set sticksToBottom(v) { if (this.anchorsBottom) this.scrollState.sticksToBottom = v; }
    get maxScrollOffset() { return Math.max(0, this.contentSize.height - this.frame.height); }
    get pageDistance() { return Math.max(1, this.frame.height - this.contentInsetTop - this.contentInsetBottom - 24); }
    get elasticOffsets() { return this.scroll?.elastic ?? false; }
    set elasticOffsets(v) { if (v || this.scroll !== null) this.scrollState.elastic = v; }
    get contentLead() { return this.scroll?.contentLead ?? 0; }
    set contentLead(v) { if (v !== 0 || this.scroll !== null) this.scrollState.contentLead = v; }
    get resizeDeferred() { return this.scroll?.resizeDeferred ?? false; }
    set resizeDeferred(v) { if (v || this.scroll !== null) this.scrollState.resizeDeferred = v; }
    get boundaryCount() { return this.scroll?.boundaries.length ?? 0; }
    get pendingBoundaries() { return this.scroll?.boundaries.map(b => b.element) ?? []; }

    adoptBoundaries(b) {
        const s = this.scrollState;
        if (s.boundaries.length === 0) {
            s.boundaries = b.splice(0, b.length);
        } else {
            for (let i = 0; i < b.length; i++) s.boundaries.push(b[i]);
            b.length = 0;
        }
    }

    takeBoundaries(b) {
        const s = this.scroll;
        if (s === null) return;
        const mine = s.boundaries;
        s.boundaries = b.splice(0, b.length);
        for (let i = 0; i < mine.length; i++) b.push(mine[i]);
    }

    returnBoundaries(b) {
        b.length = 0;
    }

    get heldLayouts() { return this.scroll?.heldLayouts ?? []; }
    set heldLayouts(v) { if (v.length !== 0 || this.scroll !== null) this.scrollState.heldLayouts = v; }
    get measuresPages() { return this.scroll?.measuresPages ?? false; }
    set measuresPages(v) { if (v || this.scroll !== null) this.scrollState.measuresPages = v; }

    get scrollState() {
        if (this.scroll !== null) return this.scroll;
        const s = new ScrollState();
        this.scroll = s;
        return s;
    }

    get contentSize() { return this.scroll?.contentSize ?? CGSize.zero; }
    set contentSize(v) { this.scrollState.contentSize = v; }
    get renderedRange() { return this.scroll?.renderedRange ?? new Range(0, 0); }
    set renderedRange(v) { this.scrollState.renderedRange = v; }
    get createdRange() { return this.scroll?.createdRange ?? new Range(0, 0); }
    set createdRange(v) { this.scrollState.createdRange = v; }

    get createdSpan() {
        const s = this.scroll;
        if (s === null || !(s.createdLo <= s.createdHi)) return null;
        return new ClosedRange(s.createdLo, s.createdHi);
    }
    set createdSpan(v) {
        const s = this.scrollState;
        s.createdLo = v?.lowerBound ?? 0;
        s.createdHi = v?.upperBound ?? -1;
    }

    get scrollOffset() { return this.scroll?.scrollOffset ?? CGPoint.zero; }
    set scrollOffset(v) { this.scrollState.scrollOffset = v; }
    get revealRowLookup() { return this.scroll?.revealRowLookup ?? null; }
    set revealRowLookup(v) { this.scrollState.revealRowLookup = v; }

    get lazyRows() { return this.scroll?.lazyRows ?? null; }
    set lazyRows(v) {
        const s = this.scrollState;
        s.lazyRows = v;
        s.realizedKnown = false;
        s.rowsPlaced = false;
    }

    isLazyRowRealized(index) {
        const rows = this.scroll?.lazyRows ?? null;
        return rows !== null && rows[index] != null;
    }

    firstUnrealizedLazyRow(start, offsets, limit, forward) {
        const rows = this.scroll?.lazyRows ?? null;
        if (rows === null) return start;
        let index = start;
        if (forward) {
            while (index < offsets.length && offsets[index] <= limit && rows[index] != null) index += 1;
        } else {
            while (index >= 0 && offsets[index] >= limit && rows[index] != null) index -= 1;
        }
        return index;
    }

    get realizedSpan() {
        const s = this.scroll;
        if (s === null || s.lazyRows === null) return null;
        if (!s.realizedKnown) {
            let lo = Number.MAX_SAFE_INTEGER, hi = -1;
            for (const r of this.children) {
                const last = r.locals.last;
                const i = last == null ? null : last.asInt;
                if (i === null) continue;
                if (i < lo) lo = i;
                if (i > hi) hi = i;
            }
            s.realizedLo = lo;
            s.realizedHi = hi;
            s.realizedKnown = true;
        }
        return s.realizedLo <= s.realizedHi ? new ClosedRange(s.realizedLo, s.realizedHi) : null;
    }

    setLazyRow(i, row) {
        const s = this.scrollState;
        const known = s.realizedKnown;
        if (s.lazyRows !== null) s.lazyRows[i] = row;
        const covered = s.createdRange;
        if (covered.contains(i)) {
            const before = new Range(covered.lowerBound, i);
            const after = new Range(i + 1, covered.upperBound);
            s.createdRange = before.count >= after.count ? before : after;
            this.createdSpan = null;
        }
        if (!known) return;
        if (row != null) {
            if (i < s.realizedLo) s.realizedLo = i;
            if (i > s.realizedHi) s.realizedHi = i;
        } else if (s.realizedLo <= s.realizedHi && s.lazyRows !== null) {
            const n = s.lazyRows.length;
            if (i === s.realizedLo) {
                let k = i + 1;
                while (k <= s.realizedHi && k < n && s.lazyRows[k] == null) k += 1;
                if (k > s.realizedHi) { s.realizedLo = Number.MAX_SAFE_INTEGER; s.realizedHi = -1; } else { s.realizedLo = k; }
            } else if (i === s.realizedHi) {
                let k = i - 1;
                while (k >= s.realizedLo && s.lazyRows[k] == null) k -= 1;
                s.realizedHi = k;
            }
        }
        s.realizedKnown = true;
    }

    get rowOffsets() { return this.scroll?.rowOffsets ?? []; }
    set rowOffsets(v) {
        const s = this.scrollState;
        s.rowOffsets = v;
        s.rowsPlaced = false;
    }
    get rowHeightList() { return this.scroll?.rowHeights ?? []; }
    get rowHeights() { return this.scroll?.rowHeights ?? []; }
    set rowHeights(v) {
        const s = this.scrollState;
        s.replaceRowHeights(v);
        s.rowsPlaced = false;
    }
    get lazyState() { return this.scrollState; }
    get estimatedRowHeight() { return this.scroll?.estimatedRowHeight ?? 0; }
    set estimatedRowHeight(v) { this.scrollState.estimatedRowHeight = v; }
    get estimatedHeaderHeight() { return this.scroll?.estimatedHeaderHeight ?? 0; }
    set estimatedHeaderHeight(v) { this.scrollState.estimatedHeaderHeight = v; }
    get offsetsValid() { return this.scroll?.offsetsValid ?? false; }
    set offsetsValid(v) {
        const s = this.scrollState;
        s.offsetsValid = v;
        if (!v) s.offsetsPlaced = false;
    }
    get offsetsLaidOut() { const s = this.scroll; return s !== null ? (s.offsetsValid || s.offsetsPlaced) : false; }
    get insertedSpan() { return this.scroll?.insertedSpan ?? null; }
    set insertedSpan(v) { if (v != null || this.scroll !== null) this.scrollState.insertedSpan = v; }
    get reflowFrom() { return this.scroll?.reflowFrom ?? Number.MAX_SAFE_INTEGER; }
    set reflowFrom(v) { if (v !== Number.MAX_SAFE_INTEGER || this.scroll !== null) this.scrollState.reflowFrom = v; }
    get reflowThrough() { return this.scroll?.reflowThrough ?? -1; }
    set reflowThrough(v) { if (v !== -1 || this.scroll !== null) this.scrollState.reflowThrough = v; }

    requestReflow(first, last, countChanged) {
        const shiftsPending = countChanged && this.reflowFrom !== Number.MAX_SAFE_INTEGER;
        this.reflowFrom = Math.min(this.reflowFrom, first);
        this.reflowThrough = shiftsPending ? Number.MAX_SAFE_INTEGER : Math.max(this.reflowThrough, last);
    }

    get stickyRows() { return this.scroll?.stickyRows ?? null; }
    set stickyRows(v) { if (v != null || this.scroll !== null) this.scrollState.stickyRows = v; }
    get sectionRows() { return this.scroll?.sectionRows ?? null; }
    set sectionRows(v) { if (v != null || this.scroll !== null) this.scrollState.sectionRows = v; }
    get gridGeometry() { return this.scroll?.grid ?? null; }
    set gridGeometry(v) { if (v != null || this.scroll !== null) this.scrollState.grid = v; }
    get stickyFixed() { return this.fixedStickyRows.length !== 0; }

    get fixedStickyRows() { return this.scroll?.fixedStickyRows ?? []; }
    set fixedStickyRows(v) { this.scrollState.fixedStickyRows = v; }

    get pinnedRow() {
        const s = this.scroll;
        if (s === null || s.pinnedRow === null) return null;
        return { row: s.pinnedRow, dy: s.pinnedOffset };
    }
    set pinnedRow(v) {
        if (v == null && (this.scroll?.pinnedRow ?? null) === null) return;
        this.scrollState.pinnedRow = v?.row ?? null;
        this.scrollState.pinnedOffset = v?.dy ?? 0;
    }

    get stickyTopInset() {
        let p = this.layoutParent;
        while (p !== null) {
            if (p.kind === NodeKind.scroll) return p.contentInsetTop;
            p = p.layoutParent;
        }
        return 0;
    }

    headerHeight(index) {
        const height = this.rowHeights[index];
        if (LayoutEngine.measured(height)) return height;
        return this.gridGeometry !== null && this.estimatedHeaderHeight > 0 ? this.estimatedHeaderHeight : this.rowHeightEstimate;
    }

    stickyHeader(top) {
        const sticky = this.stickyRows;
        if (sticky === null || sticky.length === 0 || !this.offsetsValid || this.rowOffsets.length !== this.rowCount || this.rowHeights.length !== this.rowCount) return null;
        const offsets = this.rowOffsets;
        let a = 0, b = sticky.length;
        while (a < b) {
            const m = Math.trunc((a + b) / 2);
            if (sticky[m] < offsets.length && offsets[sticky[m]] <= top) a = m + 1; else b = m;
        }
        if (!(a > 0) || !(sticky[a - 1] < offsets.length)) return null;
        const row = sticky[a - 1];
        let y = Math.max(top, offsets[row]);
        if (!this.stickyFixed) {
            const end = a < sticky.length && sticky[a] < offsets.length ? offsets[sticky[a]] : this.totalHeight;
            y = Math.max(offsets[row], Math.min(y, end - this.headerHeight(row)));
        }
        return { row, y };
    }

    get totalHeight() { return this.scroll?.totalHeight ?? 0; }
    set totalHeight(v) { this.scrollState.totalHeight = v; }
    get displayOrder() { return this.scroll?.displayOrder ?? null; }
    set displayOrder(v) {
        if (v == null && this.scroll === null) return;
        this.scrollState.displayOrder = v;
        if (this.scroll !== null) this.scroll.revealRowLookup = null;
    }
    get revealed() { return { id: this.scroll?.revealed ?? null, width: this.scroll?.revealedWidth ?? 0 }; }
    set revealed(v) {
        this.scrollState.revealed = v.id;
        this.scrollState.revealedWidth = v.width;
    }
    takeRevealAnimation() {
        const s = this.scroll;
        if (s === null || Number.isNaN(s.revealFromX)) return null;
        const from = s.revealFromX;
        s.revealFromX = NaN;
        return from;
    }
    get revealAnimationFrom() { return this.scroll?.revealFromX ?? NaN; }
    set revealAnimationFrom(v) { this.scrollState.revealFromX = v; }
    get isPager() { return this.kind === NodeKind.hscroll && this.style.pager; }
    get pageCount() { return this.layoutChildren.length; }
    get selectedPage() {
        const value = this.style.value;
        if (!(value > 0)) return 0;
        const last = Math.max(0, this.pageCount - 1);
        return value < last ? intTrunc(value) : last;
    }
    get pagerOffset() { return this.scroll?.pagerOffset ?? 0; }
    set pagerOffset(v) { this.scrollState.pagerOffset = v; }
    get pagerKeep() { return this.scroll?.pagerKeep ?? -1; }
    set pagerKeep(v) { this.scrollState.pagerKeep = v; }
    get pagerShown() { return this.scroll?.pagerShown ?? -1; }
    set pagerShown(v) { this.scrollState.pagerShown = v; }
    takePagerShift() {
        const s = this.scroll;
        if (s === null) return 0;
        const shift = s.pagerShift;
        s.pagerShift = 0;
        return shift;
    }
    setPagerShift(shift) { this.scrollState.pagerShift = shift; }
    pageAttached(page) {
        const pages = this.layoutChildren;
        if (pages.length === 0) return false;
        if (pages[this.selectedPage] === page) return true;
        const keep = this.pagerKeep;
        return keep >= 0 && keep < pages.length && pages[keep] === page;
    }

    get storedStyle() { return this.styleValue; }
    set storedStyle(v) { this.styleValue = v; }
    get layoutPriority() { return this.styleValue.priority; }
    get style() { return new ElementStyle(this); }

    updateStyle(body) {
        body(this.styleValue);
    }

    get children() { return this.storedChildren; }
    set children(v) { this.storedChildren = v; }
    get parent() { return this.storedParent; }
    set parent(v) { this.storedParent = v ?? null; }
    get key() { return this.storedKey; }
    set key(v) { this.storedKey = v; }
    get locals() { return this.scope; }

    setValue(i, v) {
        this.values[i] = v;
        if (this.kind === NodeKind.forEach && this.scroll !== null) this.scroll.revealRowLookup = null;
    }

    bit(mask) { return (this.storedBits & mask) !== 0; }

    setBit(mask, on) {
        if (on) this.storedBits |= mask; else this.storedBits &= ~mask & 0xff;
    }

    get usesLocals() { return this.bit(Element.usesLocalsBit); }
    set usesLocals(v) { this.setBit(Element.usesLocalsBit, v); }
    get subtreeUsesLocals() { return this.bit(Element.subtreeUsesLocalsBit); }
    set subtreeUsesLocals(v) { this.setBit(Element.subtreeUsesLocalsBit, v); }
    get storedDirection() { return this.storedHitFlags & Element.directionMask; }
    set storedDirection(v) { this.storedHitFlags = (this.storedHitFlags & ~Element.directionMask & 0xff) | v; }
    get layoutHeld() { return (this.storedHitFlags & Element.heldLayoutBit) !== 0; }
    set layoutHeld(v) { this.storedHitFlags = v ? (this.storedHitFlags | Element.heldLayoutBit) : (this.storedHitFlags & ~Element.heldLayoutBit & 0xff); }
    get keepsScope() { return (this.storedHitFlags & Element.keepsScopeBit) !== 0; }

    keepRowScopes() {
        let next = this;
        while (next !== null) {
            const e = next;
            if (e.parent?.isLazy === true) e.storedHitFlags |= Element.keepsScopeBit;
            next = e.parent;
        }
    }
    get rightToLeft() { return (this.storedDirection & Element.directionRTL) !== 0; }
    get mirroredInParent() { return (this.storedDirection & Element.directionMirrored) !== 0; }
    get styleStamp() { return this.storedStyleStamp; }
    set styleStamp(v) {
        this.storedStyleStamp = v;
        this.textMeasureWidth = NaN;
    }

    get hitFlags() { return this.storedHitFlags; }
    set hitFlags(v) { this.storedHitFlags = v; }

    get frame() { return this.storedFrame; }
    set frame(v) { this.storedFrame = v; }
    get storedProposal() { return this.measuredProposal; }
    get measured() { return this.measuredSize; }
    get widthRange() { return this.measuredRange; }

    setMeasurement(proposal, answer, range) {
        this.measuredProposal = proposal;
        this.measuredSize = answer;
        this.measuredRange = range;
        this.storedBits |= Element.measuredBit;
    }

    get measuredFor() { return this.bit(Element.measuredBit) ? this.storedProposal : null; }
    set measuredFor(p) {
        if (p != null) {
            this.measuredProposal = p;
            this.storedBits |= Element.measuredBit;
        } else {
            this.storedBits &= ~(Element.measuredBit | Element.widenedBit) & 0xff;
        }
        this.measureMemo?.reset();
        this.measuredRange = MeasureWidthRange.exact;
        this.textMeasureWidth = NaN;
    }
    get awaitsMeasure() { return !this.bit(Element.measuredBit); }
    get awaitsLayout() { return this.awaitsMeasure || this.needsLayout || this.subtreeNeedsLayout; }
    get textStamp() { return this.storedTextStamp; }
    set textStamp(v) { this.storedTextStamp = v; }
    get dirty() { return this.storedDirty; }
    set dirty(v) { this.storedDirty = v; }
    get uniformPaint() { return this.storedPaintKinds === Element.shaderPaint; }
    set uniformPaint(v) { this.storedPaintKinds = v ? Element.shaderPaint : Element.otherPaint; }
    get backgroundPaint() { return this.storedPaintKinds === Element.backgroundPaint; }
    get textPaint() { return this.storedPaintKinds === Element.textPaint; }
    get touched() { return this.bit(Element.touchedBit); }
    set touched(v) { this.setBit(Element.touchedBit, v); }
    get rendered() { return this.bit(Element.renderedBit); }
    set rendered(v) { this.setBit(Element.renderedBit, v); }
    get walkStatic() { return this.bit(Element.walkStaticBit); }
    set walkStatic(v) { this.setBit(Element.walkStaticBit, v); }
    get mayPaint() { return this.bit(Element.mayPaintBit); }
    set mayPaint(v) { this.setBit(Element.mayPaintBit, v); }
    get cullPlain() { return this.storedCullPlain; }
    set cullPlain(v) { this.storedCullPlain = v; }
    get renderObject() { return this.storedRenderObject; }
    set renderObject(v) { this.storedRenderObject = v; }
    get textLayout() { return this.storedTextLayout; }
    set textLayout(v) { this.storedTextLayout = v; }

    get link() {
        if (this.storedLink !== null) return this.storedLink;
        const link = new ElementLink(this);
        this.storedLink = link;
        return link;
    }

    get isLazy() { return this.lazyRows !== null; }
    get hasDynamicRows() {
        const s = this.scroll;
        if (s === null) return false;
        return s.lazyRows !== null || s.pinnedRow !== null || s.stickyRows !== null;
    }
    get hasExtendedStyle() { return this.styleValue.rare != null; }
    get rowHeightEstimate() { return this.estimatedRowHeight > 0 ? this.estimatedRowHeight : 44; }
    get rowCount() { return this.lazyRows?.length ?? 0; }

    invalidateSubtreeLayout() {
        this.needsLayout = true;
        this.subtreeNeedsLayout = true;
        this.measuredFor = null;
        this.touched = true;
        this.cullPlain = 0;
        for (const c of this.children) c.invalidateSubtreeLayout();
    }

    resetSingleForReuse() {
        this.scroll?.resetForReuse();
        if (this.storedLink !== null) this.storedLink.target = null;
        this.storedLink = null;
        this.storedHitFlags = 0;
        this.storedPaintKinds = 0;
        this.cachedLayoutParentKind = undefined;
        this.cachedLayoutChildren = null;
        this.frame = CGRect.zero;
        this.measuredFor = null;
        this.measureMemo = null;
        this.textMeasureWidth = NaN;
        this.textLayout = null;
        this.rendered = false;
        this.walkStatic = false;
        this.mayPaint = false;
        this.layoutHeld = false;
        this.cullPlain = 0;
        this.needsLayout = true;
        this.subtreeNeedsLayout = true;
        this.dirty = Dirty.created | Dirty.paint | Dirty.layout;
        this.touched = true;
    }

    resetForReuse() {
        this.resetSingleForReuse();
        for (const child of this.children) child.resetForReuse();
    }

    invalidateLayout() {
        let p = this;
        this.needsLayout = true;
        while (p !== null) {
            p.measuredFor = null;
            p.subtreeNeedsLayout = true;
            p.touched = true;
            p.cullPlain = 0;
            p = p.parent;
        }
    }

    get layoutChildren() {
        if (this.cachedLayoutChildren !== null) return this.cachedLayoutChildren;
        const stored = this.storedChildren;
        if (!stored.some(c => c.kind.isTransparent || c.storedStyle.hidden)) {
            const copy = stored.slice();
            this.cachedLayoutChildren = copy;
            return copy;
        }
        const r = [];
        this.appendLayoutChildren(r);
        this.cachedLayoutChildren = r;
        return r;
    }

    appendLayoutChildren(r) {
        for (const c of this.children) {
            if (c.storedStyle.hidden) continue;
            if (c.kind.isTransparent) c.appendLayoutChildren(r); else r.push(c);
        }
    }

    get chosenAlternative() {
        if (this.kind !== NodeKind.fits) return null;
        const c = this.layoutChildren;
        return this.fitsChoice < c.length ? c[this.fitsChoice] : null;
    }

    hostsChosenAlternative(child) {
        if (this.kind === NodeKind.fits) return this.hostsFitsChoice(child);
        if (this.kind.isTransparent && this.layoutParentKind === NodeKind.fits) {
            const owner = this.layoutParent;
            if (owner !== null) return owner.hostsFitsChoice(child);
        }
        return true;
    }

    hostsFitsChoice(child) {
        const chosen = this.chosenAlternative;
        if (chosen === null) return false;
        if (child === chosen) return true;
        return child.kind.isTransparent && child.layoutChildren.some(c => c === chosen);
    }

    get isInactiveAlternative() {
        let child = this;
        let p = this.parent;
        while (p !== null) {
            if (!p.hostsChosenAlternative(child)) return true;
            child = p;
            p = p.parent;
        }
        return false;
    }

    get effectiveFont() {
        let f = this.style.font.clone();
        let p = this.parent;
        while (p !== null) {
            if (p.storedStyle.fontSet) f = f.merged(p.storedStyle.font);
            p = p.parent;
        }
        return f;
    }

    get effectiveForeground() {
        let p = this;
        while (p !== null) {
            const c = p.storedStyle.foreground;
            if (c != null) return c;
            p = p.parent;
        }
        return null;
    }

    get measureMemo() { return this.storedMemo; }
    set measureMemo(v) { this.storedMemo = v; }
    get textMeasureWidth() { return this.storedTextMeasureWidth; }
    set textMeasureWidth(v) { this.storedTextMeasureWidth = v; }
    get needsLayout() { return this.storedNeedsLayout; }
    set needsLayout(v) { this.storedNeedsLayout = v; }
    get subtreeNeedsLayout() { return this.storedSubtreeNeedsLayout; }
    set subtreeNeedsLayout(v) { this.storedSubtreeNeedsLayout = v; }

    get layoutParentKind() {
        if (this.cachedLayoutParentKind !== undefined) return this.cachedLayoutParentKind;
        const k = this.layoutParent?.kind ?? null;
        this.cachedLayoutParentKind = k;
        return k;
    }

    get isInRow() {
        switch (this.layoutParent?.kind) {
            case NodeKind.hstack: case NodeKind.button: case NodeKind.hlist: case NodeKind.hscroll: return true;
            default: return false;
        }
    }

    get alignCode() {
        const c = this.storedStyle.alignCode;
        if (c !== Style.alignUnparsed) return c;
        const parsed = Style.alignCode(this.storedStyle.align);
        this.storedStyle.cacheAlignCode(parsed);
        return parsed;
    }

    alignment(axis) {
        const c = this.alignCode;
        return c === 0 ? Align.center : (Align.fromRaw((c >> (axis === 0 ? 0 : 2)) & 3) ?? Align.center);
    }

    get baselineAligned() { return (this.alignCode & 0x10) !== 0; }

    get layoutParent() {
        let p = this.parent;
        while (p !== null && p.kind.isTransparent) p = p.parent;
        return p;
    }

    get isInBusySubtree() {
        let p = this;
        while (p !== null) {
            if (p.storedStyle.busy) return true;
            p = p.parent;
        }
        return false;
    }

    static forEachPanel3D(scene, body) {
        for (const c of scene.children) {
            if (!c.storedStyle.panel3d.isNull) {
                body(c);
            } else if (c.kind.isTransparent || !c.storedStyle.node3d.isNull) {
                Element.forEachPanel3D(c, body);
            }
        }
    }

    forEachDescendant(body) {
        for (const c of this.children) {
            body(c);
            c.forEachDescendant(body);
        }
    }

    get subtreeCount() {
        let n = 1;
        for (const c of this.children) n += c.subtreeCount;
        return n;
    }
}
Element.touchedBit = 0x01;
Element.renderedBit = 0x02;
Element.mayPaintBit = 0x04;
Element.usesLocalsBit = 0x08;
Element.subtreeUsesLocalsBit = 0x10;
Element.measuredBit = 0x20;
Element.widenedBit = 0x40;
Element.walkStaticBit = 0x80;
Element.directionRTL = 0x10;
Element.directionMirrored = 0x20;
Element.directionMask = 0x30;
Element.heldLayoutBit = 0x40;
Element.keepsScopeBit = 0x80;
Element.shaderPaint = 1;
Element.backgroundPaint = 2;
Element.otherPaint = 4;
Element.textPaint = 8;

export class LoomLazyRowMove {
    constructor(list, key, row, oldOffset) {
        this.list = list;
        this.key = key;
        this.row = row;
        this.oldOffset = oldOffset;
    }
    clone() { return new LoomLazyRowMove(this.list, this.key, this.row, this.oldOffset); }
}

export class UpdateResult {
    constructor(changed = [], removed = [], needsLayout = false, animation = 0, animationCurve = null, lazyRowMoves = []) {
        this.changed = changed;
        this.removed = removed;
        this.needsLayout = needsLayout;
        this.animation = animation;
        this.animationCurve = animationCurve;
        this.lazyRowMoves = lazyRowMoves;
        this.changesChildren = false;
    }
    clone() {
        const r = new UpdateResult(this.changed.slice(), this.removed.slice(), this.needsLayout, this.animation, this.animationCurve, this.lazyRowMoves.slice());
        r.changesChildren = this.changesChildren;
        return r;
    }
}

export class LoomGeometryTarget {
    constructor(element) {
        this.element = element;
        this.published = Value.null;
        this.previous = Value.null;
        this.previousAt = 0;
    }
}

class Stats {
    constructor(elements = 0, evaluations = 0, flushes = 0, rowUpdates = 0) {
        this.elements = elements;
        this.evaluations = evaluations;
        this.flushes = flushes;
        this.rowUpdates = rowUpdates;
    }
    clone() { return new Stats(this.elements, this.evaluations, this.flushes, this.rowUpdates); }
    equals(o) { return o instanceof Stats && o.elements === this.elements && o.evaluations === this.evaluations && o.flushes === this.flushes && o.rowUpdates === this.rowUpdates; }
}

class SourceToken {
    constructor() { this.live = true; }
}

class SourceSubscription {
    constructor(cancel = null, args = [], token = null) {
        this.cancel = cancel;
        this.args = args;
        this.token = token;
    }
    clone() { return new SourceSubscription(this.cancel, this.args, this.token); }
}

class OffMainMainState {
    constructor() {
        this.tickets = new Map();
        this.suppressInvalidation = false;
    }
}

class OffMainSlotState {
    constructor() {
        this.shadow = Value.null;
        this.synced = false;
        this.epoch = 0;
        this.inFlight = 0;
        this.publisher = null;
    }
}

class OffMainHub {
    constructor(document) {
        const slots = document.keyedListSlots;
        this.keyedListSlots = slots;
        const grouped = new Map();
        for (const s of slots) {
            let list = grouped.get(s.slot);
            if (list === undefined) { list = []; grouped.set(s.slot, list); }
            list.push(s);
        }
        this.targetsBySlot = grouped;
        this.states = new Map();
    }

    state(slot) {
        const existing = this.states.get(slot);
        if (existing !== undefined) return existing;
        const created = new OffMainSlotState();
        this.states.set(slot, created);
        return created;
    }

    existingState(slot) {
        return this.states.get(slot) ?? null;
    }
}

class TextProjectionBatch {
    constructor(source) {
        this.source = source;
        this.storedDocument = null;
        this.storedScan = null;
        this.admitted = null;
    }

    get document() {
        if (this.storedDocument !== null) return this.storedDocument;
        const document = this.source.document.clone();
        document.nodes = document.nodes.concat([makeNode(NodeKind.list, [new Prop(PropKey.spacing, PropValue.constant(Value.int(0)))])]);
        document.root = document.nodes.length - 1;
        this.storedDocument = document;
        return document;
    }

    get scan() {
        if (this.storedScan === null) this.storedScan = new LoomDocumentScan(this.document);
        return this.storedScan;
    }

    get slots() {
        const values = this.source.slots;
        const document = this.document;
        if (values.length === document.state.length) return values;
        return document.state.map((s, i) => (i < values.length ? values[i] : s.initial));
    }
}

function makeNode(kind, props) {
    if (typeof Node.init$kind$props$children$locals === 'function') return Node.init$kind$props$children$locals(kind, props);
    return new Node(kind, props);
}

function makeValueBuffer(values) {
    if (typeof ValueBuffer.init$_ === 'function') return ValueBuffer.init$_(values);
    return new ValueBuffer(values);
}

class PropPlan {
    constructor(key, binding, source) {
        this.key = key;
        this.binding = binding;
        this.source = source;
    }
    clone() { return new PropPlan(this.key, this.binding, this.source); }
}

class StaticStyle {
    constructor(style) { this.style = style; }
}

let emptyPropPlan = null;

class NodePropPlan {
    constructor(dynamic = [], deps = SlotSet.empty, selectors = [], usesLocals = false, mayPaint = false, staticPrefix = 0, staticStyle = null) {
        this.dynamic = dynamic;
        this.deps = deps;
        this.selectors = selectors;
        this.usesLocals = usesLocals;
        this.mayPaint = mayPaint;
        this.staticPrefix = staticPrefix;
        this.staticStyle = staticStyle;
    }

    static get empty() {
        if (emptyPropPlan === null) emptyPropPlan = new NodePropPlan();
        return emptyPropPlan;
    }

    sharing(style) {
        return new NodePropPlan(this.dynamic, this.deps, this.selectors, this.usesLocals, this.mayPaint, this.staticPrefix, new StaticStyle(style));
    }
}

function sameElements(a, b) {
    if (a === b) return true;
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}

const RAW = Symbol('LoomRuntime.raw');

export class LoomRuntime {
    constructor(document, environment = null, initialState = new Map(), lazy = true, libraries = null, trust = LoomTrust.untrusted, maximumElements = LoomRuntimeLimits.elements, profiler = null, spanTextLayout = null, imageSizes = null) {
        if (document === RAW) return;
        this.initDesignated(document, environment, initialState, lazy, libraries, trust, true, null, maximumElements, profiler, spanTextLayout, imageSizes);
    }

    static init$document$trust$sharesStaticStyles(document, trust, sharesStaticStyles) {
        const r = new LoomRuntime(RAW);
        r.initDesignated(document, null, new Map(), true, null, trust, sharesStaticStyles, null, LoomRuntimeLimits.elements, null, null, null);
        return r;
    }

    static init$document$environment$initialState$lazy$libraries$trust$sharesStaticStyles$projectionBatch$maximumElements$profiler$spanTextLayout$imageSizes(
        document, environment = null, initialState = new Map(), lazy = true, libraries = null, trust = LoomTrust.untrusted,
        sharesStaticStyles, projectionBatch, maximumElements = LoomRuntimeLimits.elements, profiler = null, spanTextLayout = null, imageSizes = null) {
        const r = new LoomRuntime(RAW);
        r.initDesignated(document, environment, initialState, lazy, libraries, trust, sharesStaticStyles, projectionBatch, maximumElements, profiler, spanTextLayout, imageSizes);
        return r;
    }

    initRuntime1Fields() {
        this.shaderTextureLayers = null;
        this.busyGeneration = 0;
        this.hasBeenBusy = false;
        this.scrollTargetBranches = new Set();
        this.hierarchyGeneration = 0;
        this.storedScrollTargetGeneration = 0;
        this.storedRealizedTooltipCount = 0;
        this.pointerCensusCounts = repeating(0, 5);
        this.isBuildingInitialTree = true;
        this.traceInput = null;
        this.slots = [];
        this.storedRoot = null;
        this.delegate = null;
        this.documentScope = null;
        this.storedEnvironment = null;
        this.storedLibraries = null;
        this.storedTrust = LoomTrust.untrusted;
        this.storedExceeded = null;
        this.meter = new LoomMeter();
        this.work = 0;
        this.nextCheck = 65_536;
        this.frameWorkStart = 0;
        this.actionWorkStart = 0;
        this.slotSizes = [];
        this.remainingStateBytes = LoomRuntimeLimits.stateBytes;
        this.lastActionError = null;
        this.spanTextLayout = null;
        this.storedHostEnvironment = null;
        this.storedImageSizes = null;
        this.storedReadsImageSizes = null;
        this.hostActions = [];
        this.asyncState = null;
        this.handlerDepth = 0;
        this.actionTimers = null;
        this.retiredForTimers = false;
        this.hostSources = [];
        this.subscriptions = [];
        this.sourceDeps = new SlotSet();
        this.sourcesStarted = false;
        this.sourceGeneration = 0;
        this.actionTimerClock = null;
        this.developerAwaitClock = null;
        this.storedRunsChange = null;
        this.suspendedSourceArguments = [];
        this.refreshing = false;
        this.profiler = null;
        this.storedStats = new Stats();
        this.storedLiveElements = 0;
        this.storedHoverHandlers = false;
        this.storedScrubHandlers = false;
        this.storedDropTargets = false;
        this.storedPressHandlers = false;
        this.storedPinchHandlers = false;
        this.storedScrollHandlers = false;
        this.storedLookHandlers = false;
        this.changedSlots = new SlotSet();
        this.activeSlotChanges = new SlotSet();
        this.actionEffects = 0;
        this.changedFields = new Map();
        this.flushFields = [];
        this.fieldsKnown = false;
        this.localPatchLocal = -1;
        this.localPatchFields = [];
        this.localPatchWhole = new SlotSet();
        this.localPatchRecords = [];
        this.localReadSummaries = [];
        this.storedArgumentReads = null;
        this.refinedDeps = [];
        this.hasFlushListOps = false;
        this.boundLists = new Map();
        this.forEachBindings = new Map();
        this.listKeyExtractors = new Map();
        this.keyIndices = new Map();
        this.pendingListOps = new Map();
        this.flushListOps = new Map();
        this.listProjections = new Map();
        this._offMainHub = null;
        this.offMainMain = null;
        this.storedReplacement = null;
        this.markEpoch = 0;
        this.boundaries = [];
        this.boundaryEpoch = 0;
        this.boundaryParent = null;
        this.boundaryVia = null;
        this.boundaryFirst = null;
        this.markCounter = 0;
        this.lazyAllowed = true;
        this.rowHeightHint = null;
        this.lazyRowResources = null;
        this.lazyLists = [];
        this.parkedLazyRows = new Map();
        this.parkedLazyRowWindows = new Map();
        this.lazyRowHasConditionals = new Map();
        this.structureProbeScope = null;
        this.parkedLazyRowFloor = 16;
        this.storedLazyListGeneration = 0;
        this.selectors = new Map();
        this.selectorCount = 0;
        this.selectorSeen = new Map();
        this.pending = new UpdateResult();
        this.willChange = null;
        this.pendingAnimation = 0;
        this.pendingAnimationCurve = null;
        this.exprs = [];
        this.fusedExprs = [];
        this.fuseState = [];
        this.propPlans = [];
        this.nodes = [];
        this.sharesStaticStyles = false;
        this.treeState = [];
        this.trees = [];
        this.prepared = null;
        this.sharedKernels = [];
        this.kernelState = [];
        this.kernels = [];
        this.adoptedKernels = 0;
        this.compiledTiers = true;
        this.inPlaceState = [];
        this.inPlaceKernels = new Map();
        this.loopState = [];
        this.loopKernels = new Map();
        this.maximumElements = LoomRuntimeLimits.elements;
    }

    initDesignated(document, environment, initialState, lazy, libraries, trust, sharesStaticStyles, projectionBatch, maximumElements, profiler, spanTextLayout, imageSizes) {
        initRuntime2Fields(this);
        initRuntime3Fields(this);
        this.initRuntime1Fields();
        const prepared = projectionBatch === null ? LoomDocumentCache.prepared(document) : null;
        this.prepared = prepared;
        this.sharedKernels = prepared?.speculativeKernels() ?? [];
        this.maximumElements = Math.min(Math.max(1, maximumElements), LoomRuntimeLimits.elements);
        this.profiler = profiler;
        this.sharesStaticStyles = sharesStaticStyles;
        if (trust === LoomTrust.app) {
            const list = document.meta.get('shaderTextureLayers')?.asList ?? null;
            if (list !== null) {
                const set = new Set();
                for (const value of list.slice(0, document.nodes.length)) {
                    if (value.k === K.int && value.v >= 0 && value.v < document.nodes.length) set.add(value.v);
                }
                this.shaderTextureLayers = set;
            } else {
                this.shaderTextureLayers = null;
            }
        } else {
            this.shaderTextureLayers = null;
        }
        this.document = document;
        this.storedLibraries = libraries;
        this.storedTrust = trust;
        this.lazyAllowed = lazy;
        this.exprs = document.exprs;
        this.nodes = document.nodes;
        const scan = projectionBatch?.scan ?? prepared?.scan ?? new LoomDocumentScan(document);
        this.hasPagers = scan.hasPagers;
        this.declinesFocus = scan.declinesFocus;
        this.hasLoadMore = scan.hasLoadMore;
        this.hasGeometryBindings = scan.hasGeometryBindings;
        this.hasBlocksPaging = scan.hasBlocksPaging;
        this.hasSwallowsScroll = scan.hasSwallowsScroll;
        this.hasDragThresholds = scan.hasDragThresholds;
        this.hasBusy = scan.hasBusy;
        this.hasBeenBusy = scan.hasConstantBusy;
        this.hasTransitions = scan.hasTransitions;
        this.hasOpacity = scan.hasOpacity;
        this.hasTabOptOuts = scan.hasTabOptOuts;
        this.hasAdjustables = scan.hasAdjustables;
        this.storedEnvironment = environment;
        this.storedImageSizes = imageSizes;
        this.spanTextLayout = spanTextLayout;
        if (projectionBatch !== null) {
            this.slots = projectionBatch.slots.slice();
        } else {
            const initial = initialState ?? new Map();
            this.slots = document.state.map(s => {
                const v = initial instanceof Map ? initial.get(s.name) : (Object.prototype.hasOwnProperty.call(initial, s.name) ? initial[s.name] : undefined);
                return v ?? s.initial;
            });
        }
        if (trustBelow(trust, LoomTrust.app)) this.resetSlotLimits(projectionBatch);
        this.resolveHost();
        this.meterEnter();
        this.root = this.instantiate(document.root, LocalScope.empty, null);
        this.meterLeave();
        this.isBuildingInitialTree = false;
        this.pending = new UpdateResult();
        this.pending.needsLayout = true;
    }

    get scrollTargetGeneration() { return this.storedScrollTargetGeneration; }
    set scrollTargetGeneration(v) { this.storedScrollTargetGeneration = v; }
    get realizedTooltipCount() { return this.storedRealizedTooltipCount; }
    set realizedTooltipCount(v) { this.storedRealizedTooltipCount = v; }

    get pointerCensus() {
        let census = 0;
        for (let i = 0; i < this.pointerCensusCounts.length; i++) if (this.pointerCensusCounts[i] > 0) census |= 1 << i;
        return census;
    }
    get root() { return this.storedRoot; }
    set root(v) { this.storedRoot = v; }

    get environment() { return this.storedEnvironment; }
    set environment(v) {
        this.storedEnvironment = v;
        if (this.hostEnvironment !== null) this.hostEnvironment.inner = v;
    }

    get libraries() { return this.storedLibraries; }
    set libraries(v) {
        this.storedLibraries = v ?? null;
        this.resolveHost();
    }

    get trust() { return this.storedTrust; }
    set trust(newValue) {
        const oldValue = this.storedTrust;
        this.storedTrust = newValue;
        if (newValue === LoomTrust.app) this.exceeded = null;
        else if (oldValue === LoomTrust.app) this.resetSlotLimits();
        this.resolveHost();
    }

    get exceeded() { return this.storedExceeded; }
    set exceeded(v) { this.storedExceeded = v; }

    meterEnter() {
        const now = this.meter.idle ? LoomTraceClock.uptimeNanoseconds() : 0;
        this.meter.enter(now);
    }

    meterLeave() {
        const now = this.meter.closing ? LoomTraceClock.uptimeNanoseconds() : 0;
        this.meter.leave(now);
    }

    get meterExpired() {
        if (!this.meter.running) return false;
        const now = LoomTraceClock.uptimeNanoseconds();
        return this.meter.expired(now);
    }

    get hostEnvironment() { return this.storedHostEnvironment; }
    set hostEnvironment(v) {
        this.storedHostEnvironment = v ?? null;
        if (this.storedHostEnvironment !== null) this.storedHostEnvironment.imageSizes = this.imageSizes;
    }

    get imageSizes() { return this.storedImageSizes; }
    set imageSizes(v) {
        this.storedImageSizes = v ?? null;
        if (this.hostEnvironment === null) this.hostEnvironment = new HostEnvironment(this.environment, []);
        if (this.hostEnvironment !== null) this.hostEnvironment.imageSizes = this.imageSizes;
    }

    imageSizeValue(name) { return VM.imageSizeValue(this.imageSizes ? this.imageSizes(name) : null); }

    get readsImageSizes() {
        if (this.storedReadsImageSizes === null) {
            this.storedReadsImageSizes = this.document.exprs.some(expr =>
                expr.code.some(ins => ins.$ === 'call' && ins._0 === Builtin.imageSize));
        }
        return this.storedReadsImageSizes;
    }
    set readsImageSizes(v) { this.storedReadsImageSizes = v; }

    get defaultAwaitTimeout() { return this.asyncState?.defaultAwaitTimeout ?? LoomRuntimeLimits.defaultAwaitTimeout; }
    set defaultAwaitTimeout(v) { this.ensureAsyncState().defaultAwaitTimeout = v; }

    get pendingAwaitCount() { return this.asyncState?.pendingCost ?? 0; }

    cancelPendingAwaits() {
        this.asyncState?.cancelAll(false);
    }

    ensureAsyncState() {
        if (this.asyncState !== null) return this.asyncState;
        const state = new LoomAsyncState();
        this.asyncState = state;
        return state;
    }

    stopSources() {
        if (this.isPreparingLazyRowResource) return;
        this.sourceGeneration += 1;
        const cancels = this.subscriptions;
        this.subscriptions = [];
        for (const c of cancels) if (c.token !== null) c.token.live = false;
        for (const c of cancels) if (c.cancel !== null) c.cancel();
    }

    get activeSubscriptions() { return this.subscriptions.reduce((n, s) => n + (s.cancel === null ? 0 : 1), 0); }

    developerSources() {
        const redactor = this.redactor();
        const document = this.document;
        const out = [];
        document.sources.forEach((source, index) => {
            const fn = source.function, slot = source.slot;
            if (!(fn >= 0 && fn < document.functions.length) || !(slot >= 0 && slot < document.state.length)) return;
            const name = document.state[slot].name;
            const entry = index < this.subscriptions.length ? this.subscriptions[index] : new SourceSubscription();
            out.push({
                name: document.functions[fn],
                slot: name,
                arguments: entry.args.map(v => redactor.value(v)),
                value: redactor.slot(name, this.slots[slot]),
                connected: entry.cancel !== null,
            });
        });
        return out;
    }

    developerCall(index, args) {
        if (!(index >= 0 && index < this.exprs.length) || args.length > 255) return null;
        const call = new Expr([...args.map(a => Instr.push(a)), Instr.apply(index, args.length)]);
        const spent = { value: 0 };
        const allowance = trustBelow(this.trust, LoomTrust.app) ? VM.stepLimit : LoomRuntimeLimits.appExpressionSteps;
        return VM.eval$_$slots$locals$env$program$work$allowance(call, this.slots, makeValueBuffer([]), this.hostEnvironment ?? this.environment, this.exprs, spent, allowance);
    }

    get developerTimers() { return this.actionTimers?.inventory ?? []; }

    get developerTimerClock() { return this.actionTimerClock; }
    set developerTimerClock(v) { this.actionTimerClock = v; }

    get developerAwaits() {
        const pending = this.asyncState?.pending;
        if (pending == null) return [];
        const out = [...pending.values()].map(p => ({ id: p.id, exclusive: p.exclusiveKey != null, timed: p.cancelTimer != null }));
        return out.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    }

    startSources() {
        const generation = this.sourceGeneration + 1;
        this.stopSources();
        if (generation !== this.sourceGeneration) return;
        this.sourceDeps = new SlotSet();
        if (!this.sourcesStarted) return;
        const document = this.document;
        this.subscriptions = document.sources.map(() => new SourceSubscription());
        const limit = this.trust === LoomTrust.app ? document.sources.length : LoomRuntimeLimits.sourceSubscriptions;
        const sources = document.sources.slice(0, limit);
        for (let i = 0; i < sources.length; i++) {
            const source = sources[i];
            if (generation !== this.sourceGeneration) return;
            for (const a of source.args) if (a < this.exprs.length) this.sourceDeps.formUnion(this.exprs[a].deps);
            const args = source.args.map(a => this.eval(a, []));
            const previous = i < this.suspendedSourceArguments.length ? this.suspendedSourceArguments[i] : null;
            this.subscribe(i, args, previous, generation);
        }
        if (generation === this.sourceGeneration) this.suspendedSourceArguments = [];
    }

    subscribe(i, args, previous, generation) {
        if (generation !== this.sourceGeneration || !(i >= 0 && i < this.subscriptions.length)) return;
        const source = this.document.sources[i];
        this.subscriptions[i].args = args;
        const fn = source.function;
        if (!(fn < this.hostSources.length)) return;
        const subscribe = this.hostSources[fn];
        if (subscribe == null) return;
        const slot = source.slot;
        const token = new SourceToken();
        this.subscriptions[i].token = token;
        const call = new LoomCall(
            0,
            this.delegate,
            slot < this.slots.length ? this.slots[slot] : Value.null,
            previous,
            this.trust,
            null,
            null,
            (field, ops) => {
                if (!token.live || ops.length === 0 || !this.applyListOps$slot$field$_(slot, field, ops)) return false;
                if (this.runsChange && slot < this.document.state.length) {
                    this.handle('change', [Value.string(this.document.state[slot].name)]);
                }
                return true;
            },
            (name, values) => {
                DispatchQueue.main.async(() => {
                    if (!token.live) return;
                    this.handle(name, values);
                });
            },
        );
        const cancel = subscribe(args, call, value => {
            if (!token.live) return;
            this.deliver(slot, value);
        });
        if (generation === this.sourceGeneration) {
            this.subscriptions[i].cancel = () => {
                token.live = false;
                cancel();
            };
        } else {
            token.live = false;
            cancel();
        }
    }

    get runsChange() {
        if (this.storedRunsChange === null) this.storedRunsChange = this.document.handlers.some(h => h.name === 'change');
        return this.storedRunsChange;
    }

    deliver(slot, value) {
        this.traceInput?.('source', this.document.state[slot].name, [value]);
        if (!this.set$slot$_(slot, value)) return;
        if (this.runsChange && slot < this.document.state.length) this.handle('change', [Value.string(this.document.state[slot].name)]);
    }

    refreshSources(changed) {
        const generation = this.sourceGeneration;
        let restarted = false;
        const sources = this.document.sources;
        for (let i = 0; i < sources.length; i++) {
            if (!(i < this.subscriptions.length)) continue;
            const source = sources[i];
            if (!source.args.some(a => a < this.exprs.length && this.exprs[a].deps.intersects(changed))) continue;
            const args = source.args.map(a => this.eval(a, []));
            if (generation !== this.sourceGeneration) return true;
            const old = this.subscriptions[i];
            const oldArgs = old.args, oldCancel = old.cancel, oldToken = old.token;
            if (eq(args, oldArgs)) continue;
            this.subscriptions[i].cancel = null;
            if (oldToken !== null) oldToken.live = false;
            if (oldCancel !== null) oldCancel();
            if (generation !== this.sourceGeneration) return true;
            this.subscribe(i, args, oldArgs, generation);
            restarted = true;
        }
        return restarted;
    }

    suspendSources() {
        if (!this.sourcesStarted) return;
        this.sourcesStarted = false;
        this.suspendedSourceArguments = this.subscriptions.map(s => s.args);
        this.stopSources();
    }

    activateSources() {
        if (this.isPreparingLazyRowResource) return;
        this.sourcesStarted = true;
        this.startSources();
    }

    adopt(newLibraries) {
        if (newLibraries === this.libraries) return;
        const current = this.libraries;
        if (newLibraries == null || current == null || this.document.functions.length === 0) {
            this.libraries = newLibraries ?? null;
            return;
        }
        const hasAsync = this.document.hasAsyncActions;
        const a = current.resolve(this.document, this.trust), b = newLibraries.resolve(this.document, this.trust);
        const present = list => list.map(x => x != null);
        const same = eq(present(a.pure), present(b.pure)) && eq(present(a.actions), present(b.actions)) && eq(present(a.sources), present(b.sources))
            && (!hasAsync || (eq(present(a.asyncActions), present(b.asyncActions)) && eq(a.asyncAllowed, b.asyncAllowed)));
        if (!same) this.libraries = newLibraries;
    }

    invalidateAllLayout() {
        const visit = e => {
            e.measuredFor = null;
            e.needsLayout = true;
            e.subtreeNeedsLayout = true;
            e.touched = true;
            e.textLayout = null;
            if (e.isLazy) e.offsetsValid = false;
            e.children.forEach(visit);
        };
        visit(this.root);
        this.pending.needsLayout = true;
    }

    refreshEnvironment() {
        if (this.isPreparingLazyRowResource) return;
        this.refreshing = true;
        const saved = this.beginMarks();
        this.update(this.root, new SlotSet(), false);
        this.parkedLazyRows.clear();
        this.markEpoch = saved;
        if (this.boundaries.length !== 0) this.handOffBoundaries();
        this.refreshing = false;
        if (this.pending.changed.length !== 0 || this.pending.needsLayout || this.valueChanges.length !== 0) this.delegate?.loomRuntimeNeedsFlush(this);
    }

    resolveHost() {
        const document = this.document;
        if (document.functions.length === 0) {
            if (this.hostEnvironment === null) this.hostEnvironment = new HostEnvironment(this.environment, []);
            return;
        }
        const hasAsync = document.hasAsyncActions;
        const count = document.functions.length;
        const resolved = this.libraries != null ? this.libraries.resolve(document, this.trust) : null;
        const bindings = resolved !== null
            ? { pure: resolved.pure.slice(), actions: resolved.actions, asyncActions: resolved.asyncActions, asyncAllowed: resolved.asyncAllowed, sources: resolved.sources }
            : { pure: repeating(null, count), actions: repeating(null, count), asyncActions: repeating(null, count), asyncAllowed: repeating(false, count), sources: repeating(null, count) };
        const names = document.functions;
        if (LoomStandardLibrary.scopedPluginQueries.size !== 0) {
            for (let index = 0; index < names.length; index++) {
                if (bindings.pure[index] == null) continue;
                const query = LoomStandardLibrary.scopedPluginQueries.get(names[index]);
                if (query == null) continue;
                bindings.pure[index] = args => query(args, this.delegate);
            }
        }
        for (let index = 0; index < names.length; index++) {
            if (bindings.pure[index] == null) continue;
            const query = LoomStandardLibrary.environmentQueries.get(names[index]);
            if (query == null) continue;
            bindings.pure[index] = args => query(args, this.environment);
        }
        const spanTextLayout = this.spanTextLayout;
        if (spanTextLayout != null) {
            for (let index = 0; index < names.length; index++) {
                const name = names[index];
                if (!(name === 'text.measure' || name === 'text.size' || name === 'text.drawingSize')) continue;
                const fallback = bindings.pure[index];
                if (fallback == null) continue;
                bindings.pure[index] = args => LoomTextMeasure.hostMeasurement(name, args, spanTextLayout) ?? fallback(args);
            }
        }
        this.hostActions = bindings.actions;
        if (hasAsync) {
            const state = this.ensureAsyncState();
            state.hostAsync = bindings.asyncActions;
            state.hostAsyncAllowed = bindings.asyncAllowed;
        } else if (this.asyncState !== null) {
            this.asyncState.hostAsync = [];
            this.asyncState.hostAsyncAllowed = [];
        }
        this.hostSources = bindings.sources;
        this.hostEnvironment = new HostEnvironment(this.environment, bindings.pure);
        if (this.sourcesStarted) this.startSources();
    }

    get stats() { return this.storedStats; }
    set stats(v) { this.storedStats = v; }
    get liveElements() { return this.storedLiveElements; }
    set liveElements(v) { this.storedLiveElements = v; }
    get hoverHandlers() { return this.storedHoverHandlers; }
    set hoverHandlers(v) { this.storedHoverHandlers = v; }
    get scrubHandlers() { return this.storedScrubHandlers; }
    set scrubHandlers(v) { this.storedScrubHandlers = v; }
    get dropTargets() { return this.storedDropTargets; }
    set dropTargets(v) { this.storedDropTargets = v; }
    get pressHandlers() { return this.storedPressHandlers; }
    set pressHandlers(v) { this.storedPressHandlers = v; }
    get pinchHandlers() { return this.storedPinchHandlers; }
    set pinchHandlers(v) { this.storedPinchHandlers = v; }
    get scrollHandlers() { return this.storedScrollHandlers; }
    set scrollHandlers(v) { this.storedScrollHandlers = v; }
    get lookHandlers() { return this.storedLookHandlers; }
    set lookHandlers(v) { this.storedLookHandlers = v; }

    noteChangedSlot(slot) {
        this.actionEffects += 1;
        this.changedSlots.insert(slot);
    }

    get argumentReads() {
        if (this.storedArgumentReads === null) this.storedArgumentReads = new LoomArgumentReads(this.exprs);
        return this.storedArgumentReads;
    }

    get replacement() { return this.storedReplacement; }
    set replacement(v) {
        this.storedReplacement = v ?? null;
        if (this.storedReplacement !== null) {
            this.retiredForTimers = true;
            this.cancelScheduledActions();
            this.asyncState?.cancelAll(true);
        }
    }

    cancelScheduledActions() {
        const timers = this.actionTimers;
        this.actionTimers = null;
        timers?.cancelAll();
    }

    get successor() {
        let next = this.replacement;
        while (next !== null && next.replacement !== null) next = next.replacement;
        return next;
    }

    offMainHub() {
        if (this._offMainHub !== null) return this._offMainHub;
        const created = new OffMainHub(this.document);
        this._offMainHub = created;
        return created;
    }

    get keyedListSlots() { return this.offMainHub().keyedListSlots; }

    get lazyListGeneration() { return this.storedLazyListGeneration; }

    editLazyLists(body) {
        body(this.lazyLists);
        this.storedLazyListGeneration += 1;
    }

    get lazyForEaches() {
        this.pruneLazyLists();
        return this.lazyLists.slice();
    }

    registerLazyList(list) {
        if (list.lazyState.isRegisteredLazyList) return;
        list.lazyState.isRegisteredLazyList = true;
        this.editLazyLists(lists => { lists.push(list); });
    }

    retireLazyList(list) {
        list.lazyState.isRegisteredLazyList = false;
        this.discardParkedLazyRows$_(list);
    }

    pruneLazyLists() {
        const lists = this.lazyLists.slice();
        let kept = [];
        let removed = false;
        for (let index = 0; index < lists.length; index++) {
            const list = lists[index];
            let x = list;
            while (x.parent !== null) x = x.parent;
            if (x === this.root) {
                if (removed) kept.push(list);
                continue;
            }
            this.retireLazyList(list);
            if (!removed) {
                kept = lists.slice(0, index);
                removed = true;
            }
        }
        if (removed) this.editLazyLists(l => { l.length = 0; for (const k of kept) l.push(k); });
    }

    get hasLazyRowResources() { return this.lazyRowResources?.isActive === true; }
    get hasPendingLazyRowRemovals() { return this.lazyRowResources?.awaitsRetirement === true; }
    get isPreparingLazyRowResource() { return this.lazyRowResources?.preparing === true; }

    bindLazyRowResources(list, prepare, retire) {
        if (this.isPreparingLazyRowResource || this.trust !== LoomTrust.app || !this.lazyAllowed || !list.isLazy || list.children.length !== 0
            || !this.lazyForEaches.some(l => l === list)) return false;
        const node = this.nodes[list.node];
        if (!this.supportsLazyRowResourceKey(node)) return false;
        const resources = this.lazyRowResources ?? new LazyRowResources();
        if (resources.bindings.has(list)) return false;
        resources.bindings.set(list, new LazyRowResources.Binding(prepare, retire));
        this.lazyRowResources = resources;
        if (this.hasHeightHint(list) && list.rowCount > 0) {
            list.rowHeights = this.hintedHeights(list, this.forEachItems(list, node));
            list.offsetsValid = false;
            this.mark(list, Dirty.layout);
        }
        return true;
    }

    supportsLazyRowResourceKey(node) {
        const key = node.prop(PropKey.key);
        if (key == null) return true;
        switch (key.$) {
            case 'constant':
                return true;
            case 'expr': {
                const item = node.locals;
                return this.exprs[key._0].code.every(instruction => {
                    switch (instruction.$) {
                        case 'local': return instruction._0 === item;
                        case 'slot': case 'call': case 'host': case 'apply': case 'each': return false;
                        default: return true;
                    }
                });
            }
            default:
                return false;
        }
    }

    tracksLazyRowRemoval(root) {
        return this.lazyRowResources?.removals.has(root) === true;
    }

    mergeLazyRowRemovals(removed) {
        const resources = this.lazyRowResources;
        if (resources === null || resources.removals.size === 0) return false;
        const count = removed.length;
        const present = new Set(removed);
        for (const [id, removal] of resources.removals) {
            if (!present.has(id)) removed.push(removal.root);
        }
        return removed.length !== count;
    }

    finishLazyRowRemovals(removed) {
        const resources = this.lazyRowResources;
        if (resources === null || !resources.awaitsRetirement) return;
        const retiring = resources.takeRetiring(removed);
        if (retiring.length === 0) return;
        resources.retiringBatches += 1;
        try {
            for (const lease of retiring) lease.end();
        } finally {
            resources.retiringBatches -= 1;
            if (this.lazyRowResources === resources && !resources.isActive) this.lazyRowResources = null;
        }
    }

    endLazyRowResources(detach) {
        const resources = this.lazyRowResources;
        if (resources === null || !resources.isActive || resources.preparing) return false;
        this.lazyRowResources = null;
        detach(this.root);
        for (const removal of resources.removals.values()) detach(removal.root);
        for (const lease of resources.takeRetiring([...resources.removals.values()].map(r => r.root))) lease.end();
        for (const lease of resources.live.values()) lease.end();
        return true;
    }

    realize(e, i) {
        if (this.isPreparingLazyRowResource) return null;
        const rows = e.lazyRows;
        if (rows === null) return null;
        const count = rows.length;
        if (!(i >= 0 && i < count) || !e.lazyState.isRegisteredLazyList) return null;
        const existing = rows[i];
        if (existing != null) return existing;
        if (trustBelow(this.trust, LoomTrust.app) && (this.exceeded !== null || this.liveElements >= this.maximumElements)) {
            if (this.exceeded === null) this.exceeded = `more than ${this.maximumElements} elements`;
            return null;
        }
        const node = this.nodes[e.node];
        const item = this.forEachItem(e, node, i);
        if (item === null) return null;
        this.meterEnter();
        let row;
        try {
            row = this.reuseLazyRow(e, node, item, i) ?? this.makeRow(e, node, item, i, this.lazyRowResources);
            const span = e.insertedSpan;
            if (span !== null && span.contains(i)) row.dirty |= Dirty.inserted;
            e.setLazyRow(i, row);
            e.storedChildren.push(row);
            this.mark(e, Dirty.children, undefined, true);
            this.addDepsUp(e, row);
            this.noteLazyRowWindow(e);
        } finally {
            this.meterLeave();
        }
        return row;
    }

    textProjectionSlots(list) {
        const dependencies = new SlotSet();
        const visited = new Set();
        const nodes = this.nodes;
        const visit = (index, children) => {
            if (!(index >= 0 && index < nodes.length) || visited.has(index)) return;
            visited.add(index);
            for (const prop of nodes[index].props) {
                switch (prop.value.$) {
                    case 'expr': dependencies.formUnion(this.exprs[prop.value._0].deps); break;
                    case 'binding':
                        if (prop.key !== PropKey.scrollBinding && prop.key !== PropKey.geometryBinding) dependencies.insert(prop.value._0);
                        break;
                    default: break;
                }
            }
            if (children) for (const child of nodes[index].children) visit(child, true);
        };
        visit(list.node, true);
        let parent = list.parent;
        while (parent !== null) {
            visit(parent.node, false);
            parent = parent.parent;
        }
        return dependencies.slots.filter(s => s >= 0 && s < this.slots.length);
    }

    projectLazyRow(list, index, environment, maximumElements, batch) {
        if (batch.source !== this || this.trust !== LoomTrust.app || this.hasPendingChanges || this.hasPendingLazyRowRemovals || this.hasLazyRowResources
            || !list.isLazy || !(index >= 0) || !(index < list.rowCount)) return null;
        const parent = list.layoutParent;
        if (parent === null || parent.kind !== NodeKind.list || list.isLazyGrid) return null;
        const node = this.nodes[list.node];
        const value = this.structuralValue(list, node, PropKey.items);
        const order = list.displayOrder;
        const mapped = (order !== null && index >= 0 && index < order.length) ? order[index] : index;
        const item = this.item(value, mapped);
        if (item === null) return null;
        const projection = LoomRuntime.init$document$environment$initialState$lazy$libraries$trust$sharesStaticStyles$projectionBatch$maximumElements$profiler$spanTextLayout$imageSizes(
            batch.document, null, new Map(), false, null, LoomTrust.user, true, batch, maximumElements);
        if (projection.exceeded !== null) return null;
        projection.hostEnvironment = null;
        projection.environment = environment;
        const projectedList = new Element(list.node, NodeKind.group, LocalScope.make$_(list.scope));
        projectedList.storedStyle.font = list.effectiveFont;
        projectedList.storedStyle.fontSet = true;
        projectedList.storedStyle.foreground = list.effectiveForeground;
        projection.root.children = [projectedList];
        projectedList.parent = projection.root;
        projection.meterEnter();
        const row = projection.makeRow(projectedList, node, item, index);
        projection.meterLeave();
        projectedList.children = [row];
        projection.recomputeSubtree(projectedList);
        projection.recomputeSubtree(projection.root);
        if (projection.exceeded !== null) return null;
        return { runtime: projection, row };
    }

    endInsertions() {
        this.pruneLazyLists();
        for (const fe of this.lazyLists) {
            if (fe.insertedSpan === null) continue;
            fe.insertedSpan = null;
        }
    }

    unrealize(e, i) {
        if (this.isPreparingLazyRowResource) return;
        const rows = e.lazyRows;
        if (rows === null) return;
        const count = rows.length;
        if (!(i >= 0 && i < count)) return;
        const row = rows[i];
        if (row == null || !e.lazyState.isRegisteredLazyList) return;
        e.setLazyRow(i, null);
        const children = e.storedChildren;
        const n = children.length;
        let a = 0, b = n - 1;
        while (a <= b) {
            if (children[a] === row) { children.splice(a, 1); break; }
            if (children[b] === row) { children.splice(b, 1); break; }
            a += 1;
            b -= 1;
        }
        this.parkLazyRow(row, e);
        this.mark(e, Dirty.children, undefined, true);
    }

    parkLazyRow(row, list) {
        const count = this.removeCounting(row);
        this.dropGeometryTargets(row);
        if (!(!this.document.hasAppearanceHandlers || !(row.keepsScope || this.handlesAppearance(row)))) return;
        if (this.runsExclusiveAction(row)) return;
        const structure = this.rowTemplateHasConditionals(list.node) ? this.lazyRowStructure(row) : LazyRowStructure.empty;
        const pool = this.parkedLazyRows.get(list) ?? [];
        this.parkedLazyRows.delete(list);
        pool.push(new ParkedLazyRow(row, structure, count));
        const limit = this.parkedLazyRowLimit(list);
        if (pool.length > limit) {
            const extra = pool.length - limit;
            for (const dropped of pool.slice(0, extra)) this.discardNestedParkedLazyRows(dropped.row);
            pool.splice(0, extra);
        }
        this.parkedLazyRows.set(list, pool);
        if (list.rowCount === 0) this.discardParkedLazyRows$_(list);
    }

    handlesAppearance(e) {
        return e.style.onAppear != null || e.style.onDisappear != null || e.children.some(c => this.handlesAppearance(c));
    }

    runsExclusiveAction(row) {
        const running = this.asyncState?.activeExclusive;
        if (running == null || running.size === 0) return false;
        for (const key of running.values()) {
            let element = key.element?.element ?? null;
            while (element !== null && element !== row) element = element.parent;
            if (element !== null) return true;
        }
        return false;
    }

    noteLazyRowWindow(list) {
        this.parkedLazyRowWindows.set(list, Math.max(this.parkedLazyRowWindows.get(list) ?? 0, list.children.length));
    }

    parkedLazyRowLimit(list) {
        const window = Math.max(this.parkedLazyRowWindows.get(list) ?? 0, list.children.length, list.renderedRange.count, list.createdRange.count);
        return Math.max(this.parkedLazyRowFloor, window);
    }

    discardParkedLazyRows$_(list) {
        this.parkedLazyRows.delete(list);
        this.parkedLazyRowWindows.delete(list);
    }

    discardNestedParkedLazyRows(row) {
        if (row.isLazy) this.discardParkedLazyRows$_(row);
        Element.withEach(row.children, c => this.discardNestedParkedLazyRows(c));
    }

    discardParkedLazyRows$reading(changed) {
        for (const [list, pool] of [...this.parkedLazyRows]) {
            const current = pool.filter(p => !p.row.subtreeDeps.intersects(changed));
            if (current.length < pool.length) {
                if (current.length === 0) this.parkedLazyRows.delete(list); else this.parkedLazyRows.set(list, current);
            }
        }
    }

    reuseLazyRow(list, node, item, index) {
        if (this.refreshing) return null;
        const match = this.parkedLazyRowIndex(list, node, item, index);
        if (match === null) return null;
        const pool = this.parkedLazyRows.get(list);
        if (pool === undefined) return null;
        const entry = pool.splice(match, 1)[0];
        if (pool.length === 0) this.parkedLazyRows.delete(list);
        const row = entry.row;
        if (row.subtreeDeps.intersects(this.activeSlotChanges) || row.subtreeDeps.intersects(this.changedSlots)) {
            this.discardNestedParkedLazyRows(row);
            return null;
        }
        this.rebindLazyRow(row, entry.elementCount, list, node, item, index);
        return row;
    }

    parkedLazyRowIndex(list, node, item, index) {
        const pool = this.parkedLazyRows.get(list);
        if (pool === undefined || pool.length === 0) return null;
        if (!this.rowTemplateHasConditionals(list.node)) return pool.length - 1;
        const planned = this.plannedLazyRowStructure(list, node, item, index);
        if (planned === null) return pool.length - 1;
        for (let i = pool.length - 1; i >= 0; i--) if (pool[i].structure.equals(planned)) return i;
        return null;
    }

    rebindLazyRow(row, elementCount, list, node, item, index) {
        this.lazyRowResources?.recycle(row);
        this.dropPendingRemoved(row);
        this.liveElements += elementCount;
        this.prepareReboundLazyRow(row);
        row.parent = list;
        const scope = row.scope;
        const base = node.locals;
        scope.copyPrefix(list.scope, base);
        scope.set(base, item);
        scope.set(base + 1, Value.int(index));
        row.key = this.rowKey$_$scope$item(node, scope, item);
        this.prepareLazyRowResources(row, list, item);
        const earlierValueChanges = this.valueChanges.length;
        Element.withEach(row.children, child => {
            this.update(child, new SlotSet(), true);
        });
        this.valueChanges.splice(earlierValueChanges);
        this.refreshReboundLazyRow(row);
        this.recomputeSubtree(row);
    }

    prepareReboundLazyRow(e) {
        e.resetSingleForReuse();
        if (e.storedStyle.tooltip.length !== 0) this.realizedTooltipCount += 1;
        const census = PointerCensus.of(e);
        if (census !== 0) this.countPointerCensus(0, census);
        Element.withEach(e.children, c => this.prepareReboundLazyRow(c));
    }

    prepareLazyRowResources(row, list, item) {
        const resources = this.lazyRowResources;
        if (resources === null) return;
        const binding = resources.bindings.get(list);
        if (binding == null || this.trust !== LoomTrust.app || !this.lazyAllowed) return;
        const lifetime = new LoomLazyRowLifetime(row.key);
        resources.live.set(row, new LazyRowResources.Lease(lifetime, binding.retire));
        resources.preparing = true;
        binding.prepare(lifetime, item);
        resources.preparing = false;
    }

    dropPendingRemoved(row) {
        const list = this.pending.removed;
        if (list.length === 0) return;
        const index = list.lastIndexOf(row);
        if (index >= 0) list.splice(index, 1);
    }

    refreshReboundLazyRow(row) {
        const visit = e => {
            e.dirty |= Dirty.created | Dirty.paint | Dirty.layout;
            e.needsLayout = true;
            e.subtreeNeedsLayout = true;
            e.cullPlain = 0;
            e.rendered = false;
            e.touched = true;
            e.measuredFor = null;
            e.textLayout = null;
            if (e.kind === NodeKind.scroll) this.registerScrollTarget(e);
            if (e.isLazy) this.registerLazyList(e);
            if (e.style.geometryBinding != null || e.style.scrollBinding != null) {
                this.geometryTargets.push(new LoomGeometryTarget(e));
            }
            if (e.kind === NodeKind.forEach) {
                const binding = this.forEachBinding(e.node);
                if (binding != null) {
                    const tk = listTargetKey(binding.target);
                    let bound = this.boundLists.get(tk);
                    if (bound === undefined) {
                        bound = new Map();
                        this.boundLists.set(tk, bound);
                    }
                    bound.set(e, e);
                }
            }
            if (e.selectorKeys.length !== 0) {
                const keys = e.selectorKeys;
                e.selectorKeys = [];
                for (const k of keys) this.removeSelector(e, k.slot, k.key);
                e.selectorKeys = keys;
            }
            const plan = this.propPlan(e.node);
            if (e !== row) e.mayPaint = plan.mayPaint;
            if (plan.selectors.length !== 0) {
                for (const selector of plan.selectors) {
                    this.register(e, selector.slot, selector.key.value$_$_(this.slots, e.locals));
                }
            }
            if (!this.isBuildingInitialTree) this.notePendingChanged(e);
            Element.withEach(e.children, visit);
        };
        visit(row);
    }

    dropGeometryTargets(root) {
        if (this.geometryTargets.length === 0) return;
        const ids = new Set();
        const collect = e => {
            if (e.style.geometryBinding != null || e.style.scrollBinding != null) ids.add(e);
            Element.withEach(e.children, collect);
        };
        collect(root);
        if (ids.size === 0) return;
        this.geometryTargets = this.geometryTargets.filter(target => {
            const element = target.element;
            if (element == null) return false;
            return !ids.has(element);
        });
    }

    rowTemplateHasConditionals(nodeId) {
        const cached = this.lazyRowHasConditionals.get(nodeId);
        if (cached !== undefined) return cached;
        let found = false;
        const walk = id => {
            if (found) return;
            const child = this.nodes[id];
            if (child.kind === NodeKind.conditional) {
                found = true;
                return;
            }
            if (child.kind === NodeKind.forEach) return;
            for (const grandchild of child.children) walk(grandchild);
        };
        for (const child of this.nodes[nodeId].children) walk(child);
        this.lazyRowHasConditionals.set(nodeId, found);
        return found;
    }

    lazyRowStructure(row) {
        const keys = LazyRowStructure.empty;
        const walk = e => {
            if (e.kind === NodeKind.conditional) keys.append(e.key.equals(Value.true));
            Element.withEach(e.children, walk);
        };
        Element.withEach(row.children, walk);
        return keys;
    }

    plannedLazyRowStructure(list, node, item, index) {
        const base = node.locals;
        const needed = base + 2;
        let scope;
        const cached = this.structureProbeScope;
        if (cached !== null && cached.count >= needed) {
            scope = cached;
        } else {
            scope = LocalScope.make$capacity(needed);
            this.structureProbeScope = scope;
        }
        scope.setCount(needed);
        scope.copyPrefix(list.scope, base);
        scope.set(base, item);
        scope.set(base + 1, Value.int(index));
        try {
            const keys = LazyRowStructure.empty;
            let unknown = false;
            const walk = (id, scope) => {
                if (unknown) return;
                const child = this.nodes[id];
                switch (child.kind) {
                    case NodeKind.bind: case NodeKind.forEach:
                        unknown = true;
                        break;
                    case NodeKind.conditional: {
                        const cond = this.plannedCondition(child, scope);
                        keys.append(cond);
                        const kids = child.children;
                        const branch = cond ? (kids.count > 0 ? kids.get(0) : null) : (kids.count > 1 ? kids.get(1) : null);
                        if (branch === null || branch === undefined) return;
                        const branchNode = this.nodes[branch];
                        if (branchNode.kind === NodeKind.group) {
                            for (const grandchild of branchNode.children) walk(grandchild, scope);
                        } else {
                            walk(branch, scope);
                        }
                        break;
                    }
                    default:
                        for (const grandchild of child.children) walk(grandchild, scope);
                }
            };
            for (const child of node.children) walk(child, scope);
            return unknown ? null : keys;
        } finally {
            for (let i = 0; i < needed; i++) scope.set(i, Value.null);
        }
    }

    plannedCondition(node, scope) {
        const value = node.prop(PropKey.condition);
        switch (value?.$) {
            case 'constant': return value._0.isTruthy;
            case 'expr': return this.eval(value._0, scope).isTruthy;
            case 'binding': return value._0 >= 0 && value._0 < this.slots.length ? this.slots[value._0].isTruthy : false;
            default: return false;
        }
    }

    propPlan(n) {
        if (n < this.propPlans.length) {
            const plan = this.propPlans[n];
            if (plan != null) return plan;
        }
        return this.buildPropPlan(n);
    }

    initialPropPlan(n) {
        const plan = n < this.propPlans.length ? this.propPlans[n] : null;
        if (plan == null) return this.buildPropPlan(n);
        return plan.staticPrefix > 0 && plan.staticStyle === null ? this.buildStaticStyle(n, plan) : plan;
    }

    buildStaticStyle(n, plan) {
        const style = new Style();
        for (const p of this.nodes[n].props.slice(0, plan.staticPrefix)) {
            if (p.value.$ !== 'constant') continue;
            switch (p.key) {
                case PropKey.condition: case PropKey.items: case PropKey.key: case PropKey.rowHeight: continue;
                default: style.apply(p.key, p.value._0);
            }
        }
        if (style.alignCode === Style.alignUnparsed) style.cacheAlignCode(Style.alignCode(style.align));
        const shared = plan.sharing(style);
        this.propPlans[n] = shared;
        return shared;
    }

    shareStaticStyle(e, plan) {
        const shared = plan.staticStyle;
        if (shared === null) return -1;
        e.storedStyle = shared.style.clone();
        return plan.staticPrefix - 1;
    }

    static staticPrefix(node) {
        if (node.kind === NodeKind.bind) return 0;
        let count = 0, applied = 0;
        let dynamicText = false;
        scan: for (const p of node.props) {
            if (count === 0 && node.kind === NodeKind.text && p.key === PropKey.text && p.value.$ === 'expr') {
                dynamicText = true;
                count += 1;
                continue;
            }
            if (p.value.$ !== 'constant') break;
            if (dynamicText && (p.key === PropKey.text || p.key === PropKey.spans || p.key === PropKey.busy)) break;
            switch (p.key) {
                case PropKey.loadMore: case PropKey.tooltip: case PropKey.binding: case PropKey.svg: case PropKey.scrollBinding: case PropKey.geometryBinding:
                    break scan;
                case PropKey.condition: case PropKey.items: case PropKey.key: case PropKey.rowHeight:
                    break;
                default:
                    applied += 1;
            }
            count += 1;
        }
        return applied > 0 ? count : 0;
    }

    get staticStyleCount() { return this.propPlans.reduce((n, p) => n + (p == null || p.staticStyle === null ? 0 : 1), 0); }

    buildPropPlan(n) {
        const node = this.nodes[n];
        const dynamic = [];
        const deps = new SlotSet();
        const selectors = [];
        let usesLocals = false;
        let mayPaint = this.shaderTextureLayers?.has(n) === true;
        for (const p of node.props) {
            switch (p.value.$) {
                case 'expr': {
                    const x = p.value._0;
                    dynamic.push(new PropPlan(p.key, false, x));
                    const ex = this.exprs[x];
                    usesLocals = usesLocals || ex.usesLocals;
                    const selector = node.kind !== NodeKind.bind && p.key !== PropKey.rowHeight ? ex.selector : null;
                    if (selector != null && ex.deps.isOnly(selector.slot)) {
                        selectors.push(selector);
                    } else {
                        deps.formUnion(ex.deps);
                    }
                    switch (p.key) {
                        case PropKey.background: case PropKey.borderWidth: case PropKey.opacity: case PropKey.shadow: case PropKey.scale:
                        case PropKey.rotation: case PropKey.offsetX: case PropKey.offsetY: case PropKey.zIndex:
                            mayPaint = true;
                            break;
                        default: break;
                    }
                    break;
                }
                case 'binding':
                    if (node.kind !== NodeKind.bind) {
                        const slot = p.value._0;
                        dynamic.push(new PropPlan(p.key, true, slot));
                        deps.insert(slot);
                    }
                    break;
                default: break;
            }
        }
        const prefix = this.sharesStaticStyles ? LoomRuntime.staticPrefix(node) : 0;
        const plan = dynamic.length === 0 && prefix === 0 && !mayPaint ? NodePropPlan.empty
            : new NodePropPlan(dynamic, deps, selectors, usesLocals, mayPaint, prefix);
        if (this.propPlans.length === 0) this.propPlans = repeating(null, this.nodes.length);
        this.propPlans[n] = plan;
        return plan;
    }

    setTreeState(i, v) {
        this.treeState[i] = v;
    }

    runTree(tree, locals) {
        const start = VM.stepLimit - Math.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps);
        const steps = { value: start };
        const value = tree.eval(this.slots, locals, tree.usesEnvironment ? this.hostEnvironment ?? this.environment : null, steps);
        this.work += steps.value - start;
        return value;
    }

    buildTree(i) {
        this.setTreeState(i, LoomRuntime.treeNone);
        if (this.exprs[i].fast.$ !== 'none') return null;
        const t = FastTree.build(this.exprs[i].code);
        if (t == null) return null;
        if (this.trees.length === 0) this.trees = repeating(null, this.exprs.length);
        this.trees[i] = t;
        this.setTreeState(i, LoomRuntime.treeReady);
        return t;
    }

    noteInterpreted(i) {
        if (this.fuseState.length === 0) this.fuseState = repeating(0, this.exprs.length);
        const state = this.fuseState[i];
        if (!(state < LoomRuntime.fuseAfter)) return;
        if (state + 1 === LoomRuntime.fuseAfter) this.fuse(i); else this.fuseState[i] = state + 1;
    }

    fuse(root) {
        if (this.fuseState.length === 0) this.fuseState = repeating(0, this.exprs.length);
        const pending = [root];
        while (pending.length > 0) {
            const i = pending.pop();
            if (!(i >= 0 && i < this.exprs.length) || this.fuseState[i] === LoomRuntime.treeReady) continue;
            this.fuseState[i] = LoomRuntime.treeReady;
            if (this.fusedExprs.length === 0) this.fusedExprs = this.exprs.slice();
            this.fusedExprs[i] = this.exprs[i].fusing();
            for (const c of this.exprs[i].callees()) pending.push(c.index);
        }
    }

    kernel(i) {
        if (!this.compiledTiers || !(i >= 0) || !(i < this.exprs.length) || !this.exprs[i].compiles) return null;
        if (this.kernelState.length !== this.exprs.length) this.kernelState = repeating(0, this.exprs.length);
        const state = this.kernelState[i];
        if (state === LoomRuntime.kernelSpeculative || state === LoomRuntime.kernelPlain) return i < this.kernels.length ? this.kernels[i] : null;
        if (state >= LoomRuntime.treeNone) return null;
        if (state === 0 && this.storedTrust === LoomTrust.app && i < this.sharedKernels.length) {
            const cached = this.sharedKernels[i];
            if (cached != null) return this.adoptKernel(i, cached);
        }
        if (!(this.storedTrust === LoomTrust.app && this.exprs[i].iterates) && state + 1 < LoomRuntime.kernelAfter) {
            this.kernelState[i] = state + 1;
            return null;
        }
        return this.buildKernel(i, true);
    }

    adoptKernel(i, cached) {
        if (cached.$ !== 'built') {
            this.kernelState[i] = LoomRuntime.treeNone;
            return null;
        }
        const k = cached._0.instance();
        if (this.kernels.length !== this.exprs.length) this.kernels = repeating(null, this.exprs.length);
        this.kernels[i] = k;
        this.kernelState[i] = LoomRuntime.kernelSpeculative;
        this.adoptedKernels += 1;
        this.prepared?.noteAdopted();
        return k;
    }

    get compiledKernelCount() { return this.kernels.reduce((n, k) => n + (k == null ? 0 : 1), 0); }

    buildKernel(i, speculate) {
        this.kernelState[i] = LoomRuntime.treeNone;
        const built = this.prepared !== null ? this.prepared.kernel(i, this.exprs, speculate) : Kernel.build(i, this.exprs, speculate);
        if (built == null) return null;
        if (this.kernels.length !== this.exprs.length) this.kernels = repeating(null, this.exprs.length);
        this.kernels[i] = built;
        this.kernelState[i] = speculate ? LoomRuntime.kernelSpeculative : LoomRuntime.kernelPlain;
        return built;
    }

    kernelMissed(i, k) {
        if (!(k.deopts >= 8) || !(k.deopts * 4 >= k.runs)) return;
        this.kernels[i] = null;
        if (this.kernelState[i] === LoomRuntime.kernelSpeculative) {
            this.buildKernel(i, false);
        } else {
            this.kernelState[i] = LoomRuntime.treeNone;
        }
    }

    assign(s, e, locals) {
        if (this.trust === LoomTrust.app && this.compiledTiers && this.assignInPlace(s, e, locals)) return;
        this.set$slot$_(s, this.eval(e, locals));
    }

    assignInPlace(s, e, locals) {
        const i = e;
        if (!(i >= 0 && i < this.exprs.length && s >= 0 && s < this.slots.length)) return false;
        if (this.inPlaceState.length !== this.exprs.length) this.inPlaceState = repeating(0, this.exprs.length);
        const state = this.inPlaceState[i];
        if (state === LoomRuntime.treeNone) return false;
        const code = this.exprs[i].code;
        if (!(code.length === 2 && code[0].$ === 'slot' && code[0]._0 === s && code[1].$ === 'each' && code[1]._0 === EachOp.map)) {
            if (state === 0) this.inPlaceState[i] = LoomRuntime.treeNone;
            return false;
        }
        if (this.isPreparingLazyRowResource || this.slots[s].k !== K.list) return false;
        if (state < LoomRuntime.kernelAfter) {
            this.inPlaceState[i] = state + 1;
            return false;
        }
        if (state === LoomRuntime.kernelAfter) {
            this.inPlaceState[i] = LoomRuntime.treeNone;
            const built = Kernel.buildInPlace(i, this.exprs, s);
            if (built == null) return false;
            built.scratch = new KLoopRun(0, 0);
            this.inPlaceKernels.set(e, built);
            this.inPlaceState[i] = LoomRuntime.kernelSpeculative;
        }
        const k = this.inPlaceKernels.get(e);
        const r = k?.scratch ?? null;
        if (k == null || r === null) return false;
        r.reset();
        const taken = this.slots[s];
        this.slots[s] = Value.null;
        const list = taken.asList;
        if (list === null) {
            this.slots[s] = taken;
            return false;
        }
        const items = list.slice();
        const start = VM.stepLimit - Math.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps);
        const steps = { value: start };
        const env = this.hostEnvironment ?? this.environment;
        const ok = k.runInPlace(items, this.slots, makeValueBuffer(locals), env, this.exprs, steps, r);
        this.slots[s] = Value.list(items);
        this.stats.evaluations += 1;
        if (!ok) {
            if (k.deopts >= 8 && k.deopts * 4 >= k.runs) {
                this.inPlaceKernels.delete(e);
                this.inPlaceState[i] = LoomRuntime.treeNone;
            }
            return false;
        }
        this.work += steps.value - start;
        if (r.changed) this.noteListEdit(s);
        return true;
    }

    runLoopKernel(action, locals) {
        const a = action;
        if (!(a >= 0 && a < this.document.actions.length)) return;
        if (this.loopState.length !== this.document.actions.length) this.loopState = repeating(0, this.document.actions.length);
        const state = this.loopState[a];
        if (state === LoomRuntime.treeNone) return;
        this.enterLoopKernel(a, state, locals);
    }

    enterLoopKernel(a, state, locals) {
        if (this.isPreparingLazyRowResource) return;
        if (state === 0) {
            this.loopState[a] = KLoop.header(this.document.actions, a) == null ? LoomRuntime.treeNone : 1;
            return;
        }
        if (state < LoomRuntime.kernelAfter) {
            this.loopState[a] = state + 1;
            return;
        }
        if (state === LoomRuntime.kernelAfter) {
            if (!this.buildLoopKernel(a, locals, true)) return;
        }
        const loop = this.loopKernels.get(a);
        if (loop == null) return;
        if (!(loop.localCount <= LoomRuntimeLimits.actionLocals)) return;
        while (locals.length < loop.localCount) locals.push(Value.null);
        const r = new KLoopRun(LoomRuntime.actionStepLimit - this.actionSteps, VM.stepLimit - Math.max(VM.stepLimit, LoomRuntimeLimits.appExpressionSteps));
        const env = this.hostEnvironment ?? this.environment;
        const program = this.exprs;
        const ok = loop.run(this.slots, locals, env, program, r);
        this.actionSteps += r.asteps;
        this.work += r.work;
        this.stats.evaluations += r.iterations;
        for (const s of r.dirty) this.noteListEdit(s);
        if (!ok && loop.deopts >= 8 && loop.deopts * 4 >= loop.runs) {
            this.loopKernels.delete(a);
            if (this.loopState[a] === LoomRuntime.kernelSpeculative) {
                this.buildLoopKernel(a, locals, false);
            } else {
                this.loopState[a] = LoomRuntime.treeNone;
            }
        }
    }

    buildLoopKernel(a, locals, speculate) {
        this.loopState[a] = LoomRuntime.treeNone;
        const loop = KLoop.build(a, this.document.actions, this.exprs, locals, this.slots, speculate);
        if (loop == null) return false;
        this.loopKernels.set(a, loop);
        this.loopState[a] = speculate ? LoomRuntime.kernelSpeculative : LoomRuntime.kernelPlain;
        return true;
    }

    noteListEdit(slot) {
        if (!(slot >= 0 && slot < this.slots.length)) return;
        const mainState = this.offMainMain;
        if (mainState !== null && !mainState.suppressInvalidation) this.invalidateOffMainSlot(slot, mainState);
        const wasClean = this.changedSlots.isEmpty;
        this.changedFields.delete(slot);
        this.invalidateListState(slot, null);
        this.noteChangedSlot(slot);
        if (wasClean) this.delegate?.loomRuntimeNeedsFlush(this);
    }

    runKernel(i, locals, allowance) {
        const k = this.kernel(i);
        if (k == null) return null;
        const start = VM.stepLimit - Math.max(VM.stepLimit, allowance);
        const steps = { value: start };
        const r = k.run(this.slots, locals, this.hostEnvironment ?? this.environment, this.fusedExprs.length === 0 ? this.exprs : this.fusedExprs, steps);
        if (r != null) {
            this.work += steps.value - start;
            return r;
        }
        this.kernelMissed(i, k);
        return null;
    }

    resetSlotLimits(batch = null) {
        const admitted = batch?.admitted ?? null;
        if (admitted !== null) {
            if (sameElements(admitted.slots, this.slots)) {
                this.slotSizes = admitted.sizes.slice();
                this.remainingStateBytes = admitted.remaining;
                return;
            }
            batch.admitted = null;
        }
        this.remainingStateBytes = LoomRuntimeLimits.stateBytes;
        this.slotSizes = [];
        for (let i = 0; i < this.slots.length; i++) {
            let size;
            const fits = LoomRuntimeLimits.externalSize(this.slots[i], this.remainingStateBytes);
            if (fits != null) {
                size = fits;
            } else {
                this.slots[i] = Value.null;
                size = 0;
                this.exceeded = 'state memory limit';
            }
            this.remainingStateBytes -= size;
            this.slotSizes.push(size);
        }
        if (this.exceeded === null && batch != null) batch.admitted = { slots: this.slots.slice(), sizes: this.slotSizes.slice(), remaining: this.remainingStateBytes };
    }

    value(name) {
        const s = this.document.slot(name);
        return s == null ? null : this.slots[s];
    }

    set$_$_(name, value) {
        const s = this.document.slot(name);
        if (s != null) this.set$slot$_(s, value);
    }

    set$_$_$animation(name, value, animation) {
        const s = this.document.slot(name);
        if (s == null) return;
        const requested = this.pendingAnimation;
        if (animation > 0) this.pendingAnimation = Math.max(requested, animation);
        if (!this.set$slot$_(s, value)) this.pendingAnimation = requested;
    }

    animateNextFlush(duration, curve = null) {
        if (!Number.isFinite(duration) || !(duration > 0)) return;
        this.pendingAnimation = Math.max(this.pendingAnimation, duration);
        if (curve != null) this.pendingAnimationCurve = curve;
    }

    setKeyedListSnapshot(name, value) {
        const slot = this.document.slot(name);
        if (slot == null) return;
        const targets = LoomListOps.enabled ? (this.offMainHub().targetsBySlot.get(slot) ?? null) : null;
        if (targets === null) {
            this.set$slot$_(slot, value);
            return;
        }
        const delivery = LoomOffMainListDiffer.diffSlot(this.slots[slot], value, targets, this.exprs);
        switch (delivery.$) {
            case 'unchanged':
                break;
            case 'full':
                this.set$slot$_(slot, value);
                break;
            case 'delta': {
                const delta = delivery._0;
                if (delta.fieldPatches.length !== 0) this.applyRecordFields(slot, delta.fieldPatches);
                for (const { field, ops } of delta.listOps) this.applyListOps$slot$field$_(slot, field, ops);
                break;
            }
        }
    }

    publish$_$_(name, value) {
        const s = this.document.slot(name);
        if (s == null) return;
        this.publish$slot$_(s, value);
    }

    publish$slot$_(slot, value) {
        const successor = this.successor;
        if (successor != null && slot >= 0 && slot < this.document.state.length) {
            successor.set$_$_(this.document.state[slot].name, value);
        } else {
            this.set$slot$_(slot, value);
        }
    }

    invalidateOffMainSlot(slot, mainState) {
        mainState.tickets.set(slot, 0);
        const hub = this._offMainHub;
        const state = hub?.existingState(slot) ?? null;
        if (state === null) return;
        let drop = Value.null;
        state.synced = false;
        if (state.inFlight === 0) {
            drop = state.shadow;
            state.shadow = Value.null;
        }
        if (drop.k === K.list && drop.v.length >= LazyEdit.discardMinimum) {
            LazyEdit.discard(drop.v);
        } else if (drop.k === K.record) {
            for (const v of drop.v.values) {
                if (v.k === K.list && v.v.length >= LazyEdit.discardMinimum) LazyEdit.discard(v.v);
            }
        }
    }
}
LoomRuntime.Stats = Stats;
LoomRuntime.TextProjectionBatch = TextProjectionBatch;
LoomRuntime.treeWarm = 256;
LoomRuntime.fuseAfter = 16;
LoomRuntime.treeAfter = 8;
LoomRuntime.treeReady = 254;
LoomRuntime.treeNone = 255;
LoomRuntime.kernelAfter = 16;
LoomRuntime.kernelSpeculative = 252;
LoomRuntime.kernelPlain = 253;
