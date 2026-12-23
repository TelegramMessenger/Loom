import { CGSize } from '../core/geometry.js';
import { characterCount, parseDouble } from '../core/swift.js';
import { ColorRef } from '../core/Style.js';
import { Failure } from './Options.js';
import { Log } from './Theme.js';
import { LoomVector } from '../core/Vector.js';
import { LoomIconCatalog } from '../core/IconCatalog.js';
import { LoomContentTransition } from '../core/ContentTransition.js';
import { GrayImages } from './GrayImages.js';
import { SampledImages } from './SampledImages.js';
import { LoomMediaData } from '../core/MediaData.js';
import { FS, H, u32, u32Result, boolResult, describe } from './host.js';

export class HostPicture {
    constructor(id, next = null) {
        this.id = id;
        this.next = next;
    }
    clone() { return new HostPicture(this.id, this.next); }
}

const Art = {
    vector: (_0, _1) => ({ $: 'vector', _0, _1 }),
    bitmap: (_0, scale) => ({ $: 'bitmap', _0, scale }),
};

class Plate {
    constructor(shape, color, inset, side) {
        this.shape = shape;
        this.color = color;
        this.inset = inset;
        this.side = side;
    }

    static init$_(text) {
        const parts = text.split(':').filter(s => s.length > 0);
        if (parts.length !== 4) return null;
        const color = ColorRef.init$string(parts[1]), inset = parseDouble(parts[2]), side = parseDouble(parts[3]);
        if (color === null || inset === null || side === null || !(side > 0)) return null;
        return new Plate(parts[0], color, inset, side);
    }
}

class Icon {
    constructor(file, tint = null, plate = null, flip = null, mirror = null, zoom = null) {
        this.file = file;
        this.tint = tint;
        this.plate = plate;
        this.flip = flip;
        this.mirror = mirror;
        this.zoom = zoom;
    }

    clone() { return new Icon(this.file, this.tint, this.plate, this.flip, this.mirror, this.zoom); }

    get base() { return this.plate === null ? null : Plate.init$_(this.plate); }

    static decode(json) {
        const ok = (v, type) => v == null || typeof v === type;
        if (json === null || typeof json !== 'object' || Array.isArray(json) || typeof json.file !== 'string'
            || !ok(json.tint, 'string') || !ok(json.plate, 'string') || !ok(json.flip, 'boolean') || !ok(json.mirror, 'boolean') || !ok(json.zoom, 'number')) return null;
        return new Icon(json.file, json.tint ?? null, json.plate ?? null, json.flip ?? null, json.mirror ?? null, json.zoom ?? null);
    }
}

export class Images {
    static Art = Art;
    static Plate = Plate;
    static Icon = Icon;

    static compileSVG = null;

    static runtime = new Map();
    static requested = null;
    static live = new Set();
    static asked = new Set();

    static provide(name, path) {
        Images.runtime.set(name, path);
        for (const images of Images.live) images.arts.delete(name);
        H.loom_host_redraw();
    }

    constructor(icons, media) {
        const isSet = icons != null && FS.pathExtension(icons).toLowerCase() === 'lvt';
        LoomIconCatalog.readFile ??= path => FS.data(path);
        this.iconSet = isSet ? LoomIconCatalog.init$file(icons) : null;
        const folder = isSet ? null : icons ?? null;
        this.folder = folder;
        Images.live.add(this);
        this.icons = new Map();
        this.arts = new Map();
        this.handles = new Map();
        this.paths = new Map();
        this.registeredImages = new Map();
        this.grays = new GrayImages();
        this.samples = new SampledImages();
        this.bitmapScale = 2.0;
        this.probe = id => ({ state: u32Result(H.loom_image_state(u32(id))), size: new CGSize(u32Result(H.loom_image_width(u32(id))), u32Result(H.loom_image_height(u32(id)))) });
        this.host = null;
        const index = folder == null ? null : FS.join(folder, 'icons.json');
        if (index !== null && FS.exists(index)) {
            const json = FS.json(index);
            if (json === null || typeof json !== 'object' || Array.isArray(json)) throw new Failure(`${index}: The data couldn’t be read because it isn’t in the correct format.`);
            for (const [key, value] of Object.entries(json)) {
                const icon = Icon.decode(value);
                if (icon === null) throw new Failure(`${index}: The data couldn’t be read because it isn’t in the correct format.`);
                this.icons.set(key, icon);
            }
        }
        this.mediaFolder = media == null ? null : FS.deletingLastPathComponent(media);
        this.media = new Map();
        if (media != null) {
            const json = FS.json(media);
            if (json === null || typeof json !== 'object' || Array.isArray(json) || !Object.values(json).every(v => typeof v === 'string')) {
                throw new Failure(`${media}: The data couldn’t be read because it isn’t in the correct format.`);
            }
            for (const [key, value] of Object.entries(json)) this.media.set(key, value);
        }
        this.registryObserver = LoomMediaData.addObserver(notification => {
            const id = notification.userInfo?.[LoomMediaData.changedIDKey];
            if (typeof id !== 'string') return;
            this.closeRegisteredImage(id);
            H.loom_host_redraw();
        });
    }

    close() {
        if (this.registryObserver != null) LoomMediaData.removeObserver(this.registryObserver);
        for (const item of this.registeredImages.values()) H.loom_image_close_lottie(item.image);
        this.registeredImages.clear();
    }

    closeRegisteredImage(id) {
        const item = this.registeredImages.get(id);
        if (item === undefined) return;
        this.registeredImages.delete(id);
        this.samples.discard(item.image.id);
        H.loom_image_close_lottie(item.image);
    }

    registeredPicture(source) {
        const id = source.dataID, payload = source.payload;
        if (!(source.kind === 'lottie' && id != null && payload != null)) return null;
        const known = this.registeredImages.get(id);
        if (known !== undefined && known.revision === payload.revision && boolResult(H.loom_image_lottie_exists(known.image))) return known;
        this.closeRegisteredImage(id);
        if (!(payload.data.length > 0 && payload.data.length <= Number(H.loom_image_lottie_limit()))) return null;
        const bytes = Uint8Array.from(payload.data);
        const image = H.loom_image_open_lottie({ data: bytes, length: bytes.length });
        if (!(image != null && u32Result(image.id) !== 0)) return null;
        const made = { revision: payload.revision, image: { id: u32Result(image.id), ticket: image.ticket } };
        this.registeredImages.set(id, made);
        return made;
    }

    open(path) {
        const known = this.handles.get(path);
        if (known !== undefined) return known;
        const id = u32Result(H.loom_image_open(path));
        this.handles.set(path, id);
        return id;
    }

    art(name) {
        if (this.arts.has(name)) return this.arts.get(name);
        const vector = this.packed(name);
        const made = vector !== null ? Art.vector(vector, new Icon(name)) : this.load(name);
        if (made === null) Log.missing('image', name);
        this.arts.set(name, made);
        return made;
    }

    holds(name) {
        if (this.arts.has(name)) return this.arts.get(name) !== null;
        return this.lookup(name) !== null || this.packed(name) !== null || this.icon(name) !== null;
    }

    packed(name) {
        return this.lookup(name) === null ? (this.iconSet?.vector(name) ?? null) : null;
    }

    takesInk(name) { return this.iconSet !== null && this.packed(name) !== null; }

    gray(name) {
        const art = this.art(name);
        if (art === null) return null;
        switch (art.$) {
            case 'vector': return Art.vector(this.grays.vector(name, art._0), art._1);
            case 'bitmap': {
                const id = this.grays.picture(art._0);
                return id === null ? null : Art.bitmap(id, art.scale);
            }
        }
        return null;
    }

    static isSymbol(name) { return name.length > 0 && /^[a-z0-9.]+$/.test(name); }

    prepare(names) {
        for (const name of names) {
            if (this.arts.has(name)) continue;
            const file = this.lookup(name);
            if (file !== null) {
                this.open(file);
            } else {
                const found = this.icon(name);
                if (found !== null && !Images.isDrawing(found.file)) this.open(found.file);
            }
        }
    }

    static isDrawing(file) { return FS.pathExtension(file).toLowerCase() === 'svg'; }

    icon(name) {
        const folder = this.folder;
        if (folder === null) return null;
        const entry = this.icons.get(name) ?? Images.named(name);
        const file = FS.standardized(FS.join(folder, entry.file));
        if (!(file.startsWith(FS.standardized(folder) + '/') && FS.exists(file))) return null;
        return { file, entry };
    }

    load(name) {
        const found = this.lookup(name);
        if (found !== null) return Art.bitmap(this.open(found), 1);
        const icon = this.icon(name);
        if (icon === null) return null;
        const { file, entry } = icon;
        if (!Images.isDrawing(file)) return Art.bitmap(this.open(file), this.bitmapScale);
        try {
            const compiled = FS.appendingPathExtension(file, 'loomv');
            if (FS.exists(compiled)) return Art.vector(LoomVector.decode$_$limits(FS.data(compiled)), entry);
            if (Images.compileSVG === null) {
                return null;
            }
            return Art.vector(Images.compileSVG(FS.text(file)), entry);
        } catch (error) {
            Log.warn(`${FS.lastPathComponent(file)}: ${describe(error)}`);
            return null;
        }
    }

    static named(name) {
        const parts = name.split(':').filter(s => s.length > 0);
        if (parts.length > 1 && parts[0] === 'theme') {
            return new Icon(parts[1] + '.svg', parts.length > 2 ? parts[2] + (parts.length > 3 ? '@' + parts[3] : '') : null);
        }
        if (parts.length > 3 && parts[0] === 'symbol') return new Icon('symbol.' + parts[1] + '.svg', parts[3] === 'gray' ? 'secondary' : parts[3]);
        return new Icon((name.startsWith('icon.') ? name.slice(5) : name) + '.svg');
    }

    lookup(name) {
        const provided = Images.runtime.get(name);
        if (provided !== undefined) return provided;
        if (Images.requested !== null && name.length > 0 && !Images.asked.has(name)) {
            Images.asked.add(name);
            Images.requested(name);
        }
        const mediaFolder = this.mediaFolder;
        if (mediaFolder === null || name.length === 0) return null;
        let file = this.media.get(name) ?? null;
        if (file === null) {
            let best = null;
            for (const [key, value] of this.media) {
                if (!(key.endsWith('*') && name.startsWith(key.slice(0, -1)))) continue;
                if (best === null || characterCount(best[0]) < characterCount(key)) best = [key, value];
            }
            file = best === null ? null : best[1];
        }
        return file === null ? null : FS.join(mediaFolder, file);
    }

    picture(name) {
        const file = this.lookup(name);
        return file === null ? null : this.open(file);
    }

    kind(name) {
        return name.length === 0 ? LoomContentTransition.Picture.none : this.lookup(name) !== null || this.art(name) === null ? LoomContentTransition.Picture.hosted : LoomContentTransition.Picture.plain;
    }

    size(name) {
        const art = this.art(name);
        if (art === null) return null;
        switch (art.$) {
            case 'vector': {
                const vector = art._0, icon = art._1;
                const base = icon.base;
                if (base !== null) return new CGSize(base.side, base.side);
                const zoom = icon.zoom ?? 1;
                return new CGSize(vector.size.width * zoom, vector.size.height * zoom);
            }
            case 'bitmap': {
                const bitmap = this.probe(art._0), scale = art.scale;
                if (bitmap.state !== 1) return null;
                return new CGSize(bitmap.size.width / scale, bitmap.size.height / scale);
            }
        }
        return null;
    }

    loading(name) {
        const art = this.art(name);
        if (art === null || art.$ !== 'bitmap') return false;
        return this.probe(art._0).state === 0;
    }

    static compilePath(data) {
        const clean = data.replace(/["<&]/g, '');
        if (Images.compileSVG === null) return null;
        try {
            return Images.compileSVG(`<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><path d="${clean}"/></svg>`);
        } catch {
            return null;
        }
    }

    path(data) {
        if (this.paths.has(data)) return this.paths.get(data);
        const made = Images.compilePath(data);
        if (this.paths.size > 512) this.paths.clear();
        this.paths.set(data, made);
        return made;
    }
}
