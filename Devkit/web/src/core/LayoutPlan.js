import { eq, fatal } from './swift.js';
import { CGRect } from './geometry.js';
import { Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { LoomRuntime } from './Runtime.js';
import { LoomTrust } from './Library.js';

export class LoomLayoutPlan {
    constructor(document, tokens = Value.null, reusesResults = false) {
        this.runtime = new LoomRuntime(document, null, new Map([['tokens', tokens]]), true, null, LoomTrust.app);
        this.planSlot = reusesResults ? document.slot('plan') : null;
        this.recent = new Map();
    }

    evaluate(handler, args) {
        const planSlot = this.planSlot;
        if (planSlot === null || planSlot === undefined) return this.run(handler, args);
        const last = this.recent.get(handler);
        if (last !== undefined && eq(last.arguments, args)) return last.result;
        this.runtime.set$slot$_(planSlot, Value.null);
        const result = this.run(handler, args);
        this.recent.set(handler, { arguments: args.slice(), result });
        return result;
    }

    run(handler, args) {
        if (this.runtime.handle(handler, args)) {
            const value = this.runtime.value('plan');
            const result = value == null ? null : value.asRecord;
            if (result !== null) return result;
        }
        fatal(`Missing layout plan for ${handler}`);
    }
}

const recordExtension = {
    layoutName(field) {
        const value = this.get(field);
        const name = value == null ? null : value.asString;
        if (name === null || name.length === 0) fatal(`Missing layout name ${field}`);
        return name;
    },

    dimension(field) {
        const value = this.get(field);
        const d = value == null ? null : value.asFiniteDouble;
        if (d === null) fatal(`Missing layout dimension ${field}`);
        return d;
    },

    frame(field) {
        const value = this.get(field);
        const values = value == null ? null : value.asList;
        if (values !== null && values.length === 4) {
            const x = values[0].asFiniteDouble, y = values[1].asFiniteDouble;
            const width = values[2].asFiniteDouble, height = values[3].asFiniteDouble;
            if (x !== null && y !== null && width !== null && height !== null) return new CGRect(x, y, width, height);
        }
        fatal(`Invalid layout frame ${field}`);
    },
};

export function install() {
    Object.assign(LoomRecord.prototype, recordExtension);
}
