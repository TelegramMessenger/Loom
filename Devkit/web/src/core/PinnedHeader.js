import { Element } from './Runtime.js';
import { NodeKind, PropKey } from './Document.js';
import { RowWindow } from './LayoutSession.js';
import { CGSize } from './geometry.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function some(children, f) { for (const c of children) if (f(c)) return true; return false; }

export class LoomHeaderPins {
    constructor(document) {
        this.loops = new Set();
        this.lists = new Set();
        const nodes = document.nodes;
        if (!nodes.some(n => n.prop(PropKey.sticky) != null)) return;
        const sticks = index => {
            const node = nodes[index];
            return node.prop(PropKey.sticky) != null || (node.kind.isTransparent && some(node.children, sticks));
        };
        for (let index = 0; index < nodes.length; index++) {
            if (nodes[index].kind === NodeKind.forEach && some(nodes[index].children, sticks)) this.loops.add(index);
        }
        const holds = index => {
            const node = nodes[index];
            return this.loops.has(index) || (node.kind.isTransparent && node.kind !== NodeKind.forEach && some(node.children, holds));
        };
        for (let index = 0; index < nodes.length; index++) {
            const kind = nodes[index].kind;
            if ((kind === NodeKind.list || kind === NodeKind.grid) && some(nodes[index].children, holds)) this.lists.add(index);
        }
    }

    mayPin(list) { return this.lists.size !== 0 && (list.kind === NodeKind.list || list.kind === NodeKind.grid) && this.lists.has(list.node); }

    pinnedHeader(loop) {
        if (!this.mayStick(loop)) return null;
        return loop.pinnedHeader;
    }

    headerIndex(loop) {
        if (!this.mayStick(loop)) return null;
        return loop.headerPin?.index ?? null;
    }

    mayStick(loop) { return this.loops.size !== 0 && this.loops.has(loop.node); }
}

function isStickyRow(index) {
    const headers = this.stickyRows;
    if (headers == null) return false;
    let low = 0, high = headers.length;
    while (low < high) {
        const middle = Math.trunc((low + high) / 2);
        if (headers[middle] < index) low = middle + 1; else high = middle;
    }
    return low < headers.length && headers[low] === index;
}

export function install() {
    Object.defineProperties(Element.prototype, {
        pinnedHeader: {
            configurable: true,
            get() {
                const pin = this.headerPin;
                if (pin === null || !(pin.dy > 0)) return null;
                const row = this.lazyRows?.[pin.index] ?? null;
                if (row === null) return null;
                return { row, dy: pin.dy };
            },
        },
        headerPin: {
            configurable: true,
            get() {
                const headers = this.stickyRows;
                if (headers == null || headers.length === 0 || this.isConcealed) return null;
                const list = this.layoutParent;
                if (list == null) return null;
                const window = RowWindow.make(this, CGSize.zero);
                if (window === null || window.scroll === null || window.horizontal || !Number.isFinite(window.length)) return null;
                const loopEnd = window.start(this.rowCount);
                const end = this.stickyFixed ? smax(loopEnd, list.frame.height - list.style.padding.vertical) : loopEnd;
                if (!(window.top < end)) return null;
                const header = this.stickyHeader(window.top + this.stickyTopInset);
                if (header === null) return null;
                const index = header.row, y = header.y;
                return { index, dy: smax(0, smin(y, end - this.headerHeight(index)) - window.start(index)) };
            },
        },
    });
    Object.assign(Element.prototype, { isStickyRow });
}
