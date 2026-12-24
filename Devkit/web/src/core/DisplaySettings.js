import { Value } from './Value.js';
import { LoomWeakSet } from './WeakSet.js';

export class LoomDisplaySettings {
    static get motionSlot() { return 'env.reduceMotion'; }
    static get transparencySlot() { return 'env.reduceTransparency'; }

    constructor(reduceMotion, reduceTransparency) {
        this.reduceMotion = reduceMotion;
        this.reduceTransparency = reduceTransparency;
        this.runtimes = new LoomWeakSet();
    }

    get slots() {
        return [
            { name: LoomDisplaySettings.motionSlot, read: this.reduceMotion },
            { name: LoomDisplaySettings.transparencySlot, read: this.reduceTransparency },
        ];
    }

    seeded(state, document) {
        const out = new Map(state);
        for (const slot of this.slots) {
            if (!out.has(slot.name) && document.slot(slot.name) != null) out.set(slot.name, Value.bool(slot.read()));
        }
        return out;
    }

    adopt(runtime) {
        if (!this.slots.some(s => runtime.value(s.name) != null)) return false;
        this.runtimes.insert(runtime);
        this.sync(runtime);
        return true;
    }

    refresh() {
        for (const runtime of this.runtimes.live) this.sync(runtime);
    }

    sync(runtime) {
        for (const slot of this.slots) {
            const current = runtime.value(slot.name);
            if (current == null) continue;
            const value = Value.bool(slot.read());
            if (!current.equals(value)) runtime.set$_$_(slot.name, value);
        }
    }
}
