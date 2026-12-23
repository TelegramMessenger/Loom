import { LoomTilemap, LoomTileCodeTable, LoomTileCollision, LoomTileFlip } from './Tilemap.js';

const f = Math.fround;

export class LoomTileRect {
    constructor(x, y, width, height) {
        this.x = x;
        this.y = y;
        this.width = width;
        this.height = height;
    }
    clone() { return new LoomTileRect(this.x, this.y, this.width, this.height); }
    equals(o) { return o instanceof LoomTileRect && o.x === this.x && o.y === this.y && o.width === this.width && o.height === this.height; }
}

function pointsEqual(a, b) {
    return a.length === b.length && a.every((p, i) => p.x === b[i].x && p.y === b[i].y);
}

export class LoomTileColliders {
    constructor(solids = [], oneWays = [], polygons = [], triggers = [], tileCount = 0) {
        this.solids = solids;
        this.oneWays = oneWays;
        this.polygons = polygons;
        this.triggers = triggers;
        this.tileCount = tileCount;
    }

    clone() {
        return new LoomTileColliders(this.solids.map(r => r.clone()), this.oneWays.map(r => r.clone()),
            this.polygons.map(p => p.map(v => ({ x: v.x, y: v.y }))), this.triggers.map(t => ({ name: t.name, rect: t.rect.clone() })), this.tileCount);
    }

    equals(o) {
        if (!(o instanceof LoomTileColliders)) return false;
        if (!(this.solids.length === o.solids.length && this.solids.every((r, i) => r.equals(o.solids[i]))
            && this.oneWays.length === o.oneWays.length && this.oneWays.every((r, i) => r.equals(o.oneWays[i]))
            && this.polygons.length === o.polygons.length && this.polygons.every((p, i) => pointsEqual(p, o.polygons[i]))
            && this.tileCount === o.tileCount && this.triggers.length === o.triggers.length)) return false;
        for (let i = 0; i < this.triggers.length; i++) {
            const left = this.triggers[i], right = o.triggers[i];
            if (left.name !== right.name || !left.rect.equals(right.rect)) return false;
        }
        return true;
    }
}

function takeRect(labels, label, width, height, x, y, left, top) {
    const row = y * width;
    let end = x + 1;
    while (end < width && labels[row + end] === label) end += 1;
    let bottom = y + 1;
    extend: while (bottom < height) {
        const below = bottom * width;
        let i = x;
        while (i < end) {
            if (labels[below + i] !== label) break extend;
            i += 1;
        }
        i = x;
        while (i < end) {
            labels[below + i] = 0;
            i += 1;
        }
        bottom += 1;
    }
    return new LoomTileRect(left + x, top + y, end - x, bottom - y);
}

export function install() {
    Object.defineProperty(LoomTilemap, 'slopeRightTriangle', { configurable: true, get: () => [{ x: 0, y: 1 }, { x: 1, y: 0 }, { x: 1, y: 1 }] });
    Object.defineProperty(LoomTilemap, 'slopeLeftTriangle', { configurable: true, get: () => [{ x: 0, y: 0 }, { x: 1, y: 1 }, { x: 0, y: 1 }] });

    LoomTilemap.clippedEnd = function clippedEnd(start, length, limit) {
        const sum = start + Math.max(0, length);
        return !Number.isSafeInteger(sum) ? limit : Math.min(limit, sum);
    };

    LoomTilemap.signedArea = function signedArea(points) {
        if (points.length === 0) return 0;
        const origin = points[0], last = points[points.length - 1];
        let area = 0;
        let previous = { x: f(last.x - origin.x), y: f(last.y - origin.y) };
        for (const point of points) {
            const relative = { x: f(point.x - origin.x), y: f(point.y - origin.y) };
            area = f(area + f(f(previous.x * relative.y) - f(relative.x * previous.y)));
            previous = relative;
        }
        return f(area * 0.5);
    };

    Object.assign(LoomTilemap.prototype, {
        colliders() {
            return this.colliders$region(new LoomTileRect(0, 0, this.width, this.height));
        },

        colliders$region(region) {
            return this.colliders$region$codeTable(region, null);
        },

        colliders$region$codeTable(region, codeTable) {
            const result = new LoomTileColliders();
            if (LoomTilemap.cellCount(this.width, this.height) === null || !(this.layers.length <= LoomTilemap.maxLayers)
                || !(this.tilesets.length <= LoomTilemap.maxTilesets)) return result;
            const left = Math.max(0, region.x);
            const top = Math.max(0, region.y);
            const right = LoomTilemap.clippedEnd(region.x, region.width, this.width);
            const bottom = LoomTilemap.clippedEnd(region.y, region.height, this.height);
            if (!(right > left && bottom > top)) return result;
            const regionWidth = right - left;
            const regionHeight = bottom - top;
            const count = regionWidth * regionHeight;
            const table = codeTable ?? new LoomTileCodeTable(this, count);
            if (table.isEmpty) return result;
            const collisions = new Array(count).fill(0);
            const winners = new Array(count).fill(0);
            const triggers = new Array(count).fill(0);
            let firstLayer = true;

            for (const layer of this.layers) {
                const columnEnd = Math.min(layer.width, right);
                const rowEnd = Math.min(layer.height, bottom);
                if (!(columnEnd > left && rowEnd > top && layer.hasValidExtent)) continue;
                const layerWidth = layer.width;
                const collisionMask = layer.collides ? LoomTileCodeTable.collisionBits : 0;
                const gids = layer.gids;
                let y = top;
                while (y < rowEnd) {
                    const source = y * layerWidth;
                    const target = (y - top) * regionWidth - left;
                    y += 1;
                    let x = left;
                    while (x < columnEnd) {
                        const gid = gids[source + x];
                        const cell = target + x;
                        x += 1;
                        const code = table.lookup((gid & LoomTilemap.gidMask) >>> 0);
                        const trigger = code >>> 8;
                        const collision = (code & collisionMask) >>> 0;
                        if (firstLayer || triggers[cell] === 0) triggers[cell] = trigger;
                        if (firstLayer || (collision & LoomTileCodeTable.strengthBits) > (collisions[cell] & LoomTileCodeTable.strengthBits)) {
                            collisions[cell] = collision;
                            winners[cell] = gid;
                        }
                    }
                }
                firstLayer = false;
            }

            const solid = LoomTileCodeTable.code(LoomTileCollision.solid);
            const oneWay = LoomTileCodeTable.code(LoomTileCollision.oneWay);
            const slopeRight = LoomTileCodeTable.code(LoomTileCollision.slopeRight);
            const slopeLeft = LoomTileCodeTable.code(LoomTileCollision.slopeLeft);
            const custom = LoomTileCodeTable.code(LoomTileCollision.custom);
            let tileCount = 0;
            let y = 0;
            while (y < regionHeight) {
                const row = y * regionWidth;
                let x = 0;
                while (x < regionWidth) {
                    const value = collisions[row + x];
                    if (value === 0) {
                        x += 1;
                        continue;
                    }
                    if (value === solid) {
                        const rect = takeRect(collisions, solid, regionWidth, regionHeight, x, y, left, top);
                        result.solids.push(rect);
                        tileCount += rect.width * rect.height;
                        x += rect.width;
                        continue;
                    }
                    if (value === oneWay) {
                        let end = x + 1;
                        while (end < regionWidth && collisions[row + end] === oneWay) end += 1;
                        result.oneWays.push(new LoomTileRect(left + x, top + y, end - x, 1));
                        tileCount += end - x;
                        x = end;
                        continue;
                    }
                    tileCount += 1;
                    const gid = winners[row + x];
                    if (value === slopeRight || value === slopeLeft) {
                        this.appendPolygon(value === slopeRight ? LoomTilemap.slopeRightTriangle : LoomTilemap.slopeLeftTriangle, gid, left + x, top + y, result.polygons);
                    } else if (value === custom) {
                        const info = this.info(gid);
                        if (info !== null) {
                            for (const shape of info.shapes) {
                                if (shape.points.length >= 3 && shape.points.length <= 8) this.appendPolygon(shape.points, gid, left + x, top + y, result.polygons);
                            }
                        }
                    }
                    x += 1;
                }
                y += 1;
            }
            result.tileCount = tileCount;

            if (table.triggerNames.length !== 0) {
                for (let y = 0; y < regionHeight; y++) {
                    let x = 0;
                    while (x < regionWidth) {
                        const label = triggers[y * regionWidth + x];
                        if (label === 0) { x += 1; continue; }
                        const rect = takeRect(triggers, label, regionWidth, regionHeight, x, y, left, top);
                        x += rect.width;
                        result.triggers.push({ name: table.triggerNames[label - 1], rect });
                    }
                }
            }
            return result;
        },

        appendPolygon(points, gid, x, y, polygons) {
            const flip = new LoomTileFlip(gid);
            let sx = 1, sy = 1;
            const found = this.tileset(gid);
            if (found !== null && this.tileWidth > 0 && this.tileHeight > 0) {
                const tileset = this.tilesets[found.index];
                sx = f(f(Math.max(1, tileset.tileWidth)) / f(this.tileWidth));
                sy = f(f(Math.max(1, tileset.tileHeight)) / f(this.tileHeight));
            }
            const ox = f(x), oy = f(f(f(y) + 1) - sy);
            const placed = points.map(p => {
                const q = flip.apply(p);
                return { x: f(f(q.x * sx) + ox), y: f(f(q.y * sy) + oy) };
            });
            if (LoomTilemap.signedArea(placed) < 0) placed.reverse();
            polygons.push(placed);
        },
    });
}
