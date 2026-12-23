import { LoomTilemap } from '../game/Tilemap.js';
import { LoomBase64 } from './WireBytes.js';
import { utf8Count } from './swift.js';

export class LoomGIDPayload {
    static decode(source, count) {
        if (!(count >= 0 && count <= LoomTilemap.maxCells)) return null;
        if (count === 0) return source.length === 0 ? [] : null;
        const maximum = Math.trunc((count * 10 + 2) / 3) * 4 + 4;
        if (!(utf8Count(source) <= maximum)) return null;
        const data = LoomBase64.decode(source);
        if (data === null || data.length === 0) return null;
        return LoomGIDPayload.decodeBytes(data, count);
    }

    static decodeBytes(bytes, count) {
        const result = [];
        const cursor = { value: 0 };
        while (cursor.value < bytes.length) {
            const run = varint(bytes, cursor);
            if (run === null || !(run > 0) || !(run <= count - result.length)) return null;
            const gid = varint(bytes, cursor);
            if (gid === null) return null;
            for (let i = 0; i < run; i++) result.push(gid);
        }
        return result.length === count ? result : null;
    }
}

function varint(bytes, cursor) {
    let value = 0;
    for (let shift = 0; shift <= 28; shift += 7) {
        if (!(cursor.value < bytes.length)) return null;
        const byte = bytes[cursor.value];
        cursor.value += 1;
        if (!(shift < 28 || byte <= 15)) return null;
        value = (value | ((byte & 127) << shift)) >>> 0;
        if (byte < 128) return value;
    }
    return null;
}
