import { hashString } from './swift.js';

export class LoomStrokeCap {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static butt = new LoomStrokeCap('butt', 0);
    static round = new LoomStrokeCap('round', 1);
    static square = new LoomStrokeCap('square', 2);
    static allCases = Object.freeze([LoomStrokeCap.butt, LoomStrokeCap.round, LoomStrokeCap.square]);
    static fromRaw(n) { return LoomStrokeCap.allCases[n] ?? null; }

    static init$named(name) {
        switch (name) {
            case 'round': return LoomStrokeCap.round;
            case 'square': return LoomStrokeCap.square;
            default: return LoomStrokeCap.butt;
        }
    }

    static init$stored$override(stored, name) {
        return name.length === 0 ? LoomStrokeCap.fromRaw(stored) ?? LoomStrokeCap.butt : LoomStrokeCap.init$named(name);
    }
}

export class LoomStrokeJoin {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static miter = new LoomStrokeJoin('miter', 0);
    static round = new LoomStrokeJoin('round', 1);
    static bevel = new LoomStrokeJoin('bevel', 2);
    static allCases = Object.freeze([LoomStrokeJoin.miter, LoomStrokeJoin.round, LoomStrokeJoin.bevel]);
    static fromRaw(n) { return LoomStrokeJoin.allCases[n] ?? null; }

    static init$named(name) {
        switch (name) {
            case 'round': return LoomStrokeJoin.round;
            case 'bevel': return LoomStrokeJoin.bevel;
            default: return LoomStrokeJoin.miter;
        }
    }

    static init$stored$override(stored, name) {
        return name.length === 0 ? LoomStrokeJoin.fromRaw(stored) ?? LoomStrokeJoin.miter : LoomStrokeJoin.init$named(name);
    }
}

export class LoomVectorLayerKey {
    constructor(digest, width, height, current, tint) {
        this.digest = digest;
        this.width = width;
        this.height = height;
        this.current = current;
        this.tint = tint;
    }

    clone() { return new LoomVectorLayerKey(this.digest, this.width, this.height, this.current, this.tint); }

    equals(o) {
        return o instanceof LoomVectorLayerKey
            && (typeof this.digest === 'object' && this.digest !== null ? this.digest.equals(o.digest) : this.digest === o.digest)
            && this.width === o.width && this.height === o.height && this.current === o.current && this.tint === o.tint;
    }

    get key() {
        const d = typeof this.digest === 'object' && this.digest !== null ? `${this.digest.hi}:${this.digest.lo}` : String(this.digest);
        return `${d}|${this.width}|${this.height}|${this.current}|${this.tint}`;
    }

    hash() { return hashString(this.key); }
}
