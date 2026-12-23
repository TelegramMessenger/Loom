import { color, makeCanvas } from '../text.js';
import { CodecVideo, DecodedAnimation, LiveVideo, Sticker, fits } from './sources.js';

const MAX_INPUT = 32 << 20;
const MAX_LOTTIE_JSON = 4 << 20;
const MAX_PUSHED_SIDE = 2048;
const TICK = 1 / 60;
const KEEP_ALL = 24 << 20;
const AHEAD = 3;
const IDLE = 2000;

const IMAGE_TYPES = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp', bmp: 'image/bmp', avif: 'image/avif', svg: 'image/svg+xml', ico: 'image/x-icon' };
const VIDEO_TYPES = { webm: 'video/webm', mp4: 'video/mp4', m4v: 'video/mp4', mov: 'video/quicktime' };

export function sniff(bytes, path = '') {
    const at = (i, text) => [...text].every((ch, k) => bytes[i + k] === ch.charCodeAt(0));
    if (bytes[0] === 0x1f && bytes[1] === 0x8b) return { kind: 'sticker', type: 'application/x-tgsticker' };
    if (bytes[0] === 0x1a && bytes[1] === 0x45 && bytes[2] === 0xdf && bytes[3] === 0xa3) return { kind: 'video', type: 'video/webm' };
    if (at(4, 'ftyp')) {
        const brand = String.fromCharCode(...bytes.subarray(8, 12));
        if (brand === 'avif' || brand === 'avis') return { kind: 'image', type: 'image/avif' };
        if (/^(heic|heix|mif1|msf1)$/.test(brand)) return { kind: 'image', type: 'image/heic' };
        return { kind: 'video', type: brand === 'qt  ' ? 'video/quicktime' : 'video/mp4' };
    }
    if (at(0, 'GIF8')) return { kind: 'image', type: 'image/gif' };
    if (bytes[0] === 0x89 && at(1, 'PNG')) return { kind: 'image', type: 'image/png' };
    if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return { kind: 'image', type: 'image/jpeg' };
    if (at(0, 'RIFF') && at(8, 'WEBP')) return { kind: 'image', type: 'image/webp' };
    if (at(0, 'BM')) return { kind: 'image', type: 'image/bmp' };
    const ext = path.split('.').pop().toLowerCase();
    if (IMAGE_TYPES[ext]) return { kind: 'image', type: IMAGE_TYPES[ext] };
    if (VIDEO_TYPES[ext]) return { kind: 'video', type: VIDEO_TYPES[ext] };
    if (ext === 'tgs') return { kind: 'sticker', type: 'application/x-tgsticker' };
    return null;
}

export function playbackTick(time, duration) {
    if (!Number.isFinite(time) || time <= 0 || duration <= 0) return 0;
    if (time === Math.round(time / duration) * duration) return 0;
    const position = time % duration;
    const loopStart = time - position;
    const nearest = Math.round(position / TICK);
    const boundary = nearest * TICK;
    return nearest - (boundary >= duration || time < loopStart + boundary ? 1 : 0);
}

export function frameIndex(starts, seconds) {
    if (!Number.isFinite(seconds)) return 0;
    const time = Math.round(seconds * 1e6);
    let low = 0, high = starts.length;
    while (low < high) {
        const mid = (low + high) >> 1;
        if (starts[mid] <= time) low = mid + 1;
        else high = mid;
    }
    return Math.max(0, low - 1);
}

function straight(pixels, width, height, bgra) {
    const data = new Uint8ClampedArray(width * height * 4);
    const r = bgra ? 2 : 0, b = bgra ? 0 : 2;
    for (let i = 0; i < data.length; i += 4) {
        const a = pixels[i + 3];
        if (a === 0) continue;
        const k = a === 255 ? 1 : 255 / a;
        data[i] = pixels[i + r] * k;
        data[i + 1] = pixels[i + 1] * k;
        data[i + 2] = pixels[i + b] * k;
        data[i + 3] = a;
    }
    return typeof ImageData !== 'undefined' ? new ImageData(data, width, height) : { data, width, height };
}

function pixelCanvas(pixels, width, height, bgra) {
    const canvas = makeCanvas(Math.max(1, width), Math.max(1, height));
    canvas.getContext('2d').putImageData(straight(pixels, width, height, bgra), 0, 0);
    return canvas;
}

class Frames {
    constructor(source, changed) {
        this.source = source;
        this.changed = changed;
        this.count = source.starts.length;
        this.bitmaps = new Map();
        this.size = source.scalable ? null : { width: source.width, height: source.height };
        this.want = 0;
        this.extra = null;
        this.shown = null;
        this.busy = false;
        this.failed = false;
        this.used = 0;
        this.awake = true;
    }

    get(index, width, height, now) {
        this.used = now;
        this.awake = true;
        if (this.source.scalable) this.fit(width, height);
        this.want = index;
        const hit = this.bitmaps.get(index);
        if (hit) this.shown = index;
        this.pump();
        return hit ?? (this.shown === null ? null : this.bitmaps.get(this.shown) ?? null);
    }

    fit(width, height) {
        const { width: w, height: h } = this.source;
        const scale = width > 0 || height > 0 ? Math.min(1, Math.max(width / w, height / h, 1 / 16)) : 1;
        const side = Math.min(Math.max(w, h), Math.ceil(Math.max(w, h) * scale / 64) * 64);
        const k = side / Math.max(w, h);
        const size = { width: Math.max(1, Math.round(w * k)), height: Math.max(1, Math.round(h * k)) };
        if (this.size && size.width <= this.size.width && size.height <= this.size.height) return;
        this.size = size;
        for (const [index, bitmap] of this.bitmaps) if (index !== this.shown) bitmap.close();
        const shown = this.shown === null ? null : this.bitmaps.get(this.shown);
        this.bitmaps.clear();
        if (shown) this.bitmaps.set(this.shown, shown);
    }

    peek(index) {
        const hit = this.bitmaps.get(index) ?? (this.shown === null ? null : this.bitmaps.get(this.shown));
        if (!hit) {
            this.extra = index;
            this.pump();
        }
        return hit ?? null;
    }

    get keepsAll() { return this.count * (this.size?.width ?? this.source.width) * (this.size?.height ?? this.source.height) * 4 <= KEEP_ALL; }

    pick() {
        if (this.extra !== null && !this.bitmaps.has(this.extra)) return this.extra;
        this.extra = null;
        for (let k = 0; k <= AHEAD; k++) {
            const index = (this.want + k) % this.count;
            if (!this.bitmaps.has(index)) return index;
        }
        return null;
    }

    pump() {
        if (this.busy || this.failed || !this.awake) return;
        const index = this.pick();
        if (index === null) return;
        this.busy = true;
        const size = this.size;
        this.source.render(index, size?.width, size?.height).then(bitmap => {
            this.busy = false;
            if (size !== this.size || !this.awake || this.bitmaps.has(index)) {
                if (this.bitmaps.get(index) !== bitmap) bitmap.close();
            } else {
                this.bitmaps.set(index, bitmap);
                if (this.shown === null) this.shown = index;
                this.trim();
            }
            if (index === this.want || index === this.extra) this.changed();
            this.pump();
        }, error => {
            this.busy = false;
            this.failed = true;
            console.warn(`Loom animation frame ${index}: ${error?.message ?? error}`);
            this.changed();
        });
    }

    trim() {
        if (this.keepsAll) return;
        for (const [index, bitmap] of this.bitmaps) {
            const ahead = (index - this.want + this.count) % this.count;
            if (index !== this.shown && ahead > AHEAD && ahead !== this.count - 1) {
                bitmap.close();
                this.bitmaps.delete(index);
            }
        }
    }

    sleep() {
        this.awake = false;
        for (const [index, bitmap] of this.bitmaps) {
            if (index === this.shown) continue;
            bitmap.close();
            this.bitmaps.delete(index);
        }
        this.source.sleep?.();
    }

    close() {
        this.awake = false;
        for (const bitmap of this.bitmaps.values()) bitmap.close();
        this.bitmaps.clear();
        this.source.close();
    }
}

function item(fields = {}) {
    return { state: 0, width: 0, height: 0, duration: 0, starts: [], hosted: false, bitmap: null, frames: null, live: null, pixels: null,
        tick: 0, tinted: new Map(), blurs: new Map(), ...fields };
}

export class MediaImages {
    constructor(root, redraw) {
        this.root = root;
        this.redraw = redraw;
        this.items = [];
        this.paths = new Map();
        this.vacant = [];
        this.streams = new Map();
        this.animated = new Set();
        this.lastTicket = 0;
    }

    stream(path, source) { this.streams.set(path, source); }

    async bytes(path) {
        const stream = this.streams.get(path);
        if (!stream) return this.root.read(path);
        if (!stream.read) return null;
        if (!(stream.size > 0) || stream.size > MAX_INPUT) throw new Error(`${stream.size} bytes`);
        return stream.read(0, stream.size);
    }

    open(path) {
        const known = this.paths.get(path);
        if (known !== undefined) return known + 1;
        const id = this.items.length;
        const made = item();
        this.items.push(made);
        this.paths.set(path, id);
        this.load(made, path).then(() => {
            made.state = 1;
            this.redraw();
        }, error => {
            console.warn(`Loom image ${path}: ${error?.message ?? error}`);
            made.state = 2;
            this.redraw();
        });
        return id + 1;
    }

    async load(made, path) {
        const stream = this.streams.get(path);
        if (stream?.url && (!stream.read || stream.size > MAX_INPUT)) return this.animate(made, await LiveVideo.open(null, stream.type ?? 'video/mp4', stream.url));
        const bytes = await this.bytes(path);
        if (!bytes) throw new Error('missing');
        if (bytes.length === 0 || bytes.length > MAX_INPUT) throw new Error(`${bytes.length} bytes`);
        const found = sniff(bytes, path);
        if (!found) throw new Error('not a picture');
        switch (found.kind) {
            case 'sticker': return this.animate(made, await Sticker.open(bytes));
            case 'video': {
                const decoded = await CodecVideo.open(bytes).catch(() => null);
                return this.animate(made, decoded ?? await LiveVideo.open(bytes, found.type, stream?.url));
            }
        }
        if (found.type === 'image/gif' || found.type === 'image/webp') {
            const animation = await DecodedAnimation.open(bytes, found.type);
            if (animation) return this.animate(made, animation);
        }
        const blob = new Blob([bytes], { type: found.type });
        let bitmap;
        if (found.type === 'image/svg+xml') {
            const image = new Image();
            image.src = URL.createObjectURL(blob);
            try {
                await image.decode();
                bitmap = await createImageBitmap(image);
            } finally {
                URL.revokeObjectURL(image.src);
            }
        } else {
            bitmap = await createImageBitmap(blob, { imageOrientation: 'from-image' });
        }
        if (!fits(bitmap.width, bitmap.height)) {
            bitmap.close();
            throw new Error(`${bitmap.width}x${bitmap.height} is too large`);
        }
        Object.assign(made, { bitmap, width: bitmap.width, height: bitmap.height, starts: [0], duration: 0 });
    }

    animate(made, source) {
        made.width = source.width;
        made.height = source.height;
        made.starts = source.starts;
        made.duration = source.seconds ?? source.duration / 1e6;
        if (source instanceof LiveVideo) made.live = source;
        else made.frames = new Frames(source, () => this.redraw());
        this.animated.add(made);
    }

    create() {
        const made = item({ hosted: true, state: 1, starts: [0] });
        const index = this.vacant.pop();
        if (index !== undefined) {
            this.items[index] = made;
            return index + 1;
        }
        this.items.push(made);
        return this.items.length;
    }

    hosted(id) {
        const found = this.items[(id >>> 0) - 1];
        return found?.hosted ? found : null;
    }

    push(id, width, height, rgba) {
        width >>>= 0;
        height >>>= 0;
        if (!rgba || width < 1 || height < 1 || width > MAX_PUSHED_SIDE || height > MAX_PUSHED_SIDE || rgba.length !== width * height * 4) return false;
        const found = this.hosted(id);
        if (!found) return false;
        const pixels = Uint8Array.from(rgba.subarray ? rgba.subarray(0, width * height * 4) : rgba);
        for (let i = 0; i < pixels.length; i += 4) {
            const r = pixels[i];
            pixels[i] = pixels[i + 2];
            pixels[i + 2] = r;
        }
        return this.place(found, null, width, height, pixels);
    }

    show(id, picture, width = picture.displayWidth ?? picture.width, height = picture.displayHeight ?? picture.height, lent = false) {
        const found = this.hosted(id);
        if (!found || !(width >= 1 && height >= 1)) return false;
        return this.place(found, picture, width, height, null, lent);
    }

    place(found, picture, width, height, pixels, lent = false) {
        if (found.bitmap && found.bitmap !== picture && !found.lent) found.bitmap.close?.();
        Object.assign(found, { bitmap: picture, pixels, width, height, state: 1, lent });
        found.tick++;
        found.tinted.clear();
        found.blurs.clear();
        return true;
    }

    close(id) {
        const found = this.hosted(id);
        if (!found) return;
        if (!found.lent) found.bitmap?.close?.();
        this.items[(id >>> 0) - 1] = item();
        this.vacant.push((id >>> 0) - 1);
    }

    from(bgra, width) {
        width >>>= 0;
        const row = width * 4;
        if (row === 0 || !bgra || bgra.length === 0 || bgra.length % row !== 0) return 0;
        const height = bgra.length / row;
        const pixels = Uint8Array.from(bgra);
        this.items.push(item({ state: 1, width, height, pixels }));
        return this.items.length;
    }

    lottieLimit() { return MAX_LOTTIE_JSON; }

    openLottie(json) {
        if (!json || json.length === 0 || json.length > MAX_LOTTIE_JSON) return { id: 0, ticket: 0 };
        const ticket = ++this.lastTicket;
        const made = item({ ticket, samples: [] });
        const index = this.vacant.pop() ?? this.items.length;
        this.items[index] = made;
        Sticker.open(Uint8Array.from(json)).then(source => {
            if (this.items[index] !== made) return source.close();
            this.animate(made, source);
            made.state = 1;
            this.redraw();
        }, error => {
            console.warn(`Loom Lottie animation: ${error?.message ?? error}`);
            if (this.items[index] !== made) return;
            made.state = 2;
            this.redraw();
        });
        return { id: index + 1, ticket };
    }

    lottie(image) {
        const found = this.items[(image?.id >>> 0) - 1];
        return image && Number(image.ticket) !== 0 && found?.ticket === Number(image.ticket) ? found : null;
    }

    lottieExists(image) { return this.lottie(image) !== null; }

    closeLottie(image) {
        const found = this.lottie(image);
        if (!found) return;
        for (const sample of found.samples) this.release(sample);
        this.release((image.id >>> 0) - 1);
    }

    lottieSample(image, bgra, width) {
        const found = this.lottie(image);
        if (!found) return 0;
        const id = this.from(bgra, width);
        if (id === 0) return 0;
        this.items[id - 1].ticket = found.ticket;
        found.samples.push(id - 1);
        return id;
    }

    release(index) {
        const found = this.items[index];
        if (!found) return;
        found.frames?.close();
        found.live?.close?.();
        if (!found.lent) found.bitmap?.close?.();
        this.animated.delete(found);
        this.items[index] = item();
        this.vacant.push(index);
    }

    get(id) { return this.items[(id >>> 0) - 1]; }

    state(id) { return this.get(id)?.state ?? 0; }
    width(id) { return this.get(id)?.width ?? 0; }
    height(id) { return this.get(id)?.height ?? 0; }
    duration(id) { return this.get(id)?.duration ?? 0; }

    frameCount(id) {
        const found = this.get(id);
        return found && found.state === 1 ? found.starts.length : 0;
    }

    frameStart(id, index) {
        const found = this.get(id);
        return found && found.state === 1 ? (found.starts[index >>> 0] ?? 0) / 1e6 : 0;
    }

    source(found, time, width, height) {
        if (found.frames) {
            const tick = playbackTick(time, found.duration);
            return found.frames.get(frameIndex(found.starts, tick * TICK), width, height, performance.now());
        }
        if (found.live) {
            found.used = performance.now();
            const tick = playbackTick(time, found.duration);
            return found.live.at(tick * TICK);
        }
        if (!found.bitmap && found.pixels) found.bitmap = pixelCanvas(found.pixels, found.width, found.height, true);
        return found.bitmap;
    }

    tinted(found, source, tint) {
        const entry = found.tinted.get(tint);
        if (entry && entry.source === source && entry.tick === found.tick && !found.live) return entry.canvas;
        const width = found.live ? found.width : source.width || found.width, height = found.live ? found.height : source.height || found.height;
        const canvas = entry?.canvas?.width === width && entry.canvas.height === height ? entry.canvas : makeCanvas(width, height);
        const ctx = canvas.getContext('2d');
        ctx.globalCompositeOperation = 'copy';
        ctx.drawImage(source, 0, 0, width, height);
        ctx.globalCompositeOperation = 'source-in';
        ctx.fillStyle = color(tint | 255);
        ctx.fillRect(0, 0, width, height);
        if (found.tinted.size > 32) found.tinted.clear();
        found.tinted.set(tint, { source, canvas, tick: found.tick });
        return canvas;
    }

    picture(id, time, tint, width = 0, height = 0) {
        const found = this.get(id);
        if (!found || found.state !== 1) return null;
        let source = this.source(found, time, width, height);
        if (!source) return null;
        if ((tint & 255) > 0) source = this.tinted(found, source, tint);
        return { item: found, source };
    }

    read(id, out) {
        const found = this.get(id);
        if (!found || found.state !== 1 || !out || out.length === 0 || out.length !== found.width * found.height * 4) return false;
        if (found.pixels) {
            out.set(found.pixels);
            return true;
        }
        const source = found.frames ? found.frames.peek(0) : found.live ? found.live.at(0) : found.bitmap;
        if (!source) return false;
        const canvas = makeCanvas(found.width, found.height), ctx = canvas.getContext('2d', { willReadFrequently: true });
        ctx.drawImage(source, 0, 0, found.width, found.height);
        const data = ctx.getImageData?.(0, 0, found.width, found.height)?.data;
        if (!data) return false;
        for (let i = 0; i < out.length; i += 4) {
            const a = data[i + 3], k = a / 255;
            out[i] = Math.round(data[i + 2] * k);
            out[i + 1] = Math.round(data[i + 1] * k);
            out[i + 2] = Math.round(data[i] * k);
            out[i + 3] = a;
        }
        return true;
    }

    sweep(now = performance.now()) {
        for (const found of this.animated) {
            if (found.frames?.awake && now - found.frames.used > IDLE) {
                found.frames.sleep();
                found.blurs.clear();
                found.tinted.clear();
            }
            if (found.live && now - (found.used ?? 0) > IDLE && !found.live.video.paused) found.live.sleep();
        }
    }
}
