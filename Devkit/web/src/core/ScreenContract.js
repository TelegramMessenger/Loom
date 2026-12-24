import { K } from './Value.js';
import { PropKey } from './Document.js';
import { compareStrings, eq } from './swift.js';

const KIND_NAMES = {
    [K.null]: 'any', [K.bool]: 'bool', [K.int]: 'number', [K.double]: 'number',
    [K.string]: 'string', [K.list]: 'list', [K.record]: 'record', [K.spans]: 'spans',
};

function decodeError(key, what) { return new Error(`LoomScreenContract: ${key} is not ${what}`); }
function isObject(x) { return x !== null && typeof x === 'object' && !Array.isArray(x); }
function decodeInt(x, key) { if (typeof x !== 'number' || !Number.isSafeInteger(x)) throw decodeError(key, 'an Int'); return x; }
function decodeString(x, key) { if (typeof x !== 'string') throw decodeError(key, 'a String'); return x; }
function decodeArray(x, key, element) { if (!Array.isArray(x)) throw decodeError(key, 'an array'); return x.map(e => element(e, key)); }
function decodeMap(x, key, element) {
    if (!isObject(x)) throw decodeError(key, 'a dictionary');
    const m = new Map();
    for (const [k, v] of Object.entries(x)) m.set(k, element(v, key));
    return m;
}
function required(json, key) {
    if (!isObject(json) || !(key in json) || json[key] === null) throw new Error(`LoomScreenContract: missing ${key}`);
    return json[key];
}

export class LoomScreenContract {
    constructor(document) {
        this.version = 1;
        this.states = new Map();
        this.handlers = new Map();
        this.events = new Map();
        this.ids = [];
        if (document === undefined) return;
        this.version = document.meta.get('contractVersion')?.asInt ?? 1;
        const states = new Map();
        for (const slot of document.state) states.set(slot.name, KIND_NAMES[slot.initial.k]);
        this.states = states;
        const handlers = new Map();
        for (const h of document.handlers) if (!handlers.has(h.name)) handlers.set(h.name, h.parameters);
        this.handlers = handlers;
        const signals = new Map();
        const visit = ops => {
            for (const op of ops) {
                switch (op.$) {
                    case 'emit': {
                        let set = signals.get(op.name);
                        if (set === undefined) signals.set(op.name, set = new Set());
                        set.add(op.args.length);
                        break;
                    }
                    case 'ifElse': visit(op.then); visit(op.otherwise); break;
                    case 'animate': case 'timer': visit(op.ops); break;
                    default: break;
                }
            }
        };
        for (const action of document.actions) visit(action.ops);
        const events = new Map();
        for (const [name, set] of signals) events.set(name, [...set].sort((a, b) => a - b));
        this.events = events;
        const ids = new Set();
        for (const node of document.nodes) {
            const p = node.prop(PropKey.id);
            if (p == null || p.$ !== 'constant') continue;
            const id = p._0.asString;
            if (id === null || id.length === 0) continue;
            ids.add(id);
        }
        this.ids = [...ids].sort(compareStrings);
    }

    static init$_(document) { return new LoomScreenContract(document); }

    static init$from(json) {
        const c = new LoomScreenContract();
        c.version = decodeInt(required(json, 'version'), 'version');
        c.states = decodeMap(required(json, 'states'), 'states', decodeString);
        c.handlers = decodeMap(required(json, 'handlers'), 'handlers', decodeInt);
        c.events = decodeMap(required(json, 'events'), 'events', (v, k) => decodeArray(v, k, decodeInt));
        c.ids = decodeArray(required(json, 'ids'), 'ids', decodeString);
        return c;
    }

    toJSON() {
        return {
            version: this.version,
            states: Object.fromEntries(this.states),
            handlers: Object.fromEntries(this.handlers),
            events: Object.fromEntries(this.events),
            ids: this.ids,
        };
    }

    clone() { return this; }

    equals(o) {
        return o instanceof LoomScreenContract && this.version === o.version && eq(this.states, o.states) && eq(this.handlers, o.handlers) &&
            eq(this.events, o.events) && eq(this.ids, o.ids);
    }

    get hostEvents() {
        const out = new Map();
        for (const [key, value] of this.events) if (!this.handlers.has(key)) out.set(key, value);
        return out;
    }

    accepts(candidate) {
        if (!(this.version === candidate.version && eq(this.hostEvents, candidate.hostEvents))) return false;
        for (const [key, kind] of this.states) {
            const actual = candidate.states.get(key);
            if (actual === undefined) return false;
            if (!(kind === 'any' || kind === actual)) return false;
        }
        for (const [key, value] of this.handlers) {
            if (candidate.handlers.get(key) !== value) return false;
        }
        const theirs = new Set(candidate.ids);
        for (const id of this.ids) if (!theirs.has(id)) return false;
        return true;
    }
}
