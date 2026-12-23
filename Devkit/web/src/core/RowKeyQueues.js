import { K } from './Value.js';

function canonicalKey(v) {
    switch (v.k) {
        case K.double:
            if (Number.isNaN(v.v)) return null;
            return v.v === 0 ? 'd0' : 'd' + String(v.v);
        case K.list: {
            let out = 'l[';
            const items = v.v;
            for (let i = 0; i < items.length; i++) {
                const k = canonicalKey(items[i]);
                if (k === null) return null;
                out += (i > 0 ? ',' : '') + k;
            }
            return out + ']';
        }
        case K.record: {
            const r = v.v;
            let out = 'r{';
            for (let i = 0; i < r.values.length; i++) {
                const k = canonicalKey(r.values[i]);
                if (k === null) return null;
                out += (i > 0 ? ',' : '') + JSON.stringify(r.shape.keys[i]) + ':' + k;
            }
            return out + '}';
        }
        default:
            return v.key;
    }
}

export class RowKeyQueues {
    constructor(capacity = 0) {
        this.queues = new Map();
        this.keys = [];
        this.payloads = [];
        this.next = [];
        this.taken = [];
    }

    get isEmpty() { return this.keys.length === 0; }

    append(key, payload) {
        const e = this.keys.length;
        this.keys.push(key);
        this.payloads.push(payload);
        this.next.push(-1);
        this.taken.push(false);
        const k = canonicalKey(key);
        if (k === null) return;
        const bucket = this.queues.get(k);
        if (bucket === undefined) {
            this.queues.set(k, { head: e, tail: e });
            return;
        }
        if (bucket.head < 0) bucket.head = e; else this.next[bucket.tail] = e;
        bucket.tail = e;
    }

    popFirst(key) {
        const k = canonicalKey(key);
        if (k === null) return null;
        const bucket = this.queues.get(k);
        if (bucket === undefined) return null;
        const e = bucket.head;
        if (!(e >= 0)) return null;
        bucket.head = this.next[e];
        this.taken[e] = true;
        return e;
    }

    forEachRemaining(visit) {
        for (let e = 0; e < this.taken.length; e++) {
            if (!this.taken[e]) visit(this.payloads[e]);
        }
    }
}

export const RowKeySeed = {
    value: Math.floor(Math.random() * 2 ** 53),
};
