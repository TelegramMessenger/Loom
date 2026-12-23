import { K } from './Value.js';
import { LazyEdit } from './LazyEdit.js';

function kIdentical(a, b) {
    if (a.k === K.list && b.k === K.list) {
        const x = a.v, y = b.v;
        return x.length === y.length && x.every((v, i) => kIdentical(v, y[i]));
    }
    if (a.k === K.record && b.k === K.record) {
        const x = a.v, y = b.v;
        const xk = x.shape.keys, yk = y.shape.keys;
        const sameKeys = x.shape === y.shape || (x.count === y.count && xk.every((k, i) => k === yk[i]));
        return sameKeys && x.values.every((v, i) => i >= y.values.length || kIdentical(v, y.values[i]));
    }
    return LazyEdit.identical(a, b);
}

export class LoomChildDocumentPolicy {
    static writeChanges(previous, next, set) {
        if (next.k !== K.record) return false;
        const old = previous.k === K.record ? previous.v : null;
        let changed = false;
        for (const [name, value] of next.v) {
            if (LoomChildDocumentPolicy.isSame(old === null ? null : (old.get(name) ?? null), value)) continue;
            set(name, value);
            changed = true;
        }
        return changed;
    }

    static isSame(previous, next) {
        if (previous === null) return false;
        return previous.equals(next) || kIdentical(previous, next);
    }

    static shouldApplyTheme(previous, next) {
        return previous != null && previous !== next;
    }

    static measurementWidth(maxWidth) {
        return Number.isFinite(maxWidth) ? maxWidth : 10_000;
    }
}
