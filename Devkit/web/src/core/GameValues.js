import { Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { Int, ClosedRange, prefix } from './swift.js';
import { LoomPixelArt } from '../game/PixelArt.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const UINT32_MAX = 4294967295;

function bit(i) { return i < 32 ? (1 << i) >>> 0 : 0; }

function sortedEntries(map) {
    return [...map].sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
}

function propertiesRecord(properties) {
    const m = new Map();
    for (const [k, v] of properties) m.set(k, Value.string(v));
    return Value.record(new LoomRecord(m));
}

export class LoomGameValues {
    static int(v, fallback = 0, range = new ClosedRange(Int.min, Int.max)) {
        const i = v?.asInt ?? null;
        if (i === null) return fallback;
        return smin(smax(i, range.lowerBound), range.upperBound);
    }

    static float(v, fallback = 0) {
        return v?.clampedFloat$limit(1e7) ?? fallback;
    }

    static string(v) {
        return prefix(v?.asString ?? '', 256);
    }

    static layerBits(v, names, limit) {
        if (v == null) return null;
        const n = v.asDouble;
        if (n !== null && Number.isFinite(n)) return Math.trunc(smin(smax(n, 0), UINT32_MAX));
        let wanted;
        const s = v.asString;
        if (s !== null) {
            wanted = [s];
        } else {
            const l = v.asList;
            if (l === null) return null;
            wanted = [];
            for (const x of l.slice(0, 64)) {
                const name = x.asString;
                if (name !== null) wanted.push(name);
            }
        }
        let out = 0;
        for (const name of wanted) {
            const i = names.indexOf(name);
            if (i !== -1) {
                out = (out | bit(i)) >>> 0;
            } else if (names.length < limit) {
                names.push(name);
                out = (out | bit(names.length - 1)) >>> 0;
            }
        }
        return out;
    }

    static pixels$_$LoomPixelArt(art) {
        return Value.record(LoomRecord.pairs([
            ['w', Value.int(art.width)], ['h', Value.int(art.height)],
            ['palette', Value.list(art.palette.map(c => Value.int(c)))],
            ['grid', Value.string(art.encoded())],
        ]));
    }

    static pixels$_$Value(v) {
        const r = v?.asRecord ?? null;
        if (r === null) return null;
        const w = r.get('w')?.asInt ?? null, h = r.get('h')?.asInt ?? null;
        const colors = r.get('palette')?.asList ?? null, grid = r.get('grid')?.asString ?? null;
        if (w === null || h === null || colors === null || grid === null || !(colors.length <= LoomPixelArt.maxColors + 1)) return null;
        const indices = LoomPixelArt.decode(grid, w, h, colors.length);
        if (indices === null) return null;
        const truncated = c => { const m = (c.asInt ?? 0) % 4294967296; return m < 0 ? m + 4294967296 : m + 0; };
        return new LoomPixelArt(w, h, colors.map(truncated), indices);
    }

    static tilemap$_$pixels(map, pixels = new Map()) {
        const tilesets = map.tilesets.map(ts => {
            const pairs = [
                ['first', Value.int(ts.firstGid)], ['image', Value.string(ts.image)],
                ['iw', Value.int(ts.imageWidth)], ['ih', Value.int(ts.imageHeight)], ['tw', Value.int(ts.tileWidth)], ['th', Value.int(ts.tileHeight)],
                ['cols', Value.int(ts.columns)], ['count', Value.int(ts.tileCount)], ['margin', Value.int(ts.margin)], ['spacing', Value.int(ts.spacing)],
                ['tiles', Value.list(sortedEntries(ts.tiles).map(([id, info]) =>
                    Value.list([Value.int(id), Value.int(info.collision.rawValue), Value.string(info.trigger ?? ''),
                        Value.list(info.shapes.map(shape => Value.list(shape.points.flatMap(p => [Value.double(p.x), Value.double(p.y)]))))])))],
            ];
            const art = pixels.get(ts.image);
            if (art !== undefined) pairs.push(['pixels', art]);
            return Value.record(LoomRecord.pairs(pairs));
        });
        const layers = map.layers.map((l, i) => Value.record(LoomRecord.pairs([
            ['name', Value.string(l.name)], ['w', Value.int(l.width)], ['h', Value.int(l.height)], ['gids', Value.string(map.encodedGids(i))],
            ['visible', Value.bool(l.visible)], ['opacity', Value.double(l.opacity)], ['collides', Value.bool(l.collides)],
            ['ox', Value.double(l.offset.x)], ['oy', Value.double(l.offset.y)], ['px', Value.double(l.parallax.x)], ['py', Value.double(l.parallax.y)],
        ])));
        const objects = map.objects.map(o => Value.record(LoomRecord.pairs([
            ['id', Value.int(o.id)], ['name', Value.string(o.name)], ['type', Value.string(o.type)],
            ['x', Value.double(o.x)], ['y', Value.double(o.y)], ['w', Value.double(o.width)], ['h', Value.double(o.height)],
            ['props', propertiesRecord(o.properties)],
        ])));
        return Value.record(LoomRecord.pairs([
            ['w', Value.int(map.width)], ['h', Value.int(map.height)], ['tw', Value.int(map.tileWidth)], ['th', Value.int(map.tileHeight)],
            ['tilesets', Value.list(tilesets)], ['layers', Value.list(layers)], ['objects', Value.list(objects)],
        ]));
    }

    static tilemap$_(v) {
        throw new Error('LoomGameValues.tilemap(_: Value?) needs LoomGame, which is not ported');
    }

    static objects(map) {
        return Value.list(map.objects.map(o => {
            const pairs = [
                ['id', Value.int(o.id)], ['name', Value.string(o.name)], ['type', Value.string(o.type)],
                ['x', Value.double(o.x)], ['y', Value.double(o.y)], ['w', Value.double(o.width)], ['h', Value.double(o.height)],
            ];
            pairs.push(['props', propertiesRecord(o.properties)]);
            return Value.record(LoomRecord.pairs(pairs));
        }));
    }

    static spriteSheet$_$pixels(sheet, pixels) {
        const pairs = [
            ['image', Value.string(sheet.image)], ['fw', Value.int(sheet.frameWidth)], ['fh', Value.int(sheet.frameHeight)],
            ['cols', Value.int(sheet.columns)], ['margin', Value.int(sheet.margin)], ['spacing', Value.int(sheet.spacing)],
            ['clips', Value.list(sheet.clips.map(c =>
                Value.list([Value.string(c.name), Value.list(c.frames.map(f => Value.int(f))), Value.double(c.fps), Value.bool(c.loop), Value.string(c.next ?? ''),
                    Value.list(c.events.map(e => Value.list([Value.int(e.frame), Value.string(e.name)])))])))],
        ];
        if (pixels != null) pairs.push(['pixels', pixels]);
        return Value.record(LoomRecord.pairs(pairs));
    }

    static spriteSheet$_(v) {
        throw new Error('LoomGameValues.spriteSheet(_: Value?) needs LoomGame, which is not ported');
    }
}
