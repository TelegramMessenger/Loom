import { Value, K } from '../core/Value.js';
import { Prop, PropKey, PropValue } from '../core/Document.js';
import { LoomGameValues } from '../core/GameValues.js';
import { characters, characterCount, compareStrings, utf8Count, doubleText } from '../core/swift.js';
import { LoomPixelArt, LoomPixelArtError, characterKey } from '../game/PixelArt.js';
import { LoomSpriteClip, LoomSpriteEvent, LoomSpriteSheet } from '../game/Sprites.js';
import {
    LoomTileCollision, LoomTileInfo, LoomTileLayer, LoomTileset, LoomTilemap, LoomTilemapError, LoomMapObject,
} from '../game/Tilemap.js';
import { LoomTiled } from '../tiled/Tiled.js';
import { ExprAST } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

const sorted = set => [...set].sort(compareStrings);

const WHITESPACES_AND_NEWLINES = '\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000';
const WHITESPACES = '\t \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000';
const TRIM_ALL = new RegExp(`^[${WHITESPACES_AND_NEWLINES}]+|[${WHITESPACES_AND_NEWLINES}]+$`, 'gu');
const ONLY_WHITESPACES = new RegExp(`^[${WHITESPACES}]*$`, 'u');

function parseInt32(text) {
    if (!/^[+-]?[0-9]+$/.test(text)) return null;
    const n = Number(text);
    return n >= -2147483648 && n <= 2147483647 ? n + 0 : null;
}

function valueDescription(v, nested = false) {
    const prefix = nested ? 'LoomCore.Value.' : '';
    switch (v.k) {
        case K.null: return `${prefix}null`;
        case K.bool: return `${prefix}bool(${v.v})`;
        case K.int: return `${prefix}int(${v.v})`;
        case K.double: return `${prefix}double(${doubleText(v.v)})`;
        case K.string: return `${prefix}string(${stringDebugDescription(v.v)})`;
        case K.list: return `${prefix}list([${v.v.map(x => valueDescription(x, true)).join(', ')}])`;
        default:
            return `${prefix}${v.kindName}(…)`;
    }
}

function stringDebugDescription(s) {
    let out = '"';
    for (const ch of s) {
        const c = ch.codePointAt(0);
        switch (ch) {
            case '\0': out += '\\0'; break;
            case '\t': out += '\\t'; break;
            case '\n': out += '\\n'; break;
            case '\r': out += '\\r'; break;
            case '"': out += '\\"'; break;
            case "'": out += "\\'"; break;
            case '\\': out += '\\\\'; break;
            default: out += c < 0x20 || c === 0x7f ? `\\u{${c.toString(16)}}` : ch;
        }
    }
    return out + '"';
}

function errorDescription(error) {
    if (error != null && typeof error === 'object' && 'description' in error) return String(error.description);
    return String(error?.message ?? error);
}

function hasPrefixCharacter(s, c) { return characters(s)[0] === c; }

const codegenGame = {
    validateCamera2D(e, loc) {
        const usage = 'camera is .follow("id", smoothing:, deadZone:, lookAhead:, bounds:, zoom:) or .fixed(at: [x, y], zoom:)';
        switch (e.$) {
            case 'enumCase':
                if (!Codegen.camera2DKinds.has(e._0)) throw this.error(usage, loc);
                break;
            case 'record': {
                const values = e._0;
                const c = values.find(v => v[0] === 'case');
                if (c === undefined || !(c[1].$ === 'literal' && c[1]._0.k === K.string)) return;
                const kind = c[1]._0.v;
                if (!Codegen.camera2DKinds.has(kind)) throw this.error(usage, loc);
                for (const [label] of values) {
                    if (label !== 'case' && label !== '_0' && !Codegen.camera2DLabels.has(label)) {
                        throw this.unknownArgumentError('camera', label, Codegen.camera2DLabels, loc);
                    }
                }
                break;
            }
            default:
                return;
        }
    },

    gameView(name, args, scope, outerLoc) {
        const loc = outerLoc;
        const tilemap = name === 'Tilemap';
        const keyword = tilemap ? 'tilemap' : 'spritesheet';
        const allowed = tilemap ? Codegen.tilemapViewLabels : Codegen.spriteViewLabels;
        let asset = null;
        const fields = [['kind', ExprAST.literal(Value.string(tilemap ? 'tilemap' : 'sprite'))]];
        let scale = 1.0;
        for (let i = 0; i < args.length; i++) {
            const a = args[i];
            const loc = a.loc ?? outerLoc;
            if (a.value.$ !== 'expr') throw this.error(`${name} takes values`, loc);
            const e = a.value._0;
            if (a.label == null && i === 0) {
                if (!(e.$ === 'literal' && e._0.k === K.string)) throw this.error(`${name}("name") names a top-level ${keyword} declaration`, loc);
                asset = this.gameAsset(keyword, e._0.v, loc);
                continue;
            }
            const label = a.label;
            if (label == null || !allowed.has(label)) throw this.error(`${name} takes a ${keyword} name, then ${sorted(allowed).map(s => s + ':').join(', ')}`, loc);
            if (label === 'scale') {
                const v = this.constant$_$_(e, scope)?.asDouble ?? null;
                if (!(v !== null && Number.isFinite(v) && v > 0 && v <= 64)) throw this.error(`${name} scale: is a constant number of points per pixel, 0…64`, loc);
                scale = v;
            }
            fields.push([label, e]);
        }
        if (asset === null || asset.k !== K.record) throw this.error(`${name}("name") needs the name of a ${keyword} declaration`, loc);
        const r = asset.v;
        fields.push([tilemap ? 'map' : 'sheet', ExprAST.literal(asset)]);
        let width, height;
        if (tilemap) {
            width = ((r.get('w')?.asInt ?? 0) * (r.get('tw')?.asInt ?? 0)) * scale;
            height = ((r.get('h')?.asInt ?? 0) * (r.get('th')?.asInt ?? 0)) * scale;
        } else {
            width = (r.get('fw')?.asInt ?? 16) * scale;
            height = (r.get('fh')?.asInt ?? 16) * scale;
        }
        return [
            new Prop(PropKey.game, this.propValue(ExprAST.record(fields), scope)),
            new Prop(PropKey.width, PropValue.constant(Value.double(width))),
            new Prop(PropKey.height, PropValue.constant(Value.double(height))),
        ];
    },

    gameAsset(keyword, name, loc) {
        const key = keyword + ':' + name;
        const cached = this.gameAssetCache.get(key);
        if (cached !== undefined) return cached;
        const decl = this.file.gameAssets.find(d => d.keyword === keyword && d.name === name);
        if (decl === undefined) throw this.error(`unknown ${keyword} ${name}`, loc);
        const scope = new Scope(null);
        const values = new Map();
        const outer = this.order;
        let value;
        try {
            this.order = new Map();
            const allowed = keyword === 'pixels' ? Codegen.pixelsLabels : keyword === 'spritesheet' ? Codegen.spritesheetLabels : Codegen.tilemapLabels;
            for (const a of decl.args) {
                const loc = a.loc ?? decl.loc;
                const label = a.label;
                if (label == null || a.value.$ !== 'expr') throw this.error(`${keyword} takes labelled values`, loc);
                const e = a.value._0;
                if (!allowed.has(label)) throw this.unknownArgumentError(keyword, label, allowed, loc);
                if (e.$ === 'record') this.order.set(label, e._0.map(item => item[0]));
                const v = (this.constant$_$_(e, scope) ?? null);
                if (v === null) throw this.error(`${keyword} ${label}: must be a constant`, loc);
                values.set(label, v);
            }
            try {
                switch (keyword) {
                    case 'pixels': value = LoomGameValues.pixels$_$LoomPixelArt(this.pixelArt(values, decl.loc)); break;
                    case 'spritesheet': value = this.spriteSheet(values, decl.loc); break;
                    default: value = this.tilemap(values, decl.loc);
                }
            } catch (e) {
                if (e instanceof LoomPixelArtError) throw this.error(e.message, decl.loc);
                if (e instanceof LoomTilemapError) throw this.error(`tilemap ${name}: ${e.message}`, decl.loc);
                throw e;
            }
        } finally {
            this.order = outer;
        }
        this.gameAssetCache.set(key, value);
        return value;
    },

    ordered(label, keys) {
        const o = this.order.get(label);
        if (o === undefined) return keys;
        const a = new Set(o), b = new Set(keys);
        if (a.size !== b.size || [...a].some(k => !b.has(k))) return keys;
        return o;
    },

    unknownArgumentError(keyword, name, allowed, loc) {
        return this.error(`unknown ${keyword} argument ${name} (${sorted(allowed).join(', ')})`, loc);
    },

    atlasLayout(values, keyword, imageWidth, cell, loc) {
        const inset = label => {
            const value = values.get(label);
            if (value === undefined) return 0;
            const n = value.asInt;
            if (!(n !== null && n >= 0 && n <= 1024)) throw this.error(`${keyword} ${label}: is 0…1024 pixels`, loc);
            return n;
        };
        const margin = inset('margin'), spacing = inset('spacing');
        const columns = values.get('columns')?.asInt
            ?? (imageWidth == null ? null : Codegen.atlasGridCount(imageWidth, cell, margin, spacing));
        if (columns === null || columns === undefined) throw this.error(`${keyword} columns: is required for an image atlas`, loc);
        if (!(columns >= 1 && columns <= 4096)) throw this.error(`${keyword} columns: is 1…4096`, loc);
        return { columns, margin, spacing };
    },

    pixelArt(values, loc) {
        const p = values.get('palette');
        if (p === undefined || p.k !== K.record) throw this.error('pixels palette: is a record ["a": "#rrggbb", …]', loc);
        const palette = [];
        for (const k of p.v.keys) {
            const text = p.v.get(k)?.asString ?? null;
            const c = text === null ? null : LoomPixelArt.color(text);
            if (!(characterCount(k) === 1 && c !== null)) throw this.error('pixels palette maps single characters to "#rrggbb" or "#rrggbbaa"', loc);
            palette.push({ key: k, rgba: c });
        }
        const size = values.get('size')?.asList ?? null;
        const w = size?.[0]?.asInt ?? null, h = size?.[1]?.asInt ?? null;
        if (!(size !== null && size.length === 2 && w !== null && h !== null)) throw this.error('pixels size: is [width, height]', loc);
        const data = values.get('data')?.asString ?? null;
        if (data === null) throw this.error('pixels data: is a string', loc);
        return LoomPixelArt.parse(data, w, h, palette);
    },

    pixelsValue(image, loc) {
        const candidates = [image];
        const chars = characters(image);
        const dot = chars.lastIndexOf('.');
        if (dot >= 0) candidates.push(chars.slice(0, dot).join(''));
        for (const c of candidates) {
            if (this.file.gameAssets.some(d => d.keyword === 'pixels' && d.name === c)) return this.gameAsset('pixels', c, loc);
        }
        return null;
    },

    spriteSheet(values, loc) {
        const image = values.get('image')?.asString ?? null;
        if (image === null || image.length === 0) throw this.error('spritesheet image: names a pixels declaration or an image', loc);
        const frame = Codegen.size2(values.get('frame'), 16);
        if (!(frame !== null && frame[0] >= 1 && frame[1] >= 1 && frame[0] <= 4096 && frame[1] <= 4096)) throw this.error('spritesheet frame: is a size or [width, height]', loc);
        const [fw, fh] = frame;
        const pixels = this.pixelsValue(image, loc);
        const { columns, margin, spacing } = this.atlasLayout(values, 'spritesheet', LoomGameValues.pixels$_$Value(pixels)?.width ?? null, fw, loc);
        let clips = [];
        const c = values.get('clips');
        if (c !== undefined) {
            if (c.k !== K.record) throw this.error('spritesheet clips: is a record ["run": ["frames": [0, 1], "fps": 10], …]', loc);
            const r = c.v;
            for (const name of this.ordered('clips', r.keys)) {
                const clipValue = r.get(name);
                if (clipValue === null || clipValue.k !== K.record) throw this.error(`clip ${name} is a record with frames:, fps:, loop:, next: and events:`, loc);
                const clip = clipValue.v;
                for (const k of clip.keys) {
                    if (!Codegen.spriteClipLabels.has(k)) throw this.unknownArgumentError('clip', k, Codegen.spriteClipLabels, loc);
                }
                const index = value => {
                    const n = value.asInt;
                    if (!(n !== null && n >= 0 && n < 65536)) throw this.error(`clip ${name} frames are frame indexes 0…65535`, loc);
                    return n;
                };
                let frames;
                const framesValue = clip.get('frames');
                const list = framesValue?.asList ?? null;
                if (framesValue !== null && framesValue.asInt !== null) {
                    frames = [index(framesValue)];
                } else if (list !== null && list.length !== 0 && list.length <= LoomSpriteSheet.maxFramesPerClip) {
                    frames = list.map(index);
                } else {
                    throw this.error(`clip ${name} needs frames: [index, …] (1…${LoomSpriteSheet.maxFramesPerClip})`, loc);
                }
                const events = [];
                const eventsValue = clip.get('events');
                if (eventsValue !== null && eventsValue.k === K.record) {
                    const ev = eventsValue.v;
                    for (const k of ev.keys) {
                        const fr = parseInt32(k), n = ev.get(k)?.asString ?? null;
                        if (fr === null || !(fr >= 0 && fr < frames.length) || n === null) throw this.error(`clip ${name} events: maps a frame position "0"…"${frames.length - 1}" to an event name`, loc);
                        events.push(new LoomSpriteEvent(fr, n));
                    }
                } else if (eventsValue !== null) {
                    throw this.error(`clip ${name} events: is a record ["1": "step"], got ${valueDescription(eventsValue)}`, loc);
                }
                if (!(events.length <= LoomSpriteSheet.maxEventsPerClip)) throw this.error(`at most ${LoomSpriteSheet.maxEventsPerClip} events per clip`, loc);
                const next = clip.get('next')?.asString ?? null;
                if (next !== null && !r.keys.includes(next)) throw this.error(`clip ${name} next: ${next} is not a clip of this sheet`, loc);
                const fps = clip.get('fps')?.asDouble ?? 10;
                if (!(Number.isFinite(fps) && fps >= 0 && fps <= 240)) throw this.error(`clip ${name} fps: is 0…240`, loc);
                const byFrame = events.map((e, i) => [e, i]).sort((a, b) => (a[0].frame - b[0].frame) || (a[1] - b[1])).map(x => x[0]);
                clips.push(new LoomSpriteClip(name, frames, Math.fround(fps), clip.get('loop')?.isTruthy ?? true, next, byFrame));
            }
        }
        if (!(clips.length <= LoomSpriteSheet.maxClips)) throw this.error(`at most ${LoomSpriteSheet.maxClips} clips per sheet`, loc);
        if (clips.length === 0) clips = [new LoomSpriteClip('default', [0], 0)];
        const sheet = new LoomSpriteSheet(image, fw, fh, columns, margin, spacing, clips);
        return LoomGameValues.spriteSheet$_$pixels(sheet, pixels);
    },

    tiledText(source, loc) {
        const trimmed = source.replace(TRIM_ALL, '');
        if (hasPrefixCharacter(trimmed, '{')) return trimmed;
        const resolve = this.moduleResolver;
        if (resolve == null) throw this.error(`tilemap tiled: "${source}" needs a file resolver; pass the map's JSON inline or compile with modules`, loc);
        const lower = trimmed.toLowerCase();
        if (!(lower.endsWith('.tmj') || lower.endsWith('.json'))) throw this.error('tilemap tiled: is Tiled JSON or a path to a .tmj file', loc);
        try {
            return resolve(trimmed, this.sourceID ?? null).text;
        } catch (error) {
            throw this.error(`tilemap tiled: ${errorDescription(error)}`, loc);
        }
    },

    checkRuntimeLimits(map) {
        const check = (name, value, limit = 1024) => {
            if (!(value <= limit)) throw new LoomTilemapError(`${name} is ${value}, limit ${limit}`);
        };
        check('tilewidth', map.tileWidth);
        check('tileheight', map.tileHeight);
        for (const tileset of map.tilesets) {
            const owner = `tileset at firstgid ${tileset.firstGid}:`;
            const hasPolygons = [...tileset.tiles.values()].some(t => t.collision === LoomTileCollision.slopeRight || t.collision === LoomTileCollision.slopeLeft
                || (t.collision === LoomTileCollision.custom && t.shapes.length !== 0));
            if (tileset.image.length !== 0 || hasPolygons) {
                check(`${owner} tilewidth`, tileset.tileWidth);
                check(`${owner} tileheight`, tileset.tileHeight);
            }
            if (tileset.image.length !== 0) {
                check(`${owner} margin`, tileset.margin);
                check(`${owner} spacing`, tileset.spacing);
                check(`${owner} columns`, tileset.columns, 4096);
            }
            for (const [id, info] of [...tileset.tiles].sort((a, b) => a[0] - b[0])) {
                if (info.collision === LoomTileCollision.custom && info.shapes.length > 8) {
                    throw new LoomTilemapError(`${owner} tile ${id} has ${info.shapes.length} collision shapes, limit 8`);
                }
            }
        }
    },

    tilemap(values, loc) {
        const pixels = new Map();
        const tiled = values.get('tiled');
        if (tiled !== undefined) {
            const text = tiled.asString;
            if (!(values.size === 1 && text !== null)) throw this.error('tilemap tiled: takes the map alone (Tiled JSON or a .tmj path)', loc);
            const source = this.tiledText(text, loc);
            if (!(utf8Count(source) <= LoomTiled.maxBytes)) throw this.error(`tilemap tiled: map is larger than ${LoomTiled.maxBytes >> 20} MB`, loc);
            const map = LoomTiled.parse$_(source);
            this.checkRuntimeLimits(map);
            for (const ts of map.tilesets) {
                const art = this.pixelsValue(ts.image, loc);
                if (art !== null) pixels.set(ts.image, art);
            }
            return LoomGameValues.tilemap$_$pixels(map, pixels);
        }
        const image = values.get('tileset')?.asString ?? null;
        if (image === null || image.length === 0) throw this.error('tilemap tileset: names a pixels declaration or an image', loc);
        const tile = Codegen.size2(values.get('tile'), 16);
        if (!(tile !== null && tile[0] >= 1 && tile[1] >= 1 && tile[0] <= 1024 && tile[1] <= 1024)) throw this.error('tilemap tile: is a size or [width, height] in pixels', loc);
        const [tw, th] = tile;
        const art = this.pixelsValue(image, loc);
        if (art !== null) pixels.set(image, art);
        const decoded = LoomGameValues.pixels$_$Value(art);
        const { columns, margin, spacing } = this.atlasLayout(values, 'tilemap', decoded?.width ?? null, tw, loc);
        const legend = new Map();
        const legendValue = values.get('legend');
        if (legendValue === undefined || legendValue.k !== K.record) throw this.error('tilemap legend: maps characters to tile indexes ["#": 0, …]', loc);
        const lr = legendValue.v;
        for (const k of lr.keys) {
            const n = lr.get(k)?.asInt ?? null;
            if (!(characterCount(k) === 1 && k !== '.' && k !== ' ' && n !== null && n >= 0 && n < (1 << 20))) {
                throw this.error('tilemap legend: maps single characters (not "." or space) to tile indexes 0…', loc);
            }
            legend.set(characterKey(k), n + 1);
        }
        const infos = new Map();
        const info = local => {
            let i = infos.get(local);
            if (i === undefined) { i = new LoomTileInfo(); infos.set(local, i); }
            return i;
        };
        const local = (k, what) => {
            const gid = characterCount(k) === 1 ? legend.get(characterKey(k)) : undefined;
            if (gid === undefined) throw this.error(`tilemap ${what}: uses "${k}", which is not in the legend`, loc);
            return gid - 1;
        };
        const collisionValue = values.get('collision');
        if (collisionValue !== undefined && collisionValue.k === K.record) {
            const cr = collisionValue.v;
            for (const k of cr.keys) {
                const name = cr.get(k)?.asString ?? null;
                const kind = name === null ? undefined : Codegen.tileCollisionNames.get(name);
                if (kind === undefined) throw this.error(`tilemap collision: kinds are ${sorted(Codegen.tileCollisionNames.keys()).map(s => '.' + s).join(', ')}`, loc);
                info(local(k, 'collision')).collision = kind;
            }
        } else if (collisionValue !== undefined) {
            throw this.error('tilemap collision: maps legend characters to .solid, .oneWay, .slopeRight or .slopeLeft', loc);
        }
        const triggersValue = values.get('triggers');
        if (triggersValue !== undefined && triggersValue.k === K.record) {
            const tr = triggersValue.v;
            for (const k of tr.keys) {
                const name = tr.get(k)?.asString ?? null;
                if (!(name !== null && name.length !== 0 && characterCount(name) <= 64)) throw this.error('tilemap triggers: maps legend characters to sensor ids', loc);
                info(local(k, 'triggers')).trigger = name;
            }
        }
        const markers = new Map();
        const markersValue = values.get('markers');
        if (markersValue !== undefined && markersValue.k === K.record) {
            const mr = markersValue.v;
            for (const k of mr.keys) {
                const type = mr.get(k)?.asString ?? null;
                if (!(characterCount(k) === 1 && !legend.has(characterKey(k)) && type !== null)) throw this.error('tilemap markers: maps characters that are not in the legend to object types', loc);
                markers.set(characterKey(k), type);
            }
        }
        const sources = [];
        const layersValue = values.get('layers');
        const dataText = values.get('data')?.asString ?? null;
        if (layersValue !== undefined && layersValue.k === K.record) {
            const layers = layersValue.v;
            for (const k of this.ordered('layers', layers.keys)) {
                const text = layers.get(k)?.asString ?? null;
                if (text === null) throw this.error('tilemap layers: maps layer names to rows of characters', loc);
                sources.push([k, text]);
            }
        } else if (dataText !== null) {
            sources.push(['main', dataText]);
        } else {
            throw this.error('tilemap needs data: """rows""" or layers: ["name": """rows""", …]', loc);
        }
        if (!(sources.length !== 0 && sources.length <= LoomTilemap.maxLayers)) throw this.error(`tilemap has 1…${LoomTilemap.maxLayers} layers`, loc);
        let collides = null;
        const collidesValue = values.get('collides');
        if (collidesValue !== undefined) {
            const list = collidesValue.asList;
            const names = list?.map(v => v.asString).filter(s => s !== null) ?? [];
            if (!(list !== null && list.length === names.length && names.every(n => sources.some(src => src[0] === n)))) {
                throw this.error(`tilemap collides: is a list of layer names: ${sources.map(src => '"' + src[0] + '"').join(', ')}`, loc);
            }
            collides = new Set(names);
        }
        const built = [];
        const objects = [];
        for (const [name, text] of sources) {
            const rows = text.split(/\r\n|\n/);
            if (rows.length !== 0 && ONLY_WHITESPACES.test(rows[rows.length - 1])) rows.pop();
            if (markers.size !== 0) {
                for (let y = 0; y < rows.length; y++) {
                    let cleaned = '';
                    const row = characters(rows[y]);
                    for (let x = 0; x < row.length; x++) {
                        const ch = row[x];
                        const type = markers.get(characterKey(ch));
                        if (type !== undefined) {
                            if (!(objects.length < LoomTilemap.maxObjects)) throw this.error(`tilemap has more than ${LoomTilemap.maxObjects} markers`, loc);
                            objects.push(new LoomMapObject(objects.length + 1, type, type, x * tw, y * th, tw, th, new Map()));
                            cleaned += '.';
                        } else {
                            cleaned += ch;
                        }
                    }
                    rows[y] = cleaned;
                }
            }
            const grid = LoomTilemap.ascii(rows, legend);
            built.push({ name, width: grid.width, height: grid.height, gids: grid.gids });
        }
        const width = built.length === 0 ? 0 : Math.max(...built.map(b => b.width));
        const height = built.length === 0 ? 0 : Math.max(...built.map(b => b.height));
        if (!(width > 0 && height > 0)) throw this.error('tilemap data is empty', loc);
        if (!(width * height * built.length <= LoomTilemap.maxCells)) throw this.error(`tilemap has more than ${LoomTilemap.maxCells} cells over all layers`, loc);
        const layers = built.map(b => {
            const gids = new Array(width * height).fill(0);
            for (let y = 0; y < b.height; y++) for (let x = 0; x < b.width; x++) gids[y * width + x] = b.gids[y * b.width + x];
            return new LoomTileLayer(b.name, width, height, gids, true, 1, collides?.has(b.name) ?? true);
        });
        const highest = legend.size === 0 ? 1 : Math.max(...legend.values());
        const rowsInArt = decoded === null ? null : Codegen.atlasGridCount(decoded.height, th, margin, spacing);
        const tileset = new LoomTileset(1, image, decoded?.width ?? 0, decoded?.height ?? 0,
            tw, th, columns, Math.max(highest, rowsInArt === null ? highest : rowsInArt * columns),
            margin, spacing, infos);
        const map = new LoomTilemap(width, height, tw, th, [tileset], layers, objects);
        return LoomGameValues.tilemap$_$pixels(map, pixels);
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenGame);
    Codegen.camera2DKinds = new Set(['follow', 'fixed']);
    Codegen.camera2DLabels = new Set(['smoothing', 'deadZone', 'lookAhead', 'lookAheadSmoothing', 'bounds', 'zoom', 'shake', 'shakeDecay', 'at']);
    Codegen.tilemapViewLabels = new Set(['draw', 'collide', 'layer', 'collidesWith', 'friction', 'scale']);
    Codegen.spriteViewLabels = new Set(['clip', 'flip', 'speed', 'playing', 'scale']);
    Codegen.pixelsLabels = new Set(['palette', 'size', 'data']);
    Codegen.spritesheetLabels = new Set(['image', 'frame', 'columns', 'margin', 'spacing', 'clips']);
    Codegen.spriteClipLabels = new Set(['frames', 'fps', 'loop', 'next', 'events']);
    Codegen.tilemapLabels = new Set(['tiled', 'tileset', 'tile', 'columns', 'margin', 'spacing', 'legend', 'collision', 'triggers', 'markers', 'layers', 'data', 'collides']);
    Object.defineProperty(Codegen, 'tileCollisionNames', {
        configurable: true,
        get: () => new Map([['solid', LoomTileCollision.solid], ['oneWay', LoomTileCollision.oneWay], ['slopeRight', LoomTileCollision.slopeRight],
            ['slopeLeft', LoomTileCollision.slopeLeft], ['none', LoomTileCollision.none]]),
    });

    Codegen.atlasGridCount = function atlasGridCount(total, cell, margin, spacing) {
        return Math.max(1, Math.trunc((total - 2 * margin + spacing) / (cell + spacing)));
    };

    Codegen.size2 = function size2(v, fallback) {
        if (v === undefined || v === null) return [fallback, fallback];
        const n = v.asInt;
        if (n !== null) return [n, n];
        const l = v.asList;
        if (l === null || l.length !== 2) return null;
        const a = l[0].asInt, b = l[1].asInt;
        if (a === null || b === null) return null;
        return [a, b];
    };
}
