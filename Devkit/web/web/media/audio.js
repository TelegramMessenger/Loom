export const RATE = 48000;
const BLOCK = 480;
const QUEUED = BLOCK * 10;
const STALLED = 250;
const maxSamples = size => Math.max(8 << 20, size * 512) / 2;

let context = null;

export function audioContext() {
    if (context) return context;
    const Context = globalThis.AudioContext ?? globalThis.webkitAudioContext;
    if (!Context) return null;
    context = new Context({ sampleRate: RATE, latencyHint: 'interactive' });
    if (context.state !== 'running' && typeof addEventListener === 'function') {
        const resume = () => {
            context.resume().catch(() => {});
            if (context.state === 'running') for (const kind of ['pointerdown', 'keydown', 'touchend']) removeEventListener(kind, resume, true);
        };
        for (const kind of ['pointerdown', 'keydown', 'touchend']) addEventListener(kind, resume, true);
    }
    return context;
}

export function isOggOpus(bytes) {
    const text = (at, s) => [...s].every((ch, i) => bytes[at + i] === ch.charCodeAt(0));
    return text(0, 'OggS') && bytes.length > 36 && text(28, 'OpusHead');
}

export function oggPackets(bytes) {
    const packets = [];
    packets.granule = 0;
    let at = 0, serial = null, partial = [];
    while (at + 27 <= bytes.length) {
        if (!(bytes[at] === 0x4f && bytes[at + 1] === 0x67 && bytes[at + 2] === 0x67 && bytes[at + 3] === 0x53)) break;
        const view = new DataView(bytes.buffer, bytes.byteOffset + at);
        const pageSerial = view.getUint32(14, true), segments = bytes[at + 26];
        let body = at + 27 + segments;
        if (body > bytes.length) break;
        const mine = serial === null || serial === pageSerial;
        serial ??= pageSerial;
        const granule = view.getUint32(6, true) + view.getUint32(10, true) * 4294967296;
        if (mine && view.getInt32(10, true) !== -1) packets.granule = granule;
        for (let i = 0; i < segments; i++) {
            const length = bytes[at + 27 + i];
            if (mine) partial.push(bytes.subarray(body, body + length));
            body += length;
            if (mine && length < 255) {
                const total = partial.reduce((n, p) => n + p.length, 0), packet = new Uint8Array(total);
                let k = 0;
                for (const p of partial) {
                    packet.set(p, k);
                    k += p.length;
                }
                packets.push(packet);
                partial = [];
            }
        }
        at = body;
    }
    return packets;
}

let OpusDecoder = null;

export async function decodeOpus(bytes) {
    const packets = oggPackets(bytes);
    const head = packets[0];
    if (!head || head.length < 19) throw new Error('no OpusHead');
    const view = new DataView(head.buffer, head.byteOffset, head.byteLength);
    const channels = head[9], preSkip = view.getUint16(10, true), family = head[18];
    const options = { channels, preSkip };
    if (family !== 0 && head.length >= 21 + channels) {
        Object.assign(options, { streamCount: head[19], coupledStreamCount: head[20], channelMappingTable: Array.from(head.subarray(21, 21 + channels)) });
    }
    OpusDecoder ??= (await import('../vendor/opus-decoder/OpusDecoder.js')).default;
    const decoder = new OpusDecoder(options);
    await decoder.ready;
    try {
        const limit = maxSamples(bytes.length);
        const planes = [];
        let total = 0;
        for (let i = 2; i < packets.length; i += 64) {
            const { channelData, samplesDecoded } = decoder.decodeFrames(packets.slice(i, i + 64));
            total += samplesDecoded;
            if (total > limit) throw new Error('decodes past its limit');
            planes.push(channelData.map(plane => plane.slice(0, samplesDecoded)));
        }
        if (packets.granule > preSkip) total = Math.min(total, packets.granule - preSkip);
        const out = Array.from({ length: Math.max(1, planes[0]?.length ?? channels) }, () => new Float32Array(total));
        let at = 0;
        for (const chunk of planes) {
            chunk.forEach((plane, c) => out[c]?.set(plane.subarray(0, Math.max(0, total - at)), at));
            at += chunk[0]?.length ?? 0;
        }
        return { channels: out, rate: 48000, length: total };
    } finally {
        decoder.free();
    }
}

export async function decodeAudio(bytes) {
    const ctx = audioContext();
    if (!ctx) throw new Error('no Web Audio');
    try {
        return await ctx.decodeAudioData(bytes.slice().buffer);
    } catch (error) {
        if (!isOggOpus(bytes)) throw error;
        const decoded = await decodeOpus(bytes);
        const buffer = ctx.createBuffer(decoded.channels.length, Math.max(1, decoded.length), decoded.rate);
        decoded.channels.forEach((plane, c) => buffer.copyToChannel(plane, c));
        return buffer;
    }
}

export class Sounds {
    constructor() {
        this.last = 0;
        this.playing = new Map();
    }

    audible() {
        const ctx = context;
        if (ctx?.state === 'running') return true;
        return typeof navigator !== 'undefined' && navigator.userActivation ? navigator.userActivation.hasBeenActive : false;
    }

    play(bytes, volume) {
        const ctx = audioContext();
        if (!ctx || !bytes || bytes.length === 0) return 0;
        const id = this.last = (this.last + 1) >>> 0 || 1;
        const gain = ctx.createGain();
        gain.gain.value = Math.max(0, Number(volume) || 0);
        gain.connect(ctx.destination);
        const entry = { gain, node: null, stopped: false, decoded: null };
        this.playing.set(id, entry);
        entry.decoded = decodeAudio(Uint8Array.from(bytes)).then(buffer => {
            if (entry.stopped) return buffer;
            const node = ctx.createBufferSource();
            node.buffer = buffer;
            node.connect(gain);
            node.onended = () => this.finish(id);
            entry.node = node;
            node.start();
            return buffer;
        }, error => {
            console.warn(`Loom sound ${id}: ${error?.message ?? error}`);
            this.finish(id);
            return null;
        });
        return id;
    }

    beep() {
        const ctx = audioContext();
        if (!ctx) return;
        const tone = ctx.createOscillator(), gain = ctx.createGain();
        tone.frequency.value = 880;
        gain.gain.setValueAtTime(0.15, ctx.currentTime);
        gain.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + 0.15);
        tone.connect(gain).connect(ctx.destination);
        tone.start();
        tone.stop(ctx.currentTime + 0.15);
    }

    volume(id, volume) {
        const entry = this.playing.get(id >>> 0);
        if (entry) entry.gain.gain.value = Math.max(0, Number(volume) || 0);
    }

    stop(id) {
        const entry = this.playing.get(id >>> 0);
        if (!entry) return;
        entry.stopped = true;
        try { entry.node?.stop(); } catch {}
        this.finish(id >>> 0);
    }

    finish(id) {
        const entry = this.playing.get(id);
        if (!entry) return;
        this.playing.delete(id);
        entry.gain.disconnect();
    }
}

const WORKLET = `
class LoomStream extends AudioWorkletProcessor {
    constructor() {
        super();
        this.queue = [];
        this.offset = 0;
        this.queued = 0;
        this.quanta = 0;
        this.consumed = 0;
        this.port.onmessage = ({ data }) => {
            if (data.samples) {
                this.queue.push(data.samples);
                this.queued += data.samples.length;
            } else if (data.clear) {
                this.queue = [];
                this.offset = 0;
                this.queued = 0;
            }
        };
    }
    process(inputs, outputs) {
        const out = outputs[0], left = out[0], right = out[1] ?? null;
        for (let i = 0; i < left.length; i++) {
            if (this.queued < 2) {
                left[i] = 0;
                if (right) right[i] = 0;
                continue;
            }
            const chunk = this.queue[0];
            const l = chunk[this.offset], r = chunk[this.offset + 1];
            if (right) { left[i] = l; right[i] = r; } else left[i] = (l + r) / 2;
            this.offset += 2;
            this.queued -= 2;
            this.consumed += 2;
            if (this.offset >= chunk.length) { this.queue.shift(); this.offset = 0; }
        }
        if (++this.quanta % 4 === 0) {
            this.port.postMessage({ consumed: this.consumed, queued: this.queued });
            this.consumed = 0;
        }
        return true;
    }
}
registerProcessor('loom-stream', LoomStream);
`;

export class AudioOutput {
    constructor() {
        this.node = null;
        this.starting = null;
        this.running = false;
        this.failed = false;
        this.queued = 0;
        this.consumed = 0;
        this.fill = null;
        this.lost = null;
    }

    get wanted() { return QUEUED * 2; }

    start(fill, lost) {
        this.fill = fill;
        this.lost = lost;
        this.running = true;
        if (this.node || this.starting) {
            this.pump();
            return true;
        }
        const ctx = audioContext();
        if (!ctx?.audioWorklet) return false;
        const url = URL.createObjectURL(new Blob([WORKLET], { type: 'text/javascript' }));
        this.starting = ctx.audioWorklet.addModule(url).then(() => {
            URL.revokeObjectURL(url);
            this.node = new AudioWorkletNode(ctx, 'loom-stream', { numberOfInputs: 0, outputChannelCount: [2] });
            this.node.connect(ctx.destination);
            this.node.port.onmessage = ({ data }) => {
                this.queued = data.queued;
                if (data.consumed > 0) this.consumed = performance.now();
                this.pump();
            };
            this.node.onprocessorerror = () => this.fail();
            ctx.addEventListener?.('statechange', () => { if (ctx.state === 'closed') this.fail(); });
            this.starting = null;
            this.pump();
        }, () => this.fail());
        return true;
    }

    fail() {
        this.failed = true;
        this.running = false;
        this.node?.disconnect();
        this.node = null;
        this.starting = null;
        const lost = this.lost;
        this.lost = null;
        lost?.();
    }

    pump() {
        if (!this.running || !this.node || this.pumping) return;
        this.pumping = true;
        try {
            for (let guard = 0; guard < 64 && this.queued < this.wanted; guard++) {
                const before = this.queued;
                this.fill?.(BLOCK);
                if (this.queued === before) break;
            }
        } finally {
            this.pumping = false;
        }
    }

    push(samples) {
        if (!this.running || !this.node || !samples || samples.length === 0) return;
        if (samples.length > this.wanted * 2 - this.queued) return;
        const copy = Float32Array.from(samples);
        this.queued += copy.length;
        this.node.port.postMessage({ samples: copy }, [copy.buffer]);
    }

    pause() {
        this.running = false;
        this.queued = 0;
        this.node?.port.postMessage({ clear: true });
    }

    playing() {
        return this.running && !this.failed && context?.state === 'running' && performance.now() - this.consumed < STALLED;
    }
}
