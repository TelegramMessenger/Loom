import { K, Value } from './Value.js';
import { eq } from './swift.js';
import { NodeKind } from './Document.js';
import { Element } from './Runtime.js';

const DEFAULT_THRESHOLD = 1500;

export class LoomLoadMore {
    static get defaultThreshold() { return DEFAULT_THRESHOLD; }

    constructor(id, threshold = DEFAULT_THRESHOLD, hasMore = true, loading = false, token = Value.null) {
        this.id = id;
        this.threshold = threshold;
        this.hasMore = hasMore;
        this.loading = loading;
        this.token = token;
    }

    static init$id$threshold$hasMore$loading$token(id, threshold = DEFAULT_THRESHOLD, hasMore = true, loading = false, token = Value.null) {
        return new LoomLoadMore(id, threshold, hasMore, loading, token);
    }

    static init$_$fallbackId(value, fallbackId) {
        if (value.k !== K.record) return null;
        const r = value.v;
        const enabled = r.get('enabled');
        if (enabled !== null && !enabled.isTruthy) return null;
        return new LoomLoadMore(
            r.get('id')?.asString ?? fallbackId,
            r.get('threshold')?.asDouble ?? DEFAULT_THRESHOLD,
            r.get('hasMore')?.isTruthy ?? true,
            r.get('loading')?.isTruthy ?? false,
            r.get('token') ?? Value.null,
        );
    }

    clone() { return new LoomLoadMore(this.id, this.threshold, this.hasMore, this.loading, this.token); }

    equals(o) {
        return o instanceof LoomLoadMore && this.id === o.id && this.threshold === o.threshold && this.hasMore === o.hasMore &&
            this.loading === o.loading && this.token.equals(o.token);
    }
}

export class LoomLoadMoreGate {
    constructor() {
        this.inFlight = null;
        this.sawLoading = false;
    }

    clone() { const g = new LoomLoadMoreGate(); g.inFlight = this.inFlight; g.sawLoading = this.sawLoading; return g; }

    get isInFlight() { return this.inFlight !== null; }

    fire(pager, remaining) {
        if (pager.loading) {
            this.sawLoading = true;
            return false;
        }
        if (this.sawLoading) {
            this.sawLoading = false;
            this.inFlight = null;
        }
        if (this.inFlight !== null) {
            if (this.inFlight.equals(pager.token)) return false;
            this.inFlight = null;
        }
        if (!(pager.hasMore && remaining <= pager.threshold)) return false;
        this.inFlight = pager.token;
        return true;
    }
}

function fireShared(gate, pager, remaining, sectionTokenChanged) {
    if (sectionTokenChanged) {
        gate.inFlight = null;
    } else if (!pager.loading && !gate.sawLoading && gate.inFlight !== null && gate.inFlight.k === K.list && pager.token.k === K.list) {
        const before = gate.inFlight.v, after = pager.token.v;
        if (eq(before, after)) return false;
        if (eq(distinct(before), distinct(after))) {
            gate.inFlight = pager.token;
            return false;
        }
    }
    return gate.fire(pager, remaining);
}

function distinct(tokens) {
    const seen = new Set();
    return tokens.filter(t => {
        const key = t.key;
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
    });
}

class Scroll {
    constructor(element, gate) {
        this.element = element;
        this.gate = gate;
    }
}

class Target {
    constructor(element, scroll) {
        this.element = element;
        this.scroll = scroll;
        this.token = null;
    }
}

export class LoomLoadMoreTracker {
    constructor() {
        this.gates = new Map();
        this.scrolls = [];
        this.targets = [];
        this.generation = -1;
    }

    check(runtime, scrolled = null, request) {
        if (!runtime.hasLoadMore) return;
        if (this.generation !== runtime.scrollTargetGeneration) {
            this.find(runtime.root);
            this.generation = runtime.scrollTargetGeneration;
        }
        for (const scroll of this.scrolls) {
            const element = scroll.element;
            if (element == null) continue;
            if (scrolled != null && element !== scrolled) continue;
            const remaining = element.kind === NodeKind.hscroll
                ? element.contentSize.width - element.leadingScrollOffset(element.scrollOffset.x) - element.frame.width
                : element.contentSize.height - element.contentInsetBottom - element.scrollOffset.y - element.frame.height;
            const groups = [];
            for (const target of this.targets) {
                if (target.scroll !== scroll) continue;
                const e = target.element;
                if (e == null) continue;
                const pager = LoomLoadMore.init$_$fallbackId(e.style.loadMore, 'list');
                if (pager === null) {
                    target.token = null;
                    continue;
                }
                let id = null;
                if (e.style.loadMore.k === K.record) id = e.style.loadMore.v.get('id')?.asString ?? null;
                let tokenChanged = false;
                const isHidden = this.hidden(e);
                if (isHidden) pager.hasMore = false;
                let token;
                if (isHidden && target.token !== null) {
                    token = target.token;
                } else {
                    token = pager.token;
                    if (target.token === null || !target.token.equals(token)) {
                        tokenChanged = target.token !== null;
                        target.token = token;
                    }
                }
                const index = groups.findIndex(g => g.id === id);
                if (index >= 0) {
                    const first = groups[index].pager;
                    pager.threshold = Math.max(first.hasMore ? first.threshold : 0, pager.hasMore ? pager.threshold : 0);
                    pager.hasMore = pager.hasMore || first.hasMore;
                    pager.loading = pager.loading || first.loading;
                    groups[index].pager = pager;
                    groups[index].tokens.push(token);
                    groups[index].tokenChanged = groups[index].tokenChanged || tokenChanged;
                } else {
                    groups.push({ id, pager, tokens: [token], tokenChanged });
                }
            }
            for (const group of groups) {
                const pager = group.pager.clone();
                pager.token = Value.list(group.tokens.length === 1 ? [pager.token] : group.tokens);
                const gate = group.id !== null ? (this.gates.get(group.id)?.clone() ?? new LoomLoadMoreGate()) : scroll.gate.clone();
                const fire = fireShared(gate, pager, remaining, group.tokenChanged);
                if (group.id !== null) this.gates.set(group.id, gate); else scroll.gate = gate;
                if (fire) request(pager.id);
            }
        }
    }

    find(root) {
        const previous = this.scrolls;
        const previousTargets = new Map();
        for (const target of this.targets) {
            if (target.element != null) previousTargets.set(target.element, target);
        }
        const found = [];
        const used = [];
        const visit = (e, vertical, nearest) => {
            vertical = e.kind === NodeKind.scroll ? e : vertical;
            nearest = e.kind.isScroll && !e.isPager ? e : nearest;
            const runsAlongX = e.kind === NodeKind.hscroll || e.kind === NodeKind.hlist || e.kind === NodeKind.hstack;
            const scroll = runsAlongX ? nearest : (vertical ?? nearest);
            if (scroll != null && !e.style.loadMore.isNull) {
                found.push({ element: e, scroll });
                if (!used.some(u => u === scroll)) used.push(scroll);
            }
            for (const child of e.children) visit(child, vertical, nearest);
        };
        visit(root, null, null);
        this.scrolls = used.map((scroll, index) => {
            const kept = previous.find(p => p.element === scroll);
            if (kept !== undefined) return kept;
            if (!(index < previous.length)) return new Scroll(scroll, new LoomLoadMoreGate());
            const replaced = previous[index];
            const old = replaced.element;
            const isGone = old != null ? !used.some(u => u === old) : true;
            return new Scroll(scroll, isGone ? replaced.gate : new LoomLoadMoreGate());
        });
        const targets = [];
        for (const target of found) {
            const scroll = this.scrolls.find(s => s.element === target.scroll);
            if (scroll === undefined) continue;
            const kept = previousTargets.get(target.element);
            if (kept !== undefined && kept.element === target.element && kept.scroll === scroll) {
                targets.push(kept);
                continue;
            }
            targets.push(new Target(target.element, scroll));
        }
        this.targets = targets;
    }

    hidden(e) {
        let current = e;
        while (current != null) {
            if (current.style.hidden) return true;
            current = current.parent ?? null;
        }
        return e.isInactiveAlternative || e.hiddenPage != null;
    }
}

const elementExtension = {
    leadingScrollOffset(x) {
        if (!(this.kind === NodeKind.hscroll && this.rightToLeft && !this.isPager)) return x;
        return Math.max(0, this.contentSize.width - this.frame.width) - x;
    },
};

export function install() {
    Object.assign(Element.prototype, elementExtension);
}
