import { demux } from './containers.js';

export const MAX_FRAMES = 600;
export const MAX_DURATION = 300e6;
export const MAX_EDGE = 8192;
export const MAX_PIXELS = 16 << 20;

export function fits(width, height) {
    return width >= 1 && height >= 1 && width <= MAX_EDGE && height <= MAX_EDGE && width * height <= MAX_PIXELS;
}

async function bitmapOf(picture, width, height, natural) {
    if (!(width >= 1 && height >= 1) || (width === natural.width && height === natural.height)) return createImageBitmap(picture);
    return createImageBitmap(picture, { resizeWidth: width, resizeHeight: height, resizeQuality: 'medium' });
}

export class DecodedAnimation {
    static async open(bytes, type) {
        if (typeof ImageDecoder === 'undefined') return null;
        const decoder = new ImageDecoder({ data: bytes, type });
        try {
            await decoder.tracks.ready;
            await decoder.completed.catch(() => {});
            const count = decoder.tracks.selectedTrack?.frameCount ?? 1;
            if (count <= 1) {
                decoder.close();
                return null;
            }
            if (count > MAX_FRAMES) throw new Error(`${count} frames`);
            const starts = [], early = new Map();
            let total = 0, width = 0, height = 0;
            for (let i = 0; i < count; i++) {
                let image;
                try {
                    ({ image } = await decoder.decode({ frameIndex: i }));
                } catch (error) {
                    if (i > 0) break;
                    throw error;
                }
                if (i === 0) {
                    width = image.displayWidth;
                    height = image.displayHeight;
                    if (!fits(width, height)) throw new Error(`${width}x${height}`);
                }
                starts.push(total);
                total += Math.max(10000, Math.round(image.duration ?? 100000));
                if (total > MAX_DURATION) throw new Error('longer than 300 s');
                if (early.size < 8) early.set(i, await createImageBitmap(image));
                image.close();
            }
            return new DecodedAnimation(decoder, width, height, starts, total, early);
        } catch (error) {
            decoder.close();
            throw error;
        }
    }

    constructor(decoder, width, height, starts, duration, early) {
        Object.assign(this, { decoder, width, height, starts, duration, early });
    }

    async render(index, width = this.width, height = this.height) {
        const kept = this.early.get(index);
        if (kept) {
            this.early.delete(index);
            if (width === kept.width && height === kept.height) return kept;
            try {
                return await bitmapOf(kept, width, height, kept);
            } finally {
                kept.close();
            }
        }
        const { image } = await this.decoder.decode({ frameIndex: index });
        try {
            return await bitmapOf(image, width, height, { width: image.displayWidth, height: image.displayHeight });
        } finally {
            image.close();
        }
    }

    close() {
        for (const bitmap of this.early.values()) bitmap.close();
        this.early.clear();
        this.decoder.close();
    }
}

let worker = null;
let asked = 0;
const answers = new Map();

function ask(message, transfer = []) {
    if (!worker) {
        worker = new Worker(new URL('./lottie-worker.js', import.meta.url), { type: 'module' });
        worker.onmessage = ({ data }) => {
            const answer = answers.get(data.id);
            answers.delete(data.id);
            if (!answer) return data.bitmap?.close();
            if (data.error) answer.reject(new Error(data.error));
            else answer.resolve(data);
        };
        worker.onerror = event => {
            for (const answer of answers.values()) answer.reject(new Error(event.message || 'lottie worker failed'));
            answers.clear();
        };
    }
    const id = ++asked;
    return new Promise((resolve, reject) => {
        answers.set(id, { resolve, reject });
        worker.postMessage({ ...message, id }, transfer);
    });
}

export class Sticker {
    static async open(bytes) {
        if (typeof Worker === 'undefined') throw new Error('no workers');
        const copy = bytes.slice();
        const { handle, width, height, rate, count } = await ask({ op: 'open', bytes: copy }, [copy.buffer]);
        if (!(count >= 1 && count <= MAX_FRAMES && rate >= 1 && rate <= 240) || !fits(width, height)) {
            worker.postMessage({ op: 'close', handle });
            throw new Error(`TGS ${count} frames at ${rate}/s`);
        }
        const starts = Array.from({ length: count }, (_, i) => Math.round(i * 1e6 / rate));
        const duration = Math.round(count * 1e6 / rate);
        if (duration > MAX_DURATION) {
            worker.postMessage({ op: 'close', handle });
            throw new Error('longer than 300 s');
        }
        return new Sticker(handle, width, height, starts, duration, count / rate);
    }

    constructor(handle, width, height, starts, duration, seconds) {
        Object.assign(this, { handle, width, height, starts, duration, seconds, scalable: true });
    }

    async render(index, width = this.width, height = this.height) {
        const { bitmap } = await ask({ op: 'render', handle: this.handle, index, width, height });
        return bitmap;
    }

    close() { worker?.postMessage({ op: 'close', handle: this.handle }); }
}

export class CodecVideo {
    static async open(bytes, limits = { frames: MAX_FRAMES, duration: MAX_DURATION }) {
        if (typeof VideoDecoder === 'undefined') return null;
        const track = demux(bytes);
        if (!track || track.samples.length > limits.frames || !fits(track.width, track.height)) return null;
        const config = { codec: track.codec, codedWidth: track.codedWidth, codedHeight: track.codedHeight, optimizeForLatency: true };
        if (track.description) config.description = track.description;
        const support = await VideoDecoder.isConfigSupported(config).catch(() => null);
        if (!support?.supported) return null;
        const video = new CodecVideo(track, config);
        if (video.duration > limits.duration) return null;
        try {
            video.first = await video.render(0);
        } catch {
            video.close();
            return null;
        }
        return video;
    }

    constructor(track, config) {
        this.track = track;
        this.config = config;
        this.samples = track.samples;
        this.width = track.width;
        this.height = track.height;
        const order = this.samples.map((_, i) => i).sort((a, b) => this.samples[a].pts - this.samples[b].pts);
        this.decodeIndex = order;
        const first = this.samples[order[0]].pts;
        this.presented = order.map(i => this.samples[i].pts);
        this.starts = this.presented.map(pts => pts - first);
        this.indexOfPts = new Map(this.presented.map((pts, i) => [pts, i]));
        const last = this.starts.at(-1), lastSample = this.samples[order.at(-1)];
        const delay = lastSample.duration > 1 ? lastSample.duration : track.defaultDuration > 1 ? track.defaultDuration
            : this.starts.length > 1 ? last - this.starts.at(-2) : Math.round(1e6 / 30);
        this.duration = last + delay;
        this.keyBefore = [];
        let key = 0;
        this.samples.forEach((s, i) => {
            if (s.key) key = i;
            this.keyBefore.push(key);
        });
        this.color = null;
        this.alpha = null;
        this.next = 0;
        this.flushed = false;
        this.lastOut = -Infinity;
        this.retried = null;
        this.ready = new Map();
        this.wakeUp = null;
        this.failure = null;
        this.first = null;
    }

    reset(from) {
        this.closeDecoders();
        this.failure = null;
        const fail = error => {
            this.failure = error;
            this.poke();
        };
        this.color = new VideoDecoder({ output: frame => this.take(frame, 'color'), error: fail });
        this.color.configure(this.config);
        this.color.ondequeue = () => this.poke();
        if (this.track.alpha) {
            this.alpha = new VideoDecoder({ output: frame => this.take(frame, 'alpha'), error: fail });
            this.alpha.configure(this.config);
        }
        this.next = from;
        this.flushed = false;
        this.lastOut = -Infinity;
    }

    take(frame, part) {
        const pts = frame.timestamp;
        let entry = this.ready.get(pts);
        if (!entry) this.ready.set(pts, entry = {});
        entry[part]?.close();
        entry[part] = frame;
        if (part === 'color') this.lastOut = Math.max(this.lastOut, pts);
        this.poke();
    }

    poke() {
        const wake = this.wakeUp;
        this.wakeUp = null;
        wake?.();
    }

    complete(pts) {
        const entry = this.ready.get(pts);
        if (!entry?.color) return false;
        const sample = this.samples[this.decodeIndex[this.indexOfPts.get(pts)]];
        return !this.alpha || !sample?.alpha || entry.alpha !== undefined;
    }

    feed() {
        const sample = this.samples[this.next++];
        const chunk = data => new EncodedVideoChunk({ type: sample.key ? 'key' : 'delta', timestamp: sample.pts, duration: sample.duration || undefined, data });
        this.color.decode(chunk(sample.data));
        if (this.alpha && sample.alpha) this.alpha.decode(chunk(sample.alpha));
    }

    async render(index, width = this.width, height = this.height) {
        if (index === 0 && this.first) {
            const first = this.first;
            this.first = null;
            if (width === first.width && height === first.height) return first;
            try {
                return await bitmapOf(first, width, height, first);
            } finally {
                first.close();
            }
        }
        const pts = this.presented[index], d = this.decodeIndex[index];
        const stale = !this.color || this.color.state === 'closed';
        const dropped = pts <= this.lastOut && !this.ready.has(pts);
        if (!this.complete(pts) && (stale || dropped || this.keyBefore[d] > this.next)) this.reset(this.keyBefore[d]);
        while (!this.complete(pts)) {
            if (this.failure) throw this.failure;
            if (this.next < this.samples.length && this.color.decodeQueueSize < 3 && this.ready.size < 6) {
                this.feed();
                continue;
            }
            if (this.next >= this.samples.length && !this.flushed) {
                this.flushed = true;
                await Promise.all([this.color.flush(), this.alpha?.flush()]).catch(error => { this.failure ??= error; });
                continue;
            }
            if (this.flushed || (!this.ready.get(pts)?.color && pts < this.lastOut)) {
                if (this.retried === pts) throw new Error(`no frame at ${pts} µs`);
                this.retried = pts;
                this.reset(this.keyBefore[d]);
                continue;
            }
            await new Promise(resolve => {
                this.wakeUp = resolve;
                setTimeout(resolve, 50);
            });
        }
        const entry = this.ready.get(pts);
        this.ready.delete(pts);
        for (const [at, other] of this.ready) {
            if (at < pts) {
                other.color?.close();
                other.alpha?.close();
                this.ready.delete(at);
            }
        }
        try {
            return entry.alpha ? await combined(entry.color, entry.alpha, width, height)
                : await bitmapOf(entry.color, width, height, { width: entry.color.displayWidth, height: entry.color.displayHeight });
        } finally {
            entry.color.close();
            entry.alpha?.close();
        }
    }

    closeDecoders() {
        for (const decoder of [this.color, this.alpha]) if (decoder && decoder.state !== 'closed') decoder.close();
        this.color = this.alpha = null;
        for (const entry of this.ready.values()) {
            entry.color?.close();
            entry.alpha?.close();
        }
        this.ready.clear();
    }

    sleep() { this.closeDecoders(); }

    close() {
        this.closeDecoders();
        this.first?.close();
        this.first = null;
    }
}

async function combined(color, alpha, wanted, high) {
    const width = color.displayWidth, height = color.displayHeight;
    const canvas = new OffscreenCanvas(width, height), ctx = canvas.getContext('2d', { willReadFrequently: true });
    ctx.drawImage(color, 0, 0, width, height);
    const image = ctx.getImageData(0, 0, width, height), out = image.data;
    const rect = alpha.visibleRect ?? { x: 0, y: 0, width: alpha.codedWidth, height: alpha.codedHeight };
    let luma, stride, left = rect.x, top = rect.y;
    if (alpha.format && /^(I4|NV12)/.test(alpha.format)) {
        luma = new Uint8Array(alpha.allocationSize());
        const layout = await alpha.copyTo(luma);
        stride = layout[0].stride;
        luma = luma.subarray(layout[0].offset);
    } else {
        const grey = new OffscreenCanvas(rect.width, rect.height).getContext('2d', { willReadFrequently: true });
        grey.drawImage(alpha, 0, 0, rect.width, rect.height);
        const rgba = grey.getImageData(0, 0, rect.width, rect.height).data;
        luma = new Uint8Array(rect.width * rect.height);
        for (let i = 0; i < luma.length; i++) luma[i] = rgba[4 * i];
        stride = rect.width;
        left = top = 0;
    }
    for (let y = 0; y < height; y++) {
        const row = (top + Math.min(rect.height - 1, Math.floor(y * rect.height / height))) * stride + left;
        for (let x = 0; x < width; x++) out[4 * (y * width + x) + 3] = luma[row + Math.min(rect.width - 1, Math.floor(x * rect.width / width))];
    }
    ctx.putImageData(image, 0, 0);
    return bitmapOf(canvas, wanted, high, canvas);
}

export class LiveVideo {
    static async open(bytes, type, url = null) {
        if (typeof document === 'undefined') throw new Error('no <video>');
        const video = document.createElement('video');
        const own = url ? null : URL.createObjectURL(new Blob([bytes], { type }));
        Object.assign(video, { muted: true, loop: true, playsInline: true, autoplay: true, preload: 'auto', src: url ?? own });
        await new Promise((resolve, reject) => {
            video.onloadeddata = resolve;
            video.onerror = () => reject(new Error(`${type} does not play here`));
        });
        video.play().catch(() => {});
        return new LiveVideo(video, own);
    }

    constructor(video, url) {
        this.video = video;
        this.url = url;
        this.width = video.videoWidth;
        this.height = video.videoHeight;
        this.seconds = Number.isFinite(video.duration) ? video.duration : 1;
        const count = Math.max(2, Math.min(MAX_FRAMES, Math.round(this.seconds * 30)));
        this.starts = Array.from({ length: count }, (_, i) => Math.round(i * 1e6 / 30));
        this.duration = Math.round(this.seconds * 1e6);
    }

    at(seconds) {
        const video = this.video;
        if (video.paused) video.play().catch(() => {});
        if (Number.isFinite(seconds) && !video.seeking && Math.abs(video.currentTime - seconds) > 0.25 && Math.abs(video.currentTime - seconds) < this.seconds - 0.25) video.currentTime = seconds;
        return video.readyState >= 2 ? video : null;
    }

    sleep() { this.video.pause(); }

    close() {
        this.video.pause();
        this.video.removeAttribute('src');
        this.video.load();
        if (this.url) URL.revokeObjectURL(this.url);
    }
}
