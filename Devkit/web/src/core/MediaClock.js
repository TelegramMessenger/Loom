import { LoomMediaSource, LoomMediaPlaybackEvent } from './MediaSource.js';
import { eq } from './swift.js';

export class LoomMediaTimeline {
    constructor(starts, duration) {
        this.starts = starts;
        this.duration = duration;
    }

    clone() { return new LoomMediaTimeline(this.starts.slice(), this.duration); }
    equals(o) { return o instanceof LoomMediaTimeline && eq(this.starts, o.starts) && this.duration === o.duration; }

    get isAnimated() { return this.starts.length > 1 && this.duration > 0 && Number.isFinite(this.duration); }

    end(frame) { return frame + 1 < this.starts.length ? this.starts[frame + 1] : this.duration; }

    frame(time) {
        let low = 0, high = this.starts.length;
        while (high - low > 1) {
            const middle = Math.trunc((low + high) / 2);
            if (this.starts[middle] <= time) low = middle; else high = middle;
        }
        return low;
    }

    time(frame) {
        if (!(frame >= 0 && frame < this.starts.length)) return 0;
        const end = this.end(frame);
        return Math.max(0, end - Math.min(0.0001, (end - this.starts[frame]) / 2));
    }
}

function rangeCount(r) { return r.upperBound - r.lowerBound + 1; }

class Shown {
    constructor(frame, moves, events) {
        this.frame = frame;
        this.moves = moves;
        this.events = events;
    }
    equals(o) { return o instanceof Shown && this.frame === o.frame && this.moves === o.moves && eq(this.events, o.events); }
}

class Run {
    constructor(identity, range, replay, repeats) {
        this.identity = identity;
        this.range = range;
        this.replay = replay;
        this.repeats = repeats;
    }
    equals(o) {
        return o instanceof Run && this.identity === o.identity && this.range.equals(o.range) && this.replay === o.replay && this.repeats === o.repeats;
    }
}

export class LoomMediaClock {
    static Shown = Shown;

    constructor() {
        this.run = null;
        this.start = 0.0;
        this.held = null;
        this.step = -1;
        this.loaded = null;
    }

    clone() { return Object.assign(Object.create(LoomMediaClock.prototype), this); }

    show(source, timeline, now, inActiveWindow = true) {
        const range = source.frameRange(timeline.starts.length);
        if (range === null) return new Shown(0, false, []);
        const events = [];
        if (this.loaded !== source.identity) {
            this.loaded = source.identity;
            events.push(LoomMediaPlaybackEvent.loaded(timeline.starts.length));
        }
        const from = timeline.starts[range.lowerBound], length = timeline.end(range.upperBound) - from;
        if (!(timeline.isAnimated && length > 0 && !source.waits)) {
            this.run = null;
            return new Shown(range.lowerBound, false, events);
        }
        const next = new Run(source.identity, range, source.replay, source.repeats);
        if (this.run === null || !this.run.equals(next)) {
            this.run = next;
            this.start = now;
            this.held = null;
            this.step = -1;
        }
        const plays = source.playing && inActiveWindow;
        if (plays) {
            if (this.held !== null) this.start = now - this.held;
            this.held = null;
        } else if (this.held === null) {
            this.held = Math.max(0, now - this.start);
        }
        const elapsed = this.held ?? Math.max(0, now - this.start);
        const pass = next.repeats ? Math.floor(elapsed / length) : 0;
        const ended = !next.repeats && elapsed >= length;
        const frame = ended ? range.upperBound : Math.min(range.upperBound, Math.max(range.lowerBound, timeline.frame(from + elapsed - pass * length)));
        const reached = Math.trunc(Math.min(pass, 1e9)) * rangeCount(range) + frame - range.lowerBound;
        this.passed(source, timeline, range, ended ? rangeCount(range) : reached, events);
        return new Shown(frame, plays && !ended, events);
    }

    passed(source, timeline, range, reached, events) {
        if (!(reached > this.step)) return;
        const count = rangeCount(range);
        const triggers = source.frameTriggers$count(timeline.starts.length).filter(f => range.contains(f));
        for (let next = Math.max(this.step + 1, reached - count + 1); next <= reached; next++) {
            const frame = range.lowerBound + next % count;
            if (next > 0 && frame === range.lowerBound) {
                events.push(source.repeats ? LoomMediaPlaybackEvent.looped(range.upperBound) : LoomMediaPlaybackEvent.ended(range.upperBound));
                if (!source.repeats) break;
            }
            if (triggers.includes(frame)) events.push(LoomMediaPlaybackEvent.reached(frame));
        }
        this.step = reached;
    }
}

export function install() {
    Object.defineProperties(LoomMediaSource.prototype, {
        controlsPlayback: {
            configurable: true,
            get() {
                return this.isData || this.loop || this.once || this.still || this.last || !this.playing || !this.autoplay || this.from !== null
                    || this.to !== null || this.replay !== null || this.frameTriggers.length > 0;
            },
        },
        repeats: {
            configurable: true,
            get() { return this.loop || !(this.isData || this.once || this.last || !this.autoplay || this.from !== null || this.to !== null || this.replay !== null); },
        },
        waits: {
            configurable: true,
            get() { return this.still || this.last || (!this.autoplay && this.replay === null); },
        },
    });
}
