import { characters, characterCount, utf8Count, utf8 } from '../core/swift.js';
import { LoomAtlasGeometry } from './Sprites.js';
import { characterKey } from './PixelArt.js';

const f = Math.fround;
function vec2(x, y) { return { x: f(x), y: f(y) }; }
function vec2Equals(a, b) { return a.x === b.x && a.y === b.y; }

export class LoomTileCollision {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return LoomTileCollision.allCases[n] ?? null; }

    get strength() {
        switch (this) {
            case LoomTileCollision.none: return 0;
            case LoomTileCollision.oneWay: return 1;
            case LoomTileCollision.custom: return 2;
            case LoomTileCollision.slopeRight: case LoomTileCollision.slopeLeft: return 3;
            case LoomTileCollision.solid: return 4;
        }
        return 0;
    }

    get isSlope() { return this === LoomTileCollision.slopeRight || this === LoomTileCollision.slopeLeft; }
    toString() { return this.name; }
}
LoomTileCollision.none = new LoomTileCollision('none', 0);
LoomTileCollision.solid = new LoomTileCollision('solid', 1);
LoomTileCollision.oneWay = new LoomTileCollision('oneWay', 2);
LoomTileCollision.slopeRight = new LoomTileCollision('slopeRight', 3);
LoomTileCollision.slopeLeft = new LoomTileCollision('slopeLeft', 4);
LoomTileCollision.custom = new LoomTileCollision('custom', 5);
LoomTileCollision.allCases = Object.freeze([LoomTileCollision.none, LoomTileCollision.solid, LoomTileCollision.oneWay,
    LoomTileCollision.slopeRight, LoomTileCollision.slopeLeft, LoomTileCollision.custom]);

export class LoomTilePolygon {
    constructor(points) { this.points = points; }
    clone() { return new LoomTilePolygon(this.points.map(p => ({ x: p.x, y: p.y }))); }
    equals(o) {
        return o instanceof LoomTilePolygon && o.points.length === this.points.length && o.points.every((p, i) => vec2Equals(p, this.points[i]));
    }
}

export class LoomTileInfo {
    constructor(collision = LoomTileCollision.none, shapes = [], trigger = null) {
        this.collision = collision;
        this.shapes = shapes;
        this.trigger = trigger;
    }
    clone() { return new LoomTileInfo(this.collision, this.shapes.map(s => s.clone()), this.trigger); }
    equals(o) {
        return o instanceof LoomTileInfo && o.collision === this.collision && o.trigger === this.trigger
            && o.shapes.length === this.shapes.length && o.shapes.every((s, i) => s.equals(this.shapes[i]));
    }
}

export class LoomTileset {
    constructor(firstGid = 1, image, imageWidth = 0, imageHeight = 0, tileWidth, tileHeight, columns, tileCount, margin = 0, spacing = 0, tiles = new Map()) {
        this.firstGid = firstGid;
        this.image = image;
        this.imageWidth = imageWidth;
        this.imageHeight = imageHeight;
        this.tileWidth = tileWidth;
        this.tileHeight = tileHeight;
        this.columns = columns;
        this.tileCount = tileCount;
        this.margin = margin;
        this.spacing = spacing;
        this.tiles = tiles;
    }

    clone() {
        return new LoomTileset(this.firstGid, this.image, this.imageWidth, this.imageHeight, this.tileWidth, this.tileHeight,
            this.columns, this.tileCount, this.margin, this.spacing, new Map([...this.tiles].map(([k, v]) => [k, v.clone()])));
    }
    equals(o) {
        if (!(o instanceof LoomTileset)) return false;
        for (const k of ['firstGid', 'image', 'imageWidth', 'imageHeight', 'tileWidth', 'tileHeight', 'columns', 'tileCount', 'margin', 'spacing']) {
            if (o[k] !== this[k]) return false;
        }
        if (o.tiles.size !== this.tiles.size) return false;
        for (const [k, v] of this.tiles) if (!o.tiles.has(k) || !o.tiles.get(k).equals(v)) return false;
        return true;
    }

    sourceRect(local) {
        if (this.contains(local)) {
            const rect = LoomAtlasGeometry.frame(local, Math.max(1, this.columns), this.tileWidth, this.tileHeight, this.margin, this.spacing);
            if (rect !== null) return rect;
        }
        return { x: 0, y: 0, width: 0, height: 0 };
    }

    contains(local) { return this.tileCount <= 0 || local < this.tileCount; }
}

export class LoomTileLayer {
    constructor(name, width, height, gids, visible = true, opacity = 1, collides = true, offset = vec2(0, 0), parallax = vec2(1, 1)) {
        this.name = name;
        this.width = width;
        this.height = height;
        this.gids = gids;
        this.visible = visible;
        this.opacity = f(opacity);
        this.collides = collides;
        this.offset = offset;
        this.parallax = parallax;
    }

    clone() {
        return new LoomTileLayer(this.name, this.width, this.height, this.gids.slice(), this.visible, this.opacity, this.collides,
            { x: this.offset.x, y: this.offset.y }, { x: this.parallax.x, y: this.parallax.y });
    }
    equals(o) {
        return o instanceof LoomTileLayer && o.name === this.name && o.width === this.width && o.height === this.height
            && o.visible === this.visible && o.opacity === this.opacity && o.collides === this.collides
            && vec2Equals(o.offset, this.offset) && vec2Equals(o.parallax, this.parallax)
            && o.gids.length === this.gids.length && o.gids.every((g, i) => g === this.gids[i]);
    }

    gid(x, y) {
        const index = this.cellIndex(x, y);
        return index === null ? 0 : this.gids[index];
    }

    cellIndex(x, y) {
        if (!(x >= 0 && y >= 0 && x < this.width && y < this.height)) return null;
        const index = y * this.width + x;
        if (!Number.isSafeInteger(index) || !(index >= 0 && index < this.gids.length)) return null;
        return index;
    }

    get hasValidExtent() {
        return LoomTilemap.cellCount(this.width, this.height) === this.gids.length;
    }
}

export class LoomMapObject {
    constructor(id = 0, name = '', type = '', x = 0, y = 0, width = 0, height = 0, properties = new Map()) {
        this.id = id;
        this.name = name;
        this.type = type;
        this.x = f(x);
        this.y = f(y);
        this.width = f(width);
        this.height = f(height);
        this.properties = properties;
    }
    clone() { return new LoomMapObject(this.id, this.name, this.type, this.x, this.y, this.width, this.height, new Map(this.properties)); }
    equals(o) {
        if (!(o instanceof LoomMapObject)) return false;
        for (const k of ['id', 'name', 'type', 'x', 'y', 'width', 'height']) if (o[k] !== this[k]) return false;
        if (o.properties.size !== this.properties.size) return false;
        for (const [k, v] of this.properties) if (o.properties.get(k) !== v) return false;
        return true;
    }
}

export class LoomTilemapError extends Error {
    constructor(message) {
        super(message);
        this.name = 'LoomTilemapError';
    }
    get description() { return this.message; }
    toString() { return this.message; }
    equals(o) { return o instanceof LoomTilemapError && o.message === this.message; }
}

export class LoomTilemap {
    static flipHorizontal = 0x80000000;
    static flipVertical = 0x40000000;
    static flipDiagonal = 0x20000000;
    static gidMask = 0x0fffffff;
    static maxSide = 4096;
    static maxCells = 1 << 20;
    static maxLayers = 16;
    static maxTilesets = 32;
    static maxObjects = 4096;

    constructor(width, height, tileWidth, tileHeight, tilesets = [], layers = [], objects = []) {
        this.width = width;
        this.height = height;
        this.tileWidth = tileWidth;
        this.tileHeight = tileHeight;
        this.tilesets = tilesets;
        this.layers = layers;
        this.objects = objects;
    }

    clone() {
        return new LoomTilemap(this.width, this.height, this.tileWidth, this.tileHeight,
            this.tilesets.map(t => t.clone()), this.layers.map(l => l.clone()), this.objects.map(o => o.clone()));
    }
    equals(o) {
        return o instanceof LoomTilemap && o.width === this.width && o.height === this.height && o.tileWidth === this.tileWidth && o.tileHeight === this.tileHeight
            && o.tilesets.length === this.tilesets.length && o.tilesets.every((t, i) => t.equals(this.tilesets[i]))
            && o.layers.length === this.layers.length && o.layers.every((l, i) => l.equals(this.layers[i]))
            && o.objects.length === this.objects.length && o.objects.every((x, i) => x.equals(this.objects[i]));
    }

    tileset(gid) {
        const masked = (gid & LoomTilemap.gidMask) >>> 0;
        if (masked === 0) return null;
        let best = -1;
        let bestFirst = 0;
        this.tilesets.forEach((tileset, index) => {
            if (tileset.firstGid <= masked && (best < 0 || tileset.firstGid > bestFirst)) {
                best = index;
                bestFirst = tileset.firstGid;
            }
        });
        if (best < 0) return null;
        const local = masked - bestFirst;
        if (!this.tilesets[best].contains(local)) return null;
        return { index: best, local };
    }

    info(gid) {
        const found = this.tileset(gid);
        if (found === null) return null;
        return this.tilesets[found.index].tiles.get(found.local) ?? null;
    }

    collision(x, y) {
        if (!(x >= 0 && y >= 0 && x < this.width && y < this.height)) return LoomTileCollision.none;
        let best = LoomTileCollision.none;
        for (const layer of this.layers) {
            if (!layer.collides) continue;
            const gid = layer.gid(x, y);
            if (gid === 0) continue;
            const collision = this.info(gid)?.collision ?? null;
            if (collision === null || !(collision.strength > best.strength)) continue;
            best = collision.isSlope ? LoomTilemap.orientedSlope(collision, gid) : collision;
        }
        return best;
    }

    setGid(layer, x, y, gid) {
        if (!(layer >= 0 && layer < this.layers.length)) return;
        const index = this.layers[layer].cellIndex(x, y);
        if (index === null) return;
        this.layers[layer].gids[index] = gid;
    }

    static cellCount(width, height) {
        if (!(width > 0 && height > 0 && width <= LoomTilemap.maxSide && height <= LoomTilemap.maxSide)) return null;
        const count = width * height;
        return count <= LoomTilemap.maxCells ? count : null;
    }

    static get pathBlockingStrength() { return LoomTileCollision.custom.strength; }

    cellBlocksPath(x, y) {
        if (!(x >= 0 && y >= 0 && x < this.width && y < this.height)) return false;
        return this.layers.some(layer => layer.collides && layer.hasValidExtent
            && (this.info(layer.gid(x, y))?.collision.strength ?? 0) >= LoomTilemap.pathBlockingStrength);
    }

    blockedGrid() {
        const count = LoomTilemap.cellCount(this.width, this.height);
        if (count === null || !(this.layers.length <= LoomTilemap.maxLayers) || !(this.tilesets.length <= LoomTilemap.maxTilesets)) return [];
        const table = new LoomTileCodeTable(this, count);
        const grid = new Array(count).fill(0);
        if (table.isEmpty) return grid;
        const threshold = (LoomTilemap.pathBlockingStrength << 4) >>> 0;
        for (const layer of this.layers) {
            if (!(layer.collides && layer.hasValidExtent)) continue;
            const columns = Math.min(layer.width, this.width);
            const rows = Math.min(layer.height, this.height);
            const layerWidth = layer.width;
            const mapWidth = this.width;
            const gids = layer.gids;
            for (let y = 0; y < rows; y++) {
                const source = y * layerWidth;
                const target = y * mapWidth;
                for (let x = 0; x < columns; x++) {
                    const gid = (gids[source + x] & LoomTilemap.gidMask) >>> 0;
                    const code = table.lookup(gid);
                    grid[target + x] |= ((code & LoomTileCodeTable.strengthBits) >>> 0) >= threshold ? 1 : 0;
                }
            }
        }
        return grid;
    }

    static ascii(rows, legend) {
        const maxSide = LoomTilemap.maxSide, maxCells = LoomTilemap.maxCells;
        if (rows.length === 0) throw new LoomTilemapError('ascii map has no rows');
        if (!(rows.length <= maxSide)) throw new LoomTilemapError(`ascii map has ${rows.length} rows, limit ${maxSide}`);
        let width = 0;
        let singleByteCells = true;
        for (const row of rows) {
            const count = characterCount(row);
            if (!(count <= maxSide)) throw new LoomTilemapError(`ascii row has ${count} columns, limit ${maxSide}`);
            width = Math.max(width, count);
            if (utf8Count(row) !== count) singleByteCells = false;
        }
        if (!(width > 0)) throw new LoomTilemapError('ascii map is empty');
        if (!(width * rows.length <= maxCells)) throw new LoomTilemapError(`ascii map has ${width * rows.length} cells, limit ${maxCells}`);
        const gids = new Array(width * rows.length).fill(0);
        if (singleByteCells) {
            const codes = new Array(128).fill(null);
            codes[46] = legend.get('.') ?? 0;
            codes[32] = legend.get(' ') ?? 0;
            rows.forEach((row, y) => {
                const start = y * width;
                utf8(row).forEach((byte, x) => {
                    const gid = codes[byte];
                    if (gid !== null) {
                        gids[start + x] = gid;
                    } else {
                        const character = String.fromCharCode(byte);
                        const found = legend.get(characterKey(character));
                        if (found === undefined) throw new LoomTilemapError(`unknown ascii tile '${character}' at ${x},${y}`);
                        codes[byte] = found;
                        gids[start + x] = found;
                    }
                });
            });
            return { width, height: rows.length, gids };
        }
        rows.forEach((row, y) => {
            let x = 0;
            for (const character of characters(row)) {
                const gid = legend.get(characterKey(character));
                if (gid !== undefined) {
                    gids[y * width + x] = gid;
                } else if (character !== '.' && character !== ' ') {
                    throw new LoomTilemapError(`unknown ascii tile '${character}' at ${x},${y}`);
                }
                x += 1;
            }
        });
        return { width, height: rows.length, gids };
    }

    encodedGids(layer) {
        if (!(layer >= 0 && layer < this.layers.length)) return '';
        const gids = this.layers[layer].gids;
        if (gids.length === 0) return '';
        const bytes = [];
        let index = 0;
        while (index < gids.length) {
            const gid = gids[index];
            let end = index + 1;
            while (end < gids.length && gids[end] === gid) end += 1;
            LoomTilemap.appendVarint(end - index, bytes);
            LoomTilemap.appendVarint(gid, bytes);
            index = end;
        }
        return base64Encode(bytes);
    }

    static decodeGids(input, count) {
        if (typeof input === 'string') {
            if (!(count >= 0 && count <= LoomTilemap.maxCells)) return null;
            if (count === 0) return input.length === 0 ? [] : null;
            const maxEncoded = Math.trunc((count * 10 + 2) / 3) * 4 + 4;
            if (!(utf8Count(input) <= maxEncoded)) return null;
            const data = foundationBase64Decode(input, false);
            if (data === null) return null;
            return LoomTilemap.decodeGids(data, count);
        }
        const bytes = input;
        if (!(count >= 0 && count <= LoomTilemap.maxCells && bytes.length <= count * 10)) return null;
        const gids = [];
        const cursor = { value: 0 };
        while (gids.length < count) {
            const run = readVarint(bytes, cursor);
            if (run === null || !(run > 0) || !(run <= count - gids.length)) return null;
            const gid = readVarint(bytes, cursor);
            if (gid === null) return null;
            for (let i = 0; i < run; i++) gids.push(gid);
        }
        return cursor.value === bytes.length ? gids : null;
    }

    static appendVarint(value, bytes) {
        let remaining = value >>> 0;
        while (remaining >= 0x80) {
            bytes.push((remaining & 0x7f) | 0x80);
            remaining >>>= 7;
        }
        bytes.push(remaining);
    }

    static orientedSlope(collision, gid) {
        const missing = new LoomTileFlip(gid).apply(collision === LoomTileCollision.slopeRight ? vec2(0, 0) : vec2(1, 0));
        return missing.x < 0.5 ? LoomTileCollision.slopeRight : LoomTileCollision.slopeLeft;
    }
}

function readVarint(bytes, cursor) {
    let value = 0;
    for (let shift = 0; shift <= 28; shift += 7) {
        if (!(cursor.value < bytes.length)) return null;
        const byte = bytes[cursor.value];
        cursor.value += 1;
        if (shift === 28 && byte > 0x0f) return null;
        value = (value | ((byte & 0x7f) << shift)) >>> 0;
        if ((byte & 0x80) === 0) return value;
    }
    return null;
}

function base64Encode(bytes) {
    let binary = '';
    for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode.apply(null, bytes.slice(i, i + 0x8000));
    return btoa(binary);
}

export function foundationBase64Decode(text, ignoreUnknownCharacters) {
    const out = [];
    let bits = 0, n = 0, padding = 0;
    for (const byte of utf8(text)) {
        let digit;
        if (byte >= 65 && byte <= 90) digit = byte - 65;
        else if (byte >= 97 && byte <= 122) digit = byte - 71;
        else if (byte >= 48 && byte <= 57) digit = byte + 4;
        else if (byte === 43) digit = 62;
        else if (byte === 47) digit = 63;
        else if (byte === 61) { padding += 1; n += 1; if (padding > 2) return null; continue; }
        else if (ignoreUnknownCharacters) continue;
        else return null;
        if (padding > 0) return null;
        bits = (bits << 6) | digit;
        n += 1;
        if (n % 4 === 0) {
            out.push((bits >>> 16) & 255, (bits >>> 8) & 255, bits & 255);
            bits = 0;
        }
    }
    if (n % 4 !== 0) return null;
    if (padding === 1) out.push((bits >>> 10) & 255, (bits >>> 2) & 255);
    else if (padding === 2) out.push((bits >>> 4) & 255);
    return Uint8Array.from(out);
}

export class LoomTileFlip {
    constructor(gid) {
        this.horizontal = (gid & LoomTilemap.flipHorizontal) !== 0;
        this.vertical = (gid & LoomTilemap.flipVertical) !== 0;
        this.diagonal = (gid & LoomTilemap.flipDiagonal) !== 0;
    }

    apply(point) {
        const p = this.diagonal ? { x: point.y, y: point.x } : { x: point.x, y: point.y };
        if (this.horizontal) p.x = f(1 - p.x);
        if (this.vertical) p.y = f(1 - p.y);
        return p;
    }
}

export class LoomTileCodeTable {
    static collisionBits = 0xff;
    static strengthBits = 0xf0;
    static maxDenseGid = 1 << 20;

    static code(collision) {
        return (collision.rawValue | (collision.strength << 4)) >>> 0;
    }

    constructor(map, cells = LoomTilemap.maxCells) {
        this.dense = [];
        this.sparse = new Map();
        this.triggerNames = [];
        const entries = [];
        const triggerIndex = new Map();
        map.tilesets.forEach((tileset, index) => {
            const sorted = [...tileset.tiles].sort((a, b) => a[0] - b[0]);
            for (const [local, info] of sorted) {
                const wide = tileset.firstGid + local;
                if (!(wide <= LoomTilemap.gidMask && wide > 0)) continue;
                const gid = wide;
                if (map.tileset(gid)?.index !== index) continue;
                let code = LoomTileCodeTable.code(info.collision);
                const trigger = info.trigger;
                if (trigger != null && trigger.length !== 0) {
                    let id;
                    const existing = triggerIndex.get(trigger);
                    if (existing !== undefined) {
                        id = existing;
                    } else {
                        this.triggerNames.push(trigger);
                        id = this.triggerNames.length;
                        triggerIndex.set(trigger, id);
                    }
                    code = (code | (id << 8)) >>> 0;
                }
                if (code !== 0) entries.push({ gid, code });
            }
        });
        this.dense = [0];
        if (entries.length === 0) return;
        let maxGid = entries[0].gid;
        for (const e of entries) if (e.gid > maxGid) maxGid = e.gid;
        if (maxGid < LoomTileCodeTable.maxDenseGid && maxGid <= Math.max(4096, cells * 4)) {
            this.dense = new Array(maxGid + 1).fill(0);
            for (const entry of entries) this.dense[entry.gid] = entry.code;
        } else {
            for (const entry of entries) this.sparse.set(entry.gid, entry.code);
        }
    }

    get isEmpty() { return this.dense.length <= 1 && this.sparse.size === 0; }

    lookup(masked) {
        if (masked < this.dense.length) return this.dense[masked];
        return this.sparse.size === 0 ? 0 : this.sparse.get(masked) ?? 0;
    }
}
