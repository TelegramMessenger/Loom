import { LoomRuntime } from './Runtime.js';
import { LoomTrust } from './Library.js';
import { DispatchQueue } from './dispatch.js';

let documentValueQueue = null;
export function loomDocumentValueQueue() { return (documentValueQueue ??= DispatchQueue.make('loom.documentValue')); }

function makeRuntime(document, environment, libraries, trust) {
    return new LoomRuntime(document, environment, undefined, undefined, libraries, trust);
}

export class LoomDocumentValue {
    constructor(document, handler, name, trust = LoomTrust.app, transform) {
        this.make = () => {
            const doc = document();
            if (doc === null || doc === undefined) return transform(null);
            const runtime = makeRuntime(doc, null, null, trust);
            runtime.handle(handler);
            return transform(runtime.value(name));
        };
        this.phase = { $: 'idle' };
    }

    prefetch() {
        if (this.phase.$ !== 'idle') return;
        this.phase = { $: 'running' };
        loomDocumentValueQueue().async(() => {
            if (this.phase.$ === 'done') return;
            this.land(this.make());
        });
    }

    get isReady() { return this.phase.$ === 'done'; }

    get value() {
        switch (this.phase.$) {
            case 'done':
                return this.phase.result;
            case 'running':
            case 'idle': {
                this.phase = { $: 'running' };
                const result = this.make();
                this.land(result);
                return result;
            }
        }
        return null;
    }

    land(result) {
        this.phase = { $: 'done', result };
    }
}

const threadDictionary = new Map();

function queryKey(handler, args, slot) {
    return JSON.stringify([handler, slot]) + '\u0000' + args.map(a => a.key).join('\u0001');
}

class Session {
    constructor(owner, document) {
        this.owner = owner;
        this.runtime = makeRuntime(document, owner.environment(), owner.libraries, owner.trust);
        this.results = new Map();
    }
}

export class LoomDocumentEvaluator {
    constructor(id, document, environment = () => null, libraries = null, trust = LoomTrust.untrusted, memoizePureResults = 0) {
        this.key = `LoomDocumentEvaluator.${id}`;
        this.document = document;
        this.environment = environment;
        this.libraries = libraries;
        this.trust = trust;
        this.capacity = Math.max(0, memoizePureResults);
    }

    value(handler, args, slot) {
        const document = this.document;
        if (document === null || document === undefined) return null;
        let session;
        const existing = threadDictionary.get(this.key);
        if (existing instanceof Session && existing.owner === this) {
            session = existing;
        } else {
            session = new Session(this, document);
            threadDictionary.set(this.key, session);
        }
        const query = queryKey(handler, args, slot);
        if (this.capacity > 0 && session.results.has(query)) return session.results.get(query);
        if (!session.runtime.handle(handler, args)) return null;
        const result = session.runtime.value(slot);
        if (this.capacity > 0 && result !== null && result !== undefined) {
            if (session.results.size >= this.capacity) session.results.clear();
            session.results.set(query, result);
        }
        return result ?? null;
    }
}
