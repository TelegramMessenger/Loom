export class LoomLazyAnchor {
    constructor(list, key, path, origin) {
        this.list = list;
        this.key = key;
        this.path = path;
        this.origin = origin;
    }

    clone() { return new LoomLazyAnchor(this.list, this.key, this.path.slice(), this.origin); }

    static capture(element, runtime) {
        const path = [];
        let current = element;
        for (let parent = current.parent; parent != null; parent = current.parent) {
            if (parent.isLazy) {
                const key = runtime.rowKey$of(current);
                if (key == null || key.isNull) return null;
                return new LoomLazyAnchor(parent, key, path.slice().reverse(), element);
            }
            const index = parent.children.findIndex(c => c === current);
            if (index < 0) return null;
            path.push(index);
            current = parent;
        }
        return null;
    }

    static isAttached(element, runtime) {
        let current = element;
        while (current.parent != null) current = current.parent;
        return current === runtime.root;
    }

    static rowKey(element, runtime) {
        let current = element;
        for (let parent = current.parent; parent != null; parent = current.parent) {
            if (parent.isLazy) return runtime.rowKey$of(current);
            current = parent;
        }
        return null;
    }

    resolve(current, runtime) {
        if (current != null && LoomLazyAnchor.isAttached(current, runtime)) {
            const above = LoomLazyAnchor.rowKey(current, runtime);
            if (above != null && above.equals(this.key)) return current;
        }
        const list = this.list;
        if (list != null && LoomLazyAnchor.isAttached(list, runtime)) {
            const row = list.children.find(c => {
                const k = runtime.rowKey$of(c);
                return k != null && k.equals(this.key);
            });
            if (row !== undefined) {
                let candidate = row;
                for (const index of this.path) {
                    const parent = candidate;
                    if (parent == null || !(index >= 0 && index < parent.children.length)) {
                        candidate = null;
                        break;
                    }
                    candidate = parent.children[index];
                }
                if (candidate != null && candidate.node === this.origin.node) return candidate;
            }
        }
        return this.origin;
    }
}
