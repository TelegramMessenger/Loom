import { PropKey } from './Document.js';
import { LoomScreenContract } from './ScreenContract.js';
import { compareStrings, eq } from './swift.js';

function isObject(x) { return x !== null && typeof x === 'object' && !Array.isArray(x); }
function fail(key, what) { return new Error(`LoomComponentContract: ${key} is not ${what}`); }
function decodeInt(x, key) { if (typeof x !== 'number' || !Number.isSafeInteger(x)) throw fail(key, 'an Int'); return x; }
function decodeString(x, key) { if (typeof x !== 'string') throw fail(key, 'a String'); return x; }
function decodeBool(x, key) { if (typeof x !== 'boolean') throw fail(key, 'a Bool'); return x; }
function decodeArray(element) { return (x, key) => { if (!Array.isArray(x)) throw fail(key, 'an array'); return x.map(e => element(e, key)); }; }
function decodeMap(element) {
    return (x, key) => {
        if (!isObject(x)) throw fail(key, 'a dictionary');
        const m = new Map();
        for (const [k, v] of Object.entries(x)) m.set(k, element(v, key));
        return m;
    };
}
function decode(json, key, decoder) {
    if (!isObject(json) || !(key in json) || json[key] === null) throw new Error(`LoomComponentContract: missing ${key}`);
    return decoder(json[key], key);
}
function decodeIfPresent(json, key, decoder) {
    if (!isObject(json)) throw new Error('LoomComponentContract: not a keyed container');
    if (!(key in json) || json[key] === null) return null;
    return decoder(json[key], key);
}

function intsText(a) { return '[' + a.join(', ') + ']'; }

export class LoomComponentContract {
    constructor(name, family, version, summary, parameters, events, ids, roles, sizes = new Map(), isProtected = false, sample) {
        this.name = name;
        this.family = family;
        this.version = version;
        this.summary = summary;
        this.parameters = parameters;
        this.events = events;
        this.ids = ids;
        this.roles = roles;
        this.sizes = sizes;
        this.protected = isProtected;
        this.variants = [];
        this.sample = sample;
    }

    static init$name$family$version$summary$parameters$events$ids$roles$sizes$protected$sample(name, family, version, summary, parameters, events, ids, roles, sizes = new Map(), isProtected = false, sample) {
        return new LoomComponentContract(name, family, version, summary, parameters, events, ids, roles, sizes, isProtected, sample);
    }

    static init$from(json) {
        const name = decodeIfPresent(json, 'name', decodeString) ?? '';
        const family = decode(json, 'family', decodeString);
        const version = decode(json, 'version', decodeInt);
        const summary = decode(json, 'summary', decodeString);
        const parameters = decode(json, 'parameters', decodeArray(decodeString));
        const events = decodeIfPresent(json, 'events', decodeMap(decodeArray(decodeInt))) ?? new Map();
        const ids = decodeIfPresent(json, 'ids', decodeArray(decodeString)) ?? [];
        const roles = decodeIfPresent(json, 'roles', decodeArray(decodeString)) ?? [];
        const sizes = decodeIfPresent(json, 'sizes', decodeMap(decodeMap(decodeString))) ?? new Map();
        const isProtected = decodeIfPresent(json, 'protected', decodeBool) ?? false;
        const sample = decode(json, 'sample', decodeString);
        const c = new LoomComponentContract(name, family, version, summary, parameters, events, ids, roles, sizes, isProtected, sample);
        c.variants = decodeIfPresent(json, 'variants', decodeArray(decodeString)) ?? [];
        return c;
    }

    toJSON() {
        return {
            name: this.name,
            family: this.family,
            version: this.version,
            summary: this.summary,
            parameters: this.parameters,
            events: Object.fromEntries(this.events),
            ids: this.ids,
            roles: this.roles,
            sizes: Object.fromEntries([...this.sizes].map(([k, v]) => [k, Object.fromEntries(v)])),
            protected: this.protected,
            variants: this.variants,
            sample: this.sample,
        };
    }

    clone() {
        const c = new LoomComponentContract(this.name, this.family, this.version, this.summary, this.parameters.slice(),
            new Map([...this.events].map(([k, v]) => [k, v.slice()])), this.ids.slice(), this.roles.slice(),
            new Map([...this.sizes].map(([k, v]) => [k, new Map(v)])), this.protected, this.sample);
        c.variants = this.variants.slice();
        return c;
    }

    equals(o) {
        return o instanceof LoomComponentContract && this.name === o.name && this.family === o.family && this.version === o.version &&
            this.summary === o.summary && eq(this.parameters, o.parameters) && eq(this.events, o.events) && eq(this.ids, o.ids) &&
            eq(this.roles, o.roles) && eq(this.sizes, o.sizes) && this.protected === o.protected && eq(this.variants, o.variants) &&
            this.sample === o.sample;
    }

    violation$in(document) {
        return this.violation$in$sampleState(document, []);
    }

    violation$in$sampleState(document, sampleState) {
        const name = this.name;
        if (!(eq(document.state, sampleState) && document.sources.length === 0 && document.functions.length === 0 && document.handlers.length === 0)) {
            return `${name} must be presentation only: no state, sources, handlers or library calls`;
        }
        const screen = new LoomScreenContract(document);
        const entries = [...screen.events].sort((a, b) => compareStrings(a[0], b[0]));
        for (const [event, arities] of entries) {
            const allowed = this.events.get(event);
            if (allowed === undefined) return `${name} emits ${event}, which its contract doesn't list`;
            const allowedSet = new Set(allowed);
            if (!arities.every(a => allowedSet.has(a))) return `${name} emits ${event} with ${intsText(arities)} arguments, the contract allows ${intsText(allowed)}`;
        }
        const screenIds = new Set(screen.ids);
        const missingId = this.ids.find(id => !screenIds.has(id));
        if (missingId !== undefined) {
            return `${name} lost the element id ${missingId}`;
        }
        const found = new Set();
        for (const node of document.nodes) {
            const p = node.prop(PropKey.accessibilityRole);
            if (p == null || p.$ !== 'constant') continue;
            const role = p._0.asString;
            if (role !== null) found.add(role);
        }
        const missingRole = this.roles.find(role => !found.has(role));
        if (missingRole !== undefined) {
            return `${name} lost the accessibility role ${missingRole}`;
        }
        return null;
    }
}
