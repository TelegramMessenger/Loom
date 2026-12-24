import { PropKey, NodeKind } from './Document.js';

export class LoomDocumentScan {
    constructor(document) {
        let hasPagers = false;
        let declinesFocus = false;
        let hasLoadMore = false;
        let hasGeometryBindings = false;
        let hasBlocksPaging = false;
        let hasSwallowsScroll = false;
        let hasDragThresholds = false;
        let hasBusy = false;
        let hasConstantBusy = false;
        let hasTransitions = false;
        let hasOpacity = false;
        let hasTabOptOuts = false;
        let hasAdjustables = false;
        for (const node of document.nodes) {
            let hasPager = false;
            for (const p of node.props) {
                switch (p.key) {
                    case PropKey.pager: hasPager = true; break;
                    case PropKey.takesFocus: declinesFocus = true; break;
                    case PropKey.loadMore: hasLoadMore = true; break;
                    case PropKey.scrollBinding: case PropKey.geometryBinding: hasGeometryBindings = true; break;
                    case PropKey.blocksPaging: hasBlocksPaging = true; break;
                    case PropKey.swallowsScroll: hasSwallowsScroll = true; break;
                    case PropKey.dragThreshold: hasDragThresholds = true; break;
                    case PropKey.busy:
                        hasBusy = true;
                        if (p.value.$ === 'constant' && p.value._0.isTruthy) hasConstantBusy = true;
                        break;
                    case PropKey.transition: hasTransitions = true; break;
                    case PropKey.opacity: hasOpacity = true; break;
                    case PropKey.focusable: hasTabOptOuts = true; break;
                    case PropKey.onAccessibilityAdjust: hasAdjustables = true; break;
                    default: break;
                }
            }
            if (hasPager && node.kind === NodeKind.hscroll) hasPagers = true;
        }
        this.hasPagers = hasPagers;
        this.declinesFocus = declinesFocus;
        this.hasLoadMore = hasLoadMore;
        this.hasGeometryBindings = hasGeometryBindings;
        this.hasBlocksPaging = hasBlocksPaging;
        this.hasSwallowsScroll = hasSwallowsScroll;
        this.hasDragThresholds = hasDragThresholds;
        this.hasBusy = hasBusy;
        this.hasConstantBusy = hasConstantBusy;
        this.hasTransitions = hasTransitions;
        this.hasOpacity = hasOpacity;
        this.hasTabOptOuts = hasTabOptOuts;
        this.hasAdjustables = hasAdjustables;
    }
}

const CachedKernel = Object.freeze({
    built: kernel => ({ $: 'built', _0: kernel }),
    failed: Object.freeze({ $: 'failed' }),
});

const cachedKernelStride = 8;

export class LoomPreparedDocument {
    constructor(document, key) {
        this.scan = new LoomDocumentScan(document);
        this.key = key;
        this.exprCount = document.exprs.length;
        this.speculative = [];
        this.plain = new Map();
        this.bytes = LoomPreparedDocument.entryBytes;
        this.lastUse = 0;
        this.evicted = false;
    }

    speculativeKernels() { return LoomDocumentCache.registry.withLock(_ => this.speculative); }

    noteAdopted() { LoomDocumentCache.registry.withLock(state => { state.hits += 1; }); }

    cachedKernel(index, speculate) { return LoomDocumentCache.registry.cachedKernel(this, index, speculate); }

    kernel(index, _exprs, speculate) {
        const cached = this.cachedKernel(index, speculate);
        if (cached !== null) {
            if (cached.$ === 'built') return cached._0.instance();
            return null;
        }
        const built = null;
        LoomDocumentCache.registry.publish(this, index, speculate, built !== null ? CachedKernel.built(built.template()) : CachedKernel.failed);
        return built;
    }
}
LoomPreparedDocument.entryBytes = 256;
LoomPreparedDocument.CachedKernel = CachedKernel;

class Statistics {
    constructor() {
        this.documents = 0;
        this.kernels = 0;
        this.failedKernels = 0;
        this.bytes = 0;
        this.hits = 0;
        this.misses = 0;
        this.evictions = 0;
    }
    clone() { return Object.assign(new Statistics(), this); }
    equals(o) {
        return o instanceof Statistics && o.documents === this.documents && o.kernels === this.kernels && o.failedKernels === this.failedKernels
            && o.bytes === this.bytes && o.hits === this.hits && o.misses === this.misses && o.evictions === this.evictions;
    }
}

class Entry {
    constructor(owner, prepared) {
        this.owner = owner;
        this.prepared = prepared;
    }
}

class State {
    constructor() {
        this.enabled = true;
        this.documentLimit = 32;
        this.byteLimit = 4 << 20;
        this.entries = new Map();
        this.clock = 0;
        this.bytes = 0;
        this.hits = 0;
        this.misses = 0;
        this.evictions = 0;
    }

    touch(prepared) {
        this.clock += 1;
        prepared.lastUse = this.clock;
    }

    trim(kept) {
        if (kept !== null) {
            const entry = this.entries.get(kept);
            if (entry !== undefined && entry.prepared.bytes > this.byteLimit) {
                this.remove(kept);
                this.evictions += 1;
            }
        }
        while (this.entries.size > this.documentLimit || this.bytes > this.byteLimit) {
            let victim = null;
            let oldest = Infinity;
            for (const [key, entry] of this.entries) {
                if (key !== kept && entry.prepared.lastUse < oldest) {
                    victim = key;
                    oldest = entry.prepared.lastUse;
                }
            }
            if (victim === null) return;
            this.remove(victim);
            this.evictions += 1;
        }
    }

    removeReleasedDocuments() {
    }

    remove(key) {
        const entry = this.entries.get(key);
        if (entry === undefined) return;
        this.entries.delete(key);
        entry.prepared.evicted = true;
        this.bytes -= entry.prepared.bytes;
        entry.prepared.bytes = 0;
        entry.prepared.speculative = [];
        entry.prepared.plain = new Map();
    }

    removeAll() {
        for (const key of [...this.entries.keys()]) this.remove(key);
    }

    statistics() {
        const out = new Statistics();
        out.documents = this.entries.size;
        for (const entry of this.entries.values()) {
            for (const cached of entry.prepared.speculative) {
                if (cached === null || cached === undefined) continue;
                if (cached.$ === 'built') out.kernels += 1;
                else out.failedKernels += 1;
            }
            for (const cached of entry.prepared.plain.values()) {
                if (cached.$ === 'built') out.kernels += 1;
                else out.failedKernels += 1;
            }
        }
        out.bytes = this.bytes;
        out.hits = this.hits;
        out.misses = this.misses;
        out.evictions = this.evictions;
        return out;
    }
}

class Registry {
    constructor() { this.state = new State(); }

    withLock(body) { return body(this.state); }

    prepared(document) {
        const owner = document.cacheIdentity;
        const key = owner;
        const state = this.state;
        if (!state.enabled) return null;
        const entry = state.entries.get(key);
        if (entry !== undefined) {
            state.touch(entry.prepared);
            return entry.prepared;
        }
        const prepared = new LoomPreparedDocument(document, key);
        return this.register(prepared, owner);
    }

    register(prepared, owner) {
        const key = prepared.key;
        const state = this.state;
        if (!state.enabled) return null;
        const entry = state.entries.get(key);
        if (entry !== undefined) {
            state.touch(entry.prepared);
            return entry.prepared;
        }
        state.removeReleasedDocuments();
        state.entries.set(key, new Entry(owner, prepared));
        state.bytes += prepared.bytes;
        state.touch(prepared);
        state.trim(key);
        return prepared;
    }

    cachedKernel(prepared, index, speculate) {
        const state = this.state;
        const found = speculate ? (index < prepared.speculative.length ? prepared.speculative[index] : null) : (prepared.plain.get(index) ?? null);
        if (found !== null) {
            state.hits += 1;
            state.touch(prepared);
        }
        return found;
    }

    publish(prepared, index, speculate, kernel) {
        const state = this.state;
        state.misses += 1;
        if (prepared.evicted) return;
        let size = 0;
        if (speculate) {
            if (!(index >= 0 && index < prepared.exprCount)) return;
            if (prepared.speculative.length === 0) {
                prepared.speculative = new Array(prepared.exprCount).fill(null);
                size += 32 + prepared.exprCount * cachedKernelStride;
            }
            if (prepared.speculative[index] !== null) return;
            prepared.speculative[index] = kernel;
        } else {
            if (prepared.plain.has(index)) return;
            prepared.plain.set(index, kernel);
            size += 48;
        }
        if (kernel.$ === 'built') size += kernel._0.retainedBytes;
        prepared.bytes += size;
        state.bytes += size;
        state.touch(prepared);
        state.trim(prepared.key);
    }
}
Registry.Entry = Entry;
Registry.State = State;

export class LoomDocumentCache {
    static get isEnabled() { return LoomDocumentCache.registry.withLock(s => s.enabled); }
    static set isEnabled(newValue) {
        LoomDocumentCache.registry.withLock(state => {
            state.enabled = newValue;
            if (!newValue) state.removeAll();
        });
    }

    static get documentLimit() { return LoomDocumentCache.registry.withLock(s => s.documentLimit); }
    static set documentLimit(newValue) {
        LoomDocumentCache.registry.withLock(state => {
            state.documentLimit = Math.max(1, newValue);
            state.trim(null);
        });
    }

    static get byteLimit() { return LoomDocumentCache.registry.withLock(s => s.byteLimit); }
    static set byteLimit(newValue) {
        LoomDocumentCache.registry.withLock(state => {
            state.byteLimit = Math.max(0, newValue);
            state.trim(null);
        });
    }

    static get statistics() { return LoomDocumentCache.registry.withLock(s => s.statistics()); }

    static purge() { LoomDocumentCache.registry.withLock(s => s.removeAll()); }

    static prepared(document) { return LoomDocumentCache.registry.prepared(document); }
}
LoomDocumentCache.Statistics = Statistics;
LoomDocumentCache.Registry = Registry;
LoomDocumentCache.registry = new Registry();
