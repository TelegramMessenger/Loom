import { LoomMediaClock, LoomMediaTimeline } from '../core/MediaClock.js';
import { LoomMediaSource } from '../core/MediaSource.js';
import { H, u32, u32Result } from './host.js';

class Player {
    constructor(element, revision = null) {
        this.element = element;
        this.revision = revision;
        this.clock = new LoomMediaClock();
    }
}

let loop;

export class MediaPlayers {
    constructor() {
        this.sources = new Map();
        this.timelines = new Map();
        this.players = new Map();
        this.inActiveWindow = true;
        this.events = [];
    }

    static get loop() { return loop ??= LoomMediaSource.init$_('media:loop'); }

    source(name) {
        if (this.sources.has(name)) return this.sources.get(name);
        const made = LoomMediaSource.init$_(name);
        if (this.sources.size > 512) this.sources.clear();
        this.sources.set(name, made);
        return made;
    }

    timeline(id, revision = null) {
        const known = this.timelines.get(id);
        if (known !== undefined && known.revision === revision) return known.value;
        const count = u32Result(H.loom_image_frame_count(u32(id))), starts = [];
        for (let i = 0; i < count; i++) starts.push(Number(H.loom_image_frame_start(u32(id), u32(i))));
        const made = new LoomMediaTimeline(starts, Number(H.loom_image_duration(u32(id))));
        this.timelines.set(id, { revision, value: made });
        return made;
    }

    show(e, name, id, revision, now) {
        if (u32Result(H.loom_image_state(u32(id))) !== 1) return null;
        const named = this.source(name);
        const own = named != null && named.controlsPlayback ? named : null;
        const source = own ?? (u32Result(H.loom_image_frame_count(u32(id))) > 1 ? MediaPlayers.loop : null);
        if (source == null) return null;
        const known = this.players.get(e);
        const player = known !== undefined && known.element === e && known.revision === revision ? known : new Player(e, revision);
        const timeline = this.timeline(id, revision);
        const shown = player.clock.show(source, timeline, now, this.inActiveWindow);
        this.players.set(e, player);
        if (own !== null && e.style.onChange != null) for (const event of shown.events) this.events.push({ element: e, event });
        return { time: timeline.time(shown.frame), moves: shown.moves };
    }

    takeEvents() {
        if (this.events.length === 0) return [];
        const out = this.events;
        this.events = [];
        return out;
    }
}
