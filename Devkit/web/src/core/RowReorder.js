import { CGPoint, CGRect } from './geometry.js';
import { Int, ClosedRange, idiv } from './swift.js';
import { Element } from './Runtime.js';
import { NodeKind } from './Document.js';
import { LayoutEngine } from './Layout.js';
import { upperBound } from './LazyGrid.js';

const elementExtension = {
    get reorderableRow() {
        let node = this;
        while (node != null) {
            const row = node;
            const loop = row.parent;
            if (row.kind === NodeKind.group && loop != null && loop.kind === NodeKind.forEach && loop.style.onMove != null) return { loop, row };
            node = row.parent;
        }
        return null;
    },

    get isMovableRow() {
        return !this.style.moveDisabled && !this.children.some(c => {
            switch (c.kind) {
                case NodeKind.conditional: case NodeKind.group: case NodeKind.bind: return !c.isMovableRow;
                default: return c.style.moveDisabled;
            }
        });
    },

    get rowLineIsHorizontal() { return this.kind === NodeKind.hstack || this.kind === NodeKind.hscroll || this.kind === NodeKind.hlist; },

    reorderIndex(row) {
        if (this.isLazy) return row.locals.last?.asInt ?? null;
        const i = this.children.findIndex(c => c === row);
        return i < 0 ? null : i;
    },

    movableRange(index, reach = Int.max) {
        const rows = this.lazyRows;
        if (rows != null) {
            const rowCount = this.rowCount;
            if (!(index >= 0 && index < rowCount)) return null;
            const row = rows[index];
            if (row == null || !row.isMovableRow) return null;
            let start = 0, end = rowCount - 1;
            const headers = this.sectionRows;
            if (headers != null && headers.length !== 0) {
                const next = upperBound(headers, index);
                if (next > 0) {
                    const header = headers[next - 1];
                    if (header === index) return null;
                    start = header + 1;
                }
                if (next < headers.length) end = headers[next] - 1;
            }
            let low = index, high = index;
            while (low > start && index - low < reach && rows[low - 1] != null && rows[low - 1].isMovableRow) low -= 1;
            while (high < end && high - index < reach && rows[high + 1] != null && rows[high + 1].isMovableRow) high += 1;
            if (low > start && rows[low - 1] == null) low = start;
            if (high < end && rows[high + 1] == null) high = end;
            return new ClosedRange(low, high);
        }
        const children = this.children;
        if (!(index >= 0 && index < children.length) || !children[index].isMovableRow) return null;
        let low = index, high = index;
        while (low > 0 && index - low < reach && children[low - 1].isMovableRow) low -= 1;
        while (high < children.length - 1 && high - index < reach && children[high + 1].isMovableRow) high += 1;
        return new ClosedRange(low, high);
    },

    rowSlots(container) {
        const horizontal = container.rowLineIsHorizontal;
        let end = 0;
        return this.children.map(row => {
            let slot = CGRect.null;
            for (const view of row.layoutChildren) {
                let frame = view.frame.clone();
                if (view.mirroredInParent) frame.origin.x = LayoutEngine.mirrorWidth(container) - frame.maxX;
                slot = slot.union(frame);
            }
            if (slot.isNull) slot = new CGRect(horizontal ? end : 0, horizontal ? 0 : end, 0, 0);
            end = horizontal ? slot.maxX : slot.maxY;
            return slot;
        });
    },

    reorderTarget(point, row, hole, slots, container, grid) {
        const horizontal = container.rowLineIsHorizontal;
        const mirrored = row.layoutChildren[0]?.mirroredInParent === true;
        const p = new CGPoint(mirrored ? LayoutEngine.mirrorWidth(container) - point.x : point.x, point.y);
        if (this.isLazy) {
            const inner = new CGPoint(p.x - container.style.logicalPadding.leading, p.y - container.style.padding.top);
            return grid ? this.gridIndex(inner) : this.lazyIndex(horizontal ? inner.x : inner.y);
        }
        if (grid) {
            const i = slots.findIndex(s => s.contains(p));
            return i < 0 ? null : i;
        }
        if (slots.length === 0) return null;
        const first = slots[0], last = slots[slots.length - 1];
        const main = horizontal ? p.x : p.y;
        const start = (slot) => horizontal ? slot.minX : slot.minY;
        const end = (slot) => horizontal ? slot.maxX : slot.maxY;
        if (main < start(first)) return 0;
        if (main >= end(last)) return slots.length - 1;
        let low = 0, high = slots.length;
        while (low < high) {
            const middle = idiv(low + high, 2);
            if (end(slots[middle]) <= main) low = middle + 1; else high = middle;
        }
        return low < slots.length && main >= start(slots[low]) ? low : hole;
    },
};

export function install() {
    Object.defineProperties(Element.prototype, Object.getOwnPropertyDescriptors(elementExtension));
}
