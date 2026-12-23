import { Value } from './Value.js';
import { parseInt64, eq, ClosedRange } from './swift.js';

export class LoomMediaSource {
    static dataMarker = 'data';

    constructor(fields) {
        this.kind = fields.kind;
        this.name = fields.name;
        this.isData = fields.isData;
        this.flags = fields.flags;
        this.loop = fields.loop;
        this.once = fields.once;
        this.still = fields.still;
        this.last = fields.last;
        this.playing = fields.playing;
        this.autoplay = fields.autoplay;
        this.from = fields.from;
        this.to = fields.to;
        this.replay = fields.replay;
        this.frameTriggers = fields.frameTriggers;
    }

    static init$_(source) {
        const parts = source.split(':');
        if (!(parts.length >= 2 && parts[0].length > 0)) return null;
        const kind = parts.shift();
        const isData = parts.length >= 2 && parts[0] === LoomMediaSource.dataMarker;
        if (isData) parts.shift();
        const name = parts.shift();
        if (name.length === 0) return null;
        const options = new Map();
        const triggers = new Set();
        for (const flag of parts) {
            const equals = flag.indexOf('=');
            if (equals < 0) continue;
            const key = flag.slice(0, equals);
            const value = flag.slice(equals + 1);
            options.set(key, value);
            if (key === 'at') {
                for (const item of value.split(',')) {
                    if (item.length === 0) continue;
                    const frame = parseInt64(item);
                    if (frame !== null && frame >= 0) triggers.add(frame);
                }
            }
        }
        const intOption = key => {
            const v = options.has(key) ? parseInt64(options.get(key)) : null;
            return v === null ? null : Math.max(0, v);
        };
        return new LoomMediaSource({
            kind, name, isData,
            flags: parts,
            loop: parts.includes('loop'),
            once: parts.includes('once'),
            still: parts.includes('still'),
            last: parts.includes('last'),
            playing: !parts.includes('paused'),
            autoplay: !parts.includes('manual'),
            from: intOption('from'),
            to: intOption('to'),
            replay: options.get('play') ?? null,
            frameTriggers: [...triggers].sort((a, b) => a - b),
        });
    }

    clone() { return new LoomMediaSource({ ...this, flags: this.flags.slice(), frameTriggers: this.frameTriggers.slice() }); }

    equals(o) {
        return o instanceof LoomMediaSource && this.kind === o.kind && this.name === o.name && this.isData === o.isData
            && eq(this.flags, o.flags) && this.loop === o.loop && this.once === o.once && this.still === o.still && this.last === o.last
            && this.playing === o.playing && this.autoplay === o.autoplay && this.from === o.from && this.to === o.to
            && this.replay === o.replay && eq(this.frameTriggers, o.frameTriggers);
    }

    get dataID() { return this.isData ? this.name : null; }

    get identity() { return this.isData ? `${this.kind}:${LoomMediaSource.dataMarker}:${this.name}` : `${this.kind}:${this.name}`; }

    frameRange(count) {
        if (!(count > 0)) return null;
        const final = count - 1;
        const start = Math.min(this.from ?? 0, final);
        const end = Math.min(this.to ?? final, final);
        const range = start <= end ? new ClosedRange(start, end) : new ClosedRange(end, start);
        return this.last ? new ClosedRange(range.upperBound, range.upperBound) : range;
    }

    frameTriggers$count(count) {
        if (!(count > 0)) return [];
        return this.frameTriggers.filter(f => f < count);
    }
}

export class LoomMediaPlaybackEvent {
    static ended(frame) {
        return Value.record({ event: Value.string('end'), frame: Value.int(frame) });
    }

    static looped(frame) {
        return Value.record({ event: Value.string('loop'), frame: Value.int(frame) });
    }

    static reached(frame) {
        return Value.record({ event: Value.string('frame'), frame: Value.int(frame) });
    }

    static loaded(frames) {
        return Value.record({ event: Value.string('load'), frames: Value.int(frames) });
    }
}
