import { ClosedRange, compareStrings, fatal, eq } from './swift.js';
import { Value } from './Value.js';
import { LoomStandardLibrary } from './LoomStandardLibrary.js';
import { LoomDocumentScope } from './DocumentScope.js';

export class LoomAccess {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomAccess.allCases[n] ?? null; }
    static less(a, b) { return a.rawValue < b.rawValue; }
    toString() { return this.name; }
}
LoomAccess.public = new LoomAccess('public', 0);
LoomAccess.user = new LoomAccess('user', 1);
LoomAccess.app = new LoomAccess('app', 2);
LoomAccess.allCases = Object.freeze([LoomAccess.public, LoomAccess.user, LoomAccess.app]);

export class LoomTrust {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomTrust.allCases[n] ?? null; }
    static less(a, b) { return a.rawValue < b.rawValue; }
    allows(access) { return access.rawValue <= this.rawValue; }
    toString() { return this.name; }
}
LoomTrust.untrusted = new LoomTrust('untrusted', 0);
LoomTrust.user = new LoomTrust('user', 1);
LoomTrust.app = new LoomTrust('app', 2);
LoomTrust.allCases = Object.freeze([LoomTrust.untrusted, LoomTrust.user, LoomTrust.app]);

export class LoomSensitivity {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomSensitivity.allCases[n] ?? null; }

    get reason() {
        switch (this) {
            case LoomSensitivity.signIn: return 'signs in or out';
            case LoomSensitivity.security: return 'changes the passcode, two-step verification or other sign-in protection';
            case LoomSensitivity.sessions: return 'ends sessions or signs other devices out';
            case LoomSensitivity.account: return 'deletes or resets the account';
            case LoomSensitivity.secrets: return 'reveals secret keys or sign-in data';
            case LoomSensitivity.money: return 'moves money (payments, Stars, TON or gifts)';
            case LoomSensitivity.developer: return 'changes developer settings, opens developer tools, crashes the app or resets its data';
            case LoomSensitivity.connection: return 'changes how the app connects (proxy servers)';
        }
        return '';
    }

    refusal(name) { return `${name} ${this.reason}, so a screen change can't use it`; }
    toString() { return this.name; }
}
LoomSensitivity.allCases = Object.freeze(['signIn', 'security', 'sessions', 'account', 'secrets', 'money', 'developer', 'connection']
    .map((name, i) => (LoomSensitivity[name] = new LoomSensitivity(name, i))));

class LoomFunctionKind {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomFunctionKind.allCases[n] ?? null; }
    hash() { return this.rawValue; }
    toString() { return this.name; }
}
LoomFunctionKind.allCases = Object.freeze(['pure', 'action', 'source', 'async'].map((name, i) => (LoomFunctionKind[name] = new LoomFunctionKind(name, i))));

export class LoomFunction {
    constructor(name, parameters = [], parameterTypes = [], optional = 0, kind = LoomFunctionKind.pure, access = LoomAccess.public, returnType = null, permission = null, example = null, sensitive = null, summary) {
        this.name = name;
        this.parameters = parameters;
        this.parameterTypes = parameterTypes;
        this.optional = Math.min(optional, parameters.length);
        this.kind = kind;
        this.access = access;
        this.returnType = returnType;
        this.permission = permission;
        this.example = example;
        this.sensitive = sensitive;
        this.summary = summary;
    }

    equals(b) {
        const a = this;
        return a === b || (b instanceof LoomFunction && a.name === b.name && eq(a.parameters, b.parameters) && eq(a.parameterTypes, b.parameterTypes) && a.optional === b.optional && a.kind === b.kind && a.access === b.access && a.returnType === b.returnType && a.permission === b.permission && a.example === b.example && a.sensitive === b.sensitive && a.summary === b.summary);
    }

    withAccess(access) {
        return new LoomFunction(this.name, this.parameters, this.parameterTypes, this.optional, this.kind, access, this.returnType, this.permission, this.example, this.sensitive, this.summary);
    }

    renamed(name, sensitive) {
        return new LoomFunction(name, this.parameters, this.parameterTypes, this.optional, this.kind, this.access, this.returnType, this.permission, this.example, this.sensitive ?? sensitive, this.summary);
    }

    get arity() { return new ClosedRange(this.parameters.length - this.optional, this.parameters.length); }

    get signature() {
        const params = this.parameters.map((p, offset) => (offset >= this.parameters.length - this.optional ? p + '?' : p));
        return `${this.name}(${params.join(', ')})`;
    }
}
LoomFunction.Kind = LoomFunctionKind;

export class LoomLibrary {
    constructor(name, summary, sensitive = null, binding = null, functions) {
        this.binding = binding;
        this.name = name;
        this.summary = summary;
        this.functions = functions.map(f => {
            if (f.name.startsWith(name + '.') && (sensitive === null || f.sensitive !== null)) return f;
            return f.renamed(f.name.startsWith(name + '.') ? f.name : name + '.' + f.name, sensitive);
        });
    }

    equals(o) {
        return o instanceof LoomLibrary && o.name === this.name && o.summary === this.summary && o.binding === this.binding && eq(this.functions, o.functions);
    }
}

export class LoomCallError extends Error {
    constructor(value) {
        super(value instanceof Value ? value.text : String(value));
        this.name = 'LoomCallError';
        this.value = value;
    }
}

export const LoomCallResult = Object.freeze({
    success: v => ({ $: 'success', _0: v }),
    failure: e => ({ $: 'failure', _0: e }),
});

export class LoomCallToken {
    constructor(deliver) {
        this.completed = false;
        this.cancelled = false;
        this.cancelHandlers = [];
        this.timeoutWaived = false;
        this.timeoutOwner = null;
        this.deliver = deliver;
    }

    get isCancelled() { return this.cancelled; }

    reply(value) { this.complete(LoomCallResult.success(value)); }

    fail(error) { this.complete(LoomCallResult.failure(new LoomCallError(error))); }

    get waivesTimeout() { return this.timeoutWaived; }

    waiveTimeout() {
        if (this.timeoutOwner !== null) return this.timeoutOwner.waiveTimeout();
        this.timeoutWaived = true;
    }

    claimTimeout() {
        if (this.completed) return false;
        this.completed = true;
        this.cancelled = true;
        const handlers = this.cancelHandlers;
        this.cancelHandlers = [];
        for (const h of handlers) h();
        return true;
    }

    cancel() { this.claimTimeout(); }

    onCancel(handler) {
        let runNow;
        if (this.cancelled) {
            runNow = true;
        } else {
            if (!this.completed) this.cancelHandlers.push(handler);
            runNow = false;
        }
        if (runNow) handler();
    }

    complete(result) {
        if (this.completed) return;
        this.completed = true;
        this.cancelHandlers = [];
        this.deliver(result);
    }
}

export class LoomCall {
    constructor(id = 0, origin = null, current = Value.null, previous = null, trust = LoomTrust.untrusted, token = null, cancelAwaits = null, listOps = null, send) {
        this.id = id;
        this.origin = origin;
        this.current = current;
        this.trust = trust;
        this.previous = previous;
        this.token = token;
        this.cancelAwaits = cancelAwaits;
        this.listOps = listOps;
        this.send = send;
    }

    get isCancelled() { return this.token?.isCancelled ?? false; }

    reply(value = Value.null) { this.token?.reply(value); }

    fail(error) { this.token?.fail(error); }

    onCancel(handler) { this.token?.onCancel(handler); }

    waiveTimeout() { this.token?.waiveTimeout(); }

    cancelPendingAwaits() { this.cancelAwaits?.(); }

    applyListOps(field = null, ops) { return this.listOps?.(field, ops) ?? false; }
}

export const LoomThemeReader = Object.freeze({});
export const LoomFrameDriver = Object.freeze({});

class Implementations {
    constructor(local = new Map(), fallback = null) {
        this.local = local;
        this.fallback = fallback;
        this.ownsLocal = false;
        this.ownsFallback = false;
    }

    clone() {
        const c = new Implementations(this.local, this.fallback);
        this.ownsLocal = false;
        this.ownsFallback = false;
        return c;
    }

    get(name) {
        const body = this.local.get(name);
        if (body !== undefined) return body;
        return this.fallback?.get(name) ?? null;
    }

    set(name, body) {
        if (this.fallback !== null && this.fallback.has(name)) {
            if (!this.ownsFallback) {
                this.fallback = new Map(this.fallback);
                this.ownsFallback = true;
            }
            this.fallback.delete(name);
            if (this.fallback.size === 0) {
                this.fallback = null;
                this.ownsFallback = false;
            }
        }
        if (!this.ownsLocal) {
            this.local = new Map(this.local);
            this.ownsLocal = true;
        }
        this.local.set(name, body);
    }

    flattened() {
        const flattened = new Map(this.fallback ?? []);
        if (this.local.size !== 0) for (const [k, v] of this.local) flattened.set(k, v);
        return flattened;
    }

    filter(isIncluded) {
        const out = new Map();
        for (const [k, v] of this.flattened()) if (isIncluded(k, v)) out.set(k, v);
        const result = new Implementations(out);
        result.ownsLocal = true;
        return result;
    }

    replacing(isKept, replacement) {
        const out = new Map();
        for (const [k, v] of this.flattened()) out.set(k, isKept(k) ? v : replacement(k));
        const result = new Implementations(out);
        result.ownsLocal = true;
        return result;
    }

    merged(other, sharingBase) {
        if (sharingBase) {
            if (this.local.size === 0) return other.clone();
            let disjoint = true;
            for (const k of other.local.keys()) if (this.local.has(k)) { disjoint = false; break; }
            if (disjoint) {
                this.ownsLocal = false;
                other.ownsLocal = false;
                return new Implementations(other.local, this.local);
            }
        }
        const merged = new Map(this.fallback ?? this.local);
        if (this.fallback !== null && this.local.size !== 0) for (const [k, v] of this.local) merged.set(k, v);
        if (other.fallback !== null && other.fallback.size !== 0) for (const [k, v] of other.fallback) merged.set(k, v);
        if (other.local.size !== 0) for (const [k, v] of other.local) merged.set(k, v);
        const result = new Implementations(merged);
        result.ownsLocal = true;
        return result;
    }
}

const tables = new Map();
let standardLibraries = null;

export class LoomLibraries {
    constructor(libraries = []) {
        this.libraries = new Map();
        this._functions = new Map();
        this.asyncFunctions = new Map();
        this.pure = new Implementations();
        this.actions = new Implementations();
        this.asyncActions = new Implementations();
        this.sources = new Implementations();
        this.linkValue = null;
        this.refusesSensitive = false;
        this.missed = new Set();
        if (libraries.length === 0) return;
        const key = libraries.length + '\u0000' + libraries.map(l => l.name).join('\u0000');
        const cached = tables.get(key);
        if (cached !== undefined && eq(cached.list, libraries)) {
            this.libraries = new Map(cached.libraries);
            this._functions = new Map(cached.functions);
            this.asyncFunctions = new Map(cached.asyncFunctions);
            return;
        }
        for (const l of libraries) this.declare(l);
        if (tables.size < 64) tables.set(key, { list: libraries.slice(), libraries: new Map(this.libraries), functions: new Map(this._functions), asyncFunctions: new Map(this.asyncFunctions) });
    }

    declares(other) {
        if (!(this.libraries.size >= other.libraries.size)) return false;
        for (const [k, v] of other.libraries) {
            const mine = this.libraries.get(k);
            if (mine === undefined || !mine.equals(v)) return false;
        }
        return true;
    }

    declare(library) {
        const old = this.libraries.get(library.name);
        this.libraries.set(library.name, library);
        if (old !== undefined) {
            for (const f of old.functions) {
                if (f.kind === LoomFunctionKind.async) {
                    this.asyncFunctions.delete(f.name);
                    if (this._functions.get(f.name)?.kind === LoomFunctionKind.async) this._functions.delete(f.name);
                } else {
                    this._functions.delete(f.name);
                }
            }
        }
        for (const f of library.functions) {
            if (f.kind === LoomFunctionKind.async) {
                this.asyncFunctions.set(f.name, f);
                if (!this._functions.has(f.name)) this._functions.set(f.name, f);
            } else {
                this._functions.set(f.name, f);
            }
        }
    }

    implement(name, body) {
        if (this.function$_$kind(name, LoomFunctionKind.pure) === null) fatal(`${name} is not a declared pure function`);
        this.warnIfLate(name);
        this.pure.set(name, body);
    }

    static get onLateImplementation() { return onLateImplementation; }
    static set onLateImplementation(f) { onLateImplementation = f; }

    warnIfLate(name) {
        const late = this.missed.delete(name);
        if (late) LoomLibraries.onLateImplementation(name);
    }

    noteMissing(document) {
        for (const name of document.functions) {
            const f = this._functions.get(name);
            const af = this.asyncFunctions.get(name);
            if (!((f !== undefined && f.kind !== LoomFunctionKind.async && !this.isImplemented(f)) || (af !== undefined && !this.isImplemented(af)))) continue;
            this.missed.add(name);
        }
    }

    isImplemented(f) {
        switch (f.kind) {
            case LoomFunctionKind.pure: return this.pure.get(f.name) !== null;
            case LoomFunctionKind.action: return this.actions.get(f.name) !== null;
            case LoomFunctionKind.source: return this.sources.get(f.name) !== null;
            case LoomFunctionKind.async: return this.asyncActions.get(f.name) !== null;
        }
        return false;
    }

    implementAction(name, body) {
        if (this.function$_$kind(name, LoomFunctionKind.action) === null) fatal(`${name} is not a declared action`);
        this.warnIfLate(name);
        this.actions.set(name, body);
    }

    implementAsync(name, body) {
        if (!this.asyncFunctions.has(name)) fatal(`${name} is not a declared async function`);
        this.warnIfLate(name);
        this.asyncActions.set(name, body);
    }

    implementSource(name, body) {
        if (this.function$_$kind(name, LoomFunctionKind.source) === null) fatal(`${name} is not a declared source`);
        this.warnIfLate(name);
        this.sources.set(name, body);
    }

    function$_(name) { return this._functions.get(name) ?? null; }

    function$_$kind(name, kind) {
        if (kind === LoomFunctionKind.async) return this.asyncFunctions.get(name) ?? null;
        const f = this._functions.get(name);
        if (f !== undefined && f.kind === kind) return f;
        return null;
    }

    functions(name) {
        const out = [];
        const f = this._functions.get(name);
        if (f !== undefined && f.kind !== LoomFunctionKind.async) out.push(f);
        const af = this.asyncFunctions.get(name);
        if (af !== undefined) out.push(af);
        return out;
    }

    callPure(name, args) {
        const body = this.pure.get(name);
        return body !== null ? body(args) : Value.null;
    }

    callAction(name, args, call) {
        const body = this.actions.get(name);
        if (body !== null) body(args, call);
    }

    invokeAsync(name, args, call) {
        const f = this.asyncFunctions.get(name);
        if (f === undefined) return `unknown function ${name}`;
        if (!call.trust.allows(f.access)) return `${name} needs ${f.access.name} access; this screen is ${call.trust.name}`;
        const refused = this.refusal(name, f);
        if (refused !== null) return refused;
        const arity = f.arity;
        if (!arity.contains(args.length)) {
            const range = arity.lowerBound === arity.upperBound ? `${arity.lowerBound}` : `${arity.lowerBound}...${arity.upperBound}`;
            return `${name} takes ${range} arguments, not ${args.length}`;
        }
        const body = this.asyncActions.get(name);
        if (body === null) return 'unimplemented';
        body(args, call);
        return null;
    }

    get unimplemented() {
        const names = new Set();
        for (const f of this._functions.values()) {
            if (f.kind === LoomFunctionKind.async) continue;
            let missing;
            switch (f.kind) {
                case LoomFunctionKind.pure: missing = this.pure.get(f.name) === null; break;
                case LoomFunctionKind.action: missing = this.actions.get(f.name) === null; break;
                case LoomFunctionKind.source: missing = this.sources.get(f.name) === null; break;
                default: missing = false;
            }
            if (missing) names.add(f.name);
        }
        for (const f of this.asyncFunctions.values()) if (this.asyncActions.get(f.name) === null) names.add(f.name);
        return [...names].sort(compareStrings);
    }

    merged(other) {
        let out;
        if (this.declares(other)) {
            out = new LoomLibraries();
            out.libraries = new Map(this.libraries);
            out._functions = new Map(this._functions);
            out.asyncFunctions = new Map(this.asyncFunctions);
        } else if (other.declares(this)) {
            out = new LoomLibraries();
            out.libraries = new Map(other.libraries);
            out._functions = new Map(other._functions);
            out.asyncFunctions = new Map(other.asyncFunctions);
        } else {
            const declarations = [...this.libraries.values(), ...other.libraries.values()];
            out = new LoomLibraries(declarations);
        }
        const sharingBase = !this.hasFallback && !other.hasFallback;
        out.pure = this.pure.merged(other.pure, sharingBase);
        out.actions = this.actions.merged(other.actions, sharingBase);
        out.asyncActions = this.asyncActions.merged(other.asyncActions, sharingBase);
        out.sources = this.sources.merged(other.sources, sharingBase);
        out.linkValue = other.linkValue ?? this.linkValue;
        out.refusesSensitive = this.refusesSensitive || other.refusesSensitive;
        return out;
    }

    refusingSensitive() {
        if (this.refusesSensitive) return this;
        const out = new LoomLibraries();
        out.libraries = new Map(this.libraries);
        out._functions = new Map(this._functions);
        out.asyncFunctions = new Map(this.asyncFunctions);
        out.pure = this.pure.clone();
        out.actions = this.actions.clone();
        out.asyncActions = this.asyncActions.clone();
        out.sources = this.sources.clone();
        out.linkValue = this.linkValue;
        out.refusesSensitive = true;
        return out;
    }

    recordingActions(kept, record) {
        const out = new LoomLibraries();
        out.libraries = new Map(this.libraries);
        out._functions = new Map(this._functions);
        out.asyncFunctions = new Map(this.asyncFunctions);
        out.pure = this.pure.clone();
        out.sources = this.sources.clone();
        out.linkValue = this.linkValue;
        out.refusesSensitive = this.refusesSensitive;
        out.actions = this.actions.replacing(
            name => kept.function$_$kind(name, LoomFunctionKind.action) !== null && kept.actions.get(name) !== null,
            name => (_args, _call) => record(name));
        out.asyncActions = this.asyncActions.replacing(
            name => kept.function$_$kind(name, LoomFunctionKind.async) !== null && kept.asyncActions.get(name) !== null,
            name => (_args, call) => {
                record(name);
                call.fail(Value.string(`${name} is not run in a preview`));
            });
        return out;
    }

    refusal(name, fn) {
        if (!this.refusesSensitive || fn.sensitive === null) return null;
        return fn.sensitive.refusal(name);
    }

    get sensitiveFunctions() {
        const all = [...this._functions.values()];
        for (const f of this.asyncFunctions.values()) if (this._functions.get(f.name) !== f) all.push(f);
        return all.filter(f => f.sensitive !== null).sort((a, b) => compareStrings(a.name, b.name));
    }

    granted(names) {
        const declarations = [];
        for (const library of this.libraries.values()) {
            const functions = library.functions.filter(f => names.has(f.name) && LoomTrust.user.allows(f.access));
            if (functions.length === 0) continue;
            declarations.push(new LoomLibrary(library.name, library.summary, null, library.binding, functions));
        }
        declarations.sort((a, b) => compareStrings(a.name, b.name));
        const result = new LoomLibraries(declarations);
        result.refusesSensitive = this.refusesSensitive;
        result.pure = this.pure.filter(k => result.function$_$kind(k, LoomFunctionKind.pure) !== null);
        result.actions = this.actions.filter(k => result.function$_$kind(k, LoomFunctionKind.action) !== null);
        result.asyncActions = this.asyncActions.filter(k => result.function$_$kind(k, LoomFunctionKind.async) !== null);
        result.sources = this.sources.filter(k => result.function$_$kind(k, LoomFunctionKind.source) !== null);
        return result;
    }

    get hasFallback() {
        return this.pure.fallback !== null || this.actions.fallback !== null || this.asyncActions.fallback !== null || this.sources.fallback !== null;
    }

    violation$functionNames$trust(functionNames, trust) {
        for (const name of functionNames) {
            const f = this._functions.get(name) ?? this.asyncFunctions.get(name);
            if (f === undefined) return `unknown function ${name}`;
            if (!trust.allows(f.access)) return `${name} needs ${f.access.name} access; this screen is ${trust.name}`;
            const refused = this.refusal(name, f);
            if (refused !== null) return refused;
        }
        return null;
    }

    violation$_$trust(document, trust) {
        if (!document.hasAsyncActions) {
            for (const name of document.functions) {
                const f = this._functions.get(name);
                if (f === undefined) return `unknown function ${name}`;
                if (!trust.allows(f.access)) return `${name} needs ${f.access.name} access; this screen is ${trust.name}`;
                const refused = this.refusal(name, f);
                if (refused !== null) return refused;
            }
            return null;
        }
        const checked = new Uint8Array(document.functions.length);
        const check = (index, kind) => {
            const i = index;
            if (!(i >= 0 && i < document.functions.length)) return null;
            const bit = 1 << kind.rawValue;
            if ((checked[i] & bit) !== 0) return null;
            checked[i] |= bit;
            const name = document.functions[i];
            const f = this.function$_$kind(name, kind) ?? this._functions.get(name) ?? null;
            if (f === null) return `unknown function ${name}`;
            if (!trust.allows(f.access)) return `${name} needs ${f.access.name} access; this screen is ${trust.name}`;
            return this.refusal(name, f);
        };
        for (const e of document.exprs) {
            for (const instr of e.code) {
                if (instr.$ === 'host') {
                    const v = check(instr._0, LoomFunctionKind.pure);
                    if (v !== null) return v;
                }
            }
        }
        for (const s of document.sources) {
            const v = check(s.function, LoomFunctionKind.source);
            if (v !== null) return v;
        }
        const checkOps = ops => {
            for (const op of ops) {
                switch (op.$) {
                    case 'host': {
                        const v = check(op.function, LoomFunctionKind.action);
                        if (v !== null) return v;
                        break;
                    }
                    case 'awaitHost': {
                        const v = check(op.function, LoomFunctionKind.async);
                        if (v !== null) return v;
                        break;
                    }
                    case 'awaitGroup':
                        for (const branch of op.branches) {
                            const v = check(branch.function, LoomFunctionKind.async);
                            if (v !== null) return v;
                        }
                        break;
                    case 'animate': {
                        const v = checkOps(op.ops);
                        if (v !== null) return v;
                        break;
                    }
                    case 'ifElse': {
                        const v = checkOps(op.then) ?? checkOps(op.otherwise);
                        if (v !== null) return v;
                        break;
                    }
                    default:
                        break;
                }
            }
            return null;
        };
        for (const a of document.actions) {
            const v = checkOps(a.ops);
            if (v !== null) return v;
        }
        for (let i = 0; i < document.functions.length; i++) {
            if (checked[i] !== 0) continue;
            const name = document.functions[i];
            const f = this._functions.get(name) ?? this.asyncFunctions.get(name);
            if (f === undefined) return `unknown function ${name}`;
            if (!trust.allows(f.access)) return `${name} needs ${f.access.name} access; this screen is ${trust.name}`;
            const refused = this.refusal(name, f);
            if (refused !== null) return refused;
        }
        return null;
    }

    resolve(document, trust) {
        this.noteMissing(document);
        const p = [];
        const a = [];
        const s = [];
        if (!document.hasAsyncActions) {
            for (const name of document.functions) {
                const f = this._functions.get(name);
                if (f === undefined || !trust.allows(f.access) || this.refusal(name, f) !== null) {
                    p.push(null); a.push(null); s.push(null);
                    continue;
                }
                p.push(f.kind === LoomFunctionKind.pure ? this.pure.get(name) : null);
                a.push(f.kind === LoomFunctionKind.action ? this.actions.get(name) : null);
                s.push(f.kind === LoomFunctionKind.source ? this.sources.get(name) : null);
            }
            return { pure: p, actions: a, asyncActions: [], asyncAllowed: [], sources: s };
        }
        const ay = [];
        const allowedAsync = [];
        for (const name of document.functions) {
            const f = this._functions.get(name);
            if (f !== undefined && trust.allows(f.access) && this.refusal(name, f) === null) {
                p.push(f.kind === LoomFunctionKind.pure ? this.pure.get(name) : null);
                a.push(f.kind === LoomFunctionKind.action ? this.actions.get(name) : null);
                s.push(f.kind === LoomFunctionKind.source ? this.sources.get(name) : null);
            } else {
                p.push(null); a.push(null); s.push(null);
            }
            const af = this.asyncFunctions.get(name);
            const asyncOk = af !== undefined ? trust.allows(af.access) && this.refusal(name, af) === null : false;
            ay.push(asyncOk ? this.asyncActions.get(name) : null);
            allowedAsync.push(asyncOk);
        }
        return { pure: p, actions: a, asyncActions: ay, asyncAllowed: allowedAsync, sources: s };
    }

    static get standard() {
        if (standardLibraries !== null) return standardLibraries;
        const l = new LoomLibraries([LoomStandardLibrary.format, LoomStandardLibrary.text, LoomStandardLibrary.time, LoomStandardLibrary.motion, LoomStandardLibrary.theme, LoomStandardLibrary.p2d, LoomStandardLibrary.g3d, LoomStandardLibrary.audio, LoomDocumentScope.events, LoomDocumentScope.journal, LoomStandardLibrary.scroll, LoomStandardLibrary.haptic, LoomStandardLibrary.effects]);
        LoomStandardLibrary.implement(l);
        l.implementAction('events.send', (_args, _call) => {});
        l.implementAction('journal.print', (_args, _call) => {});
        standardLibraries = l;
        return l;
    }
}

let onLateImplementation = name => {
    console.error(`Loom: ${name} was implemented after a document took its libraries, which goes on without it`);
};
