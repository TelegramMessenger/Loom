import { PropKey } from './Document.js';

export class LoomAppearanceTracker {
    constructor() {
        this.lists = new Map();
        this.views = new Map();
        this.nodesWithHandlers = new Map();
        this.generation = -1;
        this.alternativeSwitches = -1;
    }

    listHasHandlers(list, nodes) {
        const known = this.nodesWithHandlers.get(list.node);
        if (known !== undefined) return known;
        const visited = new Set();
        const visit = (index) => {
            if (!(index >= 0 && index < nodes.length) || visited.has(index)) return false;
            visited.add(index);
            const node = nodes[index];
            if (node.props.some(p => p.key === PropKey.onAppear || p.key === PropKey.onDisappear)) return true;
            for (const c of node.children) if (visit(c)) return true;
            return false;
        };
        let found = false;
        for (const c of nodes[list.node].children) if (visit(c)) { found = true; break; }
        this.nodesWithHandlers.set(list.node, found);
        return found;
    }

    handlers(element) {
        let found = [];
        if (element.style.onAppear != null || element.style.onDisappear != null) found.push(element);
        for (const child of element.children) {
            if (element.hostsChosenAlternative(child)) found = found.concat(this.handlers(child));
        }
        return found;
    }

    update(runtime, engine) {
        const switches = engine.alternativeSwitchCount;
        if (!(runtime.hierarchyGeneration !== this.generation || switches !== this.alternativeSwitches)) return false;
        this.generation = runtime.hierarchyGeneration;
        this.alternativeSwitches = switches;
        const nodes = runtime.document.nodes;
        const appeared = [];
        let disappeared = [];
        const live = new Set();
        const seen = new Map();
        let position = 0;
        const place = (e) => {
            position += 1;
            return { element: e, position };
        };
        const track = (list) => {
            live.add(list);
            const previous = new Map(this.lists.get(list)?.rows ?? []);
            const current = new Map();
            for (const row of list.children) {
                const key = runtime.rowKey$of(row);
                if (key == null || current.has(key.key)) continue;
                const instance = row;
                const found = this.handlers(row).map(place);
                const keptEntry = previous.get(key.key);
                previous.delete(key.key);
                const kept = keptEntry?.row ?? null;
                current.set(key.key, { key, row: { instance, handlers: found } });
                if (kept !== null && kept.instance !== instance) continue;
                const known = kept?.handlers ?? [];
                for (const view of found) {
                    if (known.some(k => k.element === view.element)) continue;
                    const action = view.element.style.onAppear;
                    if (action != null) appeared.push([view.element, action]);
                }
                for (const view of known) {
                    if (!found.some(f => f.element === view.element)) disappeared.push(view);
                }
            }
            for (const entry of previous.values()) disappeared.push(...entry.row.handlers);
            this.lists.set(list, { list, rows: current });
        };
        const visit = (e) => {
            if (e.isLazy && this.listHasHandlers(e, nodes)) {
                track(e);
                return;
            }
            if (e.style.onAppear != null || e.style.onDisappear != null) {
                seen.set(e, place(e));
                const had = this.views.has(e);
                this.views.delete(e);
                const action = e.style.onAppear;
                if (!had && action != null) appeared.push([e, action]);
            }
            for (const child of e.children) if (e.hostsChosenAlternative(child)) visit(child);
        };
        visit(runtime.root);
        for (const [id, tracked] of [...this.lists]) {
            if (live.has(id)) continue;
            for (const entry of tracked.rows.values()) disappeared.push(...entry.row.handlers);
            this.lists.delete(id);
        }
        disappeared.push(...this.views.values());
        disappeared = disappeared.filter(v => v.element.style.onDisappear != null);
        disappeared.sort((a, b) => a.position - b.position);
        this.views = seen;
        for (const view of disappeared) {
            const action = view.element.style.onDisappear;
            if (action != null) runtime.perform(action, view.element);
        }
        for (const [e, action] of appeared) runtime.perform(action, e);
        return appeared.length !== 0 || disappeared.length !== 0;
    }
}
