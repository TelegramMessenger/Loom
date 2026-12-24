import { Value } from './Value.js';
import { LoomTrust } from './Library.js';
import { DispatchQueue, DispatchTime, DispatchWorkItem, now } from './dispatch.js';
import { compareStrings, rounded, hashString, hashCombine } from './swift.js';

export const LoomRuntimeDelegateDefaults = Object.freeze({
    loomRuntimeWillScheduleActions(runtime) {},
});

export class LoomTimerKind {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(n) { return LoomTimerKind.allCases[n] ?? null; }
}
LoomTimerKind.after = new LoomTimerKind('after', 0);
LoomTimerKind.every = new LoomTimerKind('every', 1);
LoomTimerKind.debounce = new LoomTimerKind('debounce', 2);
LoomTimerKind.throttle = new LoomTimerKind('throttle', 3);
LoomTimerKind.allCases = Object.freeze([LoomTimerKind.after, LoomTimerKind.every, LoomTimerKind.debounce, LoomTimerKind.throttle]);

export class LoomTimerTarget {
    constructor($, _0) {
        this.$ = $;
        if (_0 !== undefined) this._0 = _0;
        Object.freeze(this);
    }

    static local(index) { return new LoomTimerTarget('local', index); }
    static state(index) { return new LoomTimerTarget('state', index); }

    equals(o) { return o instanceof LoomTimerTarget && o.$ === this.$ && o._0 === this._0; }
    hash() { return hashCombine(hashString(this.$), this._0 ?? 0); }
    get key() { return this._0 === undefined ? this.$ : `${this.$}:${this._0}`; }

    storeLocally(value, locals) {
        switch (this.$) {
            case 'bind': locals.push(value); break;
            case 'local':
                if (this._0 >= 0 && this._0 < locals.length) locals[this._0] = value;
                break;
            default: break;
        }
    }
}
LoomTimerTarget.discard = new LoomTimerTarget('discard');
LoomTimerTarget.bind = new LoomTimerTarget('bind');

const Scheduling = Object.freeze({
    scheduled: v => ({ $: 'scheduled', _0: v }),
    suppressed: Object.freeze({ $: 'suppressed' }),
    rejected: Object.freeze({ $: 'rejected' }),
});

function uuidString() {
    const c = globalThis.crypto;
    if (c && typeof c.randomUUID === 'function') return c.randomUUID().toUpperCase();
    const hex = [];
    for (let i = 0; i < 16; i++) hex.push(Math.floor(Math.random() * 256));
    hex[6] = (hex[6] & 0x0f) | 0x40;
    hex[8] = (hex[8] & 0x3f) | 0x80;
    const h = hex.map(b => b.toString(16).padStart(2, '0')).join('').toUpperCase();
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

function startDispatchTimer(kind, interval, handler) {
    const delay = Math.trunc(rounded(interval * 1000, 'up')) / 1000;
    const repeats = kind === LoomTimerKind.every;
    let deadline = DispatchTime.now() + delay;
    let cancelled = false;
    let item = null;
    const arm = () => {
        item = new DispatchWorkItem(tick);
        DispatchQueue.main.asyncAfter(deadline, item);
    };
    const tick = () => {
        if (cancelled) return;
        if (repeats) {
            const current = now();
            let next = deadline + Math.max(delay, 1e-9);
            if (next <= current) next = current + Math.max(delay, 1e-9);
            deadline = next;
            arm();
        }
        handler();
    };
    arm();
    return () => {
        cancelled = true;
        item?.cancel();
    };
}

export class LoomActionTimers {
    static Scheduling = Scheduling;

    static scheduleFactory = null;

    constructor(clock = null) {
        this.clock = clock;
        this.active = new Map();
        this.keyed = new Map();
    }

    get inventory() {
        const out = [];
        for (const [id, entry] of this.active) out.push({ id, kind: entry.key?.kind ?? null, key: entry.key?.name ?? null });
        return out.sort((a, b) => compareStrings(a.id, b.id));
    }

    schedule(kind, name, seconds, trust, fire) {
        const maximumSeconds = trust === LoomTrust.app ? 3600.0 : 300.0;
        if (!(Number.isFinite(seconds) && seconds >= 0 && seconds <= maximumSeconds)) return Scheduling.rejected;
        const key = name === null || name === undefined ? null : { kind, name, id: `${kind.rawValue}:${name}` };
        if (key !== null) {
            const existing = this.keyed.get(key.id);
            if (existing !== undefined) {
                if (kind === LoomTimerKind.throttle) return Scheduling.suppressed;
                this.cancel(Value.string(existing));
            }
        }
        const limit = trust === LoomTrust.app ? 256 : trust === LoomTrust.user ? 32 : 8;
        if (!(this.active.size < limit)) return Scheduling.rejected;
        let minimumSeconds;
        switch (kind) {
            case LoomTimerKind.after: case LoomTimerKind.debounce: minimumSeconds = trust === LoomTrust.app ? 0.001 : 0.01; break;
            default: minimumSeconds = trust === LoomTrust.app ? 0.01 : 0.1; break;
        }
        const interval = Math.max(seconds, minimumSeconds);
        const handle = 'loom-timer:' + uuidString();
        let eventHandler;
        switch (kind) {
            case LoomTimerKind.every:
                eventHandler = () => {
                    if (!this.active.has(handle)) return;
                    fire(Value.string(handle));
                };
                break;
            case LoomTimerKind.throttle:
                eventHandler = () => { this.cancel(Value.string(handle)); };
                break;
            default:
                eventHandler = () => {
                    if (!this.active.has(handle)) return;
                    this.cancel(Value.string(handle));
                    fire(Value.string(handle));
                };
                break;
        }
        let cancelTimer = null;
        const fromClock = this.clock !== null ? this.clock(kind, interval, eventHandler) : null;
        if (fromClock !== null && fromClock !== undefined) {
            cancelTimer = fromClock;
        } else if (LoomActionTimers.scheduleFactory !== null) {
            cancelTimer = LoomActionTimers.scheduleFactory(kind, interval, eventHandler);
        } else {
            cancelTimer = startDispatchTimer(kind, interval, eventHandler);
        }
        this.active.set(handle, { cancel: cancelTimer, key });
        if (key !== null) this.keyed.set(key.id, handle);
        return Scheduling.scheduled(Value.string(handle));
    }

    cancel(value) {
        const handle = value.asString;
        if (handle === null) return;
        const entry = this.active.get(handle);
        if (entry === undefined) return;
        this.active.delete(handle);
        if (entry.key !== null) this.keyed.delete(entry.key.id);
        entry.cancel();
    }

    cancelAll() {
        const entries = [...this.active.values()];
        this.active.clear();
        this.keyed.clear();
        for (const entry of entries) entry.cancel();
    }

}
