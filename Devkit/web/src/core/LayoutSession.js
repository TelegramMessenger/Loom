import { sortBy, repeating } from './swift.js';
import { CGPoint, CGSize } from './geometry.js';
import { Value, K } from './Value.js';
import { Element, LoomRuntime } from './Runtime.js';
import { NodeKind } from './Document.js';
import { LoomLibraries, LoomTrust } from './Library.js';
import { LoomParsedSpans, LoomSpans, LoomRichMarkdown } from './Spans.js';
import { LayoutEngine } from './Layout.js';
import { upperBound } from './LazyGrid.js';
import { LoomListAnchor } from './ListAnchor.js';
import { LoomHeaderPins } from './PinnedHeader.js';
import { LoomChildDocumentPolicy } from './ChildDocumentPolicy.js';
import { LoomAppearanceTracker } from './AppearanceTracker.js';
import { LoomUpdateChange, LoomAnimatedUpdate } from './UpdateChange.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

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

function asSpanTextLayout(measurer) {
    return measurer != null && typeof measurer.loomSpanTextSize === 'function' ? measurer : null;
}

const anchorCandidateLimit = 160;

function placedTop(row) { return row.position + row.translation; }

function appendVisible(visible, row, top) {
    if (!visible.needsSorting && visible.rows.length > 0) {
        const previous = visible.rows[visible.rows.length - 1];
        if (top < previous.position + previous.translation) visible.needsSorting = true;
    }
    visible.rows.push(row);
}

export class LoomLayoutSession {
    static anchorCandidateLimit = anchorCandidateLimit;

    constructor(document, state = new Map(), measurer, environment = null, libraries = null,
        trust = LoomTrust.untrusted, visibleRowsOnly = false, imageSizes = null) {
        this.keptElements = [];
        this.rowGeneration = 0;
        this.visibleRowsOnly = visibleRowsOnly;
        this.onAnimatedUpdate = null;
        this.structuralAnimation = document.meta.get('structuralAnimation')?.asFiniteDouble ?? 0;
        this.asked = null;
        this.layoutScale = null;
        this.placedRows = [];
        this.headers = new LoomHeaderPins(document);
        this._appearances = undefined;
        this.runtime = new LoomRuntime(document, environment, state, visibleRowsOnly, libraries ?? LoomLibraries.standard, trust,
            undefined, null, asSpanTextLayout(measurer), imageSizes);
        this.engine = new LayoutEngine(measurer);
    }

    get appearances() {
        if (this._appearances === undefined) {
            this._appearances = this.runtime.document.hasAppearanceHandlers ? new LoomAppearanceTracker() : null;
        }
        return this._appearances;
    }

    runAppearanceHandlers() {
        const appearances = this.appearances;
        return appearances !== null ? appearances.update(this.runtime, this.engine) : false;
    }

    size(maxWidth) {
        this.prepareLayout();
        this.update();
        while (this.visibleRowsOnly && this.realizeFirstRows()) this.update();
        return this.engine.rootSize(this.runtime.root, new CGSize(LoomChildDocumentPolicy.measurementWidth(maxWidth), Infinity));
    }

    realizeFirstRows() {
        let changed = false;
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (!(rows.rowCount > 0 && rows.estimatedRowHeight === 0 && rows.realizedSpan == null && !isConcealed(rows))) continue;
            if (this.engine.holdsHiddenPages && rows.hiddenPage != null) continue;
            if (this.runtime.realize(rows, 0) != null) changed = true;
        }
        return changed;
    }

    prepareLayout() {
        if (this.layoutScale !== null && this.layoutScale !== this.engine.scale) {
            this.runtime.root.invalidateSubtreeLayout();
        }
        this.layoutScale = this.engine.scale;
    }

    layout(viewport) {
        this.prepareLayout();
        this.asked = null;
        const result = this.update();
        const visible = this.visibleRowsByScroll();
        if (result.needsLayout && (this.asked !== null || this.structuralAnimation > 0)) {
            this.engine.leftPlaces = [];
            this.engine.rowsResized = false;
        }
        const before = this.engine.leftPlaces === null ? [] : this.placedRows;
        this.engine.layout(this.runtime.root, viewport);
        const rowsChanged = this.engine.rowsResized || result.changesChildren;
        const anchors = this.stableAnchors(visible, viewport).filter(a => this.restore(a, viewport, true));
        if (this.visibleRowsOnly) {
            this.settleVisibleRows(viewport, anchors);
            this.recordPlacedRows(viewport);
        }
        this.announce(result, rowsChanged, before);
        return this.runtime.root;
    }

    announce(result, rowsChanged, before) {
        const places = this.engine.leftPlaces ?? [], offsets = this.engine.leftOffsets;
        this.engine.leftPlaces = null;
        this.engine.leftOffsets = [];
        if (!(this.asked !== null || places.length > 0)) return;
        const grows = places.some(p => p.element.kind === NodeKind.textField && p.element.frame.height !== p.frame.height);
        const change = new LoomUpdateChange(result, false, rowsChanged, grows, false, this.asked?.duration ?? null, this.structuralAnimation);
        if (!(change.duration > 0)) return;
        this.onAnimatedUpdate?.(new LoomAnimatedUpdate(LoomUpdateChange.curve(this.asked, change.duration), this.asked === null, places,
            this.scrolls(offsets, before)));
    }

    scrolls(offsets, before) {
        const known = new Set();
        const out = [];
        for (const { element: scroll, offset: old } of offsets) {
            const by = new CGPoint(scroll.scrollOffset.x - old.x, scroll.scrollOffset.y - old.y);
            if (known.has(scroll)) continue;
            known.add(scroll);
            if (by.x === 0 && by.y === 0) continue;
            const tops = new Map();
            for (const p of this.placedRows) if (p.scroll === scroll) tops.set(p.row, placedTop(p));
            let least = null;
            for (const row of before) {
                if (!(row.scroll === scroll && placedTop(row) + row.height > old.y + 0.5 && placedTop(row) < old.y + scroll.frame.height)) continue;
                const top = tops.get(row.row);
                if (top === undefined) continue;
                const d = top - placedTop(row);
                if (least === null || Math.abs(d) < Math.abs(least)) least = d;
            }
            const held = least ?? (scroll.sticksToBottom ? 0 : by.y), slid = by.y - held;
            out.push({ element: scroll, carried: new CGPoint(by.x, held), slid: new CGPoint(0, Math.abs(slid) < 0.01 ? 0 : slid) });
        }
        return out;
    }

    realizeAllRows(kinds) {
        const visited = new Set();
        for (;;) {
            const pending = this.runtime.lazyForEaches.filter(rows => {
                if (visited.has(rows)) return false;
                visited.add(rows);
                return true;
            });
            if (pending.length === 0) return;
            for (const rows of pending) {
                if (!this.template(rows, kinds)) continue;
                const n = rows.rowCount;
                for (let index = 0; index < n; index++) this.runtime.realize(rows, index);
                orderRealizedRows(rows);
            }
        }
    }

    template(rows, kinds) {
        const nodes = this.runtime.document.nodes;
        const visited = new Set();
        const contains = index => {
            if (visited.has(index)) return false;
            visited.add(index);
            const node = nodes[index];
            if (kinds.has(node.kind)) return true;
            for (const child of node.children) if (contains(child)) return true;
            return false;
        };
        return contains(rows.node);
    }

    update() {
        const result = this.flush();
        if (this.visibleRowsOnly && this.realizeRevealedRows()) this.flush();
        return result;
    }

    flush() {
        const result = this.runtime.flush();
        if (result.animation > (this.asked?.duration ?? 0)) this.asked = LoomUpdateChange.curve(result.animationCurve, result.animation);
        return result;
    }

    realizeRevealedRows() {
        let changed = false;
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (rows.layoutParentKind !== NodeKind.hlist || isConcealed(rows)) continue;
            const list = rows.layoutParent;
            let node = list != null ? (list.layoutParent ?? null) : null;
            while (node !== null && node.kind !== NodeKind.hscroll) node = node.layoutParent ?? null;
            const id = node !== null ? (node.unrealisedRevealId ?? null) : null;
            if (id !== null && this.runtime.realizeRow(id, rows) != null) changed = true;
        }
        return changed;
    }

    settleVisibleRows(viewport, held) {
        if (this.runtime.lazyForEaches.length === 0) return;
        const released = this.releaseDistantRows(viewport);
        let changed = released;
        while (this.realizeVisibleRows(viewport) || changed) {
            changed = false;
            this.rowGeneration += 1;
            this.update();
            const anchors = this.rowAnchors(viewport, held);
            this.engine.layout(this.runtime.root, viewport);
            for (const anchor of anchors) this.restore(anchor, viewport, false);
        }
        if (released) this.runtime.pruneGeometryTargets();
        this.runtime.endInsertions();
        for (const rows of this.runtime.lazyForEaches.slice()) orderRealizedRows(rows);
    }

    realizeVisibleRows(viewport) {
        let changed = false;
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (!(rows.rowCount > 0) || isConcealed(rows) || this.isHeld(rows)) continue;
            const window = RowWindow.make(rows, viewport);
            const offsets = window === null ? repeating(0, rows.rowCount) : rows.rowOffsets.slice();
            const limit = window !== null ? window.top + window.length * 1.5 : 0;
            const needsEstimate = window !== null && rows.estimatedRowHeight === 0 && rows.realizedSpan == null;
            let index = window !== null ? window.firstBuiltRow(window.top - window.length * 0.5) : 0;
            for (;;) {
                index = rows.firstUnrealizedLazyRow(index, offsets, limit, true);
                if (!(index < offsets.length && offsets[index] <= limit && this.runtime.realize(rows, index) != null)) break;
                changed = true;
                if (needsEstimate) break;
                index += 1;
            }
            const header = this.headers.headerIndex(rows);
            if (header !== null && !rows.isLazyRowRealized(header) && this.runtime.realize(rows, header) != null) changed = true;
        }
        return changed;
    }

    isHeld(rows) { return this.engine.holdsHiddenPages && rows.lazyState.isRegisteredLazyList && rows.hiddenPage != null; }

    releaseDistantRows(viewport) {
        let kept = null;
        let changed = false;
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (isConcealed(rows) || this.isHeld(rows)) continue;
            const window = RowWindow.make(rows, viewport);
            if (window === null) continue;
            const span = rows.realizedSpan;
            if (span == null) continue;
            const first = window.firstBuiltRow(window.top - window.length * 1.5);
            const end = smax(first, upperBound(rows.rowOffsets, window.top + window.length * 2.5));
            if (!(span.lowerBound < first || span.upperBound >= end)) continue;
            const header = this.headers.headerIndex(rows);
            for (const row of rows.children.slice()) {
                const index = rowIndex(row);
                if (index === null || !(index < first || index >= end) || index === header) continue;
                if (kept === null) {
                    const built = new Set();
                    for (const element of this.keptElements) {
                        let node = element;
                        while (node != null && !built.has(node)) {
                            built.add(node);
                            node = node.parent ?? null;
                        }
                    }
                    kept = built;
                }
                if (kept.has(row) || holdsScrolledContent(row)) continue;
                this.runtime.unrealize(rows, index);
                changed = true;
            }
        }
        return changed;
    }

    recordPlacedRows(viewport) {
        this.placedRows = this.placedRows.filter(p => this.isHeld(p.rows));
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (isConcealed(rows) || isHorizontalOrNested(rows) || this.isHeld(rows)) continue;
            const window = RowWindow.make(rows, viewport);
            if (window === null || !Number.isFinite(window.length) || window.scroll === null) continue;
            const scroll = window.scroll;
            const offsets = rows.rowOffsets, heights = rows.rowHeightList, sticks = this.headers.mayStick(rows), isGrid = rows.isLazyGrid;
            for (const row of rows.children) {
                const index = rowIndex(row);
                if (index === null || !(index >= 0 && index < offsets.length) || !(index >= 0 && index < heights.length)
                    || !(!isGrid || rows.gridColumn(index) === 0)) continue;
                this.placedRows.push({
                    rows, scroll, row, position: window.position(index),
                    translation: window.translation, height: heights[index], isSticky: sticks && rows.isStickyRow(index),
                });
            }
        }
    }

    visibleRowsByScroll() {
        if (this.placedRows.length === 0) return [];
        const visible = [];
        let known = null;
        for (const placed of this.placedRows) {
            if (placed.scroll.sticksToBottom) continue;
            const offset = placed.scroll.scrollOffset.y, top = placed.position + placed.translation;
            if (!((offset > 0.5 || placed.scroll.anchorsBottom) && placed.height > 0.5 &&
                top + placed.height > offset + 0.5 && top < offset + placed.scroll.frame.height &&
                (!placed.isSticky || top >= offset + placed.scroll.contentInsetTop) && !this.isHeld(placed.rows))) continue;
            if (visible.length === 1 && visible[0].scroll === placed.scroll) {
                appendVisible(visible[0], placed, top);
            } else if (visible.length === 0) {
                visible.push({ scroll: placed.scroll, offset, rows: [placed], needsSorting: false });
            } else {
                if (known === null) {
                    known = new Map();
                    for (let i = 0; i < visible.length; i++) known.set(visible[i].scroll, i);
                }
                const index = known.get(placed.scroll);
                if (index !== undefined) {
                    appendVisible(visible[index], placed, top);
                } else {
                    known.set(placed.scroll, visible.length);
                    visible.push({ scroll: placed.scroll, offset, rows: [placed], needsSorting: false });
                }
            }
        }
        for (const v of visible) {
            if (v.needsSorting) sortBy(v.rows, (a, b) => a.position + a.translation < b.position + b.translation);
            if (v.rows.length > anchorCandidateLimit) v.rows.length = anchorCandidateLimit;
        }
        return visible;
    }

    static stableRow(rows, position) {
        if (rows.length > 0 && rows[0].rows.isLazyGrid === true) {
            for (let i = 0; i < rows.length; i++) if (position(i) !== null) return i;
            return null;
        }
        return LoomListAnchor.stablePosition(rows.length, position);
    }

    stableAnchors(visible, viewport) {
        if (visible.length === 0) return [];
        if (visible.length === 1 && visible[0].rows.length > 0 && visible[0].rows.every(p => p.rows === visible[0].rows[0].rows)) {
            const firstRows = visible[0].rows[0].rows;
            if (isConcealed(firstRows)) return [];
            const window = RowWindow.make(firstRows, viewport);
            if (window === null || window.scroll !== visible[0].scroll) return [];
            const survivingRow = candidate => {
                const placed = visible[0].rows[candidate];
                const index = indexOfRealizedRow(firstRows, placed.row);
                if (index === null) return null;
                return { index, position: window.position(index) + placed.translation };
            };
            const stable = LoomLayoutSession.stableRow(visible[0].rows, i => survivingRow(i)?.position ?? null);
            if (stable === null) return [];
            const row = survivingRow(stable);
            if (row === null) return [];
            const placed = visible[0].rows[stable];
            return [{ rows: placed.rows, scroll: visible[0].scroll, element: placed.row, row: row.index, distance: 0, position: placed.position, offset: visible[0].offset, mirroredWidth: 0 }];
        }
        const lists = new Set();
        for (const v of visible) for (const placed of v.rows) lists.add(placed.rows);
        const windows = new Map();
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (!lists.has(rows) || isConcealed(rows)) continue;
            const window = RowWindow.make(rows, viewport);
            if (window !== null) windows.set(rows, window); else windows.delete(rows);
        }
        const out = [];
        for (const v of visible) {
            const survivingRow = candidate => {
                const placed = v.rows[candidate];
                const window = windows.get(placed.rows);
                if (window === undefined || window.scroll !== v.scroll) return null;
                const index = indexOfRealizedRow(placed.rows, placed.row);
                if (index === null) return null;
                return { index, position: window.position(index) + placed.translation };
            };
            const stable = LoomLayoutSession.stableRow(v.rows, i => survivingRow(i)?.position ?? null);
            if (stable === null) continue;
            const row = survivingRow(stable);
            if (row === null) continue;
            const placed = v.rows[stable];
            out.push({ rows: placed.rows, scroll: v.scroll, element: placed.row, row: row.index, distance: 0, position: placed.position, offset: v.offset, mirroredWidth: 0 });
        }
        return out;
    }

    rowAnchors(viewport, held) {
        const anchors = [];
        for (const anchor of held) {
            if (isConcealed(anchor.rows)) continue;
            const element = anchor.element;
            if (element == null) continue;
            const index = indexOfRealizedRow(anchor.rows, element);
            if (index === null) continue;
            const window = RowWindow.make(anchor.rows, viewport);
            if ((window !== null ? window.scroll : null) !== anchor.scroll) continue;
            anchors.push({ rows: anchor.rows, scroll: anchor.scroll, element, row: index, distance: -Infinity,
                position: anchor.position, offset: anchor.offset, mirroredWidth: anchor.mirroredWidth });
        }
        for (const rows of this.runtime.lazyForEaches.slice()) {
            if (isConcealed(rows)) continue;
            const window = RowWindow.make(rows, viewport);
            if (window === null) continue;
            const scroll = window.scroll;
            if (scroll === null || scroll.sticksToBottom) continue;
            if (!(window.horizontal || scroll.anchorsBottom || window.scrollOffset > 0.5)) continue;
            const row = window.firstBuiltRow(window.top);
            const distance = window.top - window.start(row);
            if (!(distance >= 0)) continue;
            const anchor = { rows, scroll, element: null, row, distance, position: window.position(row), offset: window.scrollOffset, mirroredWidth: window.mirroredWidth };
            const known = anchors.findIndex(a => a.scroll === scroll);
            if (known >= 0) {
                if (distance < anchors[known].distance) anchors[known] = anchor;
            } else {
                anchors.push(anchor);
            }
        }
        return anchors;
    }

    restore(anchor, viewport, keepsNewOffset) {
        if (isConcealed(anchor.rows)) return false;
        const window = RowWindow.make(anchor.rows, viewport);
        if (window === null || window.scroll !== anchor.scroll || !(anchor.row <= anchor.rows.rowCount)) return false;
        if (!window.horizontal && anchor.scroll.elasticOffsets
            && (anchor.scroll.scrollOffset.y < 0 || anchor.scroll.scrollOffset.y > anchor.scroll.maxScrollOffset + 0.5)) return false;
        const moved = window.position(anchor.row) - anchor.position;
        const clamped = window.scrollOffset <= anchor.offset && window.scrollOffset >= anchor.scroll.maxScrollOffset - 0.5;
        if (keepsNewOffset && window.scrollOffset !== anchor.offset && !clamped && !anchor.scroll.sticksToBottom) return false;
        const target = anchor.offset + moved + anchor.mirroredWidth - window.mirroredWidth;
        const scroll = anchor.scroll;
        if (window.horizontal) {
            setScrollX(scroll, smin(smax(0, target), smax(0, scroll.contentSize.width - scroll.frame.width)));
        } else {
            setScrollY(scroll, smin(smax(0, target), scroll.maxScrollOffset));
            scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5;
        }
        return true;
    }
}

export class RowWindow {
    static make(rows, viewport) {
        const list = rows.layoutParent;
        if (list == null || !(rows.rowCount > 0) || rows.rowOffsets.length !== rows.rowCount) return null;
        const horizontal = list.kind === NodeKind.hlist;
        const leading = list.style.logicalPadding.leading;
        let origin = horizontal ? leading : list.style.padding.top;
        let node = list;
        let scroll = null;
        let translation = 0;
        let distorted = false;
        for (;;) {
            const style = node.style;
            origin += horizontal ? node.frame.minX : node.frame.minY;
            translation += horizontal ? style.offsetX : style.offsetY;
            distorted = distorted || style.rotation !== 0 || style.scale !== 1 || style.scaleX !== 1 || style.scaleY !== 1 || style.flipsForRightToLeft;
            const parent = node.layoutParent;
            if (parent == null) break;
            if (parent.kind === (horizontal ? NodeKind.hscroll : NodeKind.scroll)) {
                scroll = parent;
                break;
            }
            node = parent;
        }
        const frame = scroll !== null ? scroll.frame.size : viewport;
        const offset = scroll !== null ? (horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) : 0;
        const w = new RowWindow();
        w.rows = rows;
        w.scroll = scroll;
        w.horizontal = horizontal;
        w.origin = origin;
        w.translation = translation;
        w.mirroredExtent = horizontal && list.rightToLeft ? list.frame.width - 2 * leading : null;
        w.length = distorted ? Infinity : horizontal ? frame.width : frame.height;
        if (distorted) w.top = 0;
        else if (w.mirroredExtent !== null) w.top = w.mirroredExtent - offset + origin + translation - w.length;
        else w.top = offset - origin - translation;
        return w;
    }

    get mirroredWidth() { return this.mirroredExtent === null ? 0 : (this.scroll !== null ? this.scroll.frame.width : 0); }

    get scrollOffset() {
        const scroll = this.scroll;
        return scroll !== null ? (this.horizontal ? scroll.scrollOffset.x : scroll.scrollOffset.y) : 0;
    }

    firstRow(position) {
        const row = smax(0, upperBound(this.rows.rowOffsets, position) - 1);
        return this.rows.isLazyGrid ? this.rows.gridRowStart(row) : row;
    }

    firstBuiltRow(position) {
        const total = this.rows.totalHeight;
        return position >= total && total > 0 ? this.rows.rowCount : this.firstRow(position);
    }

    start(row) {
        return row < this.rows.rowCount ? this.rows.rowOffsets[row] : this.rows.totalHeight;
    }

    position(row) {
        return this.mirroredExtent !== null ? this.origin + this.mirroredExtent - this.start(row) : this.origin + this.start(row);
    }
}

export function isConcealed(e) {
    let node = e;
    while (node != null) {
        if (node.style.hidden) return true;
        node = node.parent ?? null;
    }
    return e.isInactiveAlternative;
}

function indexOfRealizedRow(rows, row) {
    const index = rowIndex(row);
    const lazyRows = rows.lazyRows;
    if (index === null || lazyRows == null || !(index >= 0 && index < lazyRows.length) || lazyRows[index] !== row) return null;
    return index;
}

function isHorizontalOrNested(e) {
    const list = e.layoutParent;
    if (list == null || list.kind === NodeKind.hlist) return true;
    let node = list.parent ?? null;
    while (node !== null && node.kind !== NodeKind.scroll) {
        if (node.isLazy) return true;
        node = node.parent ?? null;
    }
    return false;
}

function holdsScrolledContent(e) {
    let found = false;
    e.forEachDescendant(d => { found = found || (d.kind.isScroll && !restsAtItsStart(d)); });
    return found;
}

function restsAtItsStart(e) {
    if (e.revealed.id != null) return false;
    if (e.kind === NodeKind.hscroll && e.rightToLeft) return e.scrollOffset.x >= e.contentSize.width - e.frame.width;
    return e.anchorsBottom ? e.sticksToBottom : e.scrollOffset.equals(CGPoint.zero);
}

function orderRealizedRows(rows) {
    const index = row => rowIndex(row) ?? 0;
    const children = rows.storedChildren;
    const count = children.length;
    if (!(count > 1)) return;
    let previous = index(children[0]);
    let sorted = true;
    for (let i = 1; i < count; i++) {
        const current = index(children[i]);
        if (previous > current) {
            sorted = false;
            break;
        }
        previous = current;
    }
    if (sorted) return;
    rows.storedChildren = sortBy(children.slice(), (a, b) => index(a) < index(b));
}

const elementExtension = {
    get isConcealed() { return isConcealed(this); },

    get textRuns() {
        const s = this.style;
        if (s.markdown.length === 0) {
            const spans = s.spans;
            switch (spans.k) {
                case K.null: return LoomParsedSpans.init$plain(s.rawText);
                case K.spans: return spans.v;
                default: return LoomParsedSpans.init$_(LoomSpans.parse$_(spans));
            }
        }
        if (s.spans.isNull && s.markdown === LoomRichMarkdown.mode) {
            return LoomParsedSpans.init$_(LoomRichMarkdown.parse(s.rawText));
        }
        const spans = s.spans.isNull ? Value.spans(LoomParsedSpans.init$plain(s.rawText)) : s.spans;
        return LoomParsedSpans.init$_(LoomSpans.parse$_$markdown$boldInk$linkWeight(spans, s.markdown, s.markdownInk ?? null,
            s.markdownLink));
    },
};

export function install() {
    Object.defineProperties(Element.prototype, Object.getOwnPropertyDescriptors(elementExtension));
}
