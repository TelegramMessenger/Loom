import { Element } from './Runtime.js';
import { NodeKind } from './Document.js';

export class LoomTabGroupElements {
    constructor(group, container, items) {
        this.group = group;
        this.container = container;
        this.items = items;
    }

    static init$_$in(id, root) {
        const group = LoomTabGroupElements.element(id, root);
        if (group === null || group.style.hidden) return null;
        const container = LoomTabGroupElements.element(id + '.items', group) ?? group;
        const items = [];
        LoomTabGroupElements.collect(id + '.item.', container, items);
        return new LoomTabGroupElements(group, container, items);
    }

    static exposed(group, hasPagers, exposes) {
        const found = [];
        const visit = e => {
            if (e.style.hidden || e.style.accessibilityRole === 'none') return;
            if (exposes(e)) {
                found.push(e);
            } else if (hasPagers && e.isPager) {
                for (const page of e.layoutChildren) if (page.rendered) visit(page);
            } else {
                visitChildren(e);
            }
        };
        const visitChildren = e => {
            for (const c of e.children) if (e.hostsChosenAlternative(c)) visit(c);
        };
        visitChildren(group);
        return found;
    }

    static element(id, root) {
        for (const c of root.children) {
            const found = c.style.id === id ? c : LoomTabGroupElements.element(id, c);
            if (found !== null) return found;
        }
        return null;
    }

    static collect(prefix, root, items) {
        for (const c of root.children) {
            if (c.style.id.startsWith(prefix)) items.push(c); else LoomTabGroupElements.collect(prefix, c, items);
        }
    }
}

export function install() {
    Object.defineProperty(Element.prototype, 'hasSegmentsDescendant', {
        configurable: true,
        get() { return this.children.some(c => c.kind === NodeKind.segments || c.hasSegmentsDescendant); },
    });
}
