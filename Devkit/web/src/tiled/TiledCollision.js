import { LoomTilePolygon, LoomTilemapError } from '../game/Tilemap.js';
import { LoomTiled } from './Tiled.js';

const f = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function same(a, b) { return a.x === b.x && a.y === b.y; }
function component(p, axis) { return axis === 0 ? p.x : p.y; }

export class TiledCollision {
    static get maxCorners() { return 2 + LoomTiled.maxTileShapes * (LoomTiled.maxShapeVertices - 2); }

    static polygons(points, transform) {
        let ring = TiledCollision.simplified(points);
        if (!(ring.length >= 3)) return [];
        if (!(ring.length <= TiledCollision.maxCorners)) {
            throw new LoomTilemapError(`collision polygon has more than ${TiledCollision.maxCorners} corners; simplify it`);
        }
        TiledCollision.validate(ring);
        let area = 0.0;
        for (let i = 0; i < ring.length; i++) area = area + TiledCollision.cross({ x: 0, y: 0 }, ring[i], ring[(i + 1) % ring.length]);
        if (area < 0) ring.reverse();
        const pieces = [];
        while (!TiledCollision.convex(ring)) {
            let index = -1;
            for (let i = 0; i < ring.length; i++) if (TiledCollision.ear(ring, i)) { index = i; break; }
            if (index < 0) throw new LoomTilemapError('cannot decompose collision polygon');
            pieces.push([ring[(index + ring.length - 1) % ring.length], ring[index], ring[(index + 1) % ring.length]]);
            ring.splice(index, 1);
            ring = TiledCollision.simplified(ring);
        }
        pieces.push(ring);
        const result = [];
        while (pieces.length !== 0) {
            let piece = pieces.pop();
            let index = 0;
            while (index < pieces.length) {
                const joined = TiledCollision.merged(piece, pieces[index]);
                if (joined !== null) {
                    piece = joined;
                    pieces.splice(index, 1);
                    index = 0;
                } else {
                    index += 1;
                }
            }
            const clipped = TiledCollision.simplified(TiledCollision.clip(piece.map(transform)).map(p => ({ x: f(p.x), y: f(p.y) })));
            if (!(clipped.length >= 3)) continue;
            if (!TiledCollision.convex(clipped)) throw new LoomTilemapError('collision polygon loses precision at tile scale');
            let start = 1;
            while (start < clipped.length - 1) {
                const end = Math.min(start + LoomTiled.maxShapeVertices - 2, clipped.length - 1);
                const vertices = [clipped[0], ...clipped.slice(start, end + 1)];
                result.push(new LoomTilePolygon(vertices.map(p => ({ x: f(p.x), y: f(p.y) }))));
                start = end;
            }
        }
        return result;
    }

    static cross(a, b, c) {
        return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    }

    static simplified(points) {
        const ring = [];
        for (const p of points) if (ring.length === 0 || !same(ring[ring.length - 1], p)) ring.push(p);
        if (ring.length > 1 && same(ring[0], ring[ring.length - 1])) ring.pop();
        let i = 0;
        while (ring.length >= 3 && i < ring.length) {
            const a = ring[(i + ring.length - 1) % ring.length], b = ring[i], c = ring[(i + 1) % ring.length];
            if (TiledCollision.cross(a, b, c) === 0 && TiledCollision.between(a, b, c)) {
                ring.splice(i, 1);
                i = Math.max(0, i - 1);
            } else {
                i += 1;
            }
        }
        return ring;
    }

    static between(a, b, c) {
        return smin(a.x, c.x) <= b.x && b.x <= smax(a.x, c.x) && smin(a.y, c.y) <= b.y && b.y <= smax(a.y, c.y);
    }

    static validate(ring) {
        const n = ring.length;
        for (let i = 0; i < n; i++) {
            const a = ring[i], b = ring[(i + 1) % n];
            for (let j = 0; j < n; j++) {
                if (j === i || j === (i + 1) % n) continue;
                const c = ring[j], d = ring[(j + 1) % n];
                const touches = TiledCollision.cross(a, b, c) === 0 && TiledCollision.between(a, c, b);
                const crosses = j > i && TiledCollision.cross(a, b, c) * TiledCollision.cross(a, b, d) < 0
                    && TiledCollision.cross(c, d, a) * TiledCollision.cross(c, d, b) < 0;
                if (touches || crosses) throw new LoomTilemapError('collision polygon intersects itself');
            }
        }
    }

    static convex(ring) {
        const n = ring.length;
        for (let i = 0; i < n; i++) {
            if (!(TiledCollision.cross(ring[i], ring[(i + 1) % n], ring[(i + 2) % n]) > 0)) return false;
        }
        return true;
    }

    static ear(ring, i) {
        const n = ring.length;
        const a = ring[(i + n - 1) % n], b = ring[i], c = ring[(i + 1) % n];
        if (!(TiledCollision.cross(a, b, c) > 0)) return false;
        for (const p of ring) {
            if (same(p, a) || same(p, b) || same(p, c)) continue;
            if (TiledCollision.cross(a, b, p) >= 0 && TiledCollision.cross(b, c, p) >= 0 && TiledCollision.cross(c, a, p) >= 0) return false;
        }
        return true;
    }

    static merged(a, b) {
        for (let i = 0; i < a.length; i++) {
            const next = a[(i + 1) % a.length];
            const j = b.findIndex(p => same(p, next));
            if (j < 0 || !same(b[(j + 1) % b.length], a[i])) continue;
            const left = [], right = [];
            for (let k = 1; k < a.length; k++) left.push(a[(i + k) % a.length]);
            for (let k = 1; k < b.length; k++) right.push(b[(j + k) % b.length]);
            const joined = TiledCollision.simplified([...left, ...right]);
            if (TiledCollision.convex(joined)) return joined;
        }
        return null;
    }

    static clip(points) {
        let result = points;
        for (let axis = 0; axis <= 1; axis++) {
            for (const boundary of [0.0, 1.0]) {
                if (result.length === 0) return [];
                let previous = result[result.length - 1];
                const input = result;
                result = [];
                for (const current of input) {
                    const c = component(current, axis), p = component(previous, axis);
                    const inside = boundary === 0 ? c >= 0 : c <= 1;
                    const wasInside = boundary === 0 ? p >= 0 : p <= 1;
                    if (inside !== wasInside) {
                        const t = (boundary - p) / (c - p);
                        const cut = { x: previous.x + (current.x - previous.x) * t, y: previous.y + (current.y - previous.y) * t };
                        if (axis === 0) cut.x = boundary; else cut.y = boundary;
                        result.push(cut);
                    }
                    if (inside) result.push(current);
                    previous = current;
                }
            }
        }
        return result;
    }
}
