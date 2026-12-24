import { compareStrings, eq, utf8, fromUTF8 } from './swift.js';
import { Document } from './Document.js';
import { VM } from './Expr.js';

export class LoomScreenHeader {
    constructor(id, requires = [], libraries = []) {
        this.id = id;
        this.requires = requires;
        this.libraries = libraries;
    }

    static init$id$meta(id, meta) {
        const names = key => {
            const list = meta.get(key)?.asList ?? null;
            if (list === null) return [];
            const out = [];
            for (const v of list) {
                const s = v.asString;
                if (s !== null) out.push(s);
            }
            return out;
        };
        return new LoomScreenHeader(id, names('requires'), names('libraries'));
    }

    static init$from(json) {
        if (json === null || typeof json !== 'object' || Array.isArray(json)) throw new TypeError('LoomScreenHeader: expected an object');
        if (typeof json.id !== 'string') throw new TypeError('LoomScreenHeader: id is not a string');
        const strings = key => {
            const v = json[key];
            if (v === undefined || v === null) return [];
            if (!Array.isArray(v) || !v.every(x => typeof x === 'string')) throw new TypeError(`LoomScreenHeader: ${key} is not an array of strings`);
            return v.slice();
        };
        return new LoomScreenHeader(json.id, strings('requires'), strings('libraries'));
    }

    toJSON() {
        const out = { id: this.id };
        if (this.libraries.length !== 0) out.libraries = this.libraries.slice();
        if (this.requires.length !== 0) out.requires = this.requires.slice();
        return out;
    }

    clone() { return new LoomScreenHeader(this.id, this.requires.slice(), this.libraries.slice()); }

    equals(o) { return o instanceof LoomScreenHeader && o.id === this.id && eq(this.requires, o.requires) && eq(this.libraries, o.libraries); }

    get requiresAccount() { return this.requires.includes('account'); }

    isSatisfied(hasAccount, state) {
        return this.requires.every(name => {
            if (name === 'account') return hasAccount;
            const v = state.get(name);
            return v !== undefined && v !== null ? !v.isNull : false;
        });
    }

    static manifest(headers) {
        const sorted = headers.slice().sort((a, b) => compareStrings(a.id, b.id));
        return utf8(JSON.stringify(sorted).replace(/\//g, '\\/'));
    }

    static headers(manifest) {
        const parsed = JSON.parse(typeof manifest === 'string' ? manifest : fromUTF8(manifest));
        if (!Array.isArray(parsed)) throw new TypeError('LoomScreenHeader: manifest is not an array');
        return parsed.map(h => LoomScreenHeader.init$from(h));
    }
}
LoomScreenHeader.manifestName = 'screens.json';

function openingMeta(state, environment = null) {
    const handler = this.handlers.find(h => h.name === Document.openingMetaHandler);
    if (handler === undefined || !(handler.action >= 0 && handler.action < this.actions.length)) return new Map();
    const slots = this.state.map(s => state.get(s.name) ?? s.initial);
    const env = typeof environment === 'function' ? environment() : environment;
    const meta = new Map();
    for (const op of this.actions[handler.action].ops) {
        if (op.$ !== 'emit') continue;
        const index = op.args.length > 0 ? op.args[0] : null;
        if (index === null || !(index >= 0 && index < this.exprs.length)) continue;
        meta.set(op.name, VM.eval$_$slots$locals$env$program(this.exprs[index], slots, [], env, this.exprs));
    }
    return meta;
}

export function install() {
    Object.defineProperty(Document, 'openingMetaHandler', { get: () => 'openingMeta', configurable: true });
    Object.assign(Document.prototype, { openingMeta });
}
