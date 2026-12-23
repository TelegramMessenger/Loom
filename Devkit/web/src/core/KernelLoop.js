import { VM } from './Expr.js';
import { Kernel } from './Kernel.js';
import { KCompiler } from './KernelCompiler.js';

export class KUndo {
    constructor(slot, index, field, old) {
        this.slot = slot;
        this.index = index;
        this.field = field;
        this.old = old;
    }
}

export class KHome {
    constructor(local, reg, shadow, scalar, live) {
        this.local = local;
        this.reg = reg;
        this.shadow = shadow;
        this.scalar = scalar;
        this.live = live;
    }
}

export class KLog {
    constructor() {
        this.undo = [];
        this.dirty = [];
        this.changed = false;
        this.started = false;
        this.looped = false;
        this.exhausted = false;
        this.iterSteps = 0;
    }

    reset() {
        this.undo = [];
        this.dirty = [];
        this.changed = false;
        this.started = false;
        this.looped = false;
        this.exhausted = false;
        this.iterSteps = 0;
    }
}

export class KLoopRun {
    constructor(limit, start) {
        this.log = new KLog();
        this.asteps = 0;
        this.work = 0;
        this.iterations = 0;
        this.limit = limit;
        this.start = start;
    }

    get undo() { return this.log.undo; }
    get dirty() { return this.log.dirty; }
    get changed() { return this.log.changed; }
    get started() { return this.log.started; }

    reset() {
        this.log.reset();
        this.asteps = 0;
        this.work = 0;
        this.iterations = 0;
    }
}

export class KLoop {
    constructor() {
        this.localCount = 0;
        this.runs = 0;
        this.deopts = 0;
        this.homes = [];
        this.kernel = null;
    }

    static header(actions, h) {
        return null;
    }

    static build(h, actions, program, locals, slots, speculate) {
        return null;
    }

    run(slots, locals, env, program, r) { return false; }
}

export const KLoopStore = Object.freeze({});

export function install() {
    Kernel.prototype.runLoop = function runLoop(loop, slots, locals, env, program, r) { return false; };
    KCompiler.prototype.compileLoop = function compileLoop() { return null; };
    VM.loopKernelListing = (document, header, locals, slots) => null;
}
