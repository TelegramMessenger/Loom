import { NodeKind } from './Document.js';
import { LoomLazyAnchor } from './LazyAnchor.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function rowIndex(row) { return row.locals.last?.asInt ?? 0; }

function skipsTab(e) {
    let current = e;
    while (current != null) {
        if (current.style.skipsTab) return true;
        current = current.parent;
    }
    return false;
}

function selectedChild(element) {
    if (element.kind === NodeKind.fits) return element.chosenAlternative ?? null;
    const pages = element.layoutChildren;
    return pages.length === 0 ? null : pages[element.selectedPage] ?? null;
}

function includes(child, parent) {
    if (parent.kind === NodeKind.fits || parent.isPager) return selectedChild(parent) === child;
    return true;
}

function focusFrame(e) {
    const frame = LoomFocusTraversal.absoluteFrame(e);
    let child = e;
    while (child.parent != null) {
        const parent = child.parent;
        const pin = parent.pinnedRow;
        if (pin != null && pin.row === child) frame.origin.y += pin.dy;
        child = parent;
    }
    return frame;
}

export class LoomFocusTraversal {
    static order(runtime, kept, isInteractive) {
        const out = [];
        const visit = e => {
            if (e.style.hidden) return;
            const field = e.kind === NodeKind.textField || e.kind.isFieldInput;
            if (e === kept || (!e.style.disabled && (field || isInteractive(e)))) {
                out.push(e);
                if (!e.style.disabled && (e.kind === NodeKind.button || e.style.onTap != null)) return;
            }
            if (e.kind === NodeKind.fits || e.isPager) {
                const chosen = selectedChild(e);
                if (chosen !== null) visit(chosen);
            } else if (e.lazyRows != null) {
                e.children.slice().sort((a, b) => {
                    const x = rowIndex(a), y = rowIndex(b);
                    return x < y ? -1 : y < x ? 1 : 0;
                }).forEach(visit);
            } else {
                e.children.forEach(visit);
            }
        };
        visit(runtime.root);
        return runtime.hasTabOptOuts ? out.filter(x => !skipsTab(x)) : out;
    }

    static isSelected(element) {
        let child = element;
        let parent;
        while ((parent = child.layoutParent) != null) {
            if (!includes(child, parent)) return false;
            child = parent;
        }
        return true;
    }

    static isVisible(element, runtime, forTab) {
        let child = element;
        while (!child.style.hidden) {
            if (forTab && child.style.skipsTab) return false;
            if (child === runtime.root) return true;
            const parent = child.parent;
            if (parent == null) return false;
            if (!child.kind.isTransparent) {
                const container = child.layoutParent;
                if (container != null && !includes(child, container)) return false;
            }
            child = parent;
        }
        return false;
    }

    static fieldId(e) {
        let x = e;
        while (x != null) {
            if (x.style.id.length !== 0) return x.style.id;
            x = x.parent;
        }
        return null;
    }

    static next(items, focused, forward) {
        if (items.length === 0) return null;
        const index = items.findIndex(x => x === focused);
        if (index < 0) return forward ? items[0] : items[items.length - 1];
        return items[(index + (forward ? 1 : -1) + items.length) % items.length];
    }

    static absoluteFrame(e) {
        let r = e.frame;
        let p = e.layoutParent;
        while (p != null) {
            const x = p;
            r = r.offsetBy(x.frame.minX, x.frame.minY);
            if (x.kind.isScroll) r = r.offsetBy(-x.scrollOffset.x, -x.scrollOffset.y);
            p = x.layoutParent;
        }
        return r.clone();
    }

    static reveal(e, scroll) {
        let parent = e.layoutParent;
        while (parent != null) {
            const ancestor = parent;
            if (ancestor.kind.isScroll) {
                const frame = focusFrame(e);
                const viewport = focusFrame(ancestor);
                if (ancestor.kind === NodeKind.hscroll) {
                    if (frame.minX < viewport.minX) scroll(ancestor, frame.minX - viewport.minX - 8);
                    else if (frame.maxX > viewport.maxX) scroll(ancestor, frame.maxX - viewport.maxX + 8);
                } else {
                    const top = viewport.minY + ancestor.contentInsetTop, bottom = viewport.maxY - ancestor.contentInsetBottom;
                    if (frame.minY < top) scroll(ancestor, frame.minY - top - 8);
                    else if (frame.maxY > bottom) scroll(ancestor, frame.maxY - bottom + 8);
                }
            }
            parent = ancestor.layoutParent;
        }
    }

    static ring(e, runtime) {
        const frame = focusFrame(e);
        let ring = frame.insetBy(-3, -3);
        const radius = smax(4, smin(e.style.cornerRadius + 3, ring.height / 2));
        let visible = LoomLazyAnchor.isAttached(e, runtime);
        if (visible) {
            for (let x = e; x != null; x = x.parent) {
                if (x.style.hidden) { visible = false; break; }
            }
        }
        let current = e.layoutParent;
        while (visible && current != null) {
            const ancestor = current;
            if (ancestor.kind.isScroll) {
                const viewport = focusFrame(ancestor);
                visible = viewport.intersects(frame);
                ring = ring.intersection(viewport.insetBy(-3, -3));
            }
            current = ancestor.layoutParent;
        }
        return visible ? { frame: ring, radius } : null;
    }
}
