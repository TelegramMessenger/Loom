import { Element } from './Runtime.js';
import { LayoutEngine } from './Layout.js';
import { NodeKind } from './Document.js';

const elementExtension = {
    showsPage(page) {
        if (this.pageAttached(page)) return true;
        const shown = this.pagerShown;
        if (!(shown >= 0)) return false;
        const pages = this.layoutChildren;
        return shown < pages.length && pages[shown] === page;
    },

    get hiddenPage() {
        let page = null;
        let node = this;
        for (let parent = node.layoutParent; parent != null; parent = node.layoutParent) {
            if (page === null && parent.isPager && !parent.measuresPages && !parent.showsPage(node)) page = node;
            node = parent;
        }
        return page;
    },

    get topmostParent() {
        let node = this;
        while (node.parent != null) node = node.parent;
        return node;
    },

    get scrollsRows() { return this.kind.isScroll || this.kind === NodeKind.list || this.kind === NodeKind.hlist; },

    isScrolled(container) {
        let node = this;
        while (node != null && node !== container) {
            if (node.scrollsRows) return true;
            node = node.parent;
        }
        return false;
    },

    get needsScrollLayout() {
        if (this.scrollsRows) return true;
        for (const child of this.children) {
            if (!(child.needsLayout || child.subtreeNeedsLayout)) continue;
            if (child.needsScrollLayout) return true;
        }
        return false;
    },

    releaseHeldLayout() {
        this.layoutHeld = false;
        let ancestor = this.parent;
        while (ancestor != null) {
            const e = ancestor;
            e.measuredFor = null;
            e.subtreeNeedsLayout = true;
            e.touched = true;
            e.cullPlain = 0;
            ancestor = e.parent;
        }
    },
};

function inside(e, container) {
    let ancestor = e;
    while (ancestor != null && ancestor !== container) ancestor = ancestor.parent;
    return ancestor != null;
}

const engineExtension = {
    holdHiddenPages(root) {
        if (root.heldLayouts.length !== 0) {
            const held = root.heldLayouts;
            root.heldLayouts = [];
            const kept = held.filter(e => {
                if (this.holdsHiddenPages && e.hiddenPage !== null && e.topmostParent === root) return true;
                e.releaseHeldLayout();
                return false;
            });
            root.heldLayouts = kept;
        }
        this.hiddenPagesWithScrollWork.length = 0;
        if (!(this.holdsHiddenPages && root.boundaryCount > 0)) return;
        const added = [];
        let boundaries = [];
        root.takeBoundaries(boundaries);
        boundaries = boundaries.filter(boundary => {
            const e = boundary.element;
            if (!(e.measuredFor == null && e.hiddenPage !== null && e.topmostParent === root)) return true;
            if (!e.layoutHeld) {
                e.layoutHeld = true;
                added.push(e);
            }
            return false;
        });
        if (boundaries.length !== 0) root.adoptBoundaries(boundaries);
        if (added.length !== 0) root.heldLayouts = root.heldLayouts.concat(added);
    },

    releaseHeldLayouts(container) {
        const root = container.topmostParent;
        root.heldLayouts = root.heldLayouts.filter(e => {
            if (!inside(e, container)) return true;
            e.releaseHeldLayout();
            return false;
        });
    },

    layOutHiddenPages(element, layout) {
        const pagers = [];
        let node = element;
        for (let parent = node.layoutParent; parent != null; parent = node.layoutParent) {
            if (parent.isPager && !parent.measuresPages && !parent.showsPage(node)) {
                this.releaseHeldLayouts(node);
                pagers.push(parent);
            }
            node = parent;
        }
        for (const pager of pagers) {
            pager.measuresPages = true;
            pager.invalidateLayout();
        }
        layout();
        for (const pager of pagers) pager.measuresPages = false;
    },

    holdsLayout(container) {
        return container.topmostParent.heldLayouts.some(e => inside(e, container));
    },

    pagesToShape(pager) {
        if (!this.holdsHiddenPages) return pager.layoutChildren;
        return pager.layoutChildren.filter(page => pager.showsPage(page));
    },
};

function extend(proto, members) {
    Object.defineProperties(proto, Object.getOwnPropertyDescriptors(members));
}

export function install() {
    extend(Element.prototype, elementExtension);
    extend(LayoutEngine.prototype, engineExtension);
}
