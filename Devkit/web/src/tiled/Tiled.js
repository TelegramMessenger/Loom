import { utf8, utf8Count, characters, prefix, doubleText, Range, ClosedRange } from '../core/swift.js';
import { LoomWireBytes } from '../core/WireBytes.js';
import {
    LoomTilemap, LoomTilemapError, LoomTileset, LoomTileLayer, LoomTileInfo, LoomTileCollision, LoomTilePolygon,
    LoomMapObject, foundationBase64Decode,
} from '../game/Tilemap.js';
import { TiledResources } from './TiledResources.js';
import { TiledCollision } from './TiledCollision.js';
import { TiledCompression } from './TiledCompression.js';

const f = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function own(object, key) { return Object.prototype.hasOwnProperty.call(object, key) ? object[key] : undefined; }
function isObject(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function isNSNumber(v) { return typeof v === 'number' || typeof v === 'boolean'; }
function nsBoolValue(v) { return typeof v === 'boolean' ? v : v !== 0; }

const decoder = new TextDecoder('utf-8', { fatal: true });

export class LoomTiled {
    static maxBytes = 8 << 20;
    static maxString = 256;
    static maxProperties = 64;
    static maxGroupDepth = 8;
    static maxTileEntries = 1 << 16;
    static maxShapePoints = 256;
    static maxShapeVertices = 8;
    static maxTileShapes = 8;
    static maxPixelSize = 4096;
    static maxImageSize = 1 << 16;
    static maxCoordinate = 1e7;

    static parse$_(input) {
        if (typeof input === 'string') return LoomTiled.parse$_(LoomTiled.mapData(input));
        return LoomTiled.parse$_$resources(input, null);
    }

    static parse$_$mapPath$externalTilesets(input, mapPath, externalTilesets) {
        const data = typeof input === 'string' ? LoomTiled.mapData(input) : input;
        return LoomTiled.parse$_$resources(data, new TiledResources(mapPath, externalTilesets));
    }

    static parse$_$resources(data, resources) {
        if (!(data.length <= LoomTiled.maxBytes)) throw new LoomTilemapError(`map is ${data.length} bytes, limit ${LoomTiled.maxBytes}`);
        const map = LoomTiled.jsonObject(data, 'map');
        const parser = new LoomTiledParser(resources, LoomTiled.maxBytes - data.length);
        return parser.parseMap(map);
    }

    static jsonObject(data, name) {
        let root;
        try {
            const text = decoder.decode(data);
            root = JSON.parse(text, function (key, value, context) {
                if (typeof value === 'number' && Object.is(value, -0) && context?.source !== undefined && !/[.eE]/.test(context.source)) return 0;
                return value;
            });
        } catch {
            throw new LoomTilemapError(`${name} is not valid JSON`);
        }
        if (root === null || typeof root !== 'object') throw new LoomTilemapError(`${name} is not valid JSON`);
        if (Array.isArray(root)) throw new LoomTilemapError(`${name} root must be an object`);
        return root;
    }

    static mapData(text) {
        const count = utf8Count(text);
        if (!(count <= LoomTiled.maxBytes)) throw new LoomTilemapError(`map is ${count} bytes, limit ${LoomTiled.maxBytes}`);
        return utf8(text);
    }
}

export class LoomTiledParser {
    constructor(resources, remainingBytes) {
        this.resources = resources;
        this.remainingBytes = remainingBytes;
        this.width = 0;
        this.height = 0;
        this.tileWidth = 0;
        this.tileHeight = 0;
        this.layers = [];
        this.explicitCollides = [];
        this.objects = [];
        this.totalCells = 0;
    }

    parseMap(map) {
        const S = LoomTiledParser;
        const orientation = S.string(map, 'orientation') ?? 'orthogonal';
        if (orientation !== 'orthogonal') throw new LoomTilemapError(`orientation ${orientation} is not supported; only orthogonal maps are`);
        if (S.bool(map, 'infinite') === true) throw new LoomTilemapError('infinite maps are not supported; disable Infinite in the map properties');
        this.width = S.requiredInt(map, 'width', new ClosedRange(1, LoomTilemap.maxSide));
        this.height = S.requiredInt(map, 'height', new ClosedRange(1, LoomTilemap.maxSide));
        if (!(this.width * this.height <= LoomTilemap.maxCells)) throw new LoomTilemapError(`map has ${this.width * this.height} cells, limit ${LoomTilemap.maxCells}`);
        this.tileWidth = S.requiredInt(map, 'tilewidth', new ClosedRange(1, LoomTiled.maxPixelSize));
        this.tileHeight = S.requiredInt(map, 'tileheight', new ClosedRange(1, LoomTiled.maxPixelSize));

        const tilesetEntries = S.array(map, 'tilesets') ?? [];
        if (!(tilesetEntries.length <= LoomTilemap.maxTilesets)) throw new LoomTilemapError(`map has ${tilesetEntries.length} tilesets, limit ${LoomTilemap.maxTilesets}`);
        const tilesets = [];
        for (const entry of tilesetEntries) {
            if (!isObject(entry)) throw new LoomTilemapError('tileset must be an object');
            const tileset = this.parseTileset(entry);
            if (tilesets.some(t => t.firstGid === tileset.firstGid)) throw new LoomTilemapError(`two tilesets share firstgid ${tileset.firstGid}`);
            tilesets.push(tileset);
        }

        const layerEntries = S.array(map, 'layers') ?? [];
        this.parseLayers(layerEntries, 1, '', { x: 0, y: 0 }, true, 1, { x: 1, y: 1 }, null);
        if (!this.layers.some(layer => layer.collides)) {
            this.layers.forEach((layer, index) => { if (!this.explicitCollides[index]) layer.collides = true; });
        }
        return new LoomTilemap(this.width, this.height, this.tileWidth, this.tileHeight, tilesets, this.layers, this.objects);
    }

    parseLayers(entries, depth, prefix, offset, visible, opacity, parallax, inheritedCollides) {
        const S = LoomTiledParser;
        if (!(depth <= LoomTiled.maxGroupDepth)) throw new LoomTilemapError(`layer groups nest deeper than ${LoomTiled.maxGroupDepth}`);
        for (const entry of entries) {
            if (!isObject(entry)) throw new LoomTilemapError('layer must be an object');
            const layer = entry;
            const type = S.string(layer, 'type');
            if (type === null) throw new LoomTilemapError('layer has no type');
            const name = S.string(layer, 'name') ?? '';
            const fullName = prefix.length === 0 ? name : prefix + '/' + name;
            const offsetX = S.float(layer, 'offsetx') ?? 0;
            const offsetY = S.float(layer, 'offsety') ?? 0;
            const ownVisible = S.bool(layer, 'visible') ?? true;
            const ownOpacity = S.float(layer, 'opacity') ?? 1;
            const parallaxX = S.float(layer, 'parallaxx') ?? 1;
            const parallaxY = S.float(layer, 'parallaxy') ?? 1;
            const layerOffset = { x: f(offset.x + offsetX), y: f(offset.y + offsetY) };
            const layerVisible = visible && ownVisible;
            const layerOpacity = f(opacity * smax(0, smin(1, ownOpacity)));
            const layerParallax = { x: f(parallax.x * parallaxX), y: f(parallax.y * parallaxY) };
            if (!(Math.abs(layerParallax.x) <= f(LoomTiled.maxCoordinate) && Math.abs(layerParallax.y) <= f(LoomTiled.maxCoordinate))) {
                throw new LoomTilemapError(`Combined parallax exceeds the coordinate range for layer ${fullName}`);
            }
            const properties = S.properties(layer);
            const collides = S.boolValue(properties.get('collides'), 'collides') ?? inheritedCollides;
            switch (type) {
                case 'tilelayer': {
                    if (own(layer, 'chunks') !== undefined) throw new LoomTilemapError('infinite maps are not supported; disable Infinite in the map properties');
                    if (!(this.layers.length < LoomTilemap.maxLayers)) throw new LoomTilemapError(`map has more than ${LoomTilemap.maxLayers} tile layers`);
                    const layerWidth = S.int(layer, 'width', new ClosedRange(1, LoomTilemap.maxSide)) ?? this.width;
                    const layerHeight = S.int(layer, 'height', new ClosedRange(1, LoomTilemap.maxSide)) ?? this.height;
                    const cells = layerWidth * layerHeight;
                    if (!(this.totalCells + cells <= LoomTilemap.maxCells)) throw new LoomTilemapError(`tile layers have more than ${LoomTilemap.maxCells} cells in total`);
                    this.totalCells += cells;
                    const gids = S.gids(layer, cells);
                    this.layers.push(new LoomTileLayer(fullName, layerWidth, layerHeight, gids, layerVisible, layerOpacity, collides ?? false, layerOffset, layerParallax));
                    this.explicitCollides.push(collides !== null);
                    break;
                }
                case 'group': {
                    const children = S.array(layer, 'layers') ?? [];
                    this.parseLayers(children, depth + 1, fullName, layerOffset, layerVisible, layerOpacity, layerParallax, collides);
                    break;
                }
                case 'objectgroup': {
                    for (const item of S.array(layer, 'objects') ?? []) {
                        if (!isObject(item)) throw new LoomTilemapError('object must be an object');
                        if (!(this.objects.length < LoomTilemap.maxObjects)) throw new LoomTilemapError(`map has more than ${LoomTilemap.maxObjects} objects`);
                        const parsed = S.mapObject(item);
                        parsed.x = f(parsed.x + layerOffset.x);
                        parsed.y = f(parsed.y + layerOffset.y);
                        this.objects.push(parsed);
                    }
                    break;
                }
                default:
                    continue;
            }
        }
    }

    parseTileset(entry) {
        const S = LoomTiledParser;
        const source = own(entry, 'source');
        if (source !== undefined && this.resources === null) {
            const name = typeof source === 'string' ? S.lastPathComponent(source) : '?';
            throw new LoomTilemapError(`external tileset ${prefix(name, LoomTiled.maxString)}; embed it in the map`);
        }
        const firstGid = S.requiredInt(entry, 'firstgid', new ClosedRange(1, LoomTilemap.gidMask), this.resources !== null);
        const resources = this.resources;
        if (resources === null || own(entry, 'source') === undefined) {
            return this.tileset(entry, firstGid, resources?.mapPath ?? null);
        }
        const sourcePath = Object.keys(entry).length === 2 ? S.string(entry, 'source') : null;
        if (sourcePath === null) {
            throw new LoomTilemapError('external tileset reference must contain only firstgid and source');
        }
        const path = TiledResources.resolve(sourcePath, resources.mapPath);
        try {
            const remaining = { value: this.remainingBytes };
            let object;
            try {
                object = resources.load(path, remaining);
            } finally {
                this.remainingBytes = remaining.value;
            }
            return this.tileset(object, firstGid, path);
        } catch (error) {
            if (error instanceof LoomTilemapError) throw new LoomTilemapError(`external tileset ${path}: ${error.description}`);
            throw error;
        }
    }

    tileset(object, firstGid, path) {
        const S = LoomTiledParser;
        const field = (key, range) => S.int(object, key, range, this.resources !== null);

        const width = field('tilewidth', new ClosedRange(1, LoomTiled.maxPixelSize)) ?? this.tileWidth;
        const height = field('tileheight', new ClosedRange(1, LoomTiled.maxPixelSize)) ?? this.tileHeight;
        const margin = field('margin', new ClosedRange(0, LoomTiled.maxPixelSize)) ?? 0;
        const spacing = field('spacing', new ClosedRange(0, LoomTiled.maxPixelSize)) ?? 0;
        const imageWidth = field('imagewidth', new ClosedRange(0, LoomTiled.maxImageSize)) ?? 0;
        const imageHeight = field('imageheight', new ClosedRange(0, LoomTiled.maxImageSize)) ?? 0;
        const reference = S.string(object, 'image');
        const image = reference === null ? '' : (path === null ? S.lastPathComponent(reference) : TiledResources.resolve(reference, path));
        const fittedColumns = imageWidth > 0 ? Math.max(0, Math.trunc((imageWidth - 2 * margin + spacing) / (width + spacing))) : 0;
        const fittedRows = imageHeight > 0 ? Math.max(0, Math.trunc((imageHeight - 2 * margin + spacing) / (height + spacing))) : 0;
        const columns = field('columns', new ClosedRange(0, LoomTiled.maxImageSize)) ?? fittedColumns;
        const tileCount = field('tilecount', new ClosedRange(0, LoomTilemap.maxCells)) ?? columns * fittedRows;
        if (!(tileCount <= LoomTilemap.maxCells && firstGid + tileCount <= LoomTilemap.gidMask + 1)) throw new LoomTilemapError(`tileset at firstgid ${firstGid} has too many tiles`);

        const tiles = new Map();
        const entries = S.array(object, 'tiles') ?? [];
        if (!(entries.length <= LoomTiled.maxTileEntries)) throw new LoomTilemapError(`tileset has more than ${LoomTiled.maxTileEntries} tile entries`);
        const seenIDs = new Set();
        for (const entry of entries) {
            if (!isObject(entry)) throw new LoomTilemapError('tile entry must be an object');
            const tile = entry;
            const id = S.requiredInt(tile, 'id', new ClosedRange(0, LoomTilemap.maxCells), this.resources !== null);
            if (this.resources !== null) {
                if (!(firstGid + id <= LoomTilemap.gidMask)) throw new LoomTilemapError(`tile id ${id} exceeds the gid range`);
                if (seenIDs.has(id)) throw new LoomTilemapError(`duplicate tile id ${id}`);
                seenIDs.add(id);
                if (own(tile, 'image') !== undefined) throw new LoomTilemapError('per-tile images are not supported; use an atlas');
            }
            if (!(tileCount === 0 || id < tileCount)) throw new LoomTilemapError(`tile id ${id} is outside the tileset (${tileCount} tiles)`);
            const info = S.tileInfo(tile, width, height);
            if (info !== null) tiles.set(id, info);
        }
        return new LoomTileset(firstGid, image, imageWidth, imageHeight, width, height, columns, tileCount, margin, spacing, tiles);
    }

    static tileInfo(tile, tileWidth, tileHeight) {
        const S = LoomTiledParser;
        const properties = S.properties(tile);
        let collision = null;
        if (properties.has('collision')) {
            const value = properties.get('collision');
            if (typeof value !== 'string') throw new LoomTilemapError('tile property collision must be a string');
            const parsed = S.collisionNamed(value);
            if (parsed === null) throw new LoomTilemapError(`unknown collision ${value}`);
            collision = parsed;
        } else if (S.boolValue(properties.get('solid'), 'solid') === true) {
            collision = LoomTileCollision.solid;
        } else if (S.boolValue(properties.has('oneWay') ? properties.get('oneWay') : properties.get('oneway'), 'oneWay') === true) {
            collision = LoomTileCollision.oneWay;
        } else {
            const kind = S.typeName(tile);
            const parsed = kind === null ? null : S.collisionNamed(kind);
            if (parsed !== null) collision = parsed;
        }
        let trigger = null;
        if (properties.has('trigger')) {
            const value = properties.get('trigger');
            if (typeof value !== 'string') throw new LoomTilemapError('tile property trigger must be a string');
            trigger = value.length === 0 ? null : value;
        }
        let shapes = [];
        const group = own(tile, 'objectgroup');
        if (group !== undefined) {
            if (!isObject(group)) throw new LoomTilemapError('tile objectgroup must be an object');
            const items = S.array(group, 'objects') ?? [];
            if (!(items.length <= LoomTiled.maxProperties)) throw new LoomTilemapError(`tile has more than ${LoomTiled.maxProperties} collision objects`);
            const preserveConcavity = S.boolValue(properties.get('preserveConcavity'), 'preserveConcavity') ?? false;
            const scale = { x: 1 / tileWidth, y: 1 / tileHeight };
            let splitsShapes = preserveConcavity;
            for (const item of items) {
                if (!isObject(item)) throw new LoomTilemapError('tile collision object must be an object');
                const pieces = S.shapesOf(item, scale, preserveConcavity);
                shapes = shapes.concat(pieces);
                splitsShapes = splitsShapes || pieces.length > 1;
                if (!(!splitsShapes || shapes.length <= LoomTiled.maxTileShapes)) {
                    throw new LoomTilemapError(`tile collision needs more than ${LoomTiled.maxTileShapes} convex shapes; simplify its objects`);
                }
            }
        }
        if (collision === null && shapes.length !== 0) collision = LoomTileCollision.custom;
        const info = new LoomTileInfo(collision ?? LoomTileCollision.none, shapes, trigger);
        return info.equals(new LoomTileInfo()) ? null : info;
    }

    static shapesOf(object, scale, preserveConcavity) {
        const S = LoomTiledParser;
        const origin = { x: S.float(object, 'x') ?? 0, y: S.float(object, 'y') ?? 0 };
        let points = [];
        const isPoint = S.bool(object, 'point') ?? false;
        const isEllipse = S.bool(object, 'ellipse') ?? false;
        const polygon = S.array(object, 'polygon');
        if (polygon !== null) {
            if (!(polygon.length <= LoomTiled.maxShapePoints)) throw new LoomTilemapError(`collision polygon has more than ${LoomTiled.maxShapePoints} points`);
            for (const entry of polygon) {
                if (!isObject(entry)) throw new LoomTilemapError('polygon point must be an object');
                const x = S.float(entry, 'x') ?? 0;
                const y = S.float(entry, 'y') ?? 0;
                points.push({ x, y });
            }
        } else if (own(object, 'polyline') !== undefined || own(object, 'text') !== undefined || isPoint) {
            return [];
        } else {
            const width = S.float(object, 'width') ?? 0;
            const height = S.float(object, 'height') ?? 0;
            if (!(width > 0 && height > 0)) return [];
            if (isEllipse) {
                const center = { x: width / 2, y: height / 2 };
                const n = LoomTiled.maxShapeVertices;
                points = [];
                for (let corner = 0; corner < n; corner++) {
                    const angle = 2 * Math.PI * corner / n;
                    points.push({ x: center.x + center.x * Math.cos(angle), y: center.y + center.y * Math.sin(angle) });
                }
            } else {
                points = [{ x: 0, y: 0 }, { x: width, y: 0 }, { x: width, y: height }, { x: 0, y: height }];
            }
        }
        const rotation = (S.float(object, 'rotation') ?? 0) % 360;
        const angle = rotation * Math.PI / 180;
        const c = Math.abs(rotation) === 90 || Math.abs(rotation) === 270 ? 0 : Math.cos(angle);
        const s = Math.abs(rotation) === 180 ? 0 : Math.sin(angle);
        const transform = p => ({
            x: (origin.x + (c * p.x - s * p.y)) * scale.x,
            y: (origin.y + (s * p.x + c * p.y)) * scale.y,
        });
        if (preserveConcavity || isEllipse) return TiledCollision.polygons(points, transform);
        let normalized = points.map(p => { const t = transform(p); return { x: f(t.x), y: f(t.y) }; });
        if (normalized.some(p => p.x < 0 || p.y < 0 || p.x > 1 || p.y > 1)) {
            const outline = S.convexHull(normalized, normalized.length);
            normalized = TiledCollision.clip(outline.map(p => ({ x: p.x, y: p.y }))).map(p => ({ x: f(p.x), y: f(p.y) }));
        }
        const hull = S.convexHull(normalized, LoomTiled.maxShapeVertices);
        return hull.length >= 3 ? [new LoomTilePolygon(hull)] : [];
    }

    static convexHull(input, maxVertices) {
        const sorted = input.slice().sort((a, b) => {
            const less = (p, q) => (p.x !== q.x ? p.x < q.x : p.y < q.y);
            return less(a, b) ? -1 : less(b, a) ? 1 : 0;
        });
        if (!(sorted.length >= 3)) return [];
        const cross = (o, a, b) => f(f(f(a.x - o.x) * f(b.y - o.y)) - f(f(a.y - o.y) * f(b.x - o.x)));
        const epsilon = f(1e-7);
        const hull = [];
        for (const point of sorted) {
            while (hull.length >= 2 && cross(hull[hull.length - 2], hull[hull.length - 1], point) <= epsilon) hull.pop();
            hull.push(point);
        }
        const lowerCount = hull.length + 1;
        for (const point of sorted.slice().reverse().slice(1)) {
            while (hull.length >= lowerCount && cross(hull[hull.length - 2], hull[hull.length - 1], point) <= epsilon) hull.pop();
            hull.push(point);
        }
        hull.pop();
        if (!(hull.length >= 3)) return [];
        while (hull.length > maxVertices) {
            let shortest = 0;
            let shortestLength = Infinity;
            for (let index = 0; index < hull.length; index++) {
                const next = hull[(index + 1) % hull.length], here = hull[index];
                const dx = f(next.x - here.x), dy = f(next.y - here.y);
                const length = f(f(dx * dx) + f(dy * dy));
                if (length < shortestLength) {
                    shortestLength = length;
                    shortest = index;
                }
            }
            hull.splice((shortest + 1) % hull.length, 1);
        }
        return hull;
    }

    static collisionNamed(name) {
        switch (name.toLowerCase()) {
            case 'none': return LoomTileCollision.none;
            case 'solid': return LoomTileCollision.solid;
            case 'oneway': case 'one-way': case 'one_way': return LoomTileCollision.oneWay;
            case 'sloperight': case 'slope-right': case 'slope_right': case '/': return LoomTileCollision.slopeRight;
            case 'slopeleft': case 'slope-left': case 'slope_left': case '\\': return LoomTileCollision.slopeLeft;
            case 'custom': return LoomTileCollision.custom;
            default: return null;
        }
    }

    static typeName(object) {
        const type = LoomTiledParser.string(object, 'type');
        if (type !== null && type.length !== 0) return type;
        return LoomTiledParser.string(object, 'class');
    }

    static mapObject(object) {
        const S = LoomTiledParser;
        const id = S.int(object, 'id', new ClosedRange(0, 2147483647)) ?? 0;
        const name = S.string(object, 'name') ?? '';
        const type = S.typeName(object) ?? '';
        const x = S.float(object, 'x') ?? 0;
        let y = S.float(object, 'y') ?? 0;
        const width = smax(0, S.float(object, 'width') ?? 0);
        const height = smax(0, S.float(object, 'height') ?? 0);
        const gid = own(object, 'gid');
        if (gid !== undefined) {
            if (S.number(gid) === null) throw new LoomTilemapError('object gid must be a number');
            y = f(y - height);
        }
        const properties = new Map();
        for (const [key, value] of S.properties(object)) {
            const text = S.propertyText(value);
            if (text !== null) properties.set(key, text);
        }
        return new LoomMapObject(id, name, type, x, y, width, height, properties);
    }

    static propertyText(value) {
        if (typeof value === 'string') return value;
        if (!isNSNumber(value)) return null;
        if (typeof value === 'boolean') return value ? 'true' : 'false';
        const double = value;
        if (!Number.isFinite(double)) return null;
        if (double === Math.round(double) && Math.abs(double) < 1e15) return String(Math.trunc(double) + 0);
        return doubleText(double);
    }

    static gids(layer, count) {
        const S = LoomTiledParser;
        const data = own(layer, 'data');
        if (data === undefined) throw new LoomTilemapError('tile layer has no data');
        const encoding = S.string(layer, 'encoding') ?? 'csv';
        if (encoding === 'csv') {
            if (!Array.isArray(data)) throw new LoomTilemapError('tile layer data must be an array');
            if (data.length !== count) throw new LoomTilemapError(`tile layer data has ${data.length} cells, expected ${count}`);
            const gids = new Array(count).fill(0);
            data.forEach((value, index) => {
                const number = S.number(value);
                if (number === null || !(number >= 0) || !(number <= 4294967295) || number !== Math.round(number)) throw new LoomTilemapError('tile layer data holds an invalid gid');
                gids[index] = number;
            });
            return gids;
        }
        if (encoding !== 'base64') throw new LoomTilemapError(`tile layer encoding ${encoding} is not supported`);
        if (typeof data !== 'string') throw new LoomTilemapError('base64 tile layer data must be a string');
        const bytes = foundationBase64Decode(data, true);
        if (bytes === null) throw new LoomTilemapError('tile layer data is not valid base64');
        const compression = S.string(layer, 'compression') ?? '';
        const expected = count * 4;
        let raw;
        switch (compression) {
            case '':
                raw = bytes;
                break;
            case 'zlib': case 'gzip':
                raw = Uint8Array.from(S.inflateLayer(bytes, expected, compression === 'gzip'));
                break;
            case 'zstd':
                throw new LoomTilemapError(`${compression} compression is not supported; use zlib, gzip or uncompressed base64`);
            default:
                throw new LoomTilemapError(`compression ${compression} is not supported`);
        }
        if (raw.length !== expected) throw new LoomTilemapError(`tile layer data has ${raw.length} bytes, expected ${expected}`);
        return LoomWireBytes.words32(raw, new Range(0, raw.length));
    }

    static inflateLayer(data, expected, gzip) {
        if (!gzip) return LoomTiledParser.inflateZlib(data, expected);
        const decoded = expected <= LoomTilemap.maxCells * 4 ? TiledCompression.gunzip(data, expected) : null;
        if (decoded === null) throw new LoomTilemapError(`invalid gzip tile layer or incorrect size, expected ${expected} bytes`);
        return decoded;
    }

    static inflateZlib(data, expected) {
        if (!(data.length > 6)) throw new LoomTilemapError('zlib data is truncated');
        const cmf = data[0];
        const flg = data[1];
        if (!((cmf & 0x0f) === 8 && (cmf * 256 + flg) % 31 === 0 && (flg & 0x20) === 0)) throw new LoomTilemapError('zlib header is invalid');
        const output = TiledCompression.inflate(data, expected);
        if (output === null) throw new LoomTilemapError(`zlib data does not inflate to ${expected} bytes`);
        return output;
    }

    static properties(object) {
        const S = LoomTiledParser;
        const raw = own(object, 'properties');
        if (raw === undefined) return new Map();
        const result = new Map();
        if (Array.isArray(raw)) {
            if (!(raw.length <= LoomTiled.maxProperties)) throw new LoomTilemapError(`more than ${LoomTiled.maxProperties} properties`);
            for (const entry of raw) {
                const name = isObject(entry) ? S.string(entry, 'name') : null;
                if (name === null) throw new LoomTilemapError('property must have a name');
                const value = own(entry, 'value');
                if (value !== undefined) {
                    if (typeof value === 'string' && utf8Count(value) > LoomTiled.maxString) throw new LoomTilemapError(`property ${name} is longer than ${LoomTiled.maxString} bytes`);
                    result.set(name, value);
                }
            }
        } else if (isObject(raw)) {
            const entries = Object.entries(raw);
            if (!(entries.length <= LoomTiled.maxProperties)) throw new LoomTilemapError(`more than ${LoomTiled.maxProperties} properties`);
            for (const [name, value] of entries) {
                if (!(utf8Count(name) <= LoomTiled.maxString)) throw new LoomTilemapError(`property name is longer than ${LoomTiled.maxString} bytes`);
                if (typeof value === 'string' && utf8Count(value) > LoomTiled.maxString) throw new LoomTilemapError(`property ${name} is longer than ${LoomTiled.maxString} bytes`);
                result.set(name, value);
            }
        } else {
            throw new LoomTilemapError('properties must be an array');
        }
        return result;
    }

    static lastPathComponent(path) {
        const parts = [];
        let current = '';
        for (const ch of characters(path)) {
            if (ch === '/' || ch === '\\') {
                if (current.length !== 0) parts.push(current);
                current = '';
            } else {
                current += ch;
            }
        }
        if (current.length !== 0) parts.push(current);
        const component = parts.length === 0 ? '' : parts[parts.length - 1];
        return component === '.' || component === '..' ? '' : component;
    }

    static number(value) {
        if (typeof value !== 'number') return null;
        return Number.isFinite(value) ? value : null;
    }

    static string(object, key) {
        const value = own(object, key);
        if (value === undefined || value === null) return null;
        if (typeof value !== 'string') throw new LoomTilemapError(`${key} must be a string`);
        if (!(utf8Count(value) <= LoomTiled.maxString)) throw new LoomTilemapError(`${key} is longer than ${LoomTiled.maxString} bytes`);
        return value;
    }

    static array(object, key) {
        const value = own(object, key);
        if (value === undefined || value === null) return null;
        if (!Array.isArray(value)) throw new LoomTilemapError(`${key} must be an array`);
        return value;
    }

    static bool(object, key) {
        const value = own(object, key);
        if (value === undefined || value === null) return null;
        return LoomTiledParser.boolValue(value, key);
    }

    static boolValue(value, key) {
        if (value === undefined) return null;
        if (isNSNumber(value)) return nsBoolValue(value);
        if (typeof value === 'string') {
            if (value === 'true') return true;
            if (value === 'false') return false;
        }
        throw new LoomTilemapError(`${key} must be a bool`);
    }

    static float(object, key) {
        const value = own(object, key);
        if (value === undefined || value === null) return null;
        const double = LoomTiledParser.number(value);
        if (double === null || !(Math.abs(double) <= LoomTiled.maxCoordinate)) throw new LoomTilemapError(`${key} must be a finite number within ±${Math.trunc(LoomTiled.maxCoordinate)}`);
        return f(double);
    }

    static int(object, key, range, strict = false) {
        const value = own(object, key);
        if (value === undefined || (!strict && value === null)) return null;
        const double = LoomTiledParser.number(value);
        if (double === null || !(double >= range.lowerBound) || !(double <= range.upperBound)) {
            throw new LoomTilemapError(`${key} must be a number in ${range.lowerBound}...${range.upperBound}`);
        }
        if (!(!strict || double === Math.round(double))) throw new LoomTilemapError(`${key} must be an integer`);
        return Math.trunc(double) + 0;
    }

    static requiredInt(object, key, range, strict = false) {
        const value = LoomTiledParser.int(object, key, range, strict);
        if (value === null) throw new LoomTilemapError(`${key} is missing`);
        return value;
    }
}
