import { LoomTilemapError } from '../game/Tilemap.js';
import { utf8Count, scalars } from '../core/swift.js';
import { LoomTiled } from './Tiled.js';

const CONTROL = /^[\p{Cc}\p{Cf}]$/u;

export class TiledResources {
    constructor(mapPath, tilesets) {
        this.mapPath = TiledResources.resolve(mapPath, '');
        this.tilesets = tilesets;
    }

    static resolve(path, document) {
        const maxString = LoomTiled.maxString;
        if (!(path.length !== 0 && utf8Count(path) <= maxString
            && !scalars(path).some(c => c === 0x3a || CONTROL.test(String.fromCodePoint(c))))) {
            throw new LoomTilemapError(`expected a relative asset path of at most ${maxString} bytes`);
        }
        const directory = document.split('/').filter(s => s.length !== 0);
        directory.pop();
        const parts = path.split(/[/\\]/);
        parts.forEach((part, index) => {
            if (!(part.length !== 0 && (index < parts.length - 1 || (part !== '.' && part !== '..')))) {
                throw new LoomTilemapError('expected a relative path to an asset');
            }
            if (part === '..') {
                if (directory.pop() === undefined) throw new LoomTilemapError('asset path escapes the resource root');
            } else if (part !== '.') {
                directory.push(part);
            }
        });
        const result = directory.join('/');
        if (!(utf8Count(result) <= maxString)) throw new LoomTilemapError(`resolved asset path exceeds ${maxString} bytes`);
        return result;
    }

    load(path, remainingBytes) {
        const lower = path.toLowerCase();
        if (!(lower.endsWith('.tsj') || lower.endsWith('.json'))) {
            throw new LoomTilemapError('expected a .tsj or .json tileset');
        }
        const data = this.tilesets.get(path);
        if (data === undefined) throw new LoomTilemapError('not supplied');
        if (!(data.length <= remainingBytes.value)) throw new LoomTilemapError(`map and tilesets exceed ${LoomTiled.maxBytes} bytes`);
        remainingBytes.value -= data.length;
        const object = LoomTiled.jsonObject(data, 'tileset');
        const has = k => Object.prototype.hasOwnProperty.call(object, k);
        if (!(!has('source') && !has('firstgid') && !has('layers') && !has('tilesets')
            && (!has('type') || object.type === 'tileset')
            && has('tilewidth') && has('tileheight'))) {
            throw new LoomTilemapError('expected a standalone JSON tileset with tilewidth and tileheight');
        }
        return object;
    }
}
