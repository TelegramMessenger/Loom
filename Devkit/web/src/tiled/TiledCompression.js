import { LoomWireBytes } from '../core/WireBytes.js';

let crcTable = null;
function crc32(bytes, start = 0, end = bytes.length) {
    if (crcTable === null) {
        crcTable = new Uint32Array(256);
        for (let n = 0; n < 256; n++) {
            let c = n;
            for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
            crcTable[n] = c >>> 0;
        }
    }
    let c = 0xffffffff;
    for (let i = start; i < end; i++) c = crcTable[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
}

function adler32(bytes, start = 0, end = bytes.length) {
    let a = 1, b = 0;
    for (let i = start; i < end; i++) {
        a = (a + bytes[i]) % 65521;
        b = (b + a) % 65521;
    }
    return ((b << 16) | a) >>> 0;
}

const LENGTH_BASE = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
const LENGTH_EXTRA = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
const DIST_BASE = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
const DIST_EXTRA = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
const CODE_ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

class InflateError extends Error {}
const fail = () => { throw new InflateError(); };

function huffman(lengths, kind) {
    const counts = new Array(16).fill(0);
    for (const l of lengths) counts[l] += 1;
    let max = 15;
    while (max >= 1 && counts[max] === 0) max -= 1;
    if (max === 0) {
        if (kind === 'codes') fail();
        return { counts, symbols: [] };
    }
    let left = 1;
    for (let len = 1; len <= 15; len++) {
        left <<= 1;
        left -= counts[len];
        if (left < 0) fail();
    }
    if (left > 0 && (kind === 'codes' || max !== 1)) fail();
    const offsets = new Array(16).fill(0);
    for (let len = 1; len < 15; len++) offsets[len + 1] = offsets[len] + counts[len];
    const symbols = new Array(lengths.length);
    lengths.forEach((l, symbol) => { if (l !== 0) symbols[offsets[l]++] = symbol; });
    return { counts, symbols };
}

let fixedTables = null;
function fixed() {
    if (fixedTables === null) {
        const lit = [];
        for (let i = 0; i < 288; i++) lit.push(i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8);
        fixedTables = { lit: huffman(lit, 'lens'), dist: huffman(new Array(32).fill(5), 'dists') };
    }
    return fixedTables;
}

function inflateRaw(bytes, start, end, limit) {
    const out = new Uint8Array(limit);
    let written = 0;
    let pos = start, bitBuffer = 0, bitCount = 0;
    function bits(n) {
        while (bitCount < n) {
            if (pos >= end) fail();
            bitBuffer |= bytes[pos++] << bitCount;
            bitCount += 8;
        }
        const v = bitBuffer & ((1 << n) - 1);
        bitBuffer >>>= n;
        bitCount -= n;
        return v;
    }
    function decode(h) {
        let code = 0, first = 0, index = 0;
        for (let len = 1; len <= 15; len++) {
            code |= bits(1);
            const count = h.counts[len];
            if (code - count < first) return h.symbols[index + (code - first)];
            index += count;
            first += count;
            first <<= 1;
            code <<= 1;
        }
        return fail();
    }
    function emit(byte) {
        if (written >= limit) fail();
        out[written++] = byte;
    }
    try {
        let last = 0;
        do {
            last = bits(1);
            const type = bits(2);
            if (type === 0) {
                bitBuffer = 0;
                bitCount = 0;
                if (end - pos < 4) fail();
                const len = bytes[pos] | (bytes[pos + 1] << 8);
                const nlen = bytes[pos + 2] | (bytes[pos + 3] << 8);
                pos += 4;
                if (len !== (~nlen & 0xffff)) fail();
                for (let i = 0; i < len; i++) {
                    if (pos >= end) fail();
                    emit(bytes[pos++]);
                }
                continue;
            }
            let lit, dist;
            if (type === 1) {
                ({ lit, dist } = fixed());
            } else if (type === 2) {
                const nlen = bits(5) + 257, ndist = bits(5) + 1, ncode = bits(4) + 4;
                if (nlen > 286 || ndist > 30) fail();
                const codeLengths = new Array(19).fill(0);
                for (let i = 0; i < ncode; i++) codeLengths[CODE_ORDER[i]] = bits(3);
                const codes = huffman(codeLengths, 'codes');
                const lengths = [];
                while (lengths.length < nlen + ndist) {
                    const symbol = decode(codes);
                    if (symbol < 16) { lengths.push(symbol); continue; }
                    let value = 0, repeat;
                    if (symbol === 16) {
                        if (lengths.length === 0) fail();
                        value = lengths[lengths.length - 1];
                        repeat = 3 + bits(2);
                    } else if (symbol === 17) {
                        repeat = 3 + bits(3);
                    } else {
                        repeat = 11 + bits(7);
                    }
                    if (lengths.length + repeat > nlen + ndist) fail();
                    for (let i = 0; i < repeat; i++) lengths.push(value);
                }
                if (lengths[256] === 0) fail();
                lit = huffman(lengths.slice(0, nlen), 'lens');
                dist = huffman(lengths.slice(nlen), 'dists');
            } else {
                fail();
            }
            for (;;) {
                const symbol = decode(lit);
                if (symbol < 256) { emit(symbol); continue; }
                if (symbol === 256) break;
                const l = symbol - 257;
                if (l >= 29) fail();
                const length = LENGTH_BASE[l] + bits(LENGTH_EXTRA[l]);
                const d = decode(dist);
                if (d >= 30) fail();
                const distance = DIST_BASE[d] + bits(DIST_EXTRA[d]);
                if (distance > written) fail();
                for (let i = 0; i < length; i++) emit(out[written - distance]);
            }
        } while (!last);
    } catch (e) {
        if (e instanceof InflateError) return null;
        throw e;
    }
    return { output: out.subarray(0, written), next: pos };
}

function uncompressZlib(bytes, limit) {
    if (bytes.length < 2) return { ok: false };
    const cmf = bytes[0], flg = bytes[1];
    if ((cmf * 256 + flg) % 31 !== 0 || (cmf & 0x0f) !== 8 || (cmf >> 4) + 8 > 15 || (flg & 0x20) !== 0) return { ok: false };
    const raw = inflateRaw(bytes, 2, bytes.length, limit);
    if (raw === null) return { ok: false };
    if (bytes.length - raw.next < 4) return { ok: false };
    const check = ((bytes[raw.next] << 24) | (bytes[raw.next + 1] << 16) | (bytes[raw.next + 2] << 8) | bytes[raw.next + 3]) >>> 0;
    if (check !== adler32(raw.output)) return { ok: false };
    return { ok: true, consumed: raw.next + 4, output: raw.output };
}

export class TiledCompression {
    static inflate(input, expected) {
        if (!(input.length !== 0 && expected > 0)) return null;
        const result = uncompressZlib(input, expected);
        if (!(result.ok && result.consumed === input.length && result.output.length === expected)) return null;
        return Array.from(result.output);
    }

    static gunzip(input, expected) {
        if (!(expected > 0 && expected <= 0xffffffff && input.length >= 20 && input.length <= 0xffffffff
            && input[0] === 0x1f && input[1] === 0x8b && input[2] === 8)) return null;
        const flags = input[3];
        const trailer = input.length - 8;
        if (!((flags & 0xe0) === 0 && LoomWireBytes.word(input, trailer + 4, 4) === expected)) return null;
        let cursor = 10;
        if (flags & 4) {
            if (!(trailer - cursor >= 2)) return null;
            const length = LoomWireBytes.word(input, cursor, 2);
            cursor += 2;
            if (!(length <= trailer - cursor)) return null;
            cursor += length;
        }
        for (const flag of [8, 16]) {
            if ((flags & flag) === 0) continue;
            let end = -1;
            for (let i = cursor; i < trailer; i++) if (input[i] === 0) { end = i; break; }
            if (end < 0) return null;
            cursor = end + 1;
        }
        if (flags & 2) {
            if (!(trailer - cursor >= 2)) return null;
            const check = crc32(input, 0, cursor) & 0xffff;
            if (LoomWireBytes.word(input, cursor, 2) !== check) return null;
            cursor += 2;
        }
        if (!(trailer - cursor >= 2)) return null;
        const raw = inflateRaw(input, cursor, trailer, expected + 1);
        if (raw === null || raw.next !== trailer || raw.output.length !== expected) return null;
        if (crc32(raw.output) !== LoomWireBytes.word(input, trailer, 4)) return null;
        return Array.from(raw.output);
    }
}
