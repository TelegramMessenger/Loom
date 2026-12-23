export const LoomBase64 = {
    decode(source) {
        const bytes = new TextEncoder().encode(source);
        const count = bytes.length;
        if (count % 4 !== 0) return null;
        const out = [];
        let bits = 0, position = 0, padding = 0;
        for (const byte of bytes) {
            let digit;
            if (byte >= 65 && byte <= 90) digit = byte - 65;
            else if (byte >= 97 && byte <= 122) digit = byte - 97 + 26;
            else if (byte >= 48 && byte <= 57) digit = byte - 48 + 52;
            else if (byte === 43) digit = 62;
            else if (byte === 47) digit = 63;
            else if (byte === 61) {
                if (!(position >= count - 2)) return null;
                padding++;
                digit = 0;
            } else return null;
            if (!(padding === 0 || byte === 61)) return null;
            bits = ((bits << 6) | digit) >>> 0;
            position++;
            if (position % 4 === 0) {
                out.push((bits >>> 16) & 255);
                if (padding < 2) out.push((bits >>> 8) & 255);
                if (padding === 0) out.push(bits & 255);
                bits = 0;
            }
        }
        return Uint8Array.from(out);
    },
};

const scratch = new DataView(new ArrayBuffer(4));

export const LoomWireBytes = {
    word(data, index, width) {
        if (width === 8) {
            let r = 0n;
            for (let b = 0; b < 8; b++) r |= BigInt(data[index + b]) << BigInt(b * 8);
            return r;
        }
        let r = 0;
        for (let b = 0; b < width; b++) r += data[index + b] * 2 ** (b * 8);
        return r;
    },
    u32(bytes, index) { return (bytes[index] | (bytes[index + 1] << 8) | (bytes[index + 2] << 16) | (bytes[index + 3] << 24)) >>> 0; },
    u16(bytes, index) { return bytes[index] | (bytes[index + 1] << 8); },
    words16(data, range) {
        const out = [];
        for (let i = range.lowerBound; i < range.upperBound; i += 2) out.push(LoomWireBytes.u16(data, i));
        return out;
    },
    words32(data, range) {
        const out = [];
        for (let i = range.lowerBound; i < range.upperBound; i += 4) out.push(LoomWireBytes.u32(data, i));
        return out;
    },
    signedWords32(data) {
        const out = [];
        for (let i = 0; i + 4 <= data.length; i += 4) out.push(LoomWireBytes.u32(data, i) | 0);
        return out;
    },
    floats(data, range) {
        const out = [];
        for (let i = range.lowerBound; i < range.upperBound; i += 4) {
            scratch.setUint32(0, LoomWireBytes.u32(data, i));
            out.push(scratch.getFloat32(0));
        }
        return out;
    },
    append(value, data, width = 4) {
        for (let b = 0; b < width; b++) data.push(Math.floor(value / 2 ** (8 * b)) & 255);
    },
    appendWords(values, data, kind = 'u32') {
        for (const v of values) {
            if (kind === 'float') {
                scratch.setFloat32(0, v);
                LoomWireBytes.append(scratch.getUint32(0), data, 4);
            } else {
                LoomWireBytes.append(v, data, kind === 'u16' ? 2 : 4);
            }
        }
    },
};
