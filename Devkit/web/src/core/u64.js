export class U64 {
    constructor(hi = 0, lo = 0) { this.hi = hi >>> 0; this.lo = lo >>> 0; }

    static ofInt(n) { return new U64(Math.floor(n / 4294967296), n); }

    clone() { return new U64(this.hi, this.lo); }
    isZero() { return this.hi === 0 && this.lo === 0; }
    equals(o) { return this.hi === o.hi && this.lo === o.lo; }

    add(o) {
        const lo = this.lo + o.lo;
        this.hi = (this.hi + o.hi + (lo > 0xffffffff ? 1 : 0)) >>> 0;
        this.lo = lo >>> 0;
        return this;
    }

    xor(o) { this.hi = (this.hi ^ o.hi) >>> 0; this.lo = (this.lo ^ o.lo) >>> 0; return this; }

    shr(n) {
        if (n >= 32) { this.lo = this.hi >>> (n - 32); this.hi = 0; }
        else { this.lo = ((this.lo >>> n) | (this.hi << (32 - n))) >>> 0; this.hi = this.hi >>> n; }
        return this;
    }

    shl(n) {
        if (n >= 32) { this.hi = (this.lo << (n - 32)) >>> 0; this.lo = 0; }
        else { this.hi = ((this.hi << n) | (this.lo >>> (32 - n))) >>> 0; this.lo = (this.lo << n) >>> 0; }
        return this;
    }

    mul(o) {
        const a = this.lo, b = o.lo;
        const a0 = a & 0xffff, a1 = a >>> 16, b0 = b & 0xffff, b1 = b >>> 16;
        const p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
        const mid = (p00 >>> 16) + (p01 & 0xffff) + (p10 & 0xffff);
        const lo = (((mid & 0xffff) << 16) | (p00 & 0xffff)) >>> 0;
        const hi = p11 + (p01 >>> 16) + (p10 >>> 16) + (mid >>> 16) + Math.imul(this.hi, b) + Math.imul(a, o.hi);
        this.hi = hi >>> 0;
        this.lo = lo;
        return this;
    }

    get unit() { return (this.hi * 2097152 + (this.lo >>> 11)) / 9007199254740992; }

    get low53() { return (this.hi & 0x1fffff) * 4294967296 + this.lo; }
}

const GOLDEN = new U64(0x9E3779B9, 0x7F4A7C15);
const MIX1 = new U64(0xBF58476D, 0x1CE4E5B9);
const MIX2 = new U64(0x94D049BB, 0x133111EB);

export function splitMix64Unit(seed) {
    const z = seed.clone().add(GOLDEN);
    z.xor(z.clone().shr(30)).mul(MIX1);
    z.xor(z.clone().shr(27)).mul(MIX2);
    z.xor(z.clone().shr(31));
    return z.unit;
}

export const U64Constants = { GOLDEN };

const TWO32 = 4294967296;
function split(n) { const hi = Math.floor(n / TWO32); return [hi, n - hi * TWO32]; }
function join(hi, lo) { return hi * TWO32 + (lo >>> 0); }
export function bitAnd53(a, b) { const [ah, al] = split(a), [bh, bl] = split(b); return join(ah & bh, al & bl); }
export function bitOr53(a, b) { const [ah, al] = split(a), [bh, bl] = split(b); return join(ah | bh, al | bl); }
export function bitXor53(a, b) { const [ah, al] = split(a), [bh, bl] = split(b); return join(ah ^ bh, al ^ bl); }

export function wrap53(w) {
    const hi = w.hi & 0x1fffff;
    return (hi & 0x100000 ? hi - 0x200000 : hi) * TWO32 + w.lo;
}
