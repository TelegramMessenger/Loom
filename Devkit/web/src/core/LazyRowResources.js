let nextLifetimeHash = 1;

export class LoomLazyRowLifetime {
    #hash;

    constructor(key) {
        this.key = key;
        this.#hash = nextLifetimeHash++;
    }

    equals(o) { return this === o; }
    hash() { return this.#hash; }
}

class Binding {
    constructor(prepare, retire) {
        this.prepare = prepare;
        this.retire = retire;
    }
    clone() { return new Binding(this.prepare, this.retire); }
}

class Lease {
    constructor(lifetime, retire) {
        this.lifetime = lifetime;
        this.retire = retire;
    }
    clone() { return new Lease(this.lifetime, this.retire); }
    end() { this.retire(this.lifetime); }
}

class Removal {
    constructor(root, leases) {
        this.root = root;
        this.leases = leases;
    }
    clone() { return new Removal(this.root, this.leases.slice()); }
}

export class LazyRowResources {
    static Binding = Binding;
    static Lease = Lease;
    static Removal = Removal;

    constructor() {
        this.bindings = new Map();
        this.live = new Map();
        this.removals = new Map();
        this.ending = [];
        this.recycled = [];
        this.preparing = false;
        this.retiringBatches = 0;
    }

    get awaitsRetirement() { return this.removals.size > 0 || this.recycled.length > 0; }

    get isActive() {
        return this.bindings.size > 0 || this.live.size > 0 || this.awaitsRetirement || this.retiringBatches > 0;
    }

    recycle(row) {
        const removal = this.removals.get(row);
        if (removal === undefined) return;
        this.removals.delete(row);
        this.recycled.push(...removal.leases);
    }

    takeRetiring(removed) {
        let leases = this.recycled;
        this.recycled = [];
        for (const root of removed) {
            const removal = this.removals.get(root);
            if (removal === undefined) continue;
            this.removals.delete(root);
            leases = leases.concat(removal.leases);
        }
        return leases;
    }

    unregister(element) {
        const lease = this.live.get(element);
        if (lease !== undefined) {
            this.live.delete(element);
            this.ending.push(lease);
        }
        if (element.isLazy) this.bindings.delete(element);
    }

    removed(root) {
        if (this.ending.length === 0) {
            if (this.live.size === 0) return;
            let ancestor = root.parent ?? null;
            while (ancestor !== null && !this.live.has(ancestor)) {
                ancestor = ancestor.parent ?? null;
            }
            if (ancestor === null) return;
        }
        this.removals.set(root, new Removal(root, this.ending));
        this.ending = [];
    }
}
