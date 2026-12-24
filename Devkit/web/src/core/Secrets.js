import { characterCount } from './swift.js';
import { Value, K } from './Value.js';
import { LoomRecord } from './Record.js';
import { LoomRuntime } from './Runtime.js';
import { characterRangeOf } from './StandardLibrary.js';

const redacted = '<redacted>';

export class LoomRedactor {
    constructor(slots, secrets) {
        this.slots = slots;
        this.secrets = secrets;
    }

    clone() { return new LoomRedactor(new Set(this.slots), this.secrets.slice()); }

    equals(o) {
        if (!(o instanceof LoomRedactor) || o.slots.size !== this.slots.size || o.secrets.length !== this.secrets.length) return false;
        for (const s of this.slots) if (!o.slots.has(s)) return false;
        return this.secrets.every((s, i) => s === o.secrets[i]);
    }

    get isEmpty() { return this.slots.size === 0 && this.secrets.length === 0; }

    slot(name, value) {
        if (!this.slots.has(name)) return this.value(value);
        if (value.k === K.string && value.v.length === 0) return value;
        return value.k === K.null ? value : Value.string(redacted);
    }

    text(s) {
        if (s.length === 0 || this.secrets.length === 0) return s;
        for (const secret of this.secrets) {
            if (s === secret || (characterCount(secret) >= 3 && characterRangeOf(s, secret) !== null)) return redacted;
        }
        return s;
    }

    value(v) {
        if (this.secrets.length === 0) return v;
        switch (v.k) {
            case K.string: return Value.string(this.text(v.v));
            case K.list: return Value.list(v.v.map(x => this.value(x)));
            case K.record: {
                const d = new Map();
                for (const [k, x] of v.v.dictionary) d.set(k, this.value(x));
                return Value.record(new LoomRecord(d));
            }
            case K.spans: return this.text(v.v.string) === v.v.string ? v : Value.string(redacted);
            default: return v;
        }
    }
}

export function install() {
    LoomRuntime.redacted = redacted;
    Object.defineProperties(LoomRuntime.prototype, {
        secretSlots: {
            configurable: true,
            get() {
                const out = new Set(this.document.secretSlots);
                const state = this.document.state;
                const visit = e => {
                    const b = e.storedStyle.binding;
                    if (e.storedStyle.secure && b != null && b >= 0 && b < state.length) out.add(b);
                    for (const c of e.children) visit(c);
                };
                if (this.root) visit(this.root);
                return out;
            },
        },
        secretSlotNames: {
            configurable: true,
            get() {
                const out = new Set();
                for (const slot of this.secretSlots) out.add(this.document.state[slot].name);
                return out;
            },
        },
    });
    LoomRuntime.prototype.redactor = function () {
        const names = new Set();
        const secrets = [];
        for (const slot of this.secretSlots) {
            const name = this.document.state[slot].name;
            names.add(name);
            const value = this.value(name);
            if (value != null && value.k === K.string && value.v.length !== 0) secrets.push(value.v);
        }
        return new LoomRedactor(names, secrets);
    };
}
