export class LoomAtlasGeometry {
    static frame(index, columns, width, height, margin, spacing) {
        if (!(index >= 0 && columns > 0 && width > 0 && height > 0 && margin >= 0 && spacing >= 0)) return null;
        function offset(index, size) {
            const stride = size + spacing;
            if (!Number.isSafeInteger(stride)) return null;
            const off = index * stride;
            if (!Number.isSafeInteger(off)) return null;
            const start = margin + off;
            if (!Number.isSafeInteger(start) || !(start <= Number.MAX_SAFE_INTEGER - size)) return null;
            return start;
        }
        const x = offset(index % columns, width);
        if (x === null) return null;
        const y = offset(Math.trunc(index / columns), height);
        if (y === null) return null;
        return { x, y, width, height };
    }
}

export class LoomSpriteEvent {
    constructor(frame, name) {
        this.frame = frame;
        this.name = name;
    }
    clone() { return new LoomSpriteEvent(this.frame, this.name); }
    equals(o) { return o instanceof LoomSpriteEvent && o.frame === this.frame && o.name === this.name; }
}

export class LoomSpriteClip {
    constructor(name, frames, fps = 10, loop = true, next = null, events = []) {
        this.name = name;
        this.frames = frames.length === 0 ? [0] : frames;
        const capped = fps < 240 ? fps : 240;
        this.fps = Number.isFinite(fps) ? Math.fround(capped >= 0 ? capped : 0) : 10;
        this.loop = loop;
        this.next = next;
        this.events = events;
    }
    clone() {
        const c = new LoomSpriteClip(this.name, this.frames.slice(), this.fps, this.loop, this.next, this.events.map(e => e.clone()));
        return c;
    }
    equals(o) {
        return o instanceof LoomSpriteClip && o.name === this.name && o.fps === this.fps && o.loop === this.loop && o.next === this.next
            && o.frames.length === this.frames.length && o.frames.every((f, i) => f === this.frames[i])
            && o.events.length === this.events.length && o.events.every((e, i) => e.equals(this.events[i]));
    }
}

export class LoomSpriteSheet {
    static maxClips = 64;
    static maxFramesPerClip = 256;
    static maxEventsPerClip = 32;

    constructor(image, frameWidth, frameHeight, columns, margin = 0, spacing = 0, clips = []) {
        this.image = image;
        this.frameWidth = Math.max(1, frameWidth);
        this.frameHeight = Math.max(1, frameHeight);
        this.columns = Math.max(1, columns);
        this.margin = Math.max(0, margin);
        this.spacing = Math.max(0, spacing);
        this.clips = clips.slice(0, LoomSpriteSheet.maxClips);
    }

    clone() {
        return new LoomSpriteSheet(this.image, this.frameWidth, this.frameHeight, this.columns, this.margin, this.spacing, this.clips.map(c => c.clone()));
    }
    equals(o) {
        return o instanceof LoomSpriteSheet && o.image === this.image && o.frameWidth === this.frameWidth && o.frameHeight === this.frameHeight
            && o.columns === this.columns && o.margin === this.margin && o.spacing === this.spacing
            && o.clips.length === this.clips.length && o.clips.every((c, i) => c.equals(this.clips[i]));
    }

    clipIndex(name) {
        const i = this.clips.findIndex(c => c.name === name);
        return i < 0 ? null : i;
    }

    sourceRect(frame) {
        return LoomAtlasGeometry.frame(Math.max(0, frame), this.columns, this.frameWidth, this.frameHeight, this.margin, this.spacing)
            ?? { x: 0, y: 0, width: 0, height: 0 };
    }
}
