import { now } from './dispatch.js';

let current = null;

class Entry {
    constructor(kind, name, args, value, previous, durationMs) {
        this.kind = kind;
        this.name = name;
        this.arguments = args;
        this.value = value;
        this.previous = previous;
        this.durationMs = durationMs;
    }
}

export class LoomDiagnostics {
    constructor() {
        this.onEntry = null;
        this.onEvaluation = null;
        this.onDirty = null;
        this.onRender = null;
        this.actionDebugger = null;
    }

    static get current() { return current; }

    static get isAvailable() { return false; }

    withRecording(body) {
        const previous = current;
        current = this;
        try {
            return body();
        } finally {
            current = previous;
        }
    }

    record(kind, name, args = null, value = null, previous = null, started = null) {
        this.onEntry?.(new Entry(kind, name, args, value, previous, started !== null ? (now() * 1e9 - started) / 1_000_000 : null));
    }

    static label(element) {
        return element.storedStyle.id.length === 0 ? `${element.kind}#${element.node}` : element.storedStyle.id;
    }
}
LoomDiagnostics.Entry = Entry;

export class LoomActionDebugger {
    constructor() {
        this.breakpoints = new Set();
        this.onPause = null;
        this.pausedAction = null;
        this.pauseNext = false;
        this.resume = null;
    }

    step() {
        this.pauseNext = true;
        this.resumePaused();
    }

    continueExecution() {
        this.pauseNext = false;
        this.resumePaused();
    }

    reset() {
        this.pauseNext = false;
        this.resume = null;
        this.pausedAction = null;
        this.onPause?.(null);
    }

    intercept(action, resume) {
        if (!(this.pausedAction === null && (this.pauseNext || this.breakpoints.has(action)))) return false;
        this.pauseNext = false;
        this.pausedAction = action;
        this.resume = resume;
        this.onPause?.(action);
        return true;
    }

    resumePaused() {
        const continuation = this.resume;
        this.resume = null;
        this.pausedAction = null;
        this.onPause?.(null);
        continuation?.();
    }
}
