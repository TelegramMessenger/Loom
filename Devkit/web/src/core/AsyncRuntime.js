import { Value } from './Value.js';
import { LoomRuntimeLimits } from './Limits.js';
import { LoomCallToken } from './Library.js';
import { DispatchQueue, now } from './dispatch.js';
import { hashString } from './swift.js';

const objectIds = new WeakMap();
let nextObjectId = 1;
function objectId(object) {
    if (typeof object !== 'object' && typeof object !== 'function') return String(object);
    let id = objectIds.get(object);
    if (id === undefined) {
        id = nextObjectId++;
        objectIds.set(object, id);
    }
    return id;
}

export class LoomExclusiveKey {
    constructor(action, element = null) {
        this.action = action;
        this.element = element;
    }
    clone() { return new LoomExclusiveKey(this.action, this.element); }
    equals(o) { return o instanceof LoomExclusiveKey && o.action === this.action && o.element === this.element; }
    get key() { return this.element === null ? `${this.action}:-` : `${this.action}:${objectId(this.element)}`; }
    hash() { return hashString(this.key); }
}

export class LoomPendingAwait {
    constructor(id, token, locals, resultLocal, resume, catchLocal, onError, exclusiveKey, cost) {
        this.id = id;
        this.token = token;
        this.locals = locals;
        this.resultLocal = resultLocal;
        this.resume = resume;
        this.catchLocal = catchLocal;
        this.onError = onError;
        this.exclusiveKey = exclusiveKey;
        this.cost = cost;
        this.cancelTimer = null;
    }

    stopTimer() {
        this.cancelTimer?.();
        this.cancelTimer = null;
    }

}

export class LoomAsyncState {
    constructor() {
        this.hostAsync = [];
        this.hostAsyncAllowed = [];
        this.defaultAwaitTimeout = LoomRuntimeLimits.defaultAwaitTimeout;
        this.nextCallId = 1;
        this.pending = new Map();
        this.activeExclusive = new Map();
        this.completed = [];
        this.drainScheduled = false;
        this.closed = false;
        this.rateTokens = 0;
        this.rateLastTime = 0;
        this.rateInitialized = false;
        this.rateNow = () => now();
    }

    get pendingCost() {
        let total = 0;
        for (const p of this.pending.values()) total += p.cost;
        return total;
    }

    enqueue(id, result) {
        if (this.closed) return false;
        this.completed.push({ id, result });
        const shouldSchedule = !this.drainScheduled;
        this.drainScheduled = true;
        return shouldSchedule;
    }

    takeCompleted() {
        const batch = this.completed;
        this.completed = [];
        this.drainScheduled = false;
        return batch;
    }

    takeRateToken(trust, count = 1) {
        const rate = LoomRuntimeLimits.awaitRate(trust);
        if (rate === null) return true;
        const t = this.rateNow();
        if (!this.rateInitialized) {
            this.rateTokens = rate.burst;
            this.rateLastTime = t;
            this.rateInitialized = true;
        } else {
            this.rateTokens = Math.min(rate.burst, this.rateTokens + Math.max(0, t - this.rateLastTime) * rate.rate);
            this.rateLastTime = t;
        }
        if (!(this.rateTokens >= count)) return false;
        this.rateTokens -= count;
        return true;
    }

    cancelAll(close) {
        if (close) this.closed = true;
        this.completed = [];
        this.drainScheduled = false;
        const items = [...this.pending.values()];
        this.pending.clear();
        if (close) {
            this.activeExclusive.clear();
        } else {
            for (const item of items) {
                if (item.exclusiveKey !== null && item.exclusiveKey !== undefined) this.activeExclusive.delete(item.exclusiveKey.key);
            }
        }
        for (const item of items) {
            item.stopTimer();
            item.token.cancel();
        }
    }
}

export class LoomAsyncGroup {
    constructor(parent, race, count) {
        this.parent = parent;
        this.race = race;
        this.remaining = count;
        this.results = new Array(Math.max(0, count)).fill(Value.null);
        this.tokens = [];
        this.finished = false;
        for (let index = 0; index < count; index++) {
            const token = new LoomCallToken(result => {
                DispatchQueue.main.async(() => { this.complete(index, result); });
            });
            token.timeoutOwner = parent;
            this.tokens.push(token);
        }
        parent.onCancel(() => { this.cancel(); });
    }

    complete(index, result) {
        if (this.finished) return;
        if (result.$ === 'failure') {
            this.cancel();
            this.parent?.fail(result._0.value);
        } else if (this.race) {
            this.cancel();
            this.parent?.reply(result._0);
        } else {
            this.results[index] = result._0;
            this.remaining -= 1;
            if (this.remaining === 0) {
                this.finished = true;
                this.parent?.reply(Value.list(this.results.slice()));
            }
        }
    }

    cancel() {
        this.finished = true;
        for (const token of this.tokens) token.cancel();
    }
}
