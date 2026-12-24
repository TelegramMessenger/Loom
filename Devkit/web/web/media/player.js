const PLAY = 0, PAUSE = 1, STOP = 3, NEXT = 4, PREVIOUS = 5, SEEK = 6, SET_POSITION = 7;
const STEP = 10e6;

export class MediaPlayer {
    constructor() {
        this.position = null;
        this.event = null;
        this.artists = [];
        this.track = '';
        this.length = -1;
        this.rate = 1;
        this.exported = false;
    }

    get session() { return typeof navigator !== 'undefined' ? navigator.mediaSession ?? null : null; }

    connect(position, event) {
        if (this.event || !this.session) return false;
        this.position = position;
        this.event = event;
        return true;
    }

    artist(name) { this.artists.push(String(name)); }

    publish(status, rate, track, length, title, next, previous, seek) {
        const session = this.session;
        const artists = this.artists;
        this.artists = [];
        if (!session || !this.event) return;
        Object.assign(this, { track: String(track), length: Number(length), rate: Number(rate) || 1 });
        if (typeof MediaMetadata !== 'undefined') session.metadata = new MediaMetadata({ title: String(title), artist: artists.join(', ') });
        session.playbackState = status === 'Playing' ? 'playing' : status === 'Paused' ? 'paused' : 'none';
        const send = (kind, value = 0, id = '') => this.event(kind, value, id);
        const handlers = {
            play: () => send(PLAY),
            pause: () => send(PAUSE),
            stop: () => send(STOP),
            nexttrack: next ? () => send(NEXT) : null,
            previoustrack: previous ? () => send(PREVIOUS) : null,
            seekto: seek ? details => send(SET_POSITION, Math.round(details.seekTime * 1e6), this.track) : null,
            seekforward: seek ? details => send(SEEK, Math.round((details.seekOffset ?? STEP / 1e6) * 1e6)) : null,
            seekbackward: seek ? details => send(SEEK, -Math.round((details.seekOffset ?? STEP / 1e6) * 1e6)) : null,
        };
        for (const [action, handler] of Object.entries(handlers)) {
            try { session.setActionHandler(action, handler); } catch {}
        }
        this.update();
    }

    update(position = null) {
        const session = this.session;
        if (!session?.setPositionState || !(this.length > 0)) return;
        const duration = this.length / 1e6;
        const at = Number(position ?? this.position?.() ?? 0) / 1e6;
        try {
            session.setPositionState({ duration, playbackRate: this.rate > 0 ? this.rate : 1, position: Math.min(duration, Math.max(0, at)) });
        } catch {}
    }

    register() {
        if (!this.event) return false;
        this.exported = true;
        return true;
    }

    seeked(position) { if (this.exported) this.update(position); }

    withdraw() {
        const session = this.session;
        this.exported = false;
        if (!session) return;
        session.metadata = null;
        session.playbackState = 'none';
        for (const action of ['play', 'pause', 'stop', 'nexttrack', 'previoustrack', 'seekto', 'seekforward', 'seekbackward']) {
            try { session.setActionHandler(action, null); } catch {}
        }
    }
}
