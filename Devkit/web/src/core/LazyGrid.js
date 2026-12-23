import { Int, eq, idiv, intTrunc, repeating } from './swift.js';
import { CGRect, CGSize, CGPoint } from './geometry.js';
import { Element } from './Runtime.js';
import { NodeKind } from './Document.js';
import { LayoutEngine } from './Layout.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

function rowIndex(row) {
    const scope = row.locals;
    let last = scope.last;
    if (last === undefined) last = scope.count > 0 ? scope.get(scope.count - 1) : null;
    return last == null ? null : last.asInt;
}

function sameKey(a, b) {
    if (a == null || b == null) return (a == null) === (b == null);
    return a.equals(b);
}

function setScrollY(e, y) {
    const o = e.scrollOffset;
    e.scrollOffset = new CGPoint(o.x, y);
}

export class GridGeometry {
    constructor(columns, cellWidth, spacing, rowSpacing, width, cellHeight) {
        this.columns = columns;
        this.cellWidth = cellWidth;
        this.spacing = spacing;
        this.rowSpacing = rowSpacing;
        this.width = width;
        this.cellHeight = cellHeight;
    }

    clone() { return new GridGeometry(this.columns, this.cellWidth, this.spacing, this.rowSpacing, this.width, this.cellHeight); }

    equals(o) {
        return o != null && this.columns === o.columns && this.cellWidth === o.cellWidth && this.spacing === o.spacing &&
            this.rowSpacing === o.rowSpacing && this.width === o.width && this.cellHeight === o.cellHeight;
    }

    static of(e, width) {
        const s = e.storedStyle;
        const spacing = s.spacing ?? 8;
        const rowSpacing = s.rowSpacing ?? spacing;
        const columns = s.columns;
        let w = Number.isFinite(width) ? width : columns * 80 + spacing * (columns - 1);
        const fixed = s.width;
        if (fixed != null && Number.isFinite(fixed)) w = smin(w, smax(0, fixed - s.padding.horizontal));
        let n = columns;
        if (s.minCellWidth > 0) {
            const pitch = s.minCellWidth + spacing;
            const fit = pitch === 0 ? 1 : (w + spacing) / pitch;
            n = intTrunc(smin(64, smax(1, fit)));
        }
        const cell = smax(0, (w - spacing * (n - 1)) / n);
        return new GridGeometry(n, cell, spacing, rowSpacing, w, s.cellHeight);
    }

    x(column) { return column * (this.cellWidth + this.spacing); }
}

export function upperBound(array, value) {
    let lo = 0;
    let hi = array.length;
    while (lo < hi) {
        const mid = lo + ((hi - lo) >> 1);
        if (array[mid] <= value) lo = mid + 1; else hi = mid;
    }
    return lo;
}

export function lowerBound(array, value) {
    let lo = 0;
    let hi = array.length;
    while (lo < hi) {
        const mid = lo + ((hi - lo) >> 1);
        if (array[mid] < value) lo = mid + 1; else hi = mid;
    }
    return lo;
}

export class GridSectionCursor {
    constructor(headers) {
        this.headers = headers;
        this.start = 0;
        this.end = headers.length > 0 ? headers[0] : Int.max;
    }

    clone() { const c = new GridSectionCursor(this.headers); c.start = this.start; c.end = this.end; return c; }

    isHeader(index) {
        if (index === this.end) return true;
        if (index < this.start || index > this.end) {
            const next = upperBound(this.headers, index);
            this.start = next === 0 ? 0 : this.headers[next - 1] + 1;
            this.end = next === this.headers.length ? Int.max : this.headers[next];
        }
        return index < this.start;
    }

    column(index, columns) {
        return this.isHeader(index) ? null : (index - this.start) % columns;
    }

    hasSibling(height, index, columns, heights) {
        const column = this.column(index, columns);
        if (column === null) return false;
        const first = index - column;
        const limit = smin(smin(first + columns, this.end), heights.length);
        for (let i = first; i < limit; i++) if (i !== index && heights[i] >= height) return true;
        return false;
    }
}

export class GridAnchor {
    constructor(scrollID, offset, candidates = []) {
        this.scrollID = scrollID;
        this.offset = offset;
        this.candidates = candidates;
    }
    clone() { return new GridAnchor(this.scrollID, this.offset, this.candidates.map(c => ({ row: c.row, key: c.key, index: c.index, y: c.y }))); }
}

const elementExtension = {
    get isLazyGrid() { return this.gridGeometry != null && this.isLazy; },

    get isLazyGridCell() {
        const list = this.layoutParent;
        if (list == null || list.kind !== NodeKind.list) return false;
        const first = list.children[0];
        return first !== undefined && first.isLazyGrid === true;
    },

    gridSectionStart(i) {
        const s = this.sectionRows;
        if (s == null || s.length === 0) return { start: 0, header: false };
        const a = upperBound(s, i);
        if (!(a > 0)) return { start: 0, header: false };
        const h = s[a - 1];
        return h === i ? { start: i, header: true } : { start: h + 1, header: false };
    },

    gridColumn(i) {
        const g = this.gridGeometry;
        if (g == null) return null;
        const { start, header } = this.gridSectionStart(i);
        return header ? null : (i - start) % g.columns;
    },

    gridRowStart(i) {
        const g = this.gridGeometry;
        if (g == null) return i;
        const { start, header } = this.gridSectionStart(i);
        return header ? i : start + idiv(i - start, g.columns) * g.columns;
    },

    gridCellRect(i) {
        const g = this.gridGeometry;
        if (g == null) return null;
        const offsets = this.rowOffsets;
        const heights = this.rowHeights;
        if (!(i >= 0) || !(i < offsets.length) || heights.length !== offsets.length) return null;
        const col = this.gridColumn(i);
        if (col === null) return new CGRect(0, offsets[i], g.width, this.headerHeight(i));
        const h = LayoutEngine.measured(heights[i]) ? heights[i] : this.rowHeightEstimate;
        return new CGRect(g.x(col), offsets[i], g.cellWidth, h);
    },

    lazyIndex(y) {
        const offsets = this.rowOffsets;
        if (offsets.length === 0 || offsets.length !== this.rowCount) return null;
        return smax(0, upperBound(offsets, y) - 1);
    },

    gridIndex(p) {
        const g = this.gridGeometry;
        if (g == null) return null;
        const offsets = this.rowOffsets;
        if (offsets.length !== this.rowCount || offsets.length === 0) return null;
        const first = offsets[0];
        const last = smax(0, upperBound(offsets, p.y < first ? first : p.y) - 1);
        const { start: section, header } = this.gridSectionStart(last);
        if (header) return last;
        const start = last - (last - section) % g.columns;
        const pitch = g.cellWidth + g.spacing;
        if (pitch === 0 || Number.isNaN(p.x)) return start;
        const col = intTrunc(smin(g.columns - 1, smax(0, (p.x + g.spacing / 2) / pitch)));
        return smin(start + col, last);
    },

    captureGridAnchor(editing) {
        const s = this.lazyState;
        if (!this.offsetsValid || !s.rowsPlaced || !(this.rowCount > 0) ||
            s.rowOffsets.length !== this.rowCount || s.rowHeights.length !== this.rowCount) return;
        const grid = this.layoutParent;
        if (grid == null) return;
        const top0 = LayoutEngine.contentTop(grid);
        if (top0 === null) return;
        const scroll = top0.scroll, y = top0.y;
        if (scroll.sticksToBottom) return;
        const offset = scroll.scrollOffset.y;
        const previous = s.gridAnchor;
        if (previous != null) {
            if (!(previous.offset !== offset && s.reflowFrom === Int.max && s.placeFrom === Int.max &&
                !this.children.some(c => c.subtreeNeedsLayout))) return;
            s.gridAnchor = null;
        }
        const top = offset - y - grid.storedStyle.padding.top;
        if (!(offset > 0.5 && offset <= scroll.maxScrollOffset && top >= 0 && top < this.totalHeight)) return;
        const anchor = new GridAnchor(scroll, offset);
        const first = this.gridRowStart(smax(0, upperBound(s.rowOffsets, top) - 1));
        const end = top + scroll.frame.height;
        let i = first;
        while (i < this.rowCount && s.rowOffsets[i] < end) {
            const h = s.rowHeights[i];
            const height = LayoutEngine.measured(h) ? h : this.rowHeightEstimate;
            if (height > 0.5 && s.rowOffsets[i] + height > top + 0.5 && !this.gridSectionStart(i).header) {
                const lazyRows = s.lazyRows;
                const row = lazyRows != null ? (lazyRows[i] ?? null) : null;
                if (row !== null || !editing) {
                    anchor.candidates.push({ row, key: row !== null ? (row.key ?? null) : null, index: i, y: s.rowOffsets[i] - top });
                    if (!editing) break;
                }
            }
            i += 1;
        }
        if (anchor.candidates.length === 0) return;
        s.gridAnchor = anchor;
    },

    restoreGridAnchor() {
        const s = this.lazyState;
        const anchor = s.gridAnchor;
        if (anchor == null) return;
        s.gridAnchor = null;
        const grid = this.layoutParent;
        if (grid == null) return;
        const top0 = LayoutEngine.contentTop(grid);
        if (top0 === null) return;
        const scroll = top0.scroll, y = top0.y;
        if (!(scroll === anchor.scrollID && scroll.scrollOffset.y === anchor.offset && !scroll.sticksToBottom)) return;
        if (anchor.candidates.length === 0 || s.rowOffsets.length === 0) return;
        const first = anchor.candidates[0];
        let index = smin(first.index, s.rowOffsets.length - 1);
        let screenY = first.y;
        for (const candidate of anchor.candidates) {
            let i = candidate.index;
            if (candidate.row != null) {
                const r = rowIndex(candidate.row);
                if (r !== null) i = r;
            }
            if (!(i >= 0 && i < s.rowOffsets.length)) continue;
            if (!(candidate.row == null || (s.lazyRows != null && s.lazyRows[i] === candidate.row && sameKey(candidate.row.key, candidate.key)))) continue;
            index = i;
            screenY = candidate.y;
            break;
        }
        const target = y + grid.storedStyle.padding.top + s.rowOffsets[index] - screenY;
        if (target !== anchor.offset) {
            setScrollY(scroll, target);
            scroll.touched = true;
        }
    },

    unsettledChildren() {
        const rows = this.storedChildren;
        const found = [];
        for (let i = 0; i < rows.length; i++) if (rows[i].subtreeNeedsLayout) found.push(rows[i]);
        return found;
    },

    get unrealisedRevealId() {
        if (this.kind !== NodeKind.hscroll) return null;
        const id = this.style.text;
        if (id.length === 0 || this.revealed.id === id || LayoutEngine.descendant(this, id) !== null) return null;
        return id;
    },
};

const engineExtension = {
    gridHeight(c, i, estimate) {
        const h = c.lazyState.rowHeights[i];
        return LayoutEngine.measured(h) ? h : estimate;
    },

    fillGrid(c, from, g) {
        const s = c.lazyState;
        const n = s.rowHeights.length;
        if (s.rowOffsets.length !== n) s.rowOffsets = repeating(0, n);
        if (!(n > 0)) {
            c.totalHeight = 0;
            return;
        }
        const estimate = g.cellHeight > 0 ? g.cellHeight : c.rowHeightEstimate;
        const headerEstimate = s.estimatedHeaderHeight > 0 ? s.estimatedHeaderHeight : estimate;
        const rowStart = from <= 0 ? 0 : c.gridRowStart(smin(from, n - 1));
        let y = 0;
        if (rowStart > 0) {
            const prevStart = c.gridRowStart(rowStart - 1);
            const prevHeader = prevStart === rowStart - 1 && c.gridSectionStart(prevStart).header;
            let h = 0;
            for (let k = prevStart; k < rowStart; k++) {
                h = smax(h, this.gridHeight(c, k, prevHeader ? headerEstimate : estimate));
            }
            y = s.rowOffsets[prevStart] + h + g.rowSpacing;
        }
        const sections = s.sectionRows ?? [];
        const firstSection = lowerBound(sections, rowStart);
        const cols = g.columns;
        const uniform = g.cellHeight > 0;
        {
            const hs = s.rowHeights;
            const os = s.rowOffsets.slice();
            let i = rowStart;
            for (let section = firstSection; section <= sections.length; section++) {
                const end = section === sections.length ? n : sections[section];
                if (uniform && end === n) {
                    const pitch = g.cellHeight + g.rowSpacing;
                    const rows = idiv(n - i + cols - 1, cols);
                    let start = i;
                    for (let row = 0; row < rows; row++) {
                        const stop = smin(start + cols, n);
                        const offset = i === 0 ? row * pitch : y + row * pitch;
                        for (let k = start; k < stop; k++) os[k] = offset;
                        start = stop;
                    }
                    y += rows * pitch;
                    break;
                }
                while (i < end) {
                    const stop = smin(i + cols, end);
                    if (uniform) {
                        for (let k = i; k < stop; k++) os[k] = y;
                        y += g.cellHeight + g.rowSpacing;
                        i = stop;
                        continue;
                    }
                    let rowH = 0;
                    while (i < stop) {
                        os[i] = y;
                        const h = hs[i];
                        rowH = smax(rowH, LayoutEngine.measured(h) ? h : estimate);
                        i += 1;
                    }
                    y += rowH + g.rowSpacing;
                }
                if (i < n) {
                    os[i] = y;
                    const h = hs[i];
                    y += (LayoutEngine.measured(h) ? h : headerEstimate) + g.rowSpacing;
                    i += 1;
                }
            }
            s.rowOffsets = os;
        }
        c.totalHeight = smax(0, y - g.rowSpacing);
        s.hasFullGridOffsets = uniform && rowStart === 0 && sections.length > 0;
    },

    resizeGridCells(s, height) {
        const heights = s.rowHeights.slice();
        const sections = s.sectionRows ?? [];
        let start = 0;
        for (let section = 0; section <= sections.length; section++) {
            const end = section === sections.length ? heights.length : sections[section];
            for (let i = start; i < end; i++) {
                heights[i] = LayoutEngine.measured(heights[i]) ? height : 0;
            }
            start = end + 1;
        }
        s.rowHeights = heights;
    },

    lazyGrid(e, c, inner, place, origin) {
        const g = GridGeometry.of(e, inner.width);
        const s = c.lazyState;
        const count = s.lazyRows != null ? s.lazyRows.length : 0;
        if (s.rowHeights.length !== count) s.replaceRowHeights(repeating(0, count));
        const prev = s.grid ?? null;
        const geometryChanged = !eq(prev, g);
        if (geometryChanged) {
            if (prev !== null) c.captureGridAnchor(false);
            s.grid = g;
        }
        const uniform = g.cellHeight > 0;
        if (uniform && geometryChanged) s.estimatedRowHeight = g.cellHeight;
        const fixedAxis = uniform && prev !== null && prev.columns === g.columns && prev.rowSpacing === g.rowSpacing && prev.cellHeight === g.cellHeight;
        const headers = s.sectionRows ?? [];
        const hasSections = headers.length !== 0;
        const sections = new GridSectionCursor(headers);
        const axisUnchanged = fixedAxis && !hasSections;
        const refillAll = (!axisUnchanged && geometryChanged) || !c.offsetsValid || s.rowOffsets.length !== count;
        const cellProposal = new CGSize(g.cellWidth, uniform ? g.cellHeight : Infinity);
        const headerProposal = new CGSize(g.width, Infinity);
        const cellsChanged = geometryChanged || !s.rowsPlaced || s.placedWidth !== g.width || !s.placedProposal.equals(cellProposal);
        const full = refillAll || cellsChanged || (place && !s.placedOrigin.equals(origin));
        if (full) s.invalidateCreatedRange();
        const measureAll = refillAll || !s.rowsPlaced;
        let band = this.visibleBand(e, false);
        const measureBand = (c.offsetsValid && s.rowOffsets.length === count && (prev !== null ? prev.columns : g.columns) === g.columns) ? band : null;
        let changedFrom = Int.max;
        const estimate0 = c.estimatedRowHeight;
        const headerEstimate0 = c.estimatedHeaderHeight;
        const estimate = uniform ? g.cellHeight : (estimate0 > 0 ? estimate0 : 44);
        const headerEstimate = headerEstimate0 > 0 ? headerEstimate0 : estimate;
        const unsettled = measureAll ? c.children.slice() : c.unsettledChildren();
        for (const row of unsettled) {
            const i = rowIndex(row);
            if (i === null || !(i >= 0) || !(i < count)) continue;
            const header = hasSections && sections.isHeader(i);
            const rowEstimate = header ? headerEstimate : estimate;
            if (measureBand !== null && row !== s.pinnedRow) {
                const y0 = s.rowOffsets[i];
                const h0 = this.gridHeight(c, i, rowEstimate);
                if (y0 + h0 < measureBand.lo || y0 > measureBand.hi) {
                    if (place) {
                        row.needsLayout = true;
                        row.subtreeNeedsLayout = true;
                    }
                    this.markDeferred(c);
                    continue;
                }
            }
            if (place && !refillAll && !row.subtreeNeedsLayout && LayoutEngine.measured(s.rowHeights[i])) continue;
            let h = 0;
            if (uniform && !header) {
                h = g.cellHeight;
            } else {
                for (const rc of row.layoutChildren) h += this.size(rc, header ? headerProposal : cellProposal).height;
            }
            if (header) {
                if (c.estimatedHeaderHeight === 0 && h > 0) c.estimatedHeaderHeight = h;
            } else if (c.estimatedRowHeight === 0 && h > 0) {
                c.estimatedRowHeight = h;
            }
            const old = s.rowHeights[i];
            const measured = LayoutEngine.measured(old);
            if (!measured || old !== h) {
                if (measured) this.rowsResized = true;
                s.setRowHeight(i, LayoutEngine.stored(h));
                if (i < changedFrom && (measured || h !== rowEstimate)) {
                    if (measured && !uniform && !refillAll && sections.hasSibling(smax(old, h), i, g.columns, s.rowHeights)) continue;
                    changedFrom = i;
                }
            }
        }
        if (uniform && prev !== null && prev.cellHeight !== g.cellHeight) {
            this.resizeGridCells(s, g.cellHeight);
        }
        if ((estimate0 === 0 && c.estimatedRowHeight !== 0) || (headerEstimate0 === 0 && c.estimatedHeaderHeight !== 0)) changedFrom = 0;
        const forced = c.reflowFrom;
        if (forced !== Int.max) {
            changedFrom = smin(changedFrom, forced);
            c.reflowFrom = Int.max;
            c.reflowThrough = -1;
        }
        const reuseOffsets = refillAll && fixedAxis && s.hasFullGridOffsets && c.offsetsValid &&
            s.rowOffsets.length === count && changedFrom === Int.max;
        if (refillAll) changedFrom = 0;
        if (changedFrom !== Int.max) {
            s.invalidateCreatedRange();
            if (!reuseOffsets) {
                this.fillGrid(c, changedFrom, g);
                c.offsetsValid = true;
                this.listWalks += 1;
            }
            s.placeFrom = smin(s.placeFrom, c.gridRowStart(smin(changedFrom, smax(0, count - 1))));
            if (!place && !e.needsLayout) {
                e.needsLayout = true;
                let p = e.parent ?? null;
                while (p !== null && !p.subtreeNeedsLayout) {
                    p.subtreeNeedsLayout = true;
                    p = p.parent ?? null;
                }
            }
        }
        if (place) {
            if (s.gridAnchor != null) {
                c.restoreGridAnchor();
                band = this.visibleBand(e, false);
            }
            const offsets = s.rowOffsets;
            const start = full ? 0 : s.placeFrom;
            const placeEstimate = uniform ? g.cellHeight : (c.estimatedRowHeight > 0 ? c.estimatedRowHeight : 44);
            const placeHeaderEstimate = c.estimatedHeaderHeight > 0 ? c.estimatedHeaderHeight : placeEstimate;
            const rows = full || start !== Int.max ? c.children.slice() : unsettled;
            for (const row of rows) {
                const i = rowIndex(row);
                if (i === null || !(i >= 0) || !(i < count)) continue;
                if (!(full || i >= start || row.subtreeNeedsLayout)) continue;
                const col = hasSections ? sections.column(i, g.columns) : i % g.columns;
                if (band !== null && row !== s.pinnedRow) {
                    const y0 = offsets[i];
                    const h0 = this.gridHeight(c, i, col === null ? placeHeaderEstimate : placeEstimate);
                    if (y0 + h0 < band.lo || y0 > band.hi) {
                        row.needsLayout = true;
                        row.subtreeNeedsLayout = true;
                        this.markDeferred(c);
                        continue;
                    }
                }
                const x = origin.x + (col !== null ? g.x(col) : 0);
                const w = col === null ? g.width : g.cellWidth;
                let y = origin.y + offsets[i];
                const views = row.layoutChildren;
                for (const rc of views) {
                    const sz = this.size(rc, col === null ? headerProposal : cellProposal);
                    const h = col === null || views.length > 1 ? sz.height : this.gridCellHeight(rc, sz.height, g);
                    const r = new CGRect(x, y, LayoutEngine.fillsColumn(rc) ? w : smin(sz.width, w), h);
                    if (!LayoutEngine.settled(rc, r)) this.place(rc, r);
                    y += sz.height;
                }
                row.subtreeNeedsLayout = false;
                row.needsLayout = false;
            }
            s.rowsPlaced = true;
            s.placeFrom = Int.max;
            s.placedOrigin = origin.clone();
            s.placedWidth = g.width;
            s.placedProposal = cellProposal;
        }
        return new CGSize(g.width, c.totalHeight);
    },

    gridCellHeight(c, measured, g) {
        const s = c.storedStyle;
        const own = s.height != null || s.heightPercent != null || (s.maxHeight != null && Number.isFinite(s.maxHeight));
        return g.cellHeight > 0 && !own ? g.cellHeight : measured;
    },

    eagerGrid(e, inner, place, origin) {
        const g = GridGeometry.of(e, inner.width);
        const cells = e.layoutChildren;
        const proposal = new CGSize(g.cellWidth, g.cellHeight > 0 ? g.cellHeight : Infinity);
        let y = 0;
        let k = 0;
        while (k < cells.length) {
            const end = smin(cells.length, k + g.columns);
            let h = 0;
            for (let j = k; j < end; j++) h = smax(h, g.cellHeight > 0 ? g.cellHeight : this.size(cells[j], proposal).height);
            if (place) {
                for (let j = k; j < end; j++) {
                    const sz = this.size(cells[j], proposal);
                    const c = cells[j];
                    const w = LayoutEngine.fillsColumn(c) ? g.cellWidth : smin(sz.width, g.cellWidth);
                    this.place(c, new CGRect(origin.x + g.x(j - k), origin.y + y, w, this.gridCellHeight(c, sz.height, g)));
                }
            }
            y += h + g.rowSpacing;
            k = end;
        }
        return new CGSize(g.width, cells.length === 0 ? 0 : smax(0, y - g.rowSpacing));
    },
};

function extend(proto, members) {
    Object.defineProperties(proto, Object.getOwnPropertyDescriptors(members));
}

export function install() {
    extend(Element.prototype, elementExtension);
    extend(LayoutEngine.prototype, engineExtension);
}
