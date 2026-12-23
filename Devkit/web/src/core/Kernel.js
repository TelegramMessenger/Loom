import { VM } from './Expr.js';
import { mulExact } from './swift.js';

export class Kernel {
    constructor() {
        this.inPlaceList = -1;
        this.scratch = null;
        this.runs = 0;
        this.deopts = 0;
    }

    static build(index, program, speculate = true) {
        return null;
    }

    static buildInPlace(index, program, slot) {
        return null;
    }

    template() { return this; }
    instance() { return this; }
    get retainedBytes() { return 0; }

    run(slots, locals, env, program, steps) { return null; }
    runInPlace(items, slots, locals, env, program, steps, r) { return false; }
}

export class KS {}
export const KOp = Object.freeze({});
export class KI {}
export class KColumn {}
export class KTextMemo {}
export class KRegs {}
export class KFrame {}
export const KArr = Object.freeze({});
export const KMath = Object.freeze({});
export class KRegisterBuffer {}

function integerPower(base, exponent) {
    if (!(exponent >= 0)) return null;
    let result = 1, factor = base, remaining = exponent;
    while (true) {
        if (remaining % 2 === 1) {
            const product = mulExact(result, factor);
            if (product === null) return null;
            result = product;
        }
        remaining = Math.floor(remaining / 2);
        if (remaining === 0) return result;
        const square = mulExact(factor, factor);
        if (square === null) return null;
        factor = square;
    }
}

export function install() {
    VM.integerPower = integerPower;
    VM.kernelListing = (program, index, speculate = true) => null;
}
