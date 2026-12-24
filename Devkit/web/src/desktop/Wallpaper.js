import { CGRect, CGSize, CGPoint } from '../core/geometry.js';
import { K } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { LoomWallpaperGradient, LoomWallpaperLayout } from '../core/WallpaperGradient.js';
import { Blend } from './Blend.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Ink, Log } from './Theme.js';

const F = Math.fround;

export class Wallpaper {
    constructor(inks, phase, duration, rotation, canvas, pattern) {
        this.inks = inks;
        this.phase = phase;
        this.duration = duration;
        this.rotation = rotation;
        this.canvas = canvas;
        this.pattern = pattern;
    }

    static init$_$_(value, palette) {
        if (value.k !== K.record) return null;
        const g = value.v;
        if (g.get('type')?.text !== 'wallpaper') return null;
        const name = g.get('pattern')?.text ?? '';
        const colors = g.get('colors');
        let inks;
        if (colors != null && colors.k === K.list) {
            if (!(colors.v.length > 0 || name.length > 0)) return null;
            inks = colors.v.map(v => palette.ink$_$_(ColorRef.init$_(v), 'clear').opaque(1));
        } else if (colors == null || colors.k === K.null) {
            inks = [palette.ink$_$_(ColorRef.token('card'), 'background').opaque(1)];
        } else {
            return null;
        }
        const pattern = colors?.asList == null || name.length === 0 ? null : new WallpaperPattern(name, g, inks.length, palette.isDark);
        return new Wallpaper(
            inks,
            g.get('phase')?.asInt ?? 0,
            g.get('duration')?.asDouble ?? 0.5,
            g.get('rotation')?.asDouble ?? 0,
            g.get('canvas'),
            pattern,
        );
    }

    get colors() { return this.inks.map(ink => [F(ink.r), F(ink.g), F(ink.b)]); }
}

let softLight;

export class WallpaperPattern {
    static get blend() {
        if (softLight === undefined) softLight = Blend.init$_('softLightBlendMode');
        return softLight;
    }

    constructor(name, fields, colors, dark) {
        this.name = name;
        const sides = fields.get('patternSize')?.asList ?? null;
        this.size = sides !== null && sides.length === 2 ? new CGSize(sides[0].asDouble ?? 0, sides[1].asDouble ?? 0) : null;
        const invert = fields.get('invert');
        const inverted = (invert == null || invert.k === K.null ? null : invert.isTruthy) ?? dark;
        this.blends = colors > 1 && !inverted;
        this.opacity = this.blends ? Math.min(1, Math.abs(fields.get('intensity')?.asDouble ?? 50) / 100) : 1;
        this.tiled = colors > 1;
        this.fromBottom = colors > 0;
    }

    tiles(picture, frame) {
        return LoomWallpaperLayout.tileRects(frame.size, this.size ?? picture, this.tiled).map(tile => {
            const y = this.fromBottom ? frame.height - tile.maxY : tile.minY;
            return new CGRect(frame.minX + tile.minX, frame.minY + y, tile.width, tile.height);
        });
    }
}

class Picture {
    constructor(bgra, width, height) {
        this.bgra = bgra;
        this.width = width;
        this.height = height;
    }

    frame(area) {
        return area.insetBy(-area.width / (this.width - 2), -area.height / (this.height - 2));
    }
}

const colorsEqual = (a, b) => a.length === b.length && a.every((x, i) => x.length === b[i].length && x.every((v, j) => v === b[i][j]));

export class WallpaperMotion {
    static Picture = Picture;

    constructor() {
        this.turn = 0;
        this.colors = [];
        this.size = CGSize.zero;
        this.phase = 0;
        this.from = [];
        this.steps = [];
        this.started = 0.0;
        this.duration = 0.0;
        this.shown = null;
    }

    picture(wallpaper, frame, time, reducesMotion = false) {
        const size = LoomWallpaperGradient.imageSize(frame), colors = wallpaper.colors;
        if (!(size.width > 0 && size.height > 0)) return null;
        if (reducesMotion) this.steps = [];
        if (!colorsEqual(colors, this.colors) || (!size.equals(this.size) && this.steps.length === 0)) {
            this.colors = colors;
            this.phase = wallpaper.phase;
            this.steps = [];
            this.shown = null;
        } else if (wallpaper.phase !== this.phase) {
            this.from = this.positions(this.step(time));
            this.duration = Math.min(wallpaper.duration, 60);
            this.steps = !reducesMotion && wallpaper.duration > 0.001 && Number.isFinite(wallpaper.duration) ? LoomWallpaperGradient.morphSteps(this.duration) : [];
            this.phase = wallpaper.phase;
            this.started = time;
            this.shown = null;
        }
        if (!size.equals(this.size)) {
            this.size = size;
            this.shown = null;
        }
        const step = this.step(time);
        if (this.shown !== null && this.shown.step === step) return { picture: this.shown.picture, moving: this.steps.length > 0 };
        const picture = WallpaperMotion.picture(size, colors, this.positions(step));
        this.shown = { step, picture };
        return { picture, moving: this.steps.length > 0 };
    }

    positions(step) {
        const end = LoomWallpaperGradient.positions(this.phase);
        return this.steps.length === 0 ? end : LoomWallpaperGradient.morphedPositions(this.from, end, step);
    }

    step(time) {
        const steps = this.steps;
        if (steps.length === 0) return 1;
        const place = Math.max(0, time - this.started) / this.duration;
        if (place >= 1) {
            this.steps = [];
            return 1;
        }
        const index = place * (steps.length - 1), low = Math.trunc(index), part = index - low;
        return steps[low] + (steps[Math.min(low + 1, steps.length - 1)] - steps[low]) * part;
    }

    static picture(size, colors, positions) {
        const w = Math.trunc(size.width), h = Math.trunc(size.height);
        const inner = LoomWallpaperGradient.pixels(w, h, w * 4, colors, positions);
        const bgra = new Uint8Array((w + 2) * (h + 2) * 4);
        let at = 0;
        const copy = (from, to) => {
            for (let i = from; i < to; i++) bgra[at++] = inner[i];
        };
        for (let y = -1; y <= h; y++) {
            const row = Math.min(h - 1, Math.max(0, y)) * w * 4;
            copy(row, row + 4);
            copy(row, row + w * 4);
            copy(row + (w - 1) * 4, row + w * 4);
        }
        return new Picture(bgra, w + 2, h + 2);
    }
}

function paintWallpaper(wallpaper, e, c, bounds, radii) {
    const canvasSize = LoomWallpaperLayout.canvas(wallpaper.canvas ?? null, this.screen);
    const frame = new CGRect(bounds.origin.x, bounds.origin.y, (canvasSize ?? bounds.size).width, (canvasSize ?? bounds.size).height);
    const inks = wallpaper.inks;
    if (!(frame.width > 0 && frame.height > 0)) return;
    try {
        switch (inks.length) {
            case 0: return;
            case 1: c.fill$_$_$_$gradient$border$borderInk$dash(bounds.intersection(frame), radii, inks[0]); break;
            case 2: {
                const [from, to] = LoomWallpaperLayout.points(frame.size, wallpaper.rotation);
                const point = p => new CGPoint(p.x * frame.width, p.y * frame.height);
                c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, null, Painter.linear(point(from), point(to), [{ at: 0, ink: inks[1] }, { at: 1, ink: inks[0] }], bounds.size));
                break;
            }
            default: {
                const motion = this.wallpapers.get(e) ?? new WallpaperMotion();
                this.wallpapers.set(e, motion);
                motion.turn = this.turn;
                const made = motion.picture(wallpaper, frame.size, this.time, this.reducesMotion);
                if (made === null) return;
                const { picture, moving } = made;
                c.pixels$_$width$_$picture$_(picture.bgra, picture.width, bounds, picture.frame(frame), radii);
                if (moving) this.again(1.0 / 60);
            }
        }
    } finally {
        if (wallpaper.pattern !== null) paintPattern.call(this, wallpaper.pattern, c, bounds, frame, radii);
    }
}

function paintPattern(pattern, c, bounds, frame, radii) {
    const images = this.images;
    const art = images.art(pattern.name);
    if (art === null || images.loading(pattern.name)) return;
    const size = images.size(pattern.name);
    if (size === null) return;
    const tiles = pattern.tiles(size, frame);
    if (tiles.length === 0) return;
    const first = tiles[0];
    if (!pattern.blends) {
        c.clipping(bounds, radii, clipped => {
            for (const tile of tiles) this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(pattern.name, clipped, tile, new Radii(), 'stretch', new Ink(0, 0, 0), null);
        });
        return;
    }
    const blend = WallpaperPattern.blend;
    if (art.$ !== 'bitmap' || blend === null) {
        Log.note(`no blending for the vector pattern ${pattern.name}`);
        return;
    }
    c.pattern(art._0, blend, bounds, first, tiles.length, radii, pattern.opacity);
}

const painterMembers = {
    paint$_$_$_$_$_$Wallpaper: paintWallpaper,
    paint$_$_$_$_$_$WallpaperPattern: paintPattern,
    paint$_$_$_$_$_(first, ...rest) {
        return first instanceof WallpaperPattern ? paintPattern.call(this, first, ...rest) : paintWallpaper.call(this, first, ...rest);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
