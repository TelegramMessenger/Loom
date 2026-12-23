const roundConstants = Uint32Array.of(
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
);

function rotateRight(value, count) {
    return ((value >>> count) | (value << (32 - count))) >>> 0;
}

export class LoomSHA256 {
    static digestLength = 32;
    static blockLength = 64;

    static hmac(key, message) {
        let block = key.length > LoomSHA256.blockLength ? LoomSHA256.digest(key) : Array.from(key);
        while (block.length < LoomSHA256.blockLength) block.push(0);
        const inner = block.map(b => b ^ 0x36);
        for (const b of message) inner.push(b);
        const outer = block.map(b => b ^ 0x5c);
        for (const b of LoomSHA256.digest(inner)) outer.push(b);
        return LoomSHA256.digest(outer);
    }

    static digest(message) {
        const state = Uint32Array.of(0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19);
        const length = message.length;
        let paddedLength = length + 1;
        while (paddedLength % 64 !== 56) paddedLength++;
        const padded = new Uint8Array(paddedLength + 8);
        padded.set(message);
        padded[length] = 0x80;
        let bitLength = length * 8;
        for (let i = 7; i >= 0; i--) {
            padded[paddedLength + i] = bitLength % 256;
            bitLength = Math.floor(bitLength / 256);
        }
        const schedule = new Uint32Array(64);
        for (let blockStart = 0; blockStart < padded.length; blockStart += 64) {
            for (let index = 0; index < 16; index++) {
                const offset = blockStart + index * 4;
                schedule[index] = (padded[offset] << 24 | padded[offset + 1] << 16 | padded[offset + 2] << 8 | padded[offset + 3]) >>> 0;
            }
            for (let index = 16; index < 64; index++) {
                const early = schedule[index - 15];
                const late = schedule[index - 2];
                const sigma0 = rotateRight(early, 7) ^ rotateRight(early, 18) ^ (early >>> 3);
                const sigma1 = rotateRight(late, 17) ^ rotateRight(late, 19) ^ (late >>> 10);
                schedule[index] = (schedule[index - 16] + sigma0 + schedule[index - 7] + sigma1) >>> 0;
            }
            let a = state[0], b = state[1], c = state[2], d = state[3];
            let e = state[4], f = state[5], g = state[6], h = state[7];
            for (let index = 0; index < 64; index++) {
                const sum1 = rotateRight(e, 6) ^ rotateRight(e, 11) ^ rotateRight(e, 25);
                const choice = (e & f) ^ (~e & g);
                const first = (h + sum1 + choice + roundConstants[index] + schedule[index]) >>> 0;
                const sum0 = rotateRight(a, 2) ^ rotateRight(a, 13) ^ rotateRight(a, 22);
                const majority = (a & b) ^ (a & c) ^ (b & c);
                const second = (sum0 + majority) >>> 0;
                h = g;
                g = f;
                f = e;
                e = (d + first) >>> 0;
                d = c;
                c = b;
                b = a;
                a = (first + second) >>> 0;
            }
            state[0] = state[0] + a;
            state[1] = state[1] + b;
            state[2] = state[2] + c;
            state[3] = state[3] + d;
            state[4] = state[4] + e;
            state[5] = state[5] + f;
            state[6] = state[6] + g;
            state[7] = state[7] + h;
        }
        const output = [];
        for (const word of state) {
            output.push((word >>> 24) & 0xff, (word >>> 16) & 0xff, (word >>> 8) & 0xff, word & 0xff);
        }
        return output;
    }
}

class LoomSHA256Hasher {
    constructor() {
        this.bytes = [];
    }
    clone() { const h = new LoomSHA256Hasher(); h.bytes = this.bytes.slice(); return h; }
    update(bytes) { for (const b of bytes) this.bytes.push(b & 0xff); }
    finalize() { return LoomSHA256.digest(this.bytes); }
}
LoomSHA256.Hasher = LoomSHA256Hasher;
