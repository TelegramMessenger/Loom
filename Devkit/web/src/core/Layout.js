import { Int, Range, fatal, rounded, sortBy } from './swift.js';
import { CGPoint, CGSize, CGRect } from './geometry.js';
import { K } from './Value.js';
import { Element, LoomRuntime, Dirty } from './Runtime.js';
import { NodeKind } from './Document.js';
import { Style, Align } from './Style.js';
import { LoomGlassWaveSpec } from './GlassWave.js';
import { ChartOptions } from './ChartTypes.js';
import { ChartLegendLayout } from './ChartLegendLayout.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const ulpF = new Float64Array(1);
const ulpU = new BigUint64Array(ulpF.buffer);
function ulp(x) {
    if (!Number.isFinite(x)) return NaN;
    ulpF[0] = x;
    const e = Number((ulpU[0] >> 52n) & 0x7ffn);
    if (e === 0) return Number.MIN_VALUE;
    return 2 ** (e - 1075);
}

function isZeroRect(r) {
    return r.origin.x === 0 && r.origin.y === 0 && r.size.width === 0 && r.size.height === 0;
}

function isZeroSize(s) {
    return s.width === 0 && s.height === 0;
}

function rowIndex(row) {
    const scope = row.locals;
    let last = scope.last;
    if (last === undefined) last = scope.count > 0 ? scope.get(scope.count - 1) : null;
    return last == null ? null : last.asInt;
}

function setScrollX(e, x) {
    const o = e.scrollOffset;
    e.scrollOffset = new CGPoint(x, o.y);
}
function setScrollY(e, y) {
    const o = e.scrollOffset;
    e.scrollOffset = new CGPoint(o.x, y);
}

const finite = Number.isFinite;

export const TextMeasurer = Object.freeze({
    textBrokeLines(element) { return null; },
    imagePlaced(element) {},
    measureControl(element, maxWidth) { return null; },
    mediaSize(element, offered) { return typeof this.measureControl === 'function' ? (this.measureControl(element, offered.width) ?? null) : null; },
    firstBaseline(element) { return null; },
    fieldBaseline(element, height) { return null; },
});

function measurerTextBrokeLines(m, e) {
    return typeof m.textBrokeLines === 'function' ? (m.textBrokeLines(e) ?? null) : null;
}
function measurerImagePlaced(m, e) {
    if (typeof m.imagePlaced === 'function') m.imagePlaced(e);
}
function measurerControl(m, e, maxWidth) {
    return typeof m.measureControl === 'function' ? (m.measureControl(e, maxWidth) ?? null) : null;
}
function measurerMediaSize(m, e, offered) {
    if (typeof m.mediaSize === 'function') return m.mediaSize(e, offered) ?? null;
    return measurerControl(m, e, offered.width);
}
function measurerFirstBaseline(m, e) {
    return typeof m.firstBaseline === 'function' ? (m.firstBaseline(e) ?? null) : null;
}
function measurerFieldBaseline(m, e, height) {
    return typeof m.fieldBaseline === 'function' ? (m.fieldBaseline(e, height) ?? null) : null;
}

export class MeasureWidthRange {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static exact = new MeasureWidthRange('exact', 0);
    static narrower = new MeasureWidthRange('narrower', 1);
    static idealRow = new MeasureWidthRange('idealRow', 2);
    static allCases = [MeasureWidthRange.exact, MeasureWidthRange.narrower, MeasureWidthRange.idealRow];
    static fromRaw(n) { return MeasureWidthRange.allCases[n] ?? null; }
}

const StackPass = Object.freeze({ childSizes: 'childSizes', measure: 'measure', place: 'place' });

const EXACT = MeasureWidthRange.exact;
const NARROWER = MeasureWidthRange.narrower;
const IDEAL_ROW = MeasureWidthRange.idealRow;

class ResizeAnchor {
    constructor(scroll, stack, child, y, offset, depth) {
        this.scroll = scroll;
        this.stack = stack;
        this.child = child;
        this.y = y;
        this.offset = offset;
        this.depth = depth;
    }
    clone() { return new ResizeAnchor(this.scroll, this.stack, this.child, this.y, this.offset, this.depth); }
}

export class LayoutEngine {
    static movedLimit = 32;
    static panel3DWidth = 320;
    static ResizeAnchor = ResizeAnchor;

    constructor(measurer) {
        this.measurer = measurer;
        this.storedMeasureCount = 0;
        this.alternativeSwitchCount = 0;
        this.storedPlaceCount = 0;
        this.storedArrangeCount = 0;
        this.scale = 2;
        this.interfaceScale = 1;
        this.fractionalFrames = false;
        this.storedVisibleResizeOnly = false;
        this.bandsStacks = false;
        this.visibleReflowOnly = false;
        this.resizeMargin = 250;
        this.storedRightToLeft = false;
        this.activeScrollV = null;
        this.activeScrollH = null;
        this.deferredResize = [];
        this.holdsHiddenPages = false;
        this.hiddenPagesWithScrollWork = [];
        this.parkedPagers = [];
        this.parkedPagerIDs = new Set();
        this.baselineSlots = null;
        this.movesRecorded = false;
        this.movesOverflowed = false;
        this.movesShifted = false;
        this.movedElements = [];
        this.leftPlaces = null;
        this.leftOffsets = [];
        this.resizeAnchors = [];
        this.listWalks = 0;
        this.storedRowsResized = false;
    }

    get measureCount() { return this.storedMeasureCount; }
    set measureCount(v) { this.storedMeasureCount = v; }
    get placeCount() { return this.storedPlaceCount; }
    get arrangeCount() { return this.storedArrangeCount; }

    get visibleResizeOnly() { return this.storedVisibleResizeOnly; }
    set visibleResizeOnly(v) {
        this.storedVisibleResizeOnly = v;
        this.bandsStacks = v;
    }

    get rightToLeft() { return this.storedRightToLeft; }
    set rightToLeft(v) { this.storedRightToLeft = v; }

    get rowsResized() { return this.storedRowsResized; }
    set rowsResized(v) { this.storedRowsResized = v; }

    get hasDeferredResize() { return this.deferredResize.length > 0; }

    recordMoves() {
        this.movesRecorded = true;
        this.movesOverflowed = false;
        this.movesShifted = false;
        this.movedElements = [];
    }

    takeMoves(keepingOrigins = false) {
        this.movesRecorded = false;
        const moved = this.movedElements;
        this.movedElements = [];
        return this.movesOverflowed || (keepingOrigins && this.movesShifted) ? null : moved;
    }

    noteMove(e, origin) {
        if (this.leftPlaces !== null && !e.frame.equals(CGRect.zero)) this.leftPlaces.push({ element: e, frame: e.frame.clone() });
        if (!this.movesRecorded) return;
        if (!e.frame.origin.equals(origin)) this.movesShifted = true;
        if (this.movedElements.length < LayoutEngine.movedLimit) this.movedElements.push(e); else this.movesOverflowed = true;
    }

    markDeferred(target) {
        if (target.resizeDeferred) return;
        target.resizeDeferred = true;
        this.deferredResize.push(target);
    }

    takeDeferredResize() {
        if (this.deferredResize.length === 0) return false;
        const deferred = this.deferredResize;
        for (const e of deferred) {
            if (e.kind !== NodeKind.vstack) continue;
            const anchor = LayoutEngine.resizeAnchor(e);
            if (anchor === null) continue;
            const k = this.resizeAnchors.findIndex(a => a.scroll === anchor.scroll);
            if (k >= 0) {
                if (anchor.depth < this.resizeAnchors[k].depth) this.resizeAnchors[k] = anchor;
            } else {
                this.resizeAnchors.push(anchor);
            }
        }
        for (const e of deferred) {
            if (e.kind === NodeKind.vstack && !LayoutEngine.belowDeferredStack(e)) e.invalidateSubtreeLayout();
        }
        for (const e of deferred) {
            e.resizeDeferred = false;
            if (e.lazyRows != null) e.lazyState.rowsPlaced = false;
            e.invalidateLayout();
        }
        this.deferredResize = [];
        return true;
    }

    static belowDeferredStack(e) {
        let p = e.parent ?? null;
        while (p !== null) {
            if (p.resizeDeferred && p.kind === NodeKind.vstack) return true;
            p = p.parent ?? null;
        }
        return false;
    }

    revisitDeferredStacks() {
        for (const e of this.deferredResize) {
            if (e.kind !== NodeKind.vstack || e.needsLayout) continue;
            e.needsLayout = true;
            let p = e.parent ?? null;
            while (p !== null && !p.subtreeNeedsLayout) {
                p.subtreeNeedsLayout = true;
                p = p.parent ?? null;
            }
        }
    }

    static contentTop(e) {
        let y = 0;
        let depth = 0;
        let node = e;
        for (;;) {
            const p = node.layoutParent;
            if (p == null) break;
            y += node.frame.minY;
            if (p.kind === NodeKind.scroll) return { scroll: p, y, depth };
            if (p.kind === NodeKind.hscroll) return null;
            node = p;
            depth += 1;
        }
        return null;
    }

    static resizeAnchor(deferred) {
        let stack = deferred;
        let node = deferred;
        for (;;) {
            const p = node.layoutParent;
            if (p == null || p.kind === NodeKind.scroll) break;
            if (p.kind === NodeKind.hscroll) return null;
            if (p.kind === NodeKind.vstack) stack = p;
            node = p;
        }
        const top0 = LayoutEngine.contentTop(stack);
        if (top0 === null || top0.scroll.anchorsBottom) return null;
        const { scroll, y: top, depth } = top0;
        const offset = scroll.scrollOffset.y;
        if (!(offset > 0.5)) return null;
        for (const c of stack.layoutChildren) {
            if (!c.needsLayout && !isZeroRect(c.frame) && top + c.frame.maxY > offset) {
                return new ResizeAnchor(scroll, stack, c, top + c.frame.minY, offset, depth);
            }
        }
        return null;
    }

    restoreResizeAnchors() {
        const anchors = this.resizeAnchors;
        this.resizeAnchors = [];
        for (const a of anchors) {
            if (a.child.layoutParent !== a.stack) continue;
            const top0 = LayoutEngine.contentTop(a.stack);
            if (top0 === null || top0.scroll !== a.scroll) continue;
            const scroll = top0.scroll, top = top0.y;
            const target = smin(smax(0, a.offset + top + a.child.frame.minY - a.y), scroll.maxScrollOffset);
            if (target === scroll.scrollOffset.y) continue;
            setScrollY(scroll, target);
            let q = scroll;
            while (q != null) {
                q.touched = true;
                q = q.parent ?? null;
            }
        }
    }

    visibleBand(list, horizontal, lazyRows = false) {
        const tight = lazyRows && this.visibleReflowOnly && !horizontal;
        if (!(this.visibleResizeOnly || tight)) return null;
        const active = horizontal ? this.activeScrollH : this.activeScrollV;
        if (active === null || !(active.viewport > 0)) return null;
        const { scroll, viewport } = active;
        let offset = horizontal ? list.storedStyle.padding.leading : list.storedStyle.padding.top;
        let node = list;
        for (;;) {
            offset += horizontal ? node.frame.minX : node.frame.minY;
            const parent = node.layoutParent;
            if (parent == null) return null;
            if (parent === scroll) break;
            if (parent.kind === (horizontal ? NodeKind.hscroll : NodeKind.scroll)) return null;
            node = parent;
        }
        let top = (horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) - offset;
        if (horizontal && (list.storedDirection & Element.directionRTL) !== 0) top = list.frame.width - 2 * list.storedStyle.padding.leading - top - viewport;
        const margin = tight ? 0 : smax(this.resizeMargin, viewport * 0.35);
        return { lo: top - margin, hi: top + viewport + margin };
    }

    layout(root, size) {
        if (this.visibleResizeOnly && this.deferredResize.length > 0) this.revisitDeferredStacks();
        this.holdHiddenPages(root);
        if (this.holdsHiddenPages) this.revealPendingPagerPages(root);
        if (root.boundaryCount > 0) this.relayoutBoundaries(root);
        const s = this.size(root, size);
        this.place(root, new CGRect(CGPoint.zero, new CGSize(finite(size.width) ? size.width : s.width, finite(size.height) ? size.height : s.height)));
        if (this.resizeAnchors.length > 0) this.restoreResizeAnchors();
    }

    rootSize(root, proposal) {
        if (root.boundaryCount > 0) this.relayoutBoundaries(root);
        return this.size(root, proposal);
    }

    relayoutBoundaries(root) {
        const list = [];
        root.takeBoundaries(list);
        const queued = new Set();
        if (list.length === 1) {
            let next = list[0].element.measuredFor == null ? this.settle(list[0].element, list[0].saved, 0, queued) : null;
            while (next !== null) next = this.settle(next.element, next.saved, next.depth, queued);
        } else {
            const items = [];
            for (const b of list) {
                if (b.element.measuredFor != null) continue;
                const d = LayoutEngine.depth(b.element, root);
                if (d === null) continue;
                items.push({ element: b.element, saved: b.saved, depth: d });
            }
            sortBy(items, (a, b) => a.depth > b.depth);
            const raised = [];
            let i = 0, r = 0;
            while (i < items.length || r < raised.length) {
                let s;
                if (r < raised.length && (i >= items.length || raised[r].depth >= items[i].depth)) {
                    s = raised[r];
                    r += 1;
                } else {
                    s = items[i];
                    i += 1;
                    if (s.element.measuredFor != null) continue;
                }
                const up = this.settle(s.element, s.saved, s.depth, queued);
                if (up !== null) {
                    queued.add(up.element);
                    raised.push(up);
                }
            }
        }
        root.returnBoundaries(list);
    }

    static depth(e, root) {
        let d = 0;
        let x = e;
        for (;;) {
            const p = x.parent;
            if (p == null) break;
            d += 1;
            x = p;
        }
        return x === root ? d : null;
    }

    settle(x, saved, depth, queued) {
        const first = x.parent;
        if (first == null) return null;
        if (!x.storedStyle.hidden && this.answersAsBefore(x, saved)) {
            this.place(x, this.logicalFrame(x));
            return null;
        }
        let p = first;
        let d = depth - 1;
        while (p != null) {
            const a = p;
            if (a.kind.isTransparent) {
                a.measuredFor = null;
                a.subtreeNeedsLayout = true;
                p = a.parent ?? null;
                d -= 1;
                continue;
            }
            if (!a.bit(Element.measuredBit)) {
                a.subtreeNeedsLayout = true;
                if (queued.has(a)) return null;
                p = a.parent ?? null;
                d -= 1;
                continue;
            }
            const checked = !this.visibleResizeOnly && a.parent != null && LoomRuntime.mayBeLayoutBoundary(a) && !LoomRuntime.baselineReachable(a) ? SavedMeasures.init$_(a) : null;
            a.measuredFor = null;
            a.subtreeNeedsLayout = true;
            if (checked !== null) return { element: a, saved: checked, depth: d };
            p = a.parent ?? null;
            d -= 1;
        }
        return null;
    }

    answersAsBefore(x, saved) {
        if (!this.size(x, saved.p0).equals(saved.a0) || x.widthRange !== saved.range0) return false;
        if (saved.count > 1 && (!this.size(x, saved.p1).equals(saved.a1) || x.widthRange !== saved.range1)) return false;
        if (saved.count > 2 && (!this.size(x, saved.p2).equals(saved.a2) || x.widthRange !== saved.range2)) return false;
        if (saved.count > 1) this.size(x, saved.p0);
        return true;
    }

    size(e, p) {
        if (this.rightToLeft || e.storedDirection !== 0) this.resolveDirection(e);
        if (e.bit(Element.measuredBit)) {
            const m = e.storedProposal;
            if (m.equals(p) && e.measureMemo?.recalled !== true) return e.measured;
            if (!LoomRuntime.baselineReachable(e)) {
                if (m.equals(p) || LayoutEngine.answers(e, m, e.measured, e.widthRange, p)) return e.measured;
                const memo = e.measureMemo;
                if (memo != null && memo.count > 0 && memo.recall(e, p)) return e.measured;
            }
        }
        return this.measure(e, p);
    }

    size$height(e, height) {
        const p = e.storedProposal;
        if (!(e.kind !== NodeKind.text && e.bit(Element.measuredBit) && p.height !== height)) return e.measured;
        return this.size(e, new CGSize(p.width, height));
    }

    measure(e, p) {
        this.measureCount += 1;
        const range = { v: EXACT };
        const box = e.storedStyle.layoutBox;
        let r;
        if (box != null) {
            r = this.boxSize(e, p, box);
        } else {
            r = this.sizeIn(e, p, e.storedStyle.width ?? null, e.storedStyle.height ?? null, range);
        }
        e.remember(p.clone(), r, range.v);
        return r;
    }

    static answers(e, m, a, range, p) {
        if (range !== EXACT && p.height === m.height && p.width >= a.width &&
            (p.width < m.width || (range === IDEAL_ROW && finite(p.width)))) return true;
        if (LayoutEngine.sameAnswer(e, m, p)) return true;
        if (e.kind === NodeKind.text) {
            if (m.height === p.height) {
                return m.width === Infinity && p.width >= a.width && LayoutEngine.naturalText(e);
            }
            if (!LayoutEngine.heightFree(e)) return false;
            return m.width === p.width || (m.width === Infinity && p.width >= a.width && LayoutEngine.naturalText(e));
        }
        if (e.kind === NodeKind.spacer || (e.kind === NodeKind.media && e.storedStyle.height != null)) {
            const s = e.storedStyle;
            return s.layoutBox == null &&
                (s.width == null || finite(s.width)) && s.maxWidth !== Infinity &&
                (s.height == null || finite(s.height)) && s.maxHeight !== Infinity;
        }
        if (!(e.kind === NodeKind.zstack && m.width === Infinity && p.width >= a.width && LayoutEngine.intrinsic(e, 0))) return false;
        e.setBit(Element.widenedBit, true);
        return true;
    }

    measureText(e, maxWidth) {
        e.textMeasureWidth = -Infinity;
        const r = this.measurer.measureText(e, maxWidth);
        e.textMeasureWidth = e.textMeasureWidth === -Infinity ? LayoutEngine.textWidthKey(maxWidth) : NaN;
        const memo = e.measureMemo;
        if (memo != null) {
            memo.textFloor = NaN;
            if (e.storedStyle.maxWidth === Infinity && r.width < maxWidth && !Number.isNaN(e.textMeasureWidth) &&
                LayoutEngine.canReuseTextWidth(e) && measurerTextBrokeLines(this.measurer, e) === false) {
                memo.textFloor = LayoutEngine.textWidthKey(r.width);
            }
        }
        return r;
    }

    keepTextPlaceable(e, r, width) {
        const padding = e.storedStyle.padding;
        const fw = smax(0, e.frame.width - padding.horizontal);
        if (r.width === fw && r.height === smax(0, e.frame.height - padding.vertical) && width >= fw) return;
        let x = e;
        while (x != null) {
            const y = x;
            x = y.parent ?? null;
            if (y.kind.isTransparent) continue;
            if (y.needsLayout || y.subtreeNeedsLayout) continue;
            y.subtreeNeedsLayout = true;
        }
    }

    static textWidthKey(width) {
        const f = Math.fround(width);
        return f === width ? f : NaN;
    }

    boxSize(e, p, box) {
        const range = { v: EXACT };
        let proposal = p;
        const m = box.margin ?? null;
        if (m !== null) {
            proposal = new CGSize(smax(0, p.width - m.horizontal), smax(0, p.height - m.vertical));
        }
        let r;
        const bw = box.width ?? null, bh = box.height ?? null;
        if ((bw !== null && finite(p.width)) || (bh !== null && finite(p.height))) {
            let width = e.storedStyle.width ?? null, height = e.storedStyle.height ?? null;
            if (bw !== null && finite(p.width)) width = Math.floor(p.width * bw);
            if (bh !== null && finite(p.height)) height = Math.floor(p.height * bh);
            r = this.sizeIn(e, proposal, width, height, range);
        } else {
            r = this.sizeIn(e, proposal, e.storedStyle.width ?? null, e.storedStyle.height ?? null, range);
        }
        if (m !== null) {
            r = new CGSize(smax(0, r.width + m.horizontal), smax(0, r.height + m.vertical));
        }
        return r;
    }

    sizeIn(e, p, width, height, range) {
        const style = e.storedStyle;
        const maxWidth = style.maxWidth ?? null, maxHeight = style.maxHeight ?? null, padding = style.padding;
        let iw = p.width, ih = p.height;
        if (width !== null && finite(width)) iw = width;
        if (style.minWidth != null && this.keepsMinimumWidth(e)) iw = smax(iw, style.minWidth);
        if (maxWidth !== null && finite(maxWidth)) iw = smin(iw, maxWidth);
        if (height !== null && finite(height)) ih = height;
        if (maxHeight !== null && finite(maxHeight)) ih = smin(ih, maxHeight);
        iw = smax(0, iw - padding.horizontal);
        ih = smax(0, ih - padding.vertical);
        const inner = new CGSize(iw, ih);
        const fixed = e.kind === NodeKind.zstack && LayoutEngine.hasFixedSize(e, p, width, height);
        const content = e.kind === NodeKind.svg ? this.svgSize(e, inner, width, height) : this.arrange(e, inner, false, range, 0, 0, fixed);
        let w = content.width + padding.horizontal;
        let h = content.height + padding.vertical;
        if (width !== null) w = finite(width) ? width : (finite(p.width) ? p.width : w); else if (maxWidth === Infinity && finite(p.width)) w = smax(w, p.width);
        if (height !== null) h = finite(height) ? height : (finite(p.height) ? p.height : h); else if (maxHeight === Infinity && finite(p.height)) h = smax(h, p.height);
        const a = style.aspect ?? null;
        if (a !== null && a > 0) {
            if (height === null && (width !== null || content.height === 0 || this.takesOnlyOfferedHeight(e))) {
                h = smin(smax(w, style.minWidth ?? 0), maxWidth ?? Infinity) / a;
            } else if (width === null && height !== null) {
                if (style.minHeight != null) h = smax(h, style.minHeight);
                if (maxHeight !== null && finite(maxHeight)) h = smin(h, maxHeight);
                w = h * a;
            }
        }
        const minWidth = style.minWidth ?? null;
        if (minWidth !== null) w = smax(w, minWidth);
        if (maxWidth !== null && finite(maxWidth)) w = smin(w, maxWidth);
        const minHeight = style.minHeight ?? null;
        if (minHeight !== null) h = smax(h, minHeight);
        if (maxHeight !== null && finite(maxHeight)) h = smin(h, maxHeight);
        if (range.v !== EXACT && (smax(0, w - padding.horizontal) < content.width || !finite(p.width))) {
            range.v = EXACT;
        }
        return new CGSize(smax(0, w), smax(0, h));
    }

    keepsMinimumWidth(e) {
        if (e.storedStyle.maxWidth === Infinity) return false;
        switch (e.layoutParentKind) {
            case NodeKind.hstack: case NodeKind.button: case NodeKind.zstack: case NodeKind.scroll: case NodeKind.wrap:
                return true;
            case NodeKind.vstack: {
                const self = e.storedStyle.alignSelfValue;
                const a = self != null ? Align.init$_$axis(self, 0) : (e.layoutParent?.alignment(0) ?? null);
                return a !== Align.stretch;
            }
            default:
                return false;
        }
    }

    takesOnlyOfferedHeight(e) {
        if (!((e.kind === NodeKind.rect || e.kind === NodeKind.particles) && e.storedStyle.maxHeight !== Infinity)) return false;
        switch (e.layoutParentKind) {
            case NodeKind.vstack: return e.storedStyle.grow <= 0;
            case NodeKind.list: return false;
            default: return true;
        }
    }

    svgSize(e, inner, width, height) {
        const vector = e.storedStyle.vector;
        if (vector == null) return CGSize.zero;
        const natural = vector.size;
        const ratio = natural.height > 0 ? natural.width / natural.height : 1;
        if (width !== null && finite(width) && height === null && finite(inner.width)) {
            return new CGSize(inner.width, ratio > 0 ? inner.width / ratio : natural.height);
        }
        if (height !== null && finite(height) && width === null && finite(inner.height)) {
            return new CGSize(inner.height * ratio, inner.height);
        }
        return natural.clone();
    }

    static sameAnswer(e, m, p) {
        const s = e.storedStyle;
        if (!(m.width === p.width || (s.width != null && finite(s.width)))) return false;
        if (!(m.height === p.height || (s.height != null && finite(s.height)))) return false;
        return s.layoutBox == null;
    }

    static heightFree(e) {
        const s = e.storedStyle;
        return s.height == null && s.maxHeight == null && s.layoutBox == null && s.counter.length === 0;
    }

    static intrinsic(e, depth) {
        const s = e.storedStyle;
        const w = s.width ?? null, h = s.height ?? null;
        const plain = s.rare == null;
        if (w !== null && h !== null && finite(w) && finite(h)) return plain || s.layoutBox == null;
        if (!(w === null && h === null && s.maxWidth == null && s.maxHeight == null && (plain || s.layoutBox == null))) return false;
        switch (e.kind) {
            case NodeKind.text:
                return plain || LayoutEngine.canReuseTextWidth(e);
            case NodeKind.image: case NodeKind.toggle: case NodeKind.spinner: case NodeKind.radialProgress:
            case NodeKind.infiniteProgress: case NodeKind.voiceBlob: case NodeKind.fireTimer: case NodeKind.timePicker:
            case NodeKind.codeField:
                return true;
            case NodeKind.zstack: {
                if (!(depth < 4)) return false;
                let all = true;
                for (const c of e.layoutChildren) {
                    if (all && (c.storedStyle.rare == null || !c.storedStyle.maskContent) && !LayoutEngine.intrinsic(c, depth + 1)) all = false;
                }
                return all;
            }
            default:
                return false;
        }
    }

    static hasFixedSize(e, p, width, height) {
        const fixesWidth = width !== null ? (finite(width) || finite(p.width)) : false;
        const fixesHeight = height !== null ? (finite(height) || finite(p.height)) : false;
        if (fixesWidth && fixesHeight) return true;
        const aspect = e.storedStyle.aspect ?? null;
        if (!(aspect !== null && aspect > 0)) return false;
        return fixesWidth ? height === null : (fixesHeight && width === null);
    }

    static fillsBox(e) {
        const s = e.storedStyle;
        return s.maxWidth === Infinity && s.maxHeight === Infinity && s.width == null && s.height == null && s.aspect == null && s.layoutBox == null;
    }

    static isFillingPicture(e) {
        if (!LayoutEngine.fillsBox(e)) return false;
        if (e.kind === NodeKind.image) return true;
        return e.kind === NodeKind.zstack && e.layoutChildren.every(c => c.kind === NodeKind.rect || c.kind === NodeKind.circle || LayoutEngine.isFillingPicture(c));
    }

    static naturalText(e) {
        const s = e.storedStyle;
        return s.width == null && s.maxWidth == null && s.layoutBox == null && LayoutEngine.canReuseTextWidth(e);
    }

    static canReuseTextWidth(e) {
        return e.storedStyle.counter.length === 0 && e.storedStyle.firstLineIndent === 0;
    }

    static settled(e, frame) {
        if (e.needsLayout || e.subtreeNeedsLayout || e.storedStyle.layoutBox != null) return false;
        if (e.mirroredInParent) {
            const parent = e.layoutParent;
            if (parent != null) {
                const mirrored = new CGRect(LayoutEngine.mirrorWidth(parent) - frame.maxX, frame.origin.y, frame.size.width, frame.size.height);
                return e.frame.equals(mirrored);
            }
        }
        return e.frame.equals(frame);
    }

    markMoved(e, origin) {
        this.noteMove(e, origin);
        e.dirty = e.dirty | Dirty.moved;
        this.touch(e);
    }

    touch(e) {
        e.touched = true;
        let p = e.parent ?? null;
        while (p !== null && (p.kind.isTransparent || !p.touched)) {
            p.touched = true;
            p = p.parent ?? null;
        }
    }

    place(e, frame0) {
        const m = e.storedStyle.margin ?? null;
        let frame = m !== null
            ? new CGRect(frame0.minX + m.leading, frame0.minY + m.top, smax(0, frame0.width - m.horizontal), smax(0, frame0.height - m.vertical))
            : frame0.clone();
        if (this.rightToLeft || e.storedDirection !== 0) frame = this.directed(e, frame);
        this.storedPlaceCount += 1;
        if (!e.frame.equals(frame)) {
            if (!isZeroRect(e.frame) && (e.layoutParentKind === NodeKind.list || e.layoutParentKind === NodeKind.hlist)) this.rowsResized = true;
            this.markMoved(e, frame.origin);
        }
        if (!e.subtreeNeedsLayout && !e.needsLayout && e.frame.size.equals(frame.size)) {
            const pendingPage = e.isPager && e.layoutChildren.some(page =>
                e.pageAttached(page) && (page.measuredFor == null || page.needsLayout || page.subtreeNeedsLayout || page.resizeDeferred));
            if (!pendingPage) {
                e.frame = frame;
                return;
            }
        }
        const previousWidth = e.frame.width;
        const previousHeight = e.frame.height;
        e.frame = frame;
        const padding = e.storedStyle.padding;
        const inner = new CGSize(smax(0, frame.width - padding.horizontal), smax(0, frame.height - padding.vertical));
        if (e.kind === NodeKind.text) {
            const width = LayoutEngine.textWidthKey(inner.width);
            const memo = e.measureMemo;
            if (e.textMeasureWidth !== width &&
                (!finite(e.textMeasureWidth) || !(width >= (memo != null ? memo.textFloor : NaN)))) {
                this.measureText(e, inner.width);
            }
        } else {
            this.storedArrangeCount += 1;
            this.arrange(e, inner, true, { v: EXACT }, previousWidth, previousHeight);
        }
        e.needsLayout = false;
        e.subtreeNeedsLayout = false;
    }

    resolveDirection(e) {
        const parent = e.layoutParent ?? null;
        const inherited = parent !== null ? (parent.storedDirection & Element.directionRTL) !== 0 : this.rightToLeft;
        const own = e.storedStyle.layoutDirection;
        const rtl = this.rightToLeft && (own === Style.inheritedDirection ? inherited : own === Style.rightToLeftDirection);
        const pages = parent !== null ? parent.kind === NodeKind.hscroll && parent.storedStyle.pager : false;
        const bits = (rtl ? Element.directionRTL : 0) | (parent !== null && inherited && !pages ? Element.directionMirrored : 0);
        if (e.storedDirection === bits) return;
        const ownChanged = ((e.storedDirection ^ bits) & Element.directionRTL) !== 0;
        e.storedDirection = bits;
        if (!ownChanged) return;
        this.touch(e);
        if (!e.storedStyle.anchor.isNull) e.dirty = e.dirty | Dirty.paint;
        if (e.kind === NodeKind.hscroll && !e.storedStyle.pager) {
            e.contentSize = CGSize.zero;
            setScrollX(e, 0);
            e.revealed = { id: null, width: 0 };
        }
        if (!e.needsLayout) e.invalidateSubtreeLayout();
    }

    directed(e, frame) {
        this.resolveDirection(e);
        const p = e.layoutParent;
        if ((e.storedDirection & Element.directionMirrored) === 0 || p == null) return frame;
        return new CGRect(LayoutEngine.mirrorWidth(p) - frame.maxX, frame.minY, frame.width, frame.height);
    }

    static mirrorWidth(p) {
        return p.kind === NodeKind.hscroll ? smax(p.contentSize.width, p.frame.width) : p.frame.width;
    }

    logicalFrame(e) {
        const p = e.layoutParent;
        if ((e.storedDirection & Element.directionMirrored) === 0 || p == null) return e.frame;
        const f = e.frame;
        return new CGRect(LayoutEngine.mirrorWidth(p) - f.maxX, f.minY, f.width, f.height);
    }

    isFixedSpacer(c, vertical) {
        if (c.kind !== NodeKind.spacer) return false;
        const v = vertical ? c.storedStyle.height : c.storedStyle.width;
        return v != null && finite(v);
    }

    limitsCross(c, vertical) {
        const s = c.storedStyle;
        if (vertical) return (s.width != null && finite(s.width)) || s.widthPercent != null || s.maxWidth != null;
        return (s.height != null && finite(s.height)) || s.heightPercent != null || s.maxHeight != null;
    }

    sharesBaseline(c) {
        if (c.storedStyle.alignSelfValue != null) return false;
        if (c.storedStyle.maxHeight === Infinity) return this.holdsText(c);
        switch (c.kind) {
            case NodeKind.divider: return this.limitsCross(c, false);
            case NodeKind.rect: case NodeKind.particles: return this.limitsCross(c, false) || c.storedStyle.aspect != null;
            default: return true;
        }
    }

    holdsText(e) {
        switch (e.kind) {
            case NodeKind.text: case NodeKind.textField: return true;
            case NodeKind.vstack: case NodeKind.hstack: case NodeKind.zstack: case NodeKind.button: case NodeKind.group:
            case NodeKind.list: case NodeKind.hlist: case NodeKind.fits:
                return e.layoutChildren.some(c => this.holdsText(c));
            default: return false;
        }
    }

    isFlexible(c, vertical) {
        if (this.isFixedSpacer(c, vertical)) return false;
        if (c.kind === NodeKind.spacer || c.storedStyle.grow > 0) return true;
        if ((vertical ? c.storedStyle.height : c.storedStyle.width) === Infinity) return true;
        if ((vertical ? c.storedStyle.maxHeight : c.storedStyle.maxWidth) === Infinity) return true;
        return vertical && c.kind === NodeKind.fits && c.layoutChildren.some(x => this.isFlexible(x, true));
    }

    fillsFitsHeight(c, fits) {
        if (c.storedStyle.maxHeight === Infinity) return true;
        const parent = fits.layoutParent;
        if (parent == null || parent.kind !== NodeKind.vstack) return false;
        return this.isFlexible(c, true);
    }

    isRigid(c) {
        switch (c.kind) {
            case NodeKind.image: case NodeKind.toggle: case NodeKind.spinner: case NodeKind.circle: case NodeKind.media:
            case NodeKind.segments: case NodeKind.svg: case NodeKind.radialProgress: case NodeKind.infiniteProgress:
            case NodeKind.voiceBlob: case NodeKind.fireTimer: case NodeKind.timePicker: case NodeKind.codeField:
                return true;
            default: {
                const w = c.storedStyle.width;
                return (w != null && finite(w)) || c.storedStyle.widthPercent != null;
            }
        }
    }

    asksNaturalWidth(e, root = null) {
        let child = e;
        while (child !== root) {
            const parent = child.layoutParent ?? null;
            if (parent === null) break;
            const style = child.storedStyle;
            if ((style.width != null && finite(style.width)) || (style.maxWidth != null && finite(style.maxWidth))) return false;
            switch (parent.kind) {
                case NodeKind.hlist: case NodeKind.hscroll: return true;
                case NodeKind.hstack: case NodeKind.button:
                    if (!this.isFlexible(child, false) && !this.isRigid(child)) return true;
                    break;
                default: break;
            }
            child = parent;
        }
        return false;
    }

    static isBaseline(v) {
        if (v.k !== K.string) return false;
        const t = v.v;
        return t === 'firstBaseline' || t === 'baseline' || t === 'lastBaseline';
    }

    measureFit(e, children, inner) {
        let choice = children.length - 1;
        let chosen = CGSize.zero;
        for (let i = 0; i < children.length; i++) {
            const cs = this.size(children[i], new CGSize(inner.width, Infinity));
            if (i === children.length - 1 || !finite(inner.width) || cs.width <= inner.width + 0.5) {
                choice = i;
                chosen = cs;
                break;
            }
        }
        if (finite(inner.height)) {
            const c = children[choice];
            if (c.storedStyle.height === Infinity) {
                chosen = this.size(c, inner);
            } else if (this.fillsFitsHeight(c, e)) {
                chosen = new CGSize(this.size(c, new CGSize(inner.width, inner.height)).width, inner.height);
            } else if (chosen.height > inner.height + 0.5) {
                chosen = this.size(c, new CGSize(inner.width, inner.height));
            }
        }
        return [choice, chosen];
    }

    firstBaseline(e, size, depth) {
        if (!(depth < 16)) return null;
        const margin = e.storedStyle.margin ?? null;
        const top = e.storedStyle.padding.top + (margin !== null ? margin.top : 0);
        switch (e.kind) {
            case NodeKind.text: {
                const b = measurerFirstBaseline(this.measurer, e);
                return b === null ? null : b + top;
            }
            case NodeKind.textField: {
                const frameHeight = smax(0, size.height - (margin !== null ? margin.vertical : 0));
                const b = measurerFieldBaseline(this.measurer, e, frameHeight);
                return b === null ? null : b + (margin !== null ? margin.top : 0);
            }
            case NodeKind.vstack: case NodeKind.hstack: case NodeKind.zstack: case NodeKind.button: case NodeKind.group:
            case NodeKind.list: case NodeKind.hlist: case NodeKind.fits: {
                const children = e.layoutChildren;
                const rowBaseline = (e.kind === NodeKind.hstack || e.kind === NodeKind.hlist || e.kind === NodeKind.button) && e.baselineAligned;
                let c = (rowBaseline ? (children.find(x => this.sharesBaseline(x)) ?? null) : null) ?? (children.length > 0 ? children[0] : null);
                if (c === null) return null;
                let childSize = c.measured;
                const padding = e.storedStyle.padding;
                const inner = new CGSize(smax(0, size.width - (margin !== null ? margin.horizontal : 0) - padding.horizontal),
                    smax(0, size.height - (margin !== null ? margin.vertical : 0) - padding.vertical));
                switch (e.kind) {
                    case NodeKind.fits: {
                        const [choice, chosen] = this.measureFit(e, children, inner);
                        c = children[choice];
                        childSize = chosen;
                        break;
                    }
                    case NodeKind.zstack:
                        childSize = this.size(c, inner);
                        break;
                    case NodeKind.hstack: case NodeKind.button: case NodeKind.vstack:
                        if (rowBaseline && (this.isFlexible(e, false) || children.some(x => this.isFlexible(x, false)))) {
                            const a = this.allocatedRowBaseline(e, children, inner, depth);
                            return a === null ? null : top + a;
                        }
                        if (!e.baselineAligned) {
                            this.arrange(e, inner, false, { v: EXACT });
                            childSize = c.measured;
                        }
                        break;
                    default:
                        break;
                }
                const b = this.firstBaseline(c, childSize, depth + 1);
                if (b === null) return null;
                if (e.kind === NodeKind.vstack) return top + this.columnStart(e, children, inner.height) + b;
                if (e.kind === NodeKind.list || e.kind === NodeKind.fits) return top + b;
                if (rowBaseline) {
                    let ascent = smax(0, b);
                    for (const x of children) {
                        if (x === c || !this.sharesBaseline(x)) continue;
                        const xh = x.storedStyle.height;
                        if (x.kind === NodeKind.circle && !(xh != null && finite(xh)) &&
                            (e.kind === NodeKind.hlist || !finite(inner.width) || !this.isFlexible(x, false))) {
                            const width = e.kind === NodeKind.hlist ? Infinity : this.percentMain(x, false, inner.width);
                            ascent = smax(ascent, this.size(x, new CGSize(width, inner.height)).height);
                        } else {
                            const size = this.size$height(x, inner.height);
                            ascent = smax(ascent, this.firstBaseline(x, size, depth + 1) ?? size.height);
                        }
                    }
                    return top + ascent;
                }
                const ownAlign = c.storedStyle.alignSelfValue;
                const a = ownAlign != null ? Align.init$_$axis(ownAlign, 1) : e.alignment(1);
                return top + this.offset(a, inner.height - childSize.height, false, false, false, e.storedStyle.alignsOverflow) + b;
            }
            default:
                return null;
        }
    }

    allocatedRowBaseline(e, children, inner, depth) {
        const hashable = !Number.isNaN(inner.width) && !Number.isNaN(inner.height);
        const keyOf = () => `${inner.width === 0 ? 0 : inner.width}|${inner.height === 0 ? 0 : inner.height}`;
        let sizes;
        const saved = this.baselineSlots !== null && hashable ? (this.baselineSlots.get(e)?.get(keyOf()) ?? null) : null;
        if (saved !== null && saved.length === children.length) {
            sizes = saved;
        } else {
            const scratch = this.takeStackScratch(children.length);
            const range = { v: EXACT };
            const spacing = e.storedStyle.spacing ?? (e.kind === NodeKind.button ? 6 : 8);
            this.stack$pass(e, children, inner, false, spacing, StackPass.childSizes, CGPoint.zero, range, scratch);
            sizes = scratch.sizes.slice(0, children.length);
            if (this.baselineSlots !== null && hashable) {
                let byRow = this.baselineSlots.get(e);
                if (byRow === undefined) {
                    byRow = new Map();
                    this.baselineSlots.set(e, byRow);
                }
                byRow.set(keyOf(), sizes);
            }
        }
        let first = children.findIndex(x => this.sharesBaseline(x));
        if (first < 0) first = 0;
        const baseline = this.firstBaseline(children[first], sizes[first], depth + 1);
        if (baseline === null) return null;
        let ascent = smax(0, baseline);
        for (let i = 0; i < children.length; i++) {
            if (i === first || !this.sharesBaseline(children[i])) continue;
            const size = sizes[i];
            ascent = smax(ascent, this.firstBaseline(children[i], size, depth + 1) ?? size.height);
        }
        return ascent;
    }

    justifiedStart(e, free) {
        const justify = e.storedStyle.justify;
        if (e.storedStyle.alignsOverflow && free < -0.5) {
            switch (justify) {
                case 'start': case 'top': case 'leading': case 'spaceBetween': return 0;
                case 'end': case 'bottom': case 'trailing': return free;
                default: return this.center(free);
            }
        }
        if (!(free > 0.5)) return 0;
        switch (justify) {
            case 'start': case 'top': case 'leading': case 'spaceBetween': return 0;
            case 'end': case 'bottom': case 'trailing': return free;
            default: return this.center(free, e.storedStyle.pixelCenter, e.storedStyle.pixelCenter && e.storedStyle.roundCenter);
        }
    }

    columnStart(e, children, height) {
        if (!(finite(height) && !children.some(c => this.isFlexible(c, true)))) return 0;
        let used = (e.storedStyle.spacing ?? 8) * (children.length - 1);
        for (const c of children) used += c.measured.height;
        return this.justifiedStart(e, height - used);
    }

    static takesShare(c, vertical) {
        const box = c.storedStyle.layoutBox;
        if (box == null) return false;
        const share = vertical ? box.height : box.width;
        if (share == null) return false;
        return share < 1;
    }

    percentMain(c, vertical, mainAvail) {
        const box = c.storedStyle.layoutBox;
        if (box == null || (vertical ? box.height : box.width) == null) return Infinity;
        return mainAvail;
    }

    arrange(e, inner, place, range, previousWidth = 0, previousHeight = 0, fixed = false) {
        const padding = e.storedStyle.padding;
        const origin = new CGPoint(padding.leading, padding.top);
        const kind = e.kind;
        if (kind === NodeKind.scene3D && !e.storedStyle.scene3d.isNull) {
            if (place && !e.storedStyle.panel3d.isNull) {
                Element.forEachPanel3D(e, p => {
                    const s = this.size(p, new CGSize(LayoutEngine.panel3DWidth, Infinity));
                    this.place(p, new CGRect(CGPoint.zero, s));
                });
            }
            return new CGSize(finite(inner.width) ? inner.width : 320, finite(inner.height) ? inner.height : 320);
        }
        if (kind === NodeKind.hscroll && e.storedStyle.pager) return this.pager(e, inner, place, origin);
        switch (kind) {
            case NodeKind.vstack: {
                const spacing = e.storedStyle.spacing ?? 8;
                const children = e.layoutChildren;
                if (!this.bandsStacks && children.length > 0) {
                    const first = children[0];
                    if (!place && inner.height === Infinity) {
                        return this.measureColumn(e, children, inner, spacing, range);
                    }
                    if (place && !this.rightToLeft && children.length > 1 && first.measured.width === inner.width &&
                        this.placeNaturalColumn(children, inner, spacing, origin)) {
                        return inner;
                    }
                }
                return this.stack$_$_$vertical$spacing$place$origin$range(e, inner, true, spacing, place, origin, range);
            }
            case NodeKind.list:
                return this.list(e, inner, place, origin);
            case NodeKind.hlist:
                return this.list(e, inner, place, origin, true);
            case NodeKind.hstack: case NodeKind.button:
                return this.stack$_$_$vertical$spacing$place$origin$range(e, inner, false, e.storedStyle.spacing ?? (e.kind === NodeKind.button ? 6 : 8), place, origin, range);
            case NodeKind.zstack: case NodeKind.group: case NodeKind.conditional: case NodeKind.forEach: case NodeKind.bind: case NodeKind.scene3D: {
                const children = e.layoutChildren;
                if (children.length === 0) return CGSize.zero;
                const sizes = new Array(children.length);
                return this.overlay(e, children, inner, place, fixed, origin, range, sizes);
            }
            case NodeKind.fits: {
                const children = e.layoutChildren;
                if (children.length === 0) {
                    if (place && e.fitsChoice !== 0) {
                        e.fitsChoice = 0;
                        this.alternativeSwitchCount += 1;
                    }
                    return CGSize.zero;
                }
                const [choice, chosen] = this.measureFit(e, children, inner);
                if (place) {
                    if (e.fitsChoice !== choice) {
                        e.fitsChoice = choice;
                        this.alternativeSwitchCount += 1;
                    }
                    for (let i = 0; i < children.length; i++) {
                        const c = children[i];
                        if (i === choice) {
                            const w = c.storedStyle.maxWidth === Infinity && finite(inner.width) ? inner.width : smin(chosen.width, finite(inner.width) ? inner.width : chosen.width);
                            this.place(c, new CGRect(origin.x, origin.y, w, chosen.height));
                        } else {
                            this.place(c, new CGRect(origin.x, origin.y, 0, 0));
                        }
                    }
                }
                return chosen;
            }
            case NodeKind.segments: {
                const m = measurerControl(this.measurer, e, inner.width);
                if (m !== null) return m;
                const count = smax(1, e.storedStyle.stepCount);
                return new CGSize(count * 68 + 6, e.storedStyle.compact ? 30 : 40);
            }
            case NodeKind.scroll: {
                const prevScrollV = this.activeScrollV;
                if ((this.visibleResizeOnly || this.visibleReflowOnly) && finite(inner.height)) this.activeScrollV = { scroll: e, viewport: inner.height };
                try {
                    return this.arrangeScroll(e, inner, place, origin, previousHeight);
                } finally {
                    this.activeScrollV = prevScrollV;
                }
            }
            case NodeKind.hscroll: {
                const prevScrollH = this.activeScrollH;
                if (this.visibleResizeOnly && finite(inner.width)) this.activeScrollH = { scroll: e, viewport: inner.width };
                try {
                    return this.arrangeHScroll(e, inner, place, origin, previousWidth);
                } finally {
                    this.activeScrollH = prevScrollH;
                }
            }
            case NodeKind.grid:
                return this.grid(e, inner, place, origin);
            case NodeKind.wrap:
                return this.wrap(e, inner, place, origin);
            case NodeKind.text: {
                const r = this.measureText(e, inner.width);
                if (r.width < inner.width && !Number.isNaN(e.textMeasureWidth) &&
                    LayoutEngine.acceptsRange(e) && LayoutEngine.canReuseTextWidth(e) && measurerTextBrokeLines(this.measurer, e) === false) {
                    if (finite(inner.width)) range.v = NARROWER;
                    if (e.parent != null && !Number.isNaN(e.textMeasureWidth)) e.textMeasureWidth = LayoutEngine.textWidthKey(r.width);
                }
                if (!e.needsLayout && !e.subtreeNeedsLayout) this.keepTextPlaceable(e, r, inner.width);
                return r;
            }
            case NodeKind.image:
                if (!(place && LayoutEngine.fillsBox(e))) return this.measurer.imageSize(e);
                measurerImagePlaced(this.measurer, e);
                return inner;
            case NodeKind.media: {
                if (e.storedStyle.height == null) {
                    const m = measurerMediaSize(this.measurer, e, inner);
                    if (m !== null) return m;
                }
                return CGSize.zero;
            }
            case NodeKind.spacer: case NodeKind.svg:
                return CGSize.zero;
            case NodeKind.divider:
                return e.isInRow ? new CGSize(1, finite(inner.height) ? inner.height : 16) : new CGSize(finite(inner.width) ? inner.width : 0, 1);
            case NodeKind.toggle:
                return new CGSize(44, 24);
            case NodeKind.spinner:
                return new CGSize(20, 20);
            case NodeKind.radialProgress: case NodeKind.infiniteProgress: case NodeKind.voiceBlob:
                return new CGSize(40, 40);
            case NodeKind.glassWave: {
                const wave = new LoomGlassWaveSpec(e.storedStyle.glassWave);
                return new CGSize(wave.disc != null ? wave.height : finite(inner.width) ? inner.width : 200, wave.height);
            }
            case NodeKind.fireTimer:
                return new CGSize(50, 50);
            case NodeKind.pieChart:
                return new CGSize(finite(inner.width) ? inner.width : 200, 200);
            case NodeKind.chart: {
                const w = finite(inner.width) ? inner.width : 320;
                const m = measurerControl(this.measurer, e, w);
                if (m !== null) return m;
                if (!e.storedStyle.chartOptions.isNull) {
                    const opts = ChartOptions.parse(e.storedStyle.chartOptions);
                    if (opts.error.length > 0) return new CGSize(w, 338);
                    if (opts.loading) {
                        return new CGSize(w, ChartLegendLayout.skeletonHeight(w, opts.skeletonSeries));
                    }
                }
                return new CGSize(w, ChartLegendLayout.chartPlotHeight);
            }
            case NodeKind.chartPreview:
                return new CGSize(finite(inner.width) ? inner.width : 320, ChartLegendLayout.previewHeight);
            case NodeKind.chartLegend: {
                const w = finite(inner.width) ? inner.width : 320;
                const m = measurerControl(this.measurer, e, w);
                if (m !== null) return m;
                const titles = ChartLegendLayout.titles(e.storedStyle.series);
                return new CGSize(w, ChartLegendLayout.frames(w, titles).height);
            }
            case NodeKind.searchField:
                return new CGSize(finite(inner.width) ? inner.width : 200, 30);
            case NodeKind.timePicker:
                return new CGSize(120, 30);
            case NodeKind.colorPicker:
                return new CGSize(finite(inner.width) ? inner.width : 350, 122);
            case NodeKind.codeField:
                return new CGSize(e.storedStyle.columns * 48 + 12, 40);
            case NodeKind.keyEntry:
                return new CGSize(finite(inner.width) ? inner.width : 100, finite(inner.height) ? inner.height : 30);
            case NodeKind.tokenField: {
                const w = finite(inner.width) ? inner.width : 200;
                return measurerControl(this.measurer, e, w) ?? new CGSize(w, 30);
            }
            case NodeKind.slider:
                return new CGSize(finite(inner.width) ? inner.width : 160, 22);
            case NodeKind.stepSlider: {
                const m = measurerControl(this.measurer, e, inner.width);
                if (m !== null) return m;
                return new CGSize(finite(inner.width) ? inner.width : 160, smax(0, (e.storedStyle.stepsTitled ? 70 : 40) - e.storedStyle.padding.vertical));
            }
            case NodeKind.progress:
                return new CGSize(finite(inner.width) ? inner.width : 160, 6);
            case NodeKind.textField: {
                const m = measurerControl(this.measurer, e, inner.width);
                if (m !== null) return m;
                return new CGSize(finite(inner.width) ? inner.width : 200, 28);
            }
            case NodeKind.rect: case NodeKind.circle: case NodeKind.particles: {
                const w = finite(inner.width) ? inner.width : 0;
                const h = finite(inner.height) ? inner.height : 0;
                if (e.kind === NodeKind.circle && (e.storedStyle.width == null || e.storedStyle.height == null)) {
                    const diameter = finite(inner.width) ? smin(w, h === 0 ? w : h) : h;
                    return new CGSize(diameter, diameter);
                }
                return new CGSize(w, h);
            }
            default:
                fatal(`LayoutEngine.arrange: unhandled node kind ${kind && kind.name}`);
        }
    }

    arrangeScroll(e, inner, place, origin, previousHeight = 0) {
        const children = e.layoutChildren;
        const p = new CGSize(inner.width, Infinity);
        let y = e.contentInsetTop;
        let w = 0;
        const priorOffset = e.scrollOffset.y;
        if (place && this.leftPlaces !== null) this.leftOffsets.push({ element: e, offset: e.scrollOffset.clone() });
        const bottom = place && finite(inner.height) && e.anchorsBottom;
        if (bottom) {
            let total = e.contentInsetTop + e.contentInsetBottom;
            let fills = false;
            for (const c of children) {
                total += this.size(c, p).height;
                if ((c.storedStyle.maxHeight ?? c.storedStyle.height) === Infinity) fills = true;
            }
            const lead = fills ? 0 : smax(0, inner.height - total);
            y += lead;
            e.contentLead = lead;
        } else if (place && e.contentLead !== 0) {
            e.contentLead = 0;
        }
        for (const c of children) {
            const cs = this.size(c, p);
            const fillsViewport = (c.storedStyle.maxHeight ?? c.storedStyle.height) === Infinity && finite(inner.height);
            const h = fillsViewport ? smax(cs.height, inner.height - y - e.contentInsetBottom) : cs.height;
            if (place) this.place(c, new CGRect(origin.x, origin.y + y, finite(inner.width) ? smax(cs.width, c.storedStyle.maxWidth === Infinity ? inner.width : cs.width) : cs.width, h));
            y += h;
            w = smax(w, cs.width);
        }
        const contentHeight = y + e.contentInsetBottom;
        if (place) {
            const oldMax = smax(0, e.contentSize.height - previousHeight);
            const over = e.elasticOffsets ? (priorOffset < 0 ? priorOffset : smax(0, priorOffset - oldMax)) : 0;
            e.contentSize = new CGSize(w, contentHeight + e.storedStyle.padding.vertical);
            const maxY = smax(0, e.contentSize.height - e.frame.height);
            if (over < 0) {
                setScrollY(e, over);
            } else if (over > 0) {
                setScrollY(e, maxY + over);
            } else if (bottom && e.sticksToBottom) {
                setScrollY(e, maxY);
            } else {
                setScrollY(e, smin(smax(0, e.scrollOffset.y), maxY));
                if (bottom && e.scrollOffset.y >= maxY - 0.5) e.sticksToBottom = true;
            }
        }
        return new CGSize(finite(inner.width) ? inner.width : w, finite(inner.height) ? inner.height : contentHeight);
    }

    arrangeHScroll(e, inner, place, origin, previousWidth) {
        const children = e.layoutChildren;
        const p = new CGSize(Infinity, inner.height);
        let x = 0;
        let h = 0;
        const mirrored = place && (e.storedDirection & Element.directionRTL) !== 0;
        const oldContentWidth = e.contentSize.width;
        if (place && this.leftPlaces !== null) this.leftOffsets.push({ element: e, offset: e.scrollOffset.clone() });
        const keep = place && e.frame.width < previousWidth ? this.visibleReveal(e, previousWidth) : null;
        if (mirrored) {
            let total = 0;
            for (const c of children) total += this.size(c, p).width;
            e.contentSize = new CGSize(total + e.storedStyle.padding.horizontal, e.contentSize.height);
        }
        for (const c of children) {
            const cs = this.size(c, p);
            const ch = c.storedStyle.maxHeight === Infinity && finite(inner.height) ? inner.height : cs.height;
            if (place) this.place(c, new CGRect(origin.x + x, origin.y, cs.width, ch));
            x += cs.width;
            h = smax(h, ch);
        }
        if (place) {
            e.contentSize = new CGSize(x + e.storedStyle.padding.horizontal, (finite(inner.height) ? inner.height : h) + e.storedStyle.padding.vertical);
            const maxX = smax(0, e.contentSize.width - e.frame.width);
            if (mirrored) {
                const oldMaxX = smax(0, oldContentWidth - previousWidth);
                setScrollX(e, oldContentWidth === 0 ? maxX : e.scrollOffset.x + (maxX - oldMaxX));
            }
            this.reveal(e, maxX, keep);
            setScrollX(e, smin(smax(0, e.scrollOffset.x), maxX));
            setScrollY(e, 0);
        }
        return new CGSize(finite(inner.width) ? inner.width : x, finite(inner.height) ? inner.height : h);
    }

    overlay(e, children, inner, place, fixed, origin, range, sizes) {
        let sw = 0, sh = 0;
        const boxed = fixed || (place && finite(inner.width) && finite(inner.height));
        for (let i = 0; i < children.length; i++) {
            const c = children[i];
            if (c.storedStyle.maskContent) {
                sizes[i] = CGSize.zero;
                continue;
            }
            const cs = boxed && c.awaitsMeasure && LayoutEngine.isFillingPicture(c) ? inner : this.size(c, inner);
            sizes[i] = cs;
            sw = smax(sw, cs.width);
            sh = smax(sh, cs.height);
            if (finite(inner.width) && LayoutEngine.takesShare(c, false)) sw = smax(sw, inner.width);
            if (finite(inner.height) && LayoutEngine.takesShare(c, true)) sh = smax(sh, inner.height);
        }
        if (!place && sw < inner.width && finite(inner.width) && LayoutEngine.canNarrowBox(e, children, inner.width)) {
            range.v = NARROWER;
        }
        if (place) {
            const ax = e.alignment(0);
            const ay = e.alignment(1);
            const box = new CGSize(finite(inner.width) ? inner.width : sw, finite(inner.height) ? inner.height : sh);
            const st = e.storedStyle;
            const round = st.pixelCenter && st.roundCenter;
            const roundX = st.pixelCenter && st.roundCenterX;
            const overflow = st.alignsOverflow;
            for (let i = 0; i < children.length; i++) {
                const c = children[i], cs = sizes[i];
                if (c.storedStyle.maskContent) {
                    this.size(c, box);
                    this.place(c, new CGRect(origin, box));
                    continue;
                }
                const w = c.storedStyle.maxWidth === Infinity ? box.width : smin(cs.width, finite(inner.width) ? smax(cs.width, 0) : cs.width);
                const h = c.storedStyle.maxHeight === Infinity ? box.height : cs.height;
                const exact = this.fractionalFrames && c.storedStyle.fractionalFrame;
                const own = c.storedStyle.alignSelfValue ?? null;
                if (own !== null) {
                    this.place(c, new CGRect(
                        origin.x + this.offset(Align.init$_$axis(own, 0), inner.width - w, false, false, exact, overflow),
                        origin.y + this.offset(Align.init$_$axis(own, 1), inner.height - h, false, false, exact, overflow), w, h));
                    continue;
                }
                const availableY = inner.height - h;
                let y;
                if (roundX && ay === Align.center && finite(availableY) && !exact) {
                    y = availableY - Math.floor(availableY / 2 * this.scale) / this.scale;
                } else {
                    y = this.offset(ay, availableY, false, round, exact, overflow);
                }
                this.place(c, new CGRect(origin.x + this.offset(ax, inner.width - w, false, round || roundX, exact, overflow), origin.y + y, w, h));
            }
        }
        return new CGSize(sw, sh);
    }

    static pageSlot(page, selected) {
        return selected + smax(-1, smin(1, page - selected));
    }

    static pagerRest(e, page, width) {
        return (e.rightToLeft ? smax(0, e.pageCount - 1 - page) : page) * width;
    }

    static pagerScroll(e, page, offset, width) {
        return e.rightToLeft ? LayoutEngine.pagerRest(e, page, width) + offset : page * width - offset;
    }

    pager(e, inner, place, origin) {
        const pages = e.layoutChildren;
        let nw = 0, nh = 0;
        if (!finite(inner.width) || !finite(inner.height)) {
            if (!e.measuresPages) {
                e.measuresPages = true;
                this.releaseHeldLayouts(e);
            }
            for (const c of pages) {
                const cs = this.size(c, inner);
                nw = smax(nw, cs.width);
                nh = smax(nh, cs.height);
            }
        }
        const w = finite(inner.width) ? inner.width : nw;
        const h = finite(inner.height) ? inner.height : nh;
        if (!place) return new CGSize(w, h);
        if (e.pagerShown >= pages.length || e.pagerKeep >= pages.length) {
            e.pagerShown = -1;
            e.pagerKeep = -1;
            e.pagerOffset = 0;
            e.revealAnimationFrom = NaN;
            e.setPagerShift(0);
            e.scrollOffset = CGPoint.zero;
            e.contentSize = CGSize.zero;
        }
        if (pages.length === 0) return new CGSize(w, h);
        const selected = e.selectedPage;
        const shown = e.pagerShown;
        const rtl = e.rightToLeft;
        const last = pages.length - 1;
        if (shown >= 0 && shown !== selected) {
            const slot = LayoutEngine.pageSlot(shown, selected);
            if (Number.isNaN(e.revealAnimationFrom)) {
                const from = rtl ? (last - slot) * w + e.pagerOffset : slot * w - e.pagerOffset;
                e.revealAnimationFrom = from;
                e.setPagerShift(from - e.scrollOffset.x);
            } else {
                const shift = (rtl ? shown - slot : slot - shown) * w;
                e.revealAnimationFrom = e.revealAnimationFrom + shift;
                e.setPagerShift(shift);
            }
            e.pagerKeep = shown;
            e.pagerOffset = 0;
        }
        e.pagerShown = selected;
        const proposal = new CGSize(w, h);
        for (let i = 0; i < pages.length; i++) {
            const c = pages[i];
            const index = LayoutEngine.pageSlot(i, selected);
            const slot = new CGRect(new CGPoint(origin.x + (rtl ? last - index : index) * w, origin.y), proposal);
            if (this.holdsHiddenPages && !e.measuresPages && !e.pageAttached(c)) {
                this.parkHiddenPage(e, c, slot);
                continue;
            }
            if (this.visibleResizeOnly && !e.pageAttached(c) && this.deferDetachedPage(c, slot)) continue;
            if (c.resizeDeferred) c.resizeDeferred = false;
            this.size(c, proposal);
            this.place(c, slot);
        }
        e.contentSize = new CGSize(pages.length * w + e.storedStyle.padding.horizontal, h + e.storedStyle.padding.vertical);
        const maxX = smax(0, e.contentSize.width - e.frame.width);
        e.scrollOffset = new CGPoint(smin(smax(0, LayoutEngine.pagerScroll(e, selected, e.pagerOffset, w)), maxX), 0);
        return new CGSize(w, h);
    }

    noteParkedPager(pager) {
        const link = pager.link;
        if (this.parkedPagerIDs.has(link)) return;
        this.parkedPagerIDs.add(link);
        this.parkedPagers.push(link);
    }

    revealPendingPagerPages(root) {
        if (this.parkedPagers.length === 0) return;
        this.parkedPagers = this.parkedPagers.filter(link => {
            const pager = link.element ?? null;
            if (!(pager !== null && pager.topmostParent === root && pager.isPager && !pager.measuresPages)) {
                this.parkedPagerIDs.delete(link);
                return false;
            }
            if (pager.layoutChildren.some(page =>
                pager.pageAttached(page) && (page.measuredFor == null || page.needsLayout || page.subtreeNeedsLayout || page.resizeDeferred))) {
                pager.invalidateLayout();
            }
            const parked = pager.layoutChildren.some(page => !pager.pageAttached(page));
            if (!parked) this.parkedPagerIDs.delete(link);
            return parked;
        });
    }

    parkHiddenPage(pager, c, slot) {
        this.noteParkedPager(pager);
        const m = c.storedStyle.margin ?? null;
        const target = m !== null ? new CGRect(slot.minX + m.leading, slot.minY + m.top, smax(0, slot.width - m.horizontal), smax(0, slot.height - m.vertical)) : slot;
        if (!c.frame.size.equals(target.size)) {
            c.needsLayout = true;
            c.subtreeNeedsLayout = true;
            c.measuredFor = null;
            if (!isZeroSize(c.frame.size)) c.resizeDeferred = true;
        }
        if (!c.frame.equals(target)) {
            if (!c.frame.origin.equals(target.origin)) this.noteMove(c, target.origin);
            c.frame = target;
            c.dirty = c.dirty | Dirty.moved;
            this.touch(c);
        }
    }

    deferDetachedPage(c, slot) {
        const m = c.storedStyle.margin ?? null;
        const target = m !== null ? new CGRect(slot.minX + m.leading, slot.minY + m.top, smax(0, slot.width - m.horizontal), smax(0, slot.height - m.vertical)) : slot;
        if (!(!isZeroSize(c.frame.size) && !c.frame.size.equals(target.size))) return false;
        this.markDeferred(c);
        if (!c.frame.origin.equals(target.origin)) {
            this.noteMove(c, target.origin);
            const f = c.frame.clone();
            f.origin = target.origin.clone();
            c.frame = f;
            c.dirty = c.dirty | Dirty.moved;
            this.touch(c);
        }
        return true;
    }

    visibleReveal(e, width) {
        const id = e.revealed.id ?? null;
        if (id === null || id.length === 0 || id !== e.style.text) return null;
        const target = LayoutEngine.descendant(e, id);
        if (target === null) return null;
        const f = this.revealFrame(target, e);
        const x = e.scrollOffset.x;
        return f.width > 0 && f.minX >= x - 0.5 && f.maxX <= x + width + 0.5 ? target : null;
    }

    revealFrame(target, e) {
        let f = target.frame;
        let p = target.layoutParent ?? null;
        while (p !== null && p !== e) {
            f = f.offsetBy(p.frame.minX, 0);
            p = p.layoutParent ?? null;
        }
        return f;
    }

    reveal(e, maxX, keeping) {
        const id = e.style.text;
        const content = e.contentSize.width;
        const last = e.revealed;
        const lastID = last.id ?? null;
        if (id.length === 0) {
            if (lastID !== null && lastID.length > 0) e.revealed = { id, width: content };
            return;
        }
        const viewport = e.frame.width;
        if (lastID === id && last.width === content) {
            if (keeping != null) {
                const f = this.revealFrame(keeping, e);
                setScrollX(e, smin(f.minX, smax(e.scrollOffset.x, f.maxX - viewport)));
            }
            return;
        }
        if (!(viewport > 0)) return;
        const target = LayoutEngine.descendant(e, id);
        if (target === null) return;
        e.revealed = { id, width: content };
        if (!(content >= viewport)) return;
        const f = this.revealFrame(target, e);
        const visible = e.scrollOffset.x;
        let offset;
        if (e.storedStyle.justify === 'center') {
            offset = smin(smax(f.midX - viewport / 2, 0), maxX);
            if (offset === visible) return;
            if (lastID !== null) e.revealAnimationFrom = visible;
        } else {
            if (f.minX >= visible - 0.5 && f.maxX <= visible + viewport + 0.5) return;
            let x = f.minX;
            if (f.width <= viewport) {
                x = f.maxX > viewport / 2 ? f.minX - Math.floor((viewport - f.width) / 2) : 0;
            }
            offset = rounded(smin(smax(x, 0), maxX));
            if (offset === visible) return;
        }
        setScrollX(e, offset);
        let q = e;
        while (q != null) {
            q.touched = true;
            q = q.parent ?? null;
        }
    }

    static descendant(e, id) {
        for (const c of e.layoutChildren) {
            if (c.storedStyle.id === id) return c;
            const d = LayoutEngine.descendant(c, id);
            if (d !== null) return d;
        }
        return null;
    }

    center(free, pixel = false, round = false) {
        const unit = this.interfaceScale !== 1 || (pixel && !round) ? smax(1, this.scale) : 1;
        const v = free / 2 * unit;
        return (round ? rounded(v) : Math.floor(v)) / unit;
    }

    offset(a, free, pixel = false, round = false, exact = false, overflow = false) {
        if (!finite(free)) return 0;
        if (free < 0) {
            if (!overflow) return 0;
            switch (a) {
                case Align.start: case Align.stretch: return 0;
                case Align.center: return exact ? free / 2 : this.center(free);
                case Align.end: return free;
            }
            return 0;
        }
        if (!(free > 0)) return 0;
        switch (a) {
            case Align.start: case Align.stretch: return 0;
            case Align.center: return exact ? free / 2 : this.center(free, pixel, round);
            case Align.end: return free;
        }
        return 0;
    }

    columnBand(e, children) {
        const s = e.storedStyle;
        const box = s.layoutBox;
        if (!(s.height == null && s.minHeight == null && s.maxHeight == null && (box == null || box.height == null) && s.aspect == null)) return null;
        const band = this.visibleBand(e, false);
        if (band === null) return null;
        for (const c of children) {
            const cb = c.storedStyle.layoutBox;
            if ((cb != null && cb.height != null) || this.isFlexible(c, true)) return null;
        }
        return band;
    }

    static acceptsRange(e) {
        const s = e.storedStyle;
        return s.width == null && s.maxWidth == null && s.aspect == null && s.layoutBox == null;
    }

    static canNarrowBox(e, children, innerWidth) {
        if (!LayoutEngine.acceptsRange(e)) return false;
        if (!e.bit(Element.measuredBit) && e.frame.width - e.storedStyle.padding.horizontal === innerWidth &&
            e.parent == null) return false;
        return children.every(child => {
            const w = child.storedStyle.width;
            return child.widthRange !== EXACT || (w != null && finite(w) && child.storedStyle.layoutBox == null);
        });
    }

    measureColumn(e, children, inner, spacing, range) {
        let height = (children.length - 1) * spacing;
        let width = 0;
        for (const child of children) {
            const answer = this.size(child, inner);
            width = smax(width, answer.width);
            height += answer.height;
            if (finite(inner.width) && LayoutEngine.takesShare(child, false)) width = smax(width, inner.width);
        }
        if (width < inner.width && finite(inner.width) && LayoutEngine.canNarrowBox(e, children, inner.width)) {
            range.v = NARROWER;
        }
        return new CGSize(width, height);
    }

    placeNaturalColumn(children, inner, spacing, origin) {
        const proposal = new CGSize(inner.width, Infinity);
        const sizes = new Array(children.length);
        let height = (children.length - 1) * spacing;
        let i = 0;
        for (const child of children) {
            if (i < 0) continue;
            const measuredFor = child.measuredFor;
            if (!(measuredFor != null && measuredFor.equals(proposal) && child.measured.width === inner.width &&
                child.storedDirection === 0 && child.storedStyle.layoutBox == null &&
                !this.isFlexible(child, true))) {
                i = -1;
                continue;
            }
            sizes[i] = child.measured;
            height += child.measured.height;
            i += 1;
        }
        if (!(i === children.length && height === inner.height)) return false;
        let y = origin.y;
        i = 0;
        for (const child of children) {
            const frame = new CGRect(origin.x, y, inner.width, sizes[i].height);
            if (child.needsLayout || child.subtreeNeedsLayout || !child.frame.size.equals(frame.size)) {
                this.place(child, frame);
            } else if (!child.frame.origin.equals(frame.origin)) {
                this.markMoved(child, frame.origin);
                child.frame = frame;
            }
            y += frame.height + spacing;
            i += 1;
        }
        return true;
    }

    takeStackScratch(count) {
        const sizes = new Array(count);
        for (let i = 0; i < count; i++) sizes[i] = CGSize.zero;
        return { sizes, indices: new Array(count).fill(0), order: [], priorities: [], deferred: [], baselines: [] };
    }

    stack$_$_$vertical$spacing$place$origin$range(e, inner, vertical, spacing, place, origin, range) {
        const children = e.layoutChildren;
        if (children.length === 0) return CGSize.zero;
        const scratch = this.takeStackScratch(children.length);
        const startsBaselinePass = !vertical && e.baselineAligned && this.baselineSlots === null;
        if (startsBaselinePass) this.baselineSlots = new Map();
        try {
            const pass = place ? StackPass.place : StackPass.measure;
            return this.stack$pass(e, children, inner, vertical, spacing, pass, origin, range, scratch);
        } finally {
            if (startsBaselinePass) this.baselineSlots = null;
        }
    }

    stack$pass(e, children, inner, vertical, spacing, pass, origin, range, scratch) {
        const place = pass === StackPass.place;
        const sizes = scratch.sizes, indices = scratch.indices, order = scratch.order, priorities = scratch.priorities;
        const mainAvail = vertical ? inner.height : inner.width;
        const crossAvail = vertical ? inner.width : inner.height;
        const totalSpacing = spacing * (children.length - 1);
        let flexCount = 0;
        let used = totalSpacing;
        let percentFill = false;

        const proposal = main => (vertical ? new CGSize(crossAvail, main) : new CGSize(main, crossAvail));
        const mainOf = s => (vertical ? s.height : s.width);
        const addFlexible = index => {
            sizes[index] = CGSize.zero;
            indices[flexCount] = index;
            flexCount += 1;
        };

        const count = children.length;
        let idealFitsAt = null;
        const band = vertical && this.bandsStacks ? this.columnBand(e, children) : null;
        let deferred = scratch.deferred;
        let anyDeferred = false;
        if (vertical || !finite(mainAvail)) {
            if (band !== null) {
                if (deferred.length < count) {
                    deferred = scratch.deferred = new Array(count).fill(false);
                } else {
                    for (let idx = 0; idx < count; idx++) deferred[idx] = false;
                }
                let y = 0;
                for (let i = 0; i < count; i++) {
                    const c = children[i];
                    if (finite(mainAvail) && this.isFlexible(c, vertical)) {
                        addFlexible(i);
                        continue;
                    }
                    if (!isZeroRect(c.frame) && c.kind !== NodeKind.spacer) {
                        const margin = c.storedStyle.margin ?? null;
                        const length = c.frame.height + (margin !== null ? margin.vertical : 0);
                        if (y + length < band.lo || y > band.hi) {
                            sizes[i] = new CGSize(smin(c.frame.width + (margin !== null ? margin.horizontal : 0), crossAvail), length);
                            deferred[i] = true;
                            anyDeferred = true;
                            used += length;
                            y += length + spacing;
                            continue;
                        }
                    }
                    const pm = this.percentMain(c, vertical, mainAvail);
                    if (finite(pm)) percentFill = true;
                    sizes[i] = this.size(c, proposal(pm));
                    used += mainOf(sizes[i]);
                    y += mainOf(sizes[i]) + spacing;
                }
                if (anyDeferred) this.markDeferred(e);
            } else {
                for (let i = 0; i < count; i++) {
                    const c = children[i];
                    if (finite(mainAvail) && this.isFlexible(c, vertical)) {
                        addFlexible(i);
                        continue;
                    }
                    const pm = this.percentMain(c, vertical, mainAvail);
                    if (finite(pm)) percentFill = true;
                    sizes[i] = this.size(c, proposal(pm));
                    used += mainOf(sizes[i]);
                }
            }
        } else {
            let shrinkCount = 0;
            const shrinkable = k => indices[count - 1 - k];
            for (let i = 0; i < count; i++) {
                const c = children[i];
                if (this.isFlexible(c, false)) {
                    addFlexible(i);
                    continue;
                }
                if (this.isRigid(c)) {
                    const pm = this.percentMain(c, false, mainAvail);
                    if (finite(pm)) percentFill = true;
                    sizes[i] = this.size(c, proposal(pm));
                    used += sizes[i].width;
                } else {
                    indices[count - 1 - shrinkCount] = i;
                    shrinkCount += 1;
                }
            }
            let idealSum = 0;
            for (let k = 0; k < shrinkCount; k++) {
                const i = shrinkable(k);
                const w = this.size(children[i], proposal(Infinity)).width;
                sizes[i] = new CGSize(w, sizes[i].height);
                idealSum += w;
            }
            const left = smax(0, mainAvail - used);
            if (idealSum <= left || (idealSum - left <= ulp(mainAvail) * 4 && used !== rounded(used))) {
                if (!place && flexCount === 0 && !percentFill && !e.baselineAligned && LayoutEngine.acceptsRange(e)) {
                    idealFitsAt = { fixed: used, ideal: idealSum };
                }
                for (let k = 0; k < shrinkCount; k++) {
                    const i = shrinkable(k);
                    sizes[i] = this.size(children[i], proposal(sizes[i].width));
                    used += sizes[i].width;
                }
            } else if (shrinkCount === 1) {
                const i = shrinkable(0);
                sizes[i] = this.size(children[i], proposal(smin(sizes[i].width, Math.floor(left))));
                used += sizes[i].width;
            } else if (shrinkCount === 2) {
                const a = shrinkable(0), b = shrinkable(1);
                const pa = children[a].layoutPriority, pb = children[b].layoutPriority;
                const reversed = pa !== pb ? pb > pa : sizes[b].width < sizes[a].width;
                const first = reversed ? b : a, second = reversed ? a : b;
                const share = pa > pb || pb > pa ? left : Math.floor(left / 2);
                sizes[first] = this.size(children[first], proposal(smin(sizes[first].width, share)));
                used += sizes[first].width;
                const rest = Math.floor(left - sizes[first].width);
                sizes[second] = this.size(children[second], proposal(smin(sizes[second].width, rest)));
                used += sizes[second].width;
            } else {
                let remaining = left;
                order.length = 0;
                for (let k = 0; k < shrinkCount; k++) order.push(k);
                sortBy(order, (x, y) => {
                    const a = children[shrinkable(x)].layoutPriority, b = children[shrinkable(y)].layoutPriority;
                    return a !== b ? a > b : sizes[shrinkable(x)].width < sizes[shrinkable(y)].width;
                });
                let left2 = order.length;
                const priorityAt = position => children[shrinkable(order[position])].layoutPriority;
                let grouped = true;
                let position = 0;
                while (grouped && position < order.length) {
                    const p = priorityAt(position);
                    if (Number.isNaN(p) || (position > 0 && priorityAt(position - 1) < p)) grouped = false;
                    position += 1;
                }
                if (!grouped) {
                    priorities.length = 0;
                    for (let k = 0; k < order.length; k++) {
                        const p = priorityAt(k);
                        if (!Number.isNaN(p)) priorities.push(p);
                    }
                    sortBy(priorities, (x, y) => x < y);
                }
                let groupEnd = 0;
                position = 0;
                for (const k of order) {
                    const i = shrinkable(k);
                    const priority = children[i].layoutPriority;
                    let lowerRest;
                    if (grouped) {
                        if (position === groupEnd) {
                            groupEnd += 1;
                            while (groupEnd < order.length && priorityAt(groupEnd) === priority) groupEnd += 1;
                        }
                        lowerRest = order.length - groupEnd;
                    } else if (Number.isNaN(priority)) {
                        lowerRest = 0;
                    } else {
                        let lo = 0, hi = priorities.length;
                        while (lo < hi) {
                            const mid = (lo + hi) >> 1;
                            if (priorities[mid] < priority) lo = mid + 1; else hi = mid;
                        }
                        lowerRest = Math.min(lo, left2 - 1);
                    }
                    const share = lowerRest > 0 && lowerRest === left2 - 1 ? remaining : Math.floor(remaining / (left2 - lowerRest));
                    sizes[i] = this.size(children[i], proposal(smin(sizes[i].width, share)));
                    remaining -= sizes[i].width;
                    used += sizes[i].width;
                    left2 -= 1;
                    position += 1;
                }
            }
        }

        if (finite(mainAvail) && flexCount > 0) {
            const weight = c => smax(c.storedStyle.grow, c.kind === NodeKind.spacer || c.storedStyle.grow === 0 ? 1 : 0);
            const limit = c => {
                const cap = vertical ? c.storedStyle.maxHeight : c.storedStyle.maxWidth;
                if (cap == null) return Infinity;
                const margin = c.storedStyle.margin ?? null;
                return cap + (margin !== null ? (vertical ? margin.vertical : margin.horizontal) : 0);
            };
            const floorLength = c => {
                const least = vertical ? c.storedStyle.minHeight : c.storedStyle.minWidth;
                if (least == null) return 0;
                const margin = c.storedStyle.margin ?? null;
                return smin(least + (margin !== null ? (vertical ? margin.vertical : margin.horizontal) : 0), limit(c));
            };
            let total = 0;
            for (let k = 0; k < flexCount; k++) total += weight(children[indices[k]]);
            let free = smax(0, mainAvail - used);
            let checked = 0;
            while (checked !== flexCount) {
                checked = flexCount;
                let excess = 0;
                for (let k = 0; k < checked; k++) {
                    const c = children[indices[k]];
                    const share = free * weight(c) / total;
                    excess += smin(smax(share, floorLength(c)), limit(c)) - share;
                }
                let open = 0;
                for (let k = 0; k < checked; k++) {
                    const i = indices[k];
                    const c = children[i];
                    const w = weight(c);
                    const length = excess > 0 ? floorLength(c) : limit(c);
                    if (excess > 0 ? length > free * w / total : length <= free * w / total) {
                        const s = this.size(c, proposal(length));
                        const m = excess > 0 && c.kind !== NodeKind.spacer ? smax(mainOf(s), length) : length;
                        sizes[i] = vertical ? new CGSize(s.width, m) : new CGSize(m, s.height);
                        free = smax(0, free - m);
                        total -= w;
                        continue;
                    }
                    indices[open] = i;
                    open += 1;
                }
                flexCount = open;
            }
            const ceilShares = e.storedStyle.ceilShares;
            const unit = e.storedStyle.pixelShares || this.interfaceScale !== 1 ? smax(1, this.scale) : 1;
            const free0 = free, total0 = total;
            for (let k = 0; k < flexCount; k++) {
                if (!(total > 0)) continue;
                const i = indices[k];
                const w = weight(children[i]);
                const share = ceilShares ? Math.ceil(free0 * w / total0) : Math.floor(free * w / total * unit) / unit;
                const s = this.size(children[i], proposal(share));
                const m = smin(limit(children[i]), children[i].kind === NodeKind.spacer ? share : smax(mainOf(s), share));
                sizes[i] = vertical ? new CGSize(s.width, m) : new CGSize(m, s.height);
                free = smax(0, free - m);
                total -= w;
            }
        }

        if (pass === StackPass.childSizes) return CGSize.zero;
        let sum = 0;
        let cross = 0;
        for (let j = 0; j < count; j++) {
            sum += mainOf(sizes[j]);
            cross = smax(cross, vertical ? sizes[j].width : sizes[j].height);
            if (finite(crossAvail) && LayoutEngine.takesShare(children[j], !vertical)) cross = smax(cross, crossAvail);
        }
        if (finite(mainAvail)) used = totalSpacing + sum;
        if (idealFitsAt !== null && idealFitsAt.ideal <= smax(0, used - idealFitsAt.fixed)) {
            range.v = IDEAL_ROW;
        } else if (vertical && !place && band === null && cross < crossAvail && finite(crossAvail) &&
            LayoutEngine.canNarrowBox(e, children, inner.width)) {
            range.v = NARROWER;
        }
        let contentMain = used;
        if (percentFill && used < mainAvail) contentMain = mainAvail;
        let baselines = scratch.baselines;
        let hasBaselines = false;
        let ascent = 0;
        if (!vertical && e.baselineAligned) {
            if (baselines.length < count) {
                baselines = scratch.baselines = new Array(count).fill(0);
            } else {
                for (let idx = 0; idx < count; idx++) baselines[idx] = 0;
            }
            let descent = 0;
            for (let i = 0; i < count; i++) {
                if (!this.sharesBaseline(children[i])) continue;
                baselines[i] = this.firstBaseline(children[i], sizes[i], 0) ?? sizes[i].height;
                ascent = smax(ascent, baselines[i]);
                descent = smax(descent, sizes[i].height - baselines[i]);
            }
            hasBaselines = true;
            cross = smax(cross, ascent + descent);
        }

        if (place) {
            const align = e.alignment(vertical ? 0 : 1);
            const crossBox = finite(crossAvail) ? crossAvail : cross;
            const free = finite(mainAvail) ? mainAvail - used : 0;
            let pos = 0;
            let gap = spacing;
            const st = e.storedStyle;
            const overflow = st.alignsOverflow;
            if (flexCount === 0 && !anyDeferred) {
                pos = this.justifiedStart(e, free);
                if (free > 0.5 && st.justify === 'spaceBetween' && children.length > 1) gap += free / (children.length - 1);
            }
            const pixel = st.pixelCenter;
            const roundCenter = pixel && st.roundCenter;
            for (let i = 0; i < count; i++) {
                const c = children[i];
                const s = sizes[i];
                if (anyDeferred && deferred[i]) {
                    c.needsLayout = true;
                    c.subtreeNeedsLayout = true;
                    pos += s.height + gap;
                    continue;
                }
                const ownValue = c.storedStyle.alignSelfValue ?? null;
                const own = ownValue !== null ? Align.init$_$axis(ownValue, vertical ? 0 : 1) : align;
                const fill = own === Align.stretch || (vertical ? c.storedStyle.maxWidth : c.storedStyle.maxHeight) === Infinity || (c.kind === NodeKind.divider && !this.limitsCross(c, vertical));
                if (vertical) {
                    const sw = fill ? crossBox : s.width;
                    const x = this.offset(own, crossBox - sw, pixel, roundCenter, this.fractionalFrames && c.storedStyle.fractionalFrame, overflow);
                    const r = new CGRect(origin.x + x, origin.y + pos, sw, s.height);
                    if (!LayoutEngine.settled(c, r)) this.place(c, r);
                    pos += s.height + gap;
                } else if (hasBaselines && this.sharesBaseline(c)) {
                    this.place(c, new CGRect(origin.x + pos, origin.y + ascent - baselines[i], s.width, s.height));
                    pos += s.width + gap;
                } else {
                    const sh = fill ? crossBox : s.height;
                    const y = this.offset(own, crossBox - sh, pixel, roundCenter, this.fractionalFrames && c.storedStyle.fractionalFrame, overflow);
                    const r = new CGRect(origin.x + pos, origin.y + y, s.width, sh);
                    if (!LayoutEngine.settled(c, r)) this.place(c, r);
                    pos += s.width + gap;
                }
            }
        }
        return vertical ? new CGSize(cross, contentMain) : new CGSize(contentMain, cross);
    }

    list(e, inner, place, origin, horizontal = false) {
        if (!horizontal && e.storedStyle.gridMode) {
            const kids = e.children;
            if (kids.length === 1) {
                const c = kids[0];
                if (c.isLazy && !c.storedStyle.hidden) return this.lazyGrid(e, c, inner, place, origin);
            }
            return this.eagerGrid(e, inner, place, origin);
        }
        const spacing = e.storedStyle.spacing ?? 0;
        const width = horizontal ? inner.height : inner.width;
        const proposal = horizontal ? new CGSize(Infinity, width) : new CGSize(width, Infinity);
        let y = 0;
        let maxW = 0;
        let first = true;

        const put = c => {
            const s = this.size(c, proposal);
            const main = horizontal ? s.width : s.height, cross = horizontal ? s.height : s.width;
            if (place) this.place(c, LayoutEngine.listRect(origin, y, main, finite(width) ? width : cross, horizontal));
            y += main;
            maxW = smax(maxW, cross);
        };

        const single = e.children.length === 1 && e.children[0].isLazy;
        const sections = !single && finite(width);
        const band = this.visibleBand(e, horizontal);
        const rowBand = this.visibleBand(e, horizontal, true);

        const visit = c => {
            if (c.storedStyle.hidden) {
                if (c.lazyRows != null) {
                    c.lazyState.offsetsPlaced = false;
                    if (sections) c.offsetsValid = false;
                }
                return;
            }
            const rows = c.lazyRows;
            if (rows != null) {
                const n = rows.length;
                const st = c.lazyState;
                const base = first ? y : y + spacing;
                if (sections && n > 0 && c.offsetsValid && st.rowOffsets.length === n && st.rowHeights.length === n) {
                    if (st.listBase !== base) this.shift(c, base - st.listBase);
                    if (this.fastLazy(c, spacing, proposal, width, place, origin, horizontal, rowBand)) {
                        if (!place) this.deferPlacement(e, c);
                        first = false;
                        y = c.totalHeight;
                        return;
                    }
                }
                st.invalidateCreatedRange();
                let offsets = st.rowOffsets.slice();
                let heights = st.rowHeights.slice();
                const resized = offsets.length !== n || heights.length !== n;
                if (offsets.length !== n) offsets = new Array(n).fill(0);
                if (heights.length !== n) heights = new Array(n).fill(0);
                let estimated = st.estimatedRowHeight;
                for (let i = 0; i < n; i++) {
                    if (!first) y += spacing;
                    first = false;
                    offsets[i] = y;
                    const row = rows[i];
                    if (row != null) {
                        const start = y;
                        for (const rc of row.layoutChildren) put(rc);
                        const h = y - start;
                        heights[i] = LayoutEngine.stored(h);
                        if (estimated === 0) estimated = h;
                    } else {
                        const h = heights[i];
                        y += LayoutEngine.measured(h) ? h : (estimated > 0 ? estimated : 44);
                    }
                }
                st.rowOffsets = offsets;
                st.rowHeights = heights;
                st.estimatedRowHeight = estimated;
                st.offsetsPlaced = true;
                if (n > 0 || resized) st.rowsPlaced = false;
                if (sections) {
                    this.listWalks += 1;
                    st.listBase = base;
                    c.offsetsValid = true;
                    c.reflowFrom = Int.max;
                    c.reflowThrough = -1;
                    c.totalHeight = n > 0 ? y : base;
                } else if (!single) {
                    c.offsetsValid = false;
                }
            } else if (c.kind.isTransparent) {
                for (const cc of c.children) visit(cc);
            } else {
                if (!first) y += spacing;
                first = false;
                if (band !== null && !isZeroRect(c.frame)) {
                    const len = horizontal ? c.frame.width : c.frame.height;
                    if (y + len < band.lo || y > band.hi) {
                        if (place) {
                            c.needsLayout = true;
                            c.subtreeNeedsLayout = true;
                        }
                        this.markDeferred(e);
                        y += len;
                        maxW = smax(maxW, horizontal ? c.frame.height : c.frame.width);
                        return;
                    }
                }
                put(c);
            }
        };

        if (single) {
            const c = e.children[0];
            if (c.offsetsValid && !c.storedStyle.hidden && c.rowOffsets.length === c.rowCount && c.lazyState.listBase === 0 &&
                this.fastLazy(c, spacing, proposal, width, place, origin, horizontal, rowBand)) {
                if (!place) this.deferPlacement(e, c);
                const cross = finite(width) ? width : this.realizedCross(c, proposal, horizontal);
                return horizontal ? new CGSize(c.totalHeight, cross) : new CGSize(cross, c.totalHeight);
            }
        }
        for (const c of e.children) visit(c);
        if (single) {
            const c = e.children[0];
            this.listWalks += 1;
            c.lazyState.listBase = 0;
            c.offsetsValid = true;
            c.reflowFrom = Int.max;
            c.reflowThrough = -1;
            c.totalHeight = y;
        }
        const cross = finite(width) ? width : maxW;
        return horizontal ? new CGSize(y, cross) : new CGSize(cross, y);
    }

    realizedCross(rows, proposal, horizontal) {
        let cross = 0;
        for (const row of rows.children) {
            for (const child of row.layoutChildren) {
                const measured = this.size(child, proposal);
                cross = smax(cross, horizontal ? measured.height : measured.width);
            }
        }
        return cross;
    }

    deferPlacement(e, c) {
        if (c.lazyState.placeFrom === Int.max || e.needsLayout) return;
        e.needsLayout = true;
        let p = e.parent ?? null;
        while (p !== null && !p.subtreeNeedsLayout) {
            p.subtreeNeedsLayout = true;
            p = p.parent ?? null;
        }
    }

    shift(c, d) {
        const s = c.lazyState;
        s.invalidateCreatedRange();
        const offsets = s.rowOffsets.slice();
        for (let i = 0; i < offsets.length; i++) offsets[i] += d;
        s.rowOffsets = offsets;
        s.listBase += d;
        s.totalHeight = s.totalHeight + d;
        s.rowsPlaced = false;
    }

    static listRect(origin, main, length, cross, horizontal) {
        return horizontal ? new CGRect(origin.x + main, origin.y, length, cross) : new CGRect(origin.x, origin.y + main, cross, length);
    }

    static stored(h) { return h === 0 ? -0 : h; }

    static measured(h) { return !Object.is(h, 0); }

    isOutside(row, i, c, band) {
        const s = c.lazyState;
        if (row === s.pinnedRow) return false;
        const y = s.rowOffsets[i], h = s.rowHeights[i];
        const estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44;
        if (!(y + (LayoutEngine.measured(h) ? h : estimate) < band.lo || y > band.hi)) return false;
        if (!this.visibleReflowOnly) return true;
        const lp = c.layoutParent;
        const top = lp != null ? lp.storedStyle.padding.top : 0;
        return row.layoutChildren.every(x => !isZeroRect(x.frame) && (x.frame.maxY - top < band.lo || x.frame.minY - top > band.hi));
    }

    revisitRows(c, lo, hi) {
        if (!(c.resizeDeferred && c.rowOffsets.length === c.rowCount && c.rowHeights.length === c.rowCount)) return false;
        const shown = c.children.some(row => {
            if (!row.needsLayout) return false;
            const i = rowIndex(row);
            if (i === null || !(i >= 0) || !(i < c.rowCount)) return false;
            return !this.isOutside(row, i, c, { lo, hi });
        });
        if (shown) c.invalidateLayout();
        return shown;
    }

    fastLazy(c, spacing, proposal, width, place, origin, horizontal, band = null) {
        const s = c.lazyState;
        const lp = c.layoutParent ?? null;
        const extent = (lp !== null && horizontal && lp.rightToLeft ? lp.frame.width : null) ?? width;
        const full = c.estimatedRowHeight === 0 || !s.rowsPlaced || !s.placedProposal.equals(proposal) ||
            (place && (!s.placedOrigin.equals(origin) || s.placedWidth !== extent));
        const count = s.lazyRows != null ? s.lazyRows.length : 0;
        if (!(s.rowHeights.length === count && s.rowOffsets.length === count)) return false;
        if (full) s.invalidateCreatedRange();
        if (!place && !s.placedProposal.equals(proposal)) s.rowsPlaced = false;
        const activeBand = c.estimatedRowHeight > 0 ? band : null;
        const placements = [];
        const changed = [];
        let firstRow = [Int.max, 0];
        const processed = [];
        const estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44;
        const rows = c.children;
        for (let n = 0; n < rows.length; n++) {
            if (!full && !rows[n].subtreeNeedsLayout) continue;
            const row = rows[n];
            const i = rowIndex(row);
            if (i === null || !(i >= 0) || !(i < count)) return false;
            if (activeBand !== null && this.isOutside(row, i, c, activeBand)) {
                if (place) {
                    row.needsLayout = true;
                    row.subtreeNeedsLayout = true;
                }
                this.markDeferred(c);
                continue;
            }
            if (place) processed.push(row);
            let h = 0;
            for (const rc of row.layoutChildren) {
                const sz = this.size(rc, proposal);
                const main = horizontal ? sz.width : sz.height;
                if (place) placements.push([rc, i, h, main]);
                h += main;
            }
            const old = s.rowHeights[i];
            const expected = LayoutEngine.measured(old) ? old : estimate;
            if (h === expected) {
                s.setRowHeight(i, LayoutEngine.stored(h));
            } else {
                changed.push([i, LayoutEngine.stored(h)]);
                if (LayoutEngine.measured(old)) this.rowsResized = true;
            }
            if (c.estimatedRowHeight === 0 && h > 0 && i < firstRow[0]) firstRow = [i, h];
        }
        if (!place && !s.placedProposal.equals(proposal)) s.rowsPlaced = false;
        const placeRows = () => {
            const offsets = s.rowOffsets;
            for (const [rc, i, y, h] of placements) {
                this.place(rc, LayoutEngine.listRect(origin, offsets[i] + y, h, finite(width) ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal));
            }
            return offsets;
        };
        if (c.estimatedRowHeight === 0 && firstRow[1] > 0) {
            c.estimatedRowHeight = firstRow[1];
            if (firstRow[1] !== estimate) {
                for (const [i, h] of changed) s.setRowHeight(i, h);
                c.reflowFrom = Int.max;
                c.reflowThrough = -1;
                s.invalidateCreatedRange();
                this.refill(c, spacing);
                if (place) {
                    placeRows();
                    this.finishPlacement(s, processed, origin, extent, proposal);
                } else {
                    s.rowsPlaced = false;
                }
                this.syncLazyTotal(c);
                return true;
            }
        }
        let from = Int.max, through = -1;
        for (const [i, h] of changed) {
            s.setRowHeight(i, h);
            from = smin(from, i);
            through = smax(through, i);
        }
        const forced = c.reflowFrom;
        if (forced !== Int.max) {
            const last = c.reflowThrough;
            c.reflowFrom = Int.max;
            c.reflowThrough = -1;
            from = smin(from, smin(forced, count - 1));
            through = smax(through, smin(last, count - 1));
        }
        if (from !== Int.max && from >= 0) {
            let startY = s.listBase;
            if (from > 0) {
                const h = s.rowHeights[from - 1];
                startY = s.rowOffsets[from - 1] + (LayoutEngine.measured(h) ? h : estimate) + spacing;
            }
            const last = smax(through, from);
            const moved = this.firstMovedRow(s, from, startY, last, spacing, estimate);
            if (moved !== null) s.excludeCreated(new Range(moved, count));
            const shifted = this.reflow(c, from, startY, last, spacing);
            s.placeFrom = smin(s.placeFrom, from);
            s.placeThrough = shifted ? Int.max : smax(s.placeThrough, last);
        }
        if (place) {
            const offsets = placeRows();
            if (!full && s.placeFrom !== Int.max) {
                const start = s.placeFrom;
                const stop = s.placeThrough;
                for (const row of c.children.slice()) {
                    if (row.subtreeNeedsLayout) continue;
                    const i = rowIndex(row);
                    if (i === null || !(i >= start && i <= stop && i < count)) continue;
                    if (activeBand !== null && this.isOutside(row, i, c, activeBand)) {
                        row.needsLayout = true;
                        row.subtreeNeedsLayout = true;
                        this.markDeferred(c);
                        continue;
                    }
                    let y = 0;
                    for (const rc of row.layoutChildren) {
                        const sz = this.size(rc, proposal);
                        const main = horizontal ? sz.width : sz.height;
                        this.place(rc, LayoutEngine.listRect(origin, offsets[i] + y, main, finite(width) ? width : (horizontal ? rc.measured.height : rc.measured.width), horizontal));
                        y += main;
                    }
                }
            }
            this.finishPlacement(s, processed, origin, extent, proposal);
        }
        this.syncLazyTotal(c);
        return true;
    }

    syncLazyTotal(c) {
        const s = c.lazyState;
        const count = s.rowOffsets.length;
        if (!(count > 0 && s.rowHeights.length === count)) {
            c.totalHeight = s.listBase;
            return;
        }
        const h = s.rowHeights[count - 1];
        const estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44;
        c.totalHeight = s.rowOffsets[count - 1] + (LayoutEngine.measured(h) ? h : estimate);
    }

    finishPlacement(s, processed, origin, width, proposal) {
        for (const row of processed) {
            row.subtreeNeedsLayout = false;
            row.needsLayout = false;
        }
        s.rowsPlaced = true;
        s.placeFrom = Int.max;
        s.placeThrough = -1;
        s.placedOrigin = origin.clone();
        s.placedWidth = width;
        s.placedProposal = proposal.clone();
    }

    refill(c, spacing) {
        const n = c.rowCount;
        if (!(n > 0 && c.rowHeights.length === n)) return;
        const estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44;
        const st = c.lazyState;
        let offsets = st.rowOffsets;
        if (offsets.length !== n) offsets = new Array(n).fill(0);
        let extent = 0.0;
        const scale = -0.5 * estimate;
        const bias = 0.5 * estimate + spacing;
        const heights = st.rowHeights;
        let running = 0.0;
        for (let index = 0; index < n; index++) {
            const height = heights[index];
            extent = (height >= 0.25 ? 1.0 : -1.0) * scale + bias + height;
            offsets[index] = running;
            running += extent;
        }
        const base = st.listBase;
        if (base !== 0) {
            for (let index = 0; index < n; index++) offsets[index] += base;
        }
        const total = offsets[n - 1] + extent - spacing;
        st.rowOffsets = offsets;
        c.totalHeight = total;
        const first = st.rowHeights.findIndex(h => h < 0.25 && LayoutEngine.measured(h));
        if (first >= 0) {
            this.reflow(c, first, st.rowOffsets[first], n - 1, spacing);
        }
    }

    firstMovedRow(s, from, startY, through, spacing, estimate) {
        const offsets = s.rowOffsets;
        const heights = s.rowHeights;
        const count = offsets.length;
        if (!(count === heights.length && from >= 0 && from < count && through >= from)) return null;
        const end = smin(through, count - 1) + 1;
        let y = startY;
        let i = from;
        while (i < end) {
            if (offsets[i] !== y) return i;
            const h = heights[i];
            y += (LayoutEngine.measured(h) ? h : estimate) + spacing;
            i += 1;
        }
        return end < count && offsets[end] !== y ? end : null;
    }

    reflow(c, from, startY, through, spacing) {
        const heights = c.rowHeights;
        const estimate = c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44;
        const st = c.lazyState;
        const count = st.rowOffsets.length;
        if (!(count === heights.length && from >= 0 && from < count && through >= from)) return false;
        const end = smin(through, count - 1) + 1;
        let total = c.totalHeight;
        const offsets = st.rowOffsets.slice();
        let shifted = false;
        let y = startY;
        for (let i = from; i < end; i++) {
            offsets[i] = y;
            const h = heights[i];
            y += (LayoutEngine.measured(h) ? h : estimate) + spacing;
        }
        if (end === count) {
            total = y - spacing;
        } else {
            const shift = y - offsets[end];
            if (shift !== 0) {
                shifted = true;
                total += shift;
                for (let i = end; i < count; i++) offsets[i] += shift;
            }
        }
        st.rowOffsets = offsets;
        c.totalHeight = total;
        return shifted;
    }

    static fillsColumn(c) {
        const s = c.storedStyle;
        return s.width == null && (s.widthPercent ?? 1) >= 1;
    }

    grid(e, inner, place, origin) {
        const children = e.layoutChildren;
        const n = e.storedStyle.columns;
        const spacing = e.storedStyle.spacing ?? 8;
        const width = finite(inner.width) ? inner.width : n * 80;
        const colW = smax(0, (width - spacing * (n - 1)) / n);
        const proposal = new CGSize(colW, Infinity);
        let y = 0;
        let row = 0;
        while (row * n < children.length) {
            const slice = children.slice(row * n, smin(children.length, row * n + n));
            let rowHeight = 0;
            for (const c of slice) {
                rowHeight = smax(rowHeight, this.size(c, proposal).height);
            }
            if (place) {
                for (let k = 0; k < slice.length; k++) {
                    const x = k * (colW + spacing);
                    const c = slice[k];
                    const own = this.size(c, proposal);
                    const w = LayoutEngine.fillsColumn(c) ? colW : smin(own.width, colW);
                    const ch = c.storedStyle.height;
                    const h = ch != null && finite(ch) ? own.height : rowHeight;
                    this.place(c, new CGRect(origin.x + x, origin.y + y, w, h));
                }
            }
            y += rowHeight + spacing;
            row += 1;
        }
        return new CGSize(width, children.length === 0 ? 0 : smax(0, y - spacing));
    }

    wrap(e, inner, place, origin) {
        const children = e.layoutChildren;
        const spacing = e.storedStyle.spacing ?? 6;
        const limit = finite(inner.width) ? inner.width : Number.MAX_VALUE;
        let x = 0, y = 0, lineH = 0, maxW = 0;
        for (const c of children) {
            const fills = c.storedStyle.width === Infinity || c.storedStyle.maxWidth === Infinity;
            const rest = fills && finite(inner.width) ? (c.storedStyle.minWidth ?? null) : null;
            if (rest !== null && x > 0 && limit - x < rest) {
                y += lineH + spacing;
                x = 0;
                lineH = 0;
            }
            let s = this.size(c, new CGSize(rest === null ? inner.width : smax(0, limit - x), Infinity));
            if (x > 0 && x + s.width > limit + ulp(limit) * 4) {
                y += lineH + spacing;
                x = 0;
                lineH = 0;
                if (rest !== null) s = this.size(c, new CGSize(inner.width, Infinity));
            }
            if (place) this.place(c, new CGRect(origin.x + x, origin.y + y, s.width, s.height));
            x += s.width + spacing;
            lineH = smax(lineH, s.height);
            maxW = smax(maxW, x - spacing);
            if (finite(inner.width) && LayoutEngine.takesShare(c, false)) maxW = smax(maxW, inner.width);
        }
        return new CGSize(maxW, y + lineH);
    }
}

function alignCommon(raw, axis) {
    switch (raw) {
        case '': return Align.start;
        case 'center': case 'middle': return Align.center;
        case 'stretch': case 'fill': return Align.stretch;
        case 'leading': return axis === 0 ? Align.start : Align.center;
        case 'trailing': return axis === 0 ? Align.end : Align.center;
        case 'top': return axis === 0 ? Align.center : Align.start;
        case 'bottom': return axis === 0 ? Align.center : Align.end;
        case 'topLeading': return Align.start;
        case 'topTrailing': return axis === 0 ? Align.end : Align.start;
        case 'bottomLeading': return axis === 0 ? Align.start : Align.end;
        case 'bottomTrailing': return Align.end;
        default: return null;
    }
}

function alignInitAxis(v, axis) {
    if (v.k === K.string) {
        const known = alignCommon(v.v, axis);
        if (known !== null) return known;
    }
    const t = v.text.toLowerCase();
    if (t.length === 0) return Align.start;
    if (t === 'center' || t === 'middle') return Align.center;
    if (t === 'stretch' || t === 'fill') return Align.stretch;
    if (axis === 0) {
        return t.includes('leading') || t.includes('start') || t.includes('left') ? Align.start
            : (t.includes('trailing') || t.includes('end') || t.includes('right') ? Align.end : Align.center);
    }
    return t.includes('top') ? Align.start : (t.includes('bottom') ? Align.end : Align.center);
}

export class MeasureMemo {
    static overflowed = 3;

    constructor() {
        this.count = 0;
        this.recalled = false;
        this.range1 = EXACT;
        this.range2 = EXACT;
        this.textFloor = NaN;
        this.proposal1 = CGSize.zero;
        this.answer1 = CGSize.zero;
        this.proposal2 = CGSize.zero;
        this.answer2 = CGSize.zero;
    }

    reset() {
        this.count = 0;
        this.recalled = false;
    }

    push(p, a, range) {
        if (this.count < 2 || this.range2 !== IDEAL_ROW || this.range1 === IDEAL_ROW || this.proposal2.height !== p.height) {
            this.range2 = this.range1;
            this.proposal2 = this.proposal1;
            this.answer2 = this.answer1;
        }
        this.range1 = range;
        this.proposal1 = p;
        this.answer1 = a;
        this.recalled = false;
        this.count = this.count < 2 ? this.count + 1 : MeasureMemo.overflowed;
    }

    recall(e, p) {
        const p0 = e.storedProposal, a0 = e.measured;
        if (this.proposal1.equals(p) || LayoutEngine.answers(e, this.proposal1, this.answer1, this.range1, p)) {
            const oldRange = e.widthRange;
            e.setMeasurement(this.proposal1, this.answer1, this.range1);
            this.recalled = true;
            this.range1 = oldRange;
            this.proposal1 = p0;
            this.answer1 = a0;
            return true;
        }
        if (!(this.count > 1 && (this.proposal2.equals(p) || LayoutEngine.answers(e, this.proposal2, this.answer2, this.range2, p)))) return false;
        const oldRange = e.widthRange;
        e.setMeasurement(this.proposal2, this.answer2, this.range2);
        this.recalled = true;
        this.range2 = this.range1;
        this.range1 = oldRange;
        this.proposal2 = this.proposal1;
        this.answer2 = this.answer1;
        this.proposal1 = p0;
        this.answer1 = a0;
        return true;
    }
}

function fillSavedMeasures(s, e) {
    if (!e.bit(Element.measuredBit)) return false;
    s.range0 = e.widthRange;
    s.p0 = e.storedProposal;
    s.a0 = e.measured;
    s.count = 1;
    const m = e.measureMemo;
    if (m == null || !(m.count > 0)) return true;
    if (!(m.count < MeasureMemo.overflowed)) return false;
    s.range1 = m.range1;
    s.p1 = m.proposal1;
    s.a1 = m.answer1;
    s.count = 2;
    if (!(m.count > 1)) return true;
    s.range2 = m.range2;
    s.p2 = m.proposal2;
    s.a2 = m.answer2;
    s.count = 3;
    return true;
}

export class SavedMeasures {
    constructor(e = null) {
        this.p0 = CGSize.zero;
        this.a0 = CGSize.zero;
        this.p1 = CGSize.zero;
        this.a1 = CGSize.zero;
        this.p2 = CGSize.zero;
        this.a2 = CGSize.zero;
        this.count = 0;
        this.range0 = EXACT;
        this.range1 = EXACT;
        this.range2 = EXACT;
        if (e !== null && e !== undefined) fillSavedMeasures(this, e);
    }

    static init$_(e) {
        const s = new SavedMeasures();
        return fillSavedMeasures(s, e) ? s : null;
    }

    clone() {
        const s = new SavedMeasures();
        Object.assign(s, this);
        return s;
    }
}

const elementExtension = {
    remember(p, r, range) {
        if (this.bit(Element.measuredBit)) {
            let memo = this.measureMemo;
            if (memo == null) {
                memo = new MeasureMemo();
                this.measureMemo = memo;
            }
            memo.push(this.storedProposal, this.measured, this.widthRange);
        }
        this.setMeasurement(p, r, range);
    },
};

export function install() {
    Object.assign(Element.prototype, elementExtension);
    Align.init$_$axis = alignInitAxis;
}
