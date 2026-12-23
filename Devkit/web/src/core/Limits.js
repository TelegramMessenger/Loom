import { K, Value } from './Value.js';
import { VM } from './Expr.js';
import { LoomTrust } from './Library.js';
import { rounded, utf8Count, scalars } from './swift.js';

export class LoomRuntimeLimits {
    static sourceBytes = 1 << 20;
    static sourceSubscriptions = 32;
    static actionWork = 1_000_000;
    static frameWork = 4_000_000;
    static appExpressionSteps = 4_000_000;
    static stateBytes = 16 << 20;
    static stringBytes = 1 << 20;
    static valueNodes = 1 << 20;
    static valueDepth = 32;
    static elements = 100_000;
    static nativeViews = 256;
    static evaluationSeconds = 2.0;
    static bitmapSide = 8192;
    static bitmapPixels = 4096 * 4096;
    static longFrameMilliseconds = 250.0;
    static longFramesInARow = 3;
    static imageName = 128;
    static coordinate = 1e7;
    static fontSize = 1000.0;
    static actionLocals = 255;
    static defaultAwaitTimeout = 60.0;

    static maxAwaitTimeout(trust) {
        return trust.rawValue >= LoomTrust.app.rawValue ? 3600.0 : 60.0;
    }

    static maxPendingAwaits(trust) {
        switch (trust) {
            case LoomTrust.untrusted: return 8;
            case LoomTrust.user: return 32;
            case LoomTrust.app: return 256;
        }
        return 8;
    }

    static awaitRate(trust) {
        switch (trust) {
            case LoomTrust.untrusted: return { rate: 10.0, burst: 16.0 };
            case LoomTrust.user: return { rate: 30.0, burst: 40.0 };
            case LoomTrust.app: return null;
        }
        return null;
    }

    static bitmap(width, height, scale, rounding = 'up') {
        const w = rounded(width * scale, rounding), h = rounded(height * scale, rounding);
        const side = LoomRuntimeLimits.bitmapSide;
        if (!(Number.isFinite(w) && Number.isFinite(h) && w >= 1 && h >= 1 && w <= side && h <= side)) return null;
        const pw = Math.trunc(w), ph = Math.trunc(h);
        if (!(pw * ph <= LoomRuntimeLimits.bitmapPixels)) return null;
        return { width: pw, height: ph };
    }

    static isSane(r) {
        const bound = 1e9;
        return Math.abs(r.origin.x) <= bound && Math.abs(r.origin.y) <= bound && Math.abs(r.size.width) <= bound && Math.abs(r.size.height) <= bound;
    }

    static isPlainImageName(name) {
        return name.length !== 0 && utf8Count(name) <= LoomRuntimeLimits.imageName && !name.startsWith('.') && !name.includes('..')
            && !name.includes('/') && !name.includes('\\') && !name.includes('~') && scalars(name).every(c => c > 0x20 && c !== 0x7f);
    }

    static admits(value) {
        return LoomRuntimeLimits.consumed(value) <= LoomRuntimeLimits.valueNodes;
    }

    static fitsValueBudget(values, maximum = 512 * 1024) {
        let bytes = maximum;
        const fits = (value, depth) => {
            bytes -= 32;
            if (!(bytes >= 0 && depth <= 16)) return false;
            switch (value.k) {
                case K.list: return value.v.every(item => fits(item, depth + 1));
                case K.record: {
                    const r = value.v;
                    for (let i = 0; i < r.values.length; i++) {
                        bytes -= utf8Count(r.shape.keys[i]);
                        if (!fits(r.values[i], depth + 1)) return false;
                    }
                    return true;
                }
                case K.string: bytes -= utf8Count(value.v); break;
                case K.spans: return false;
                default: break;
            }
            return bytes >= 0;
        };
        return values.every(v => fits(v, 0));
    }

    static externalSize(value, byteLimit = LoomRuntimeLimits.stateBytes) {
        const remaining = { value: byteLimit };
        return charge(value, remaining, LoomRuntimeLimits.valueDepth) ? byteLimit - remaining.value : null;
    }

    static itemSize(value) {
        const remaining = { value: LoomRuntimeLimits.stateBytes };
        return charge(value, remaining, LoomRuntimeLimits.valueDepth - 1) ? LoomRuntimeLimits.stateBytes - remaining.value : null;
    }

    static itemNodes(value) {
        const budget = { value: LoomRuntimeLimits.valueNodes };
        return fits(value, budget, LoomRuntimeLimits.valueDepth - 1) ? LoomRuntimeLimits.valueNodes - budget.value : LoomRuntimeLimits.valueNodes + 1;
    }

    static consumed(value) {
        const budget = { value: LoomRuntimeLimits.valueNodes };
        return fits(value, budget, LoomRuntimeLimits.valueDepth) ? LoomRuntimeLimits.valueNodes - budget.value : LoomRuntimeLimits.valueNodes + 1;
    }
}

function charge(value, remaining, depth) {
    remaining.value -= 16;
    if (!(remaining.value >= 0 && depth >= 0)) return false;
    switch (value.k) {
        case K.string: {
            const n = utf8Count(value.v);
            if (!(n <= LoomRuntimeLimits.stringBytes)) return false;
            remaining.value -= n;
            break;
        }
        case K.spans: {
            const spans = value.v;
            remaining.value -= utf8Count(spans.string);
            if (spans.isPlain) break;
            for (const run of spans.rich.runs) {
                remaining.value -= 32 + run.attributeBytes;
                if (!(remaining.value >= 0)) return false;
            }
            break;
        }
        case K.list: {
            const items = value.v;
            if (!(items.length <= VM.collectionLimit)) return false;
            for (const item of items) if (!charge(item, remaining, depth - 1)) return false;
            break;
        }
        case K.record: {
            const fields = value.v;
            if (!(fields.count <= VM.collectionLimit)) return false;
            for (let i = 0; i < fields.values.length; i++) {
                const key = fields.shape.keys[i];
                const n = utf8Count(key);
                if (!(n <= LoomRuntimeLimits.stringBytes)) return false;
                remaining.value -= n;
                if (!charge(fields.values[i], remaining, depth - 1)) return false;
            }
            break;
        }
        default: break;
    }
    return remaining.value >= 0;
}

function isCollection(v) { return v.k === K.list || v.k === K.record; }

function fits(value, budget, depth) {
    if (Array.isArray(value)) {
        const items = value;
        if (items.length === 0) return true;
        if (!(depth > 0)) return false;
        budget.value -= items.length;
        if (!(budget.value >= 0)) return false;
        for (const item of items) {
            if (!isCollection(item)) continue;
            budget.value += 1;
            if (!fits(item, budget, depth - 1)) return false;
        }
        return true;
    }
    budget.value -= 1;
    if (!(budget.value >= 0)) return false;
    switch (value.k) {
        case K.list:
            return fits(value.v, budget, depth);
        case K.record: {
            const fields = value.v;
            if (fields.isEmpty) return true;
            if (!(depth > 0)) return false;
            budget.value -= fields.count;
            if (!(budget.value >= 0)) return false;
            for (const item of fields.values) {
                if (!isCollection(item)) continue;
                budget.value += 1;
                if (!fits(item, budget, depth - 1)) return false;
            }
            return true;
        }
        default:
            return true;
    }
}

export class LoomMeter {
    constructor() {
        this.depth = 0;
        this.started = 0;
        this.busy = 0;
        this.left = 0;
    }

    clone() {
        const m = new LoomMeter();
        m.depth = this.depth;
        m.started = this.started;
        m.busy = this.busy;
        m.left = this.left;
        return m;
    }

    equals(o) {
        return o instanceof LoomMeter && o.depth === this.depth && o.started === this.started && o.busy === this.busy && o.left === this.left;
    }

    get idle() { return this.depth === 0; }
    get closing() { return this.depth === 1; }
    get running() { return this.depth > 0; }

    enter(now) {
        if (this.depth === 0) {
            if (now - this.left > 2_000_000) this.busy = 0;
            this.started = now;
        }
        this.depth += 1;
    }

    leave(now) {
        if (!(this.depth > 0)) return;
        this.depth -= 1;
        if (this.depth === 0) {
            this.busy += now - this.started;
            this.left = now;
        }
    }

    expired(now) {
        return this.depth > 0 && this.busy + (now - this.started) > LoomRuntimeLimits.evaluationSeconds * 1e9;
    }
}

export function install() {
    Object.defineProperty(Value.prototype, 'isCollection', {
        get() { return this.k === K.list || this.k === K.record; },
        configurable: true,
    });
    Object.defineProperty(Value.prototype, 'traceSize', {
        value(limit) { return LoomRuntimeLimits.externalSize(this, limit); },
        writable: true,
        configurable: true,
    });
}
