function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function remainder(x, y) {
    if (!Number.isFinite(x) || Number.isNaN(y) || y === 0) return NaN;
    if (!Number.isFinite(y)) return x;
    const r = x % y, ay = Math.abs(y), ar = Math.abs(r);
    if (ar > ay / 2) return r - Math.sign(r) * ay;
    if (ar === ay / 2) {
        const q = Math.round((x - r) / y);
        if (q % 2 !== 0) return r - Math.sign(r) * ay;
    }
    return r;
}

const TRACKS = Object.freeze(['opacity', 'scale', 'scaleX', 'scaleY', 'rotation', 'x', 'y']);

export class LoomKeyframeSettle {
    constructor(tracks, duration) {
        this.tracks = tracks;
        this.duration = duration;
    }

    static get tracks() { return TRACKS; }

    equals(o) {
        return o instanceof LoomKeyframeSettle && this.duration === o.duration && this.tracks.length === o.tracks.length
            && this.tracks.every((t, i) => t === o.tracks[i]);
    }

    static init$leaving$maximumDuration(frames, maximumDuration = Infinity) {
        if (!(frames.settle > 0)) return null;
        const tracks = TRACKS.filter(t => frames.values.has(t));
        const duration = smin(frames.settle, maximumDuration);
        if (tracks.length === 0) return null;
        return new LoomKeyframeSettle(tracks, duration);
    }

    moves(track) { return this.tracks.includes(track); }

    share(elapsed) {
        if (!(elapsed < this.duration)) return null;
        return smax(0, elapsed / this.duration);
    }

    static degrees(shown, model, share) {
        const start = remainder(shown, 360), end = remainder(model, 360);
        return start + (end - start) * share;
    }
}
