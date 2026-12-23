import { MemDir } from './memfs.js';
import { TextEngine, color, alpha, finite, makeCanvas } from './text.js';
import { MediaImages } from './media/images.js';
import { AudioOutput, Sounds } from './media/audio.js';
import { MediaPlayer } from './media/player.js';
import boxBlur from './blur.js';

const NAMED = ['enter', 'backspace', 'delete', 'left', 'right', 'up', 'down', 'home', 'end', 'tab', 'escape', 'pageup', 'pagedown', 'a', 'c', 'x', 'z'];
const KEYS = { Enter: 'enter', Backspace: 'backspace', Delete: 'delete', ArrowLeft: 'left', ArrowRight: 'right', ArrowUp: 'up', ArrowDown: 'down', Home: 'home', End: 'end', Tab: 'tab', Escape: 'escape', PageUp: 'pageup', PageDown: 'pagedown' };
const CURSORS = ['default', 'pointer', 'text', 'ew-resize', 'ns-resize', 'grab', 'grabbing', 'crosshair', 'not-allowed', 'copy', 'context-menu',
    'nwse-resize', 'nesw-resize', 'w-resize', 'e-resize', 'n-resize', 's-resize', 'vertical-text', 'alias'];
const BLENDS = [null, 'multiply', 'screen', 'overlay', 'darken', 'lighten', 'color-dodge', 'color-burn', 'soft-light', 'hard-light', 'difference',
    'exclusion', 'hue', 'saturation', 'color', 'luminosity', 'multiply', 'lighter', 'difference', 'color-dodge'];
const NONE = 0xffffffff;
const MOMENTUM_GAP = 0.25;
const MOMENTUM_STEP = 0.05;
const MOMENTUM_RUN = 4;
const MAX_DEPTH = 16;
const MAX_LABEL = 4096;
const GLASS_MAGIC = 0x4c474c31;
const FILTERS = typeof CanvasRenderingContext2D === 'undefined' || 'filter' in CanvasRenderingContext2D.prototype;
const MAC = typeof navigator !== 'undefined' && (/Mac|iPhone|iPad/.test(navigator.platform || '') || navigator.userAgentData?.platform === 'macOS');

export async function loadBundle(url, root = new MemDir(), mount = '/app') {
    const response = await fetch(url);
    if (!response.ok) throw new Error(`${url}: ${response.status}`);
    const buffer = new Uint8Array(await response.arrayBuffer());
    const magic = new TextDecoder().decode(buffer.subarray(0, 8));
    if (magic !== 'LOOMFS1\n') throw new Error(`${url}: not a Loom bundle`);
    const length = new DataView(buffer.buffer, buffer.byteOffset + 8, 4).getUint32(0, true);
    const index = JSON.parse(new TextDecoder().decode(buffer.subarray(12, 12 + length)));
    const base = 12 + length;
    for (const [path, offset, size] of index) {
        const file = root.put(`${mount}/${path}`, buffer.subarray(base + offset, base + offset + size));
        file.shared = true;
    }
    return root;
}

function clamp01(v) { return Number.isFinite(v) ? Math.min(1, Math.max(0, v)) : 0; }

function radii(w, h, list) {
    const limit = Math.max(0, Math.min(w, h)) / 2;
    return list.map(r => Math.min(Math.max(0, Number.isFinite(r) ? r : 0), limit));
}

function rounded(ctx, x, y, w, h, r) {
    if (r[0] === 0 && r[1] === 0 && r[2] === 0 && r[3] === 0) ctx.rect(x, y, w, h);
    else ctx.roundRect(x, y, w, h, r);
}

function gradient(ctx, angle, stops, x, y, w, h) {
    const rad = (angle * Math.PI) / 180;
    const dx = Math.sin(rad), dy = -Math.cos(rad);
    const half = (Math.abs(w * dx) + Math.abs(h * dy)) / 2;
    const cx = x + w / 2, cy = y + h / 2;
    const made = ctx.createLinearGradient(cx - dx * half, cy - dy * half, cx + dx * half, cy + dy * half);
    for (const [at, ink] of stops) made.addColorStop(clamp01(at), color(ink));
    return made;
}

function imageData(bgra, width, height, opacity = 1) {
    const data = new Uint8ClampedArray(width * height * 4);
    for (let i = 0; i < data.length; i += 4) {
        const a = bgra[i + 3];
        if (a === 0) continue;
        const k = a === 255 ? 1 : 255 / a;
        data[i] = bgra[i + 2] * k;
        data[i + 1] = bgra[i + 1] * k;
        data[i + 2] = bgra[i] * k;
        data[i + 3] = a * opacity;
    }
    return typeof ImageData !== 'undefined' ? new ImageData(data, width, height) : { data, width, height };
}

function pixelCanvas(bgra, width, height, opacity = 1) {
    const canvas = makeCanvas(Math.max(1, width), Math.max(1, height));
    canvas.getContext('2d').putImageData(imageData(bgra, width, height, opacity), 0, 0);
    return canvas;
}

function hashBytes(bytes) {
    let h = 0x811c9dc5;
    for (let i = 0; i < bytes.length; i++) h = Math.imul(h ^ bytes[i], 0x01000193);
    return h >>> 0;
}

function key64(k) {
    if (typeof k === 'bigint') return BigInt.asUintN(64, k).toString();
    if (k && typeof k === 'object' && 'hi' in k && 'lo' in k) return (BigInt(k.hi >>> 0) * 4294967296n + BigInt(k.lo >>> 0)).toString();
    if (typeof k === 'number' && k < 0) return BigInt.asUintN(64, BigInt(Math.trunc(k))).toString();
    return String(k);
}

const INDIGO = [0.36, 0.32, 0.96, 1], MAGENTA = [0.85, 0.3, 0.75, 1], SKY = [0.2, 0.7, 0.95, 1];
const MESH_PATH = [[0.8, 0.1], [0.6, 0.2], [0.35, 0.25], [0.25, 0.6], [0.2, 0.9], [0.4, 0.8], [0.65, 0.75], [0.75, 0.4]];
const SHARP_SIDE = 128;

const number = (value, fallback) => (value !== 0 ? value : fallback);
const positive = (value, fallback) => (value > 0 ? value : fallback);
const premultiply = ([r, g, b, a], fallback) => (a > 0 ? [r * a, g * a, b * a, a] : fallback);
const mix = (from, to, amount) => from.map((v, i) => v + (to[i] - v) * amount);

function shaderGradient(args) {
    const from = premultiply(args[0], INDIGO), to = premultiply(args[1], MAGENTA);
    const angle = number(args[2][0], 90) * 0.0174533, across = Math.sin(angle), up = Math.cos(angle);
    return (x, y) => mix(from, to, Math.min(1, Math.max(0, (x - 0.5) * across - (y - 0.5) * up + 0.5)));
}

function shaderAurora(args, time) {
    const first = premultiply(args[0], INDIGO), second = premultiply(args[1], MAGENTA), third = premultiply(args[2], SKY);
    const t = time * number(args[3][0], 0.4);
    return (x, y) => {
        const across = 0.5 + 0.5 * Math.sin(x * 3.1 + t * 1.3 + Math.sin(y * 2.3 + t));
        const down = 0.5 + 0.5 * Math.sin(y * 3.7 - t * 0.9 + Math.sin(x * 1.9 - t * 1.1));
        return mix(mix(first, second, across), third, down * 0.6);
    };
}

function adjusted(c, brightness, saturation) {
    const high = Math.max(c[0], c[1], c[2]);
    const spread = high - Math.min(c[0], c[1], c[2]);
    const value = Math.min(1, Math.max(0, high * brightness));
    if (spread <= 0) return [value, value, value];
    const gain = Math.min(1, Math.max(0, spread / high * saturation)) * high / spread;
    return c.map(channel => value * (1 - gain * (1 - channel / high)));
}

function shaderMesh(args, time) {
    let [left, top, width, height] = args[6];
    if (!(width > 0 && height > 0)) [left, top, width, height] = [0, 0, 1, 1];
    const phase = (((time + args[4][0]) % 8) + 8) % 8, step = Math.floor(phase);
    const points = [0, 1, 2, 3].map(i => {
        const from = 2 * i + step;
        return [mix(MESH_PATH[from % 8], MESH_PATH[(from + 1) % 8], phase - step), args[i]];
    });
    const brightness = positive(args[5][0], 1), saturation = positive(args[5][1], 1), white = args[5][2];
    return (x0, y0) => {
        const dx = (x0 - left) / width - 0.5, dy = 0.5 - (y0 - top) / height;
        const turn = 0.784 * (dx * dx + dy * dy), sin = Math.sin(turn), cos = Math.cos(turn);
        const x = Math.min(1, Math.max(0, 0.5 + dx * cos - dy * sin)), y = Math.min(1, Math.max(0, 0.5 + dx * sin + dy * cos));
        let c = [0, 0, 0], total = 0;
        for (const [[px, py], [r, g, b]] of points) {
            const weight = Math.max(0, 0.92 - Math.hypot(x - px, y - py)) ** 3;
            total += weight;
            c = [c[0] + weight * r, c[1] + weight * g, c[2] + weight * b];
        }
        c = c.map(channel => channel / Math.max(total, 0.00001));
        if (brightness !== 1 || saturation !== 1) c = adjusted(c, brightness, saturation);
        return [...c.map(channel => Math.min(1, channel + white)), 1];
    };
}

function shaderCanvas(kind, time, opacity, args) {
    const paint = [shaderGradient, shaderAurora, shaderMesh][kind];
    if (!paint) return null;
    const colorAt = paint(args, time);
    const side = SHARP_SIDE, rgba = new Uint8ClampedArray(side * side * 4);
    for (let y = 0; y < side; y++) {
        for (let x = 0; x < side; x++) {
            const [r, g, b, a] = colorAt((x + 0.5) / side, (y + 0.5) / side);
            const at = (y * side + x) * 4, k = a > 0 ? 1 / a : 0;
            rgba[at] = r * k * 255;
            rgba[at + 1] = g * k * 255;
            rgba[at + 2] = b * k * 255;
            rgba[at + 3] = a * opacity * 255;
        }
    }
    const canvas = makeCanvas(side, side);
    canvas.getContext('2d').putImageData(typeof ImageData !== 'undefined' ? new ImageData(rgba, side, side) : { data: rgba, width: side, height: side }, 0, 0);
    return canvas;
}

function conicCanvas(fill, angle, stops, width, height) {
    const w = width, h = height;
    const dx = Math.hypot(fill.a / w, fill.c / h) * fill.width, dy = Math.hypot(fill.b / w, fill.d / h) * fill.height;
    let previous = 0;
    const kept = stops.map(([at, ink]) => {
        previous = Math.min(1, Math.max(previous, at));
        return { location: previous, color: [(ink >>> 24) & 255, (ink >>> 16) & 255, (ink >>> 8) & 255, ink & 255] };
    });
    const colorAt = t => {
        let upper = 0;
        while (upper < kept.length && kept[upper].location <= t) upper++;
        const lo = kept[Math.max(0, upper - 1)], hi = kept[Math.min(upper, kept.length - 1)];
        const f = hi.location > lo.location ? (t - lo.location) / (hi.location - lo.location) : 0;
        return lo.color.map((v, i) => v + f * (hi.color[i] - v));
    };
    const coverage = (u, v) => {
        const r = u < 0.5 ? (v < 0.5 ? fill.tl : fill.bl) : (v < 0.5 ? fill.tr : fill.br);
        const x = (Math.abs(u - 0.5) - 0.5) * fill.width + r, y = (Math.abs(v - 0.5) - 0.5) * fill.height + r;
        let distance;
        if (x > 0 && y > 0) {
            const length = Math.hypot(x, y);
            distance = (length - r) * length / Math.hypot(x * dx, y * dy);
        } else distance = x > y ? (x - r) / dx : (y - r) / dy;
        return Math.min(1, Math.max(0, 0.5 - distance));
    };
    const rgba = new Uint8ClampedArray(w * h * 4);
    const TAU = Math.PI * 2;
    for (let y = 0; y < h; y++) {
        const sy = (y + 0.5) / h;
        for (let x = 0; x < w; x++) {
            const sx = (x + 0.5) / w;
            const u = fill.a * sx + fill.c * sy + fill.tx, v = fill.b * sx + fill.d * sy + fill.ty;
            const t = fill.rx > 0 && fill.ry > 0 ? Math.min(1, Math.hypot((u - fill.cx) / fill.rx, (v - fill.cy) / fill.ry))
                : ((((Math.atan2(v - fill.cy, u - fill.cx) - angle) % TAU) + TAU) % TAU) / TAU;
            const [r, g, b, a] = colorAt(t);
            const at = (y * w + x) * 4;
            rgba[at] = r;
            rgba[at + 1] = g;
            rgba[at + 2] = b;
            rgba[at + 3] = a * (fill.transformed ? coverage(u, v) : 1);
        }
    }
    const canvas = makeCanvas(w, h);
    canvas.getContext('2d').putImageData(typeof ImageData !== 'undefined' ? new ImageData(rgba, w, h) : { data: rgba, width: w, height: h }, 0, 0);
    return canvas;
}

class Drawings {
    constructor(host) {
        this.host = host;
        this.open = null;
        this.held = new Map();
    }

    begin(width, height) {
        width >>>= 0;
        height >>>= 0;
        if (width === 0 || height === 0 || Math.max(width, height) > 4096 || width * height > 1 << 23) {
            this.open = null;
            return false;
        }
        const canvas = makeCanvas(width, height);
        this.open = { canvas, ctx: canvas.getContext('2d'), width, height, groups: [], matrix: [1, 0, 0, 1, 0, 0], clip: null, shade: null };
        return true;
    }

    map() {
        const open = this.open;
        const group = open.groups.findLast(g => g !== null);
        return group ? group.ctx : open.ctx;
    }

    place(m) { if (this.open) this.open.matrix = [m.a, m.b, m.c, m.d, m.tx, m.ty].map(finite); }

    shade(shade) { if (this.open) this.open.shade = shade; }

    clip(evenOdd) {
        const open = this.open, path = this.host.outline();
        if (!open || !path) return;
        if (!open.clip) open.clip = makeCanvas(open.width, open.height);
        const ctx = open.clip.getContext('2d');
        ctx.setTransform(...open.matrix);
        ctx.fillStyle = '#000';
        ctx.fill(path, evenOdd ? 'evenodd' : 'nonzero');
    }

    openGroup(opacity, clipped) {
        const open = this.open;
        if (!open) return;
        const mask = open.clip ?? (clipped ? makeCanvas(open.width, open.height) : null);
        open.clip = null;
        const canvas = makeCanvas(open.width, open.height);
        open.groups.push({ canvas, ctx: canvas.getContext('2d'), mask, opacity: clamp01(opacity) });
    }

    closeGroup() {
        const open = this.open;
        const group = open?.groups.pop();
        if (!group) return;
        if (group.mask) {
            group.ctx.setTransform(1, 0, 0, 1, 0, 0);
            group.ctx.globalCompositeOperation = 'destination-in';
            group.ctx.drawImage(group.mask, 0, 0);
        }
        const ctx = this.map();
        ctx.save();
        ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.globalAlpha = group.opacity;
        ctx.drawImage(group.canvas, 0, 0);
        ctx.restore();
    }

    paint(ctx, ink, path) {
        const open = this.open, stops = this.host.stops;
        const shade = open.shade;
        open.shade = null;
        ctx.setTransform(...open.matrix);
        ctx.globalAlpha = 1;
        if (!shade) {
            ctx.globalAlpha = alpha(ink);
            return { style: color(ink | 255), path };
        }
        if (stops.length === 0) return null;
        const last = color(stops[stops.length - 1][1]);
        ctx.globalAlpha = alpha(ink);
        const m = shade.matrix, det = m.a * m.d - m.b * m.c;
        const solid = shade.radial ? !(shade.to_radius > 0) : shade.from_x === shade.to_x && shade.from_y === shade.to_y;
        if (solid || !Number.isFinite(det) || det === 0) return { style: last, path };
        ctx.transform(m.a, m.b, m.c, m.d, m.tx, m.ty);
        const made = shade.radial
            ? ctx.createRadialGradient(shade.from_x, shade.from_y, Math.max(0, shade.from_radius), shade.to_x, shade.to_y, shade.to_radius)
            : ctx.createLinearGradient(shade.from_x, shade.from_y, shade.to_x, shade.to_y);
        for (const [at, c] of stops) made.addColorStop(clamp01(at), color(c));
        const inverse = { a: m.d / det, b: -m.b / det, c: -m.c / det, d: m.a / det, e: (m.c * m.ty - m.d * m.tx) / det, f: (m.b * m.tx - m.a * m.ty) / det };
        const rebased = new Path2D();
        rebased.addPath(path, inverse);
        return { style: made, path: rebased };
    }

    fill(ink, evenOdd) {
        const path = this.open && this.host.outline();
        if (path) {
            const ctx = this.map();
            ctx.save();
            const paint = this.paint(ctx, ink >>> 0, path);
            if (paint) {
                ctx.fillStyle = paint.style;
                ctx.fill(paint.path, evenOdd ? 'evenodd' : 'nonzero');
            }
            ctx.restore();
        }
        this.host.stops = [];
    }

    stroke(ink, stroke) {
        const path = this.open && this.host.outline();
        if (path) {
            const ctx = this.map();
            ctx.save();
            const paint = this.paint(ctx, ink >>> 0, path);
            if (paint && stroke.width > 0) {
                ctx.lineWidth = finite(stroke.width);
                ctx.miterLimit = stroke.miter > 0 ? stroke.miter : 4;
                ctx.lineCap = ['butt', 'round', 'square'][Math.min(2, stroke.cap >>> 0)];
                ctx.lineJoin = ['miter', 'round', 'bevel'][Math.min(2, stroke.join >>> 0)];
                ctx.setLineDash(this.host.dash);
                ctx.lineDashOffset = finite(stroke.offset);
                ctx.strokeStyle = paint.style;
                ctx.stroke(paint.path);
            }
            ctx.restore();
        }
        this.host.stops = [];
    }

    end(key, tint) {
        const open = this.open;
        this.open = null;
        if (!open) return false;
        this.open = open;
        while (open.groups.length > 0) this.closeGroup();
        this.open = null;
        tint >>>= 0;
        if ((tint & 255) > 0) {
            const ctx = open.ctx;
            ctx.setTransform(1, 0, 0, 1, 0, 0);
            ctx.globalAlpha = 1;
            ctx.globalCompositeOperation = 'source-in';
            ctx.fillStyle = color(tint);
            ctx.fillRect(0, 0, open.width, open.height);
        }
        this.held.set(key64(key), { canvas: open.canvas, painted: true });
        return true;
    }

    get(key) {
        const held = this.held.get(key64(key));
        if (held) held.painted = true;
        return held?.canvas ?? null;
    }

    sweep() {
        for (const [key, held] of this.held) {
            if (!held.painted) this.held.delete(key);
            else held.painted = false;
        }
    }
}

export class LoomHost {
    constructor({ canvas, root, args = [], onTitle, onLog }) {
        this.canvas = canvas;
        this.ctx = canvas.getContext('2d', { alpha: false });
        this.root = root;
        this.onTitle = onTitle ?? (title => { document.title = title; });
        this.onLog = onLog ?? ((level, text) => (level >= 2 ? console.error : console.log)(text));
        this.text = new TextEngine();
        this.images = new MediaImages(root, () => this.redraw());
        this.sounds = new Sounds();
        this.audio = new AudioOutput();
        this.player = new MediaPlayer();
        this.drawings = new Drawings(this);
        this.encoder = new TextEncoder();
        this.decoder = new TextDecoder();
        this.input = new Uint8Array(0);
        this.target = { canvas, ctx: this.ctx, clips: 0, kind: 'frame' };
        this.targets = [this.target];
        this.spare = [];
        this.groups = [];
        this.stops = [];
        this.angle = 0;
        this.steps = [];
        this.dash = [];
        this.blendMode = null;
        this.smooth = false;
        this.shaderArgs = [];
        this.shaders = new Map();
        this.pixels = new Map();
        this.conics = new Map();
        this.mask = null;
        this.access = { active: false, nodes: [] };
        this.shield = false;
        this.cursor = 0;
        this.heldCursor = null;
        this.session = 0;
        this.field = null;
        this.frameRequested = false;
        this.wakeTimer = null;
        this.paceTimer = null;
        this.pacedAt = 0;
        this.scrollModifiers = 0;
        this.pumpTimer = null;
        this.width = 0;
        this.height = 0;
        this.scale = 1;
        this.args = args;
    }

    get clips() { return this.target.clips; }
    set clips(n) { this.target.clips = n; }

    stage(text) { this.input = this.encoder.encode(text); }

    api() {
        if (this.calls) return this.calls;
        const ctx = () => this.ctx;
        const text = this.text;
        const env = {
            loom_web_title: t => this.onTitle(t),
            loom_web_log: (level, t) => this.onLog(level, t),

            loom_text_shape: (t, family, size, weight, flags, kern) => text.shape(t, family, size, weight, flags, kern),
            loom_text_cluster: index => text.cluster(index),
            loom_text_breaks: t => text.breaks(t),
            loom_text_break: index => text.break(index),
            loom_text_features: (set, tags) => text.setFeatures(set, tags),
            loom_text_face: (family, size, weight, flags) => text.metrics(family, size, weight, flags),

            loom_text_begin: () => text.begin(),
            loom_text_span: (t, family, size, weight, flags, ink, gap, kern) => text.span(t, family, size, weight, flags, ink, gap, kern),
            loom_text_attachment: (t, size, width, gap) => text.attachment(t, size, width, gap),
            loom_text_base: (family, size, weight, flags, ink) => text.base(family, size, weight, flags, ink),
            loom_text_line: (start, end, truncated, head, tail) => text.line(start, end, truncated, head, tail),
            loom_text_end: () => text.end(),
            loom_text_free: id => text.free(id),
            loom_text_ascent: id => text.ascent(id),
            loom_text_descent: id => text.descent(id),
            loom_text_line_width: (id, line) => text.lineWidth(id, line),
            loom_text_x: (id, line, byte) => text.x(id, line, byte),
            loom_text_extent: (id, line, start, end) => text.extent(id, line, start, end),
            loom_text_glyph: (id, line, byte) => text.glyph(id, line, byte),
            loom_text_right_to_left: (id, line) => text.rightToLeft(id, line),
            loom_text_extents: (id, line, from, to) => text.extents(id, line, from, to),
            loom_text_extent_edge: (id, line, from, to, index, end) => text.extentEdge(id, line, from, to, index, end),
            loom_text_byte: (id, line, x) => text.index(id, line, x),
            loom_text_piece: (id, start, end, token) => text.piece(id, start, end, token),
            loom_text_pass: (id, index) => text.pass(id, index),
            loom_text_paint: (id, line, x, baseline, scale, opacity, tinted, ink) => text.paint(ctx(), id, line, x, baseline, scale, opacity, tinted ? ink >>> 0 : null),

            loom_clip_push: (x, y, w, h) => {
                const c = ctx();
                c.save();
                c.beginPath();
                c.rect(x, y, Math.max(0, w), Math.max(0, h));
                c.clip();
                this.clips++;
            },
            loom_clip_pop: () => {
                if (this.clips > 0) {
                    this.ctx.restore();
                    this.clips--;
                }
            },
            loom_smooth_corners: on => { this.smooth = !!on; },
            loom_blend: (mode, linear) => { this.blendMode = BLENDS[mode >>> 0] ?? null; },
            loom_gradient: angle => {
                this.angle = finite(angle);
                this.stops = [];
            },
            loom_gradient_stop: (at, ink) => {
                if (this.stops.length < 256) this.stops.push([finite(at), ink >>> 0]);
            },
            loom_conic: (x, y, w, h, fill) => (this.conic(x, y, w, h, fill) ? 1 : 0),
            loom_specks: specks => this.specks(specks),
            loom_quad: (x, y, w, h, tl, tr, br, bl, ink, border, borderInk) => this.quad(x, y, w, h, [tl, tr, br, bl], ink >>> 0, border, borderInk >>> 0),
            loom_shadow: (x, y, w, h, tl, tr, br, bl, dx, dy, blur, spread, inset, ink) =>
                this.shadow(x, y, w, h, [tl, tr, br, bl], dx, dy, blur, spread, !!inset, ink >>> 0),
            loom_path_begin: () => {
                this.steps = [];
                this.dash = [];
            },
            loom_path_move: (x, y) => this.step([0, finite(x), finite(y)]),
            loom_path_line: (x, y) => this.step([1, finite(x), finite(y)]),
            loom_path_cubic: (ax, ay, bx, by, x, y) => this.step([2, ...[ax, ay, bx, by, x, y].map(finite)]),
            loom_path_close: () => this.step([3]),
            loom_path_dash: length => {
                if (this.dash.length < 32) this.dash.push(Math.max(0.01, finite(length)));
            },
            loom_path_fill: (ink, evenOdd) => this.path(ink >>> 0, null, !!evenOdd),
            loom_path_stroke: (ink, width, cap, join) => this.path(ink >>> 0, { width, cap: cap >>> 0, join: join >>> 0 }, false),

            loom_drawing_begin: (width, height) => (this.drawings.begin(width, height) ? 1 : 0),
            loom_drawing_place: matrix => this.drawings.place(matrix),
            loom_drawing_shade: shade => this.drawings.shade(shade),
            loom_drawing_clip: evenOdd => this.drawings.clip(!!evenOdd),
            loom_drawing_open_group: (opacity, clipped) => this.drawings.openGroup(opacity, !!clipped),
            loom_drawing_close_group: () => this.drawings.closeGroup(),
            loom_drawing_fill: (ink, evenOdd) => this.drawings.fill(ink, !!evenOdd),
            loom_drawing_stroke: (ink, stroke) => this.drawings.stroke(ink, stroke),
            loom_drawing_end: (key, tint) => (this.drawings.end(key, tint) ? 1 : 0),
            loom_drawing_paint: (key, x, y, w, h, ix, iy, iw, ih, tl, tr, br, bl, opacity) => {
                const canvas = this.drawings.get(key);
                if (!canvas) return 0;
                this.picture(canvas, x, y, w, h, ix, iy, iw, ih, [tl, tr, br, bl], opacity);
                return 1;
            },

            loom_group_begin: (x, y, w, h, clears) => (this.groupBegin(x, y, w, h, !!clears) ? 1 : 0),
            loom_group_next: () => this.groupNext(),
            loom_group_end: (kind, opacity) => this.groupEnd(kind >>> 0, opacity),
            loom_fade_begin: () => (this.push('fade') ? 1 : 0),
            loom_fade_end: opacity => {
                const layer = this.pop('fade');
                if (!layer) return 0;
                const valid = opacity > 0 && opacity <= 1;
                if (valid) this.composite(layer, { alpha: opacity });
                return this.release(layer, valid);
            },
            loom_mix_end: (mode, linear, opacity) => {
                const layer = this.pop('fade');
                if (!layer) return 0;
                const op = BLENDS[mode >>> 0] ?? null;
                const valid = opacity > 0 && opacity <= 1 && op !== null;
                if (valid) this.composite(layer, { alpha: opacity, op });
                return this.release(layer, valid);
            },
            loom_round_begin: () => { this.push('round', true); },
            loom_round_end: (x, y, w, h, tl, tr, br, bl, smooth) => {
                const layer = this.pop('round');
                if (!layer) return;
                this.composite(layer, { clip: c => rounded(c, x, y, Math.max(0, w), Math.max(0, h), radii(w, h, [tl, tr, br, bl])) });
                this.release(layer);
            },
            loom_shade_begin: () => { this.push('shade', true); },
            loom_shade_end: (dx, dy, sigma, ink) => {
                const layer = this.pop('shade');
                if (!layer) return 0;
                const valid = [dx, dy, sigma].every(Number.isFinite);
                if (valid) this.composite(layer, { shadow: { dx, dy, sigma: Math.max(sigma, 0.5), color: ink >>> 0 } });
                this.composite(layer);
                return this.release(layer, valid);
            },
            loom_turn_begin: () => (this.push('turn', true) ? 1 : 0),
            loom_turn_clip: (x, y, w, h, tl, tr, br, bl) => {
                const layer = this.targets.findLast(t => t.kind === 'turn');
                if (layer && layer.turnClips.length < 16) layer.turnClips.push([x, y, w, h, tl, tr, br, bl]);
            },
            loom_turn_end: (a, b, c, d, tx, ty, opacity) => {
                const layer = this.pop('turn');
                if (!layer) return 0;
                const valid = [a, b, c, d, tx, ty].every(Number.isFinite) && opacity > 0 && opacity <= 1;
                if (valid) this.turned(layer, [a, b, c, d, tx, ty], opacity);
                return this.release(layer, valid);
            },
            loom_blur_begin: () => { this.push('blur', true); },
            loom_blur_end: sigma => {
                const layer = this.pop('blur');
                if (!layer) return 0;
                const valid = sigma > 0 && Number.isFinite(sigma);
                this.composite(layer, valid ? { filter: `blur(${sigma * this.scale}px)` } : {});
                return this.release(layer, valid);
            },
            loom_reveal_begin: () => { this.push('reveal', true); },
            loom_reveal_end: (w, h, radius, inverted, a, b, c, d, x, y) => {
                const layer = this.pop('reveal');
                if (!layer) return 0;
                const valid = w > 0 && h > 0 && [w, h, radius, a, b, c, d, x, y].every(Number.isFinite);
                if (valid) {
                    this.composite(layer, { clip: ctx => {
                        if (inverted) ctx.rect(-1e5, -1e5, 2e5, 2e5);
                        ctx.save();
                        ctx.transform(a, b, c, d, x, y);
                        const r = Math.min(Math.max(0, radius), Math.min(w, h) / 2);
                        rounded(ctx, 0, 0, w, h, [r, r, r, r]);
                        ctx.restore();
                    }, evenOdd: !!inverted });
                }
                return this.release(layer, valid);
            },
            loom_bend_begin: () => { this.push('bend', true); },
            loom_bend_end: (height, fade, above, geometry, alphas) => {
                const layer = this.pop('bend');
                return layer ? this.release(layer, false) : 0;
            },
            loom_effect_begin: (x, y, w, h, reach) => {
                const layer = this.push('effect', true);
                if (!layer) return;
                layer.ctx.save();
                layer.ctx.beginPath();
                layer.ctx.rect(x, y, Math.max(0, w), Math.max(0, h));
                layer.ctx.clip();
                layer.clips++;
            },
            loom_effect_pass: (across, down, flags, x, y, w, h) => {},
            loom_effect_end: (kind, time, x, y, w, h, across, down, starts, columns) => {
                this.shaderArgs = [];
                const layer = this.pop('effect');
                if (!layer) return 0;
                this.composite(layer);
                return this.release(layer, false);
            },
            loom_shader_argument: (x, y, z, w) => {
                if (this.shaderArgs.length < 8) this.shaderArgs.push([x, y, z, w].map(finite));
            },
            loom_shader_paint: (kind, time, x, y, w, h, ix, iy, iw, ih, tl, tr, br, bl, opacity) =>
                (this.shader(kind >>> 0, time, x, y, w, h, ix, iy, iw, ih, [tl, tr, br, bl], opacity) ? 1 : 0),
            loom_backdrop: (x, y, w, h, tl, tr, br, bl, look, levels) => (this.backdrop(x, y, w, h, [tl, tr, br, bl], look, levels) ? 1 : 0),
            loom_glass_supported: () => 0,
            loom_glass: program => (this.glass(program) ? 1 : 0),
            loom_label_mask: (t, family, size, weight, scale, x, y, light) => this.labelMask(t, family, size, weight, scale, x, y, !!light),
            loom_label_mask_read: pixels => {
                const mask = this.mask, data = pixels?.data;
                if (!mask || !data || mask.length !== Math.min(data.length, pixels.length ?? data.length)) return 0;
                data.set(mask);
                return 1;
            },

            loom_image_open: p => this.images.open(p),
            loom_image_create: () => this.images.create(),
            loom_image_push: (id, width, height, rgba) => (this.images.push(id, width, height, rgba?.data) ? 1 : 0),
            loom_image_close: id => this.images.close(id),
            loom_image_state: id => this.images.state(id),
            loom_image_width: id => this.images.width(id),
            loom_image_height: id => this.images.height(id),
            loom_image_duration: id => this.images.duration(id),
            loom_image_frame_count: id => this.images.frameCount(id),
            loom_image_frame_start: (id, index) => this.images.frameStart(id, index),
            loom_image_read: (id, bgra) => (this.images.read(id, bgra?.data) ? 1 : 0),
            loom_image_from: (bgra, width) => this.images.from(bgra?.data, width),
            loom_image_lottie_limit: () => this.images.lottieLimit(),
            loom_image_open_lottie: json => this.images.openLottie(json?.data),
            loom_image_lottie_exists: image => (this.images.lottieExists(image) ? 1 : 0),
            loom_image_close_lottie: image => this.images.closeLottie(image),
            loom_image_lottie_sample: (image, bgra, width) => this.images.lottieSample(image, bgra?.data, width),
            loom_image_paint: (id, time, x, y, w, h, ix, iy, iw, ih, tl, tr, br, bl, tint, opacity) => {
                const found = this.images.picture(id, time, tint >>> 0, iw * this.scale, ih * this.scale);
                if (!found) return 0;
                this.picture(found.source, x, y, w, h, ix, iy, iw, ih, [tl, tr, br, bl], clamp01(opacity) * ((tint & 255) > 0 ? alpha(tint) : 1));
                return 1;
            },
            loom_image_blur: (id, time, x, y, w, h, ix, iy, iw, ih, vx, vy, vw, vh, tl, tr, br, bl, sigma, tint, opacity) =>
                (this.imageBlur(id, time, x, y, w, h, ix, iy, iw, ih, vx, vy, vw, vh, [tl, tr, br, bl], sigma, tint >>> 0, opacity) ? 1 : 0),
            loom_pattern_paint: (id, mode, linear, x, y, w, h, tx, ty, tw, th, columns, tl, tr, br, bl, opacity) =>
                (this.pattern(id, mode >>> 0, x, y, w, h, tx, ty, tw, th, columns >>> 0, [tl, tr, br, bl], opacity) ? 1 : 0),
            loom_pixels_paint: (bgra, width, x, y, w, h, ix, iy, iw, ih, tl, tr, br, bl, opacity) =>
                (this.pixelsPaint(bgra?.data, width >>> 0, x, y, w, h, ix, iy, iw, ih, [tl, tr, br, bl], opacity) ? 1 : 0),

            loom_sound_audible: () => (this.sounds.audible() ? 1 : 0),
            loom_sound_play: (bytes, volume) => this.sounds.play(bytes?.data?.subarray ? bytes.data.subarray(0, bytes.length ?? bytes.data.length) : bytes?.data, volume),
            loom_sound_volume: (id, volume) => this.sounds.volume(id, volume),
            loom_sound_stop: id => this.sounds.stop(id),
            loom_sound_beep: () => { this.sounds.beep(); },
            loom_audio_start: (fill, lost) => (this.audio.start(fill, lost) ? 1 : 0),
            loom_audio_pause: () => this.audio.pause(),
            loom_audio_playing: () => (this.audio.playing() ? 1 : 0),
            loom_audio_push: samples => this.audio.push(samples?.data?.subarray ? samples.data.subarray(0, samples.length ?? samples.data.length) : samples?.data),
            loom_player_connect: (position, event) => (this.player.connect(position, event) ? 1 : 0),
            loom_player_artist: name => this.player.artist(name),
            loom_player_publish: (status, rate, track, length, title, next, previous, seek) => this.player.publish(status, rate, track, length, title, !!next, !!previous, !!seek),
            loom_player_register: () => (this.player.register() ? 1 : 0),
            loom_player_seeked: position => this.player.seeked(Number(position)),
            loom_player_withdraw: () => this.player.withdraw(),

            loom_access_active: () => (this.access.active ? 1 : 0),
            loom_access_node: (id, part, node, label, value, help) => { if (this.access.active) this.access.nodes.push({ id: key64(id), part: part >>> 0, node, label, value, help, actions: [] }); },
            loom_access_action: name => { this.access.nodes.at(-1)?.actions.push(name); },

            loom_cursor: kind => { this.cursor = kind >>> 0; },
            loom_cursor_hold: kind => { this.heldCursor = kind >>> 0; },
            loom_cursor_release: () => { this.heldCursor = null; },
            loom_host_redraw: () => this.redraw(),
            loom_host_wake: seconds => this.wake(seconds),
            loom_host_pace: seconds => this.pace(seconds),
            loom_host_identify: id => { this.identity = id; },
            loom_host_title: t => this.onTitle(t),
            loom_host_presence: changed => this.presence(changed),
            loom_host_activate: () => { if (typeof window !== 'undefined') window.focus?.(); },
            loom_host_hide: () => {},
            loom_host_attention: () => {},
            loom_host_on_tick: tick => { this.tick = tick; },
            loom_host_scroll_modifiers: () => this.scrollModifiers >>> 0,
            loom_share_show: (id, _window, title, text, link, files, reply) => {
                if (typeof navigator === 'undefined' || !navigator.share) return 0;
                const data = { title: title || undefined, text: text || undefined, url: link || undefined };
                navigator.share(data).then(() => reply(id, true), () => reply(id, false));
                return 1;
            },
            loom_host_active: () => ((typeof document === 'undefined' || !document.hasFocus || document.hasFocus()) ? 1 : 0),
            loom_host_shield: wanted => { this.shield = !!wanted; },
            loom_host_field: (session, t, secure, anchor, caret, markedStart, markedEnd, x, y, w, h) =>
                this.updateField(session >>> 0, t, !!secure, anchor >>> 0, caret >>> 0, markedStart >>> 0, markedEnd >>> 0, x, y, w, h),
            loom_host_paste: () => {
                navigator.clipboard?.readText?.().then(t => { if (t && this.session) this.edit(0, t); }, () => {});
            },
            loom_host_copy: t => {
                navigator.clipboard?.writeText(t).catch(() => {});
            },
            loom_host_open_url: url => {
                if (/^(https?|mailto|tg):/i.test(url)) window.open(url, '_blank', 'noopener');
            },

            loom_power_observe: _changed => {},
            loom_power_stop: () => {},
            loom_memory_low: () => 0,
            loom_memory_observe: _low => {},
            loom_memory_stop: () => {},
            loom_process_app: (_process, _found) => {},
            loom_process_find_window: _window => ({ handle: 0, process: 0, left: 0, top: 0, right: 0, bottom: 0, enabled: 0, visible: 0, cloaked: 0,
                tool: 0, topmost: 0, top_level: 0, minimized: 0, last_active: 0 }),
            loom_process_window_title: (_window, _found) => {},
            loom_process_window_app: (_window, _found) => {},
            loom_shield_window: (_window, _affinity) => 0,
        };
        const inline = {
            loom_specks_paint: (specks, count) => env.loom_specks({ data: specks, length: count }),
            loom_backdrop_paint: (x, y, w, h, tl, tr, br, bl, look, levels, count) => env.loom_backdrop(x, y, w, h, tl, tr, br, bl, look, { data: levels, length: count }),
            loom_bend_finish: (height, fade, above, geometry, count, alphas, stops) =>
                env.loom_bend_end(height, fade, above, { data: geometry, length: count }, { data: alphas, length: stops }),
            loom_effect_finish: (kind, time, x, y, w, h, across, down, starts, count, columns) =>
                env.loom_effect_end(kind, time, x, y, w, h, across, down, { data: starts, length: count }, columns),
            loom_glass_paint: (data, length) => (length >= 32 ? env.loom_glass({ data, length }) : 0),
            loom_label_mask_copy: (data, length) => (length > 0 ? env.loom_label_mask_read({ data, length }) : 0),
            loom_image_copy: (id, data, length) => (length > 0 ? env.loom_image_read(id, { data, length }) : 0),
            loom_image_made: (data, length, width) => (length > 0 ? env.loom_image_from({ data, length }, width) : 0),
            loom_image_show: (id, width, height, rgba, length) => env.loom_image_push(id, width, height, { data: rgba, length }),
            loom_play_bytes: (data, length, volume) => env.loom_sound_play({ data, length }, volume),
            loom_audio_queue: (data, length) => { if (length > 0) env.loom_audio_push({ data, length }); },
            loom_pixels_draw: (data, length, width, ...rest) => (length > 0 ? env.loom_pixels_paint({ data, length }, width, ...rest) : 0),
        };
        for (const [name, f] of Object.entries(inline)) {
            f.inline = true;
            env[name] = f;
        }
        this.calls = env;
        return env;
    }

    async useScript(url = new URL('../src/engine.js', import.meta.url)) {
        const { LoomEngine } = await import(url);
        this.exports = new LoomEngine(this.api(), this.root, () => this.input, this.args);
        return this;
    }

    call(name, ...args) {
        let result;
        try {
            result = this.exports[name](...args);
        } catch (error) {
            this.onLog(2, `${name}: ${error?.stack ?? error}`);
        }
        this.pump();
        return result;
    }

    pump() {
        if (this.pumping) return;
        this.pumping = true;
        let next = -1;
        try {
            next = this.exports.loom_web_pump();
        } catch (error) {
            this.onLog(2, `pump: ${error?.stack ?? error}`);
        }
        this.pumping = false;
        clearTimeout(this.pumpTimer);
        this.pumpTimer = null;
        if (next >= 0) this.pumpTimer = setTimeout(() => this.pump(), Math.min(next * 1000, 2147483000));
    }

    start() {
        const ok = this.call('loom_web_start');
        this.listen();
        this.redraw();
        return ok === 1;
    }

    open(args) {
        this.stage(args.join('\n'));
        return this.call('loom_web_open') === 1;
    }

    back() { return this.call('loom_web_back') === 1; }

    wheel(x, y, dx, dy, precise, time) {
        const size = Math.hypot(dx, dy), momentum = this.momentum;
        if (!precise) {
            this.momentum = null;
            this.wheelTrail = [];
            this.call('loom_web_scroll', x, y, dx, dy, 0);
            return;
        }
        if (momentum && time - momentum.last <= MOMENTUM_GAP && size <= momentum.size * 1.2 + 1) {
            momentum.last = time;
            momentum.size = size;
            if (momentum.state === 'dropped' || (momentum.state === 'waits' && size === 0)) return;
            const moved = this.call('loom_web_glide', x, y, dx, dy) === 1;
            momentum.state = moved && size > 0 ? 'moves' : 'dropped';
            return;
        }
        this.momentum = null;
        if (size > 0) this.call('loom_web_scroll', x, y, dx, dy, 1);
        const trail = this.wheelTrail = (this.wheelTrail ?? []).filter(t => time - t.time <= MOMENTUM_GAP);
        const previous = trail[trail.length - 1];
        trail.push({ time, size });
        if (previous && (time - previous.time > MOMENTUM_STEP || size >= previous.size)) this.wheelTrail = trail.slice(-1);
        if (this.wheelTrail.length < MOMENTUM_RUN) return;
        this.wheelTrail = [];
        const taken = this.call('loom_web_lift') === 1;
        this.momentum = { state: taken ? 'dropped' : 'waits', last: time, size };
    }

    redraw() {
        if (this.frameRequested) return;
        this.frameRequested = true;
        requestAnimationFrame(t => this.frame(t));
    }

    wake(seconds) {
        if (!Number.isFinite(seconds)) return;
        const first = this.wakeWanted === undefined;
        this.wakeWanted = first ? Math.max(0, seconds) : Math.min(this.wakeWanted, Math.max(0, seconds));
        if (first) queueMicrotask(() => this.applyWake());
    }

    applyWake() {
        const seconds = this.wakeWanted;
        this.wakeWanted = undefined;
        clearTimeout(this.wakeTimer);
        this.wakeTimer = null;
        if (!(seconds > 0.02)) return this.redraw();
        this.wakeTimer = setTimeout(() => this.redraw(), Math.min(seconds, 3600) * 1000);
    }

    pace(seconds) {
        if (!Number.isFinite(seconds)) return;
        const now = (typeof performance !== 'undefined' ? performance.now() : Date.now()) / 1000, due = now + Math.max(0, seconds);
        if (this.paceTimer && this.pacedAt <= due) return;
        clearTimeout(this.paceTimer);
        this.paceTimer = null;
        if (!(seconds > 0.02)) return this.redraw();
        this.pacedAt = due;
        this.paceTimer = setTimeout(() => {
            this.paceTimer = null;
            this.redraw();
        }, seconds * 1000);
    }

    presence(changed) {
        this.presenceChanged = changed;
        if (this.presenceListening || typeof window === 'undefined' || typeof document === 'undefined' || !document.addEventListener) return;
        this.presenceListening = true;
        const report = () => this.presenceChanged?.(!document.hasFocus || document.hasFocus(), document.visibilityState !== 'hidden');
        window.addEventListener('focus', report);
        window.addEventListener('blur', report);
        document.addEventListener('visibilitychange', report);
    }

    frame(timestamp) {
        this.frameRequested = false;
        const rect = this.canvas.getBoundingClientRect();
        const scale = window.devicePixelRatio || 1;
        const width = Math.max(1, Math.round(rect.width)), height = Math.max(1, Math.round(rect.height));
        if (this.canvas.width !== Math.round(width * scale) || this.canvas.height !== Math.round(height * scale)) {
            this.canvas.width = Math.round(width * scale);
            this.canvas.height = Math.round(height * scale);
        }
        this.render(width, height, scale, (timestamp ?? performance.now()) / 1000);
        this.canvas.style.cursor = CURSORS[this.heldCursor ?? this.cursor] ?? 'default';
    }

    render(width, height, scale, time) {
        this.width = width;
        this.height = height;
        this.scale = scale;
        this.beginFrame();
        const c = this.ctx;
        c.setTransform(scale, 0, 0, scale, 0, 0);
        c.globalAlpha = 1;
        c.globalCompositeOperation = 'source-over';
        c.filter = 'none';
        c.fillStyle = '#ffffff';
        c.fillRect(0, 0, width, height);
        this.call('loom_web_frame', width, height, scale, time);
        this.endFrame();
    }

    beginFrame() {
        this.stops = [];
        this.blendMode = null;
        this.smooth = false;
        this.shaderArgs = [];
        this.drawings.open = null;
        if (this.access.active) this.access.nodes = [];
    }

    endFrame() {
        while (this.targets.length > 1) this.release(this.pop(this.target.kind));
        this.groups = [];
        while (this.clips > 0) {
            this.ctx.restore();
            this.clips--;
        }
        this.drawings.sweep();
        this.images.sweep();
        for (const cache of [this.shaders, this.pixels, this.conics]) {
            for (const [key, held] of cache) {
                if (!held.used) cache.delete(key);
                else held.used = false;
            }
        }
    }

    push(kind, always = false) {
        const depth = this.targets.length - 1;
        if (depth >= (always ? 64 : MAX_DEPTH)) return null;
        const width = Math.max(1, this.canvas.width | 0), height = Math.max(1, this.canvas.height | 0);
        let canvas = this.spare.pop();
        if (!canvas) canvas = makeCanvas(width, height);
        if (canvas.width !== width || canvas.height !== height) {
            canvas.width = width;
            canvas.height = height;
        }
        const ctx = canvas.getContext('2d');
        ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.globalAlpha = 1;
        ctx.globalCompositeOperation = 'source-over';
        ctx.filter = 'none';
        ctx.clearRect(0, 0, width, height);
        ctx.setTransform(this.scale, 0, 0, this.scale, 0, 0);
        const layer = { canvas, ctx, clips: 0, kind, turnClips: [] };
        this.targets.push(layer);
        this.target = layer;
        this.ctx = ctx;
        return layer;
    }

    pop(kind) {
        const layer = this.target;
        if (this.targets.length < 2 || layer.kind !== kind) return null;
        while (layer.clips > 0) {
            layer.ctx.restore();
            layer.clips--;
        }
        this.targets.pop();
        this.target = this.targets[this.targets.length - 1];
        this.ctx = this.target.ctx;
        return layer;
    }

    release(layer, result) {
        if (layer && this.spare.length < 8) this.spare.push(layer.canvas);
        return result ? 1 : 0;
    }

    composite(layer, { alpha: opacity = 1, op = 'source-over', filter = null, clip = null, shadow = null, evenOdd = false } = {}) {
        const c = this.ctx;
        c.save();
        if (clip) {
            c.beginPath();
            clip(c);
            c.clip(evenOdd ? 'evenodd' : 'nonzero');
        }
        c.setTransform(1, 0, 0, 1, 0, 0);
        c.globalAlpha = clamp01(opacity);
        c.globalCompositeOperation = op;
        if (filter) c.filter = filter;
        if (shadow) {
            const far = 100000;
            c.shadowColor = color(shadow.color);
            c.shadowBlur = 2 * shadow.sigma * this.scale;
            c.shadowOffsetX = shadow.dx * this.scale + far;
            c.shadowOffsetY = shadow.dy * this.scale;
            c.drawImage(layer.canvas, -far, 0);
        } else {
            c.drawImage(layer.canvas, 0, 0);
        }
        c.restore();
    }

    turned(layer, [a, b, c, d, tx, ty], opacity) {
        const ctx = this.ctx;
        ctx.save();
        for (const [x, y, w, h, tl, tr, br, bl] of layer.turnClips) {
            ctx.beginPath();
            rounded(ctx, x, y, Math.max(0, w), Math.max(0, h), radii(w, h, [tl, tr, br, bl]));
            ctx.clip();
        }
        ctx.transform(a, b, c, d, tx, ty);
        ctx.globalAlpha = clamp01(opacity);
        ctx.drawImage(layer.canvas, 0, 0, layer.canvas.width / this.scale, layer.canvas.height / this.scale);
        ctx.restore();
    }

    groupBegin(x, y, w, h, clears) {
        if (this.groups.length >= MAX_DEPTH) return false;
        const layer = this.push('group', true);
        if (!layer) return false;
        layer.ctx.save();
        layer.ctx.beginPath();
        layer.ctx.rect(x, y, Math.max(0, w), Math.max(0, h));
        layer.ctx.clip();
        layer.clips++;
        this.groups.push({ bounds: [x, y, w, h], kept: 1 });
        return true;
    }

    groupNext() {
        const group = this.groups[this.groups.length - 1];
        if (!group) return;
        const layer = this.push('group', true);
        if (!layer) return;
        const [x, y, w, h] = group.bounds;
        layer.ctx.save();
        layer.ctx.beginPath();
        layer.ctx.rect(x, y, Math.max(0, w), Math.max(0, h));
        layer.ctx.clip();
        layer.clips++;
        group.kept++;
    }

    groupEnd(kind, opacity) {
        const reads = [2, 1, 1, 1][kind];
        const group = this.groups[this.groups.length - 1];
        if (reads === undefined || !group || group.kept < reads) return;
        opacity = clamp01(finite(opacity));
        const top = this.pop('group');
        if (!top) return;
        if (kind === 0) {
            const content = this.pop('group');
            if (content) {
                const c = content.ctx;
                c.save();
                c.setTransform(1, 0, 0, 1, 0, 0);
                c.globalCompositeOperation = 'destination-in';
                c.drawImage(top.canvas, 0, 0);
                c.restore();
                this.composite(content);
                this.release(content);
            }
        } else if (kind === 1) {
            this.composite(top, { alpha: opacity });
        } else if (kind === 2) {
            this.composite(top, { op: 'destination-out' });
        } else {
            const t = top.ctx;
            t.save();
            t.setTransform(1, 0, 0, 1, 0, 0);
            t.globalCompositeOperation = 'destination-out';
            t.drawImage(this.target.canvas, 0, 0);
            t.restore();
            const [x, y, w, h] = group.bounds;
            this.ctx.clearRect(x, y, w, h);
            this.composite(top);
        }
        this.release(top);
        group.kept -= reads;
        if (group.kept <= 0) this.groups.pop();
    }

    fill(x, y, w, h, ink) {
        const stops = this.stops;
        this.stops = [];
        if (stops.length === 0) return color(ink);
        if (stops.length === 1) return color(stops[0][1]);
        return gradient(this.ctx, this.angle, stops, x, y, w, h);
    }

    quad(x, y, w, h, r, ink, border, borderInk) {
        const blend = this.blendMode;
        this.blendMode = null;
        this.smooth = false;
        if (!(w > 0 && h > 0)) {
            this.stops = [];
            return;
        }
        const c = this.ctx;
        const corners = radii(w, h, r);
        const filled = this.stops.length > 0 || (ink & 255) > 0;
        const style = this.fill(x, y, w, h, ink);
        if (filled) {
            c.beginPath();
            rounded(c, x, y, w, h, corners);
            c.fillStyle = style;
            if (blend) c.globalCompositeOperation = blend;
            c.fill();
            if (blend) c.globalCompositeOperation = 'source-over';
        }
        if (border > 0 && (borderInk & 255) > 0) {
            const b = Math.min(border, w / 2, h / 2);
            c.beginPath();
            rounded(c, x + b / 2, y + b / 2, w - b, h - b, corners.map(v => Math.max(0, v - b / 2)));
            c.lineWidth = b;
            c.strokeStyle = color(borderInk);
            c.setLineDash([]);
            c.stroke();
        }
    }

    shadow(x, y, w, h, r, dx, dy, blur, spread, inset, ink) {
        this.smooth = false;
        if ((ink & 255) === 0 || !(w > 0 && h > 0)) return;
        [dx, dy, blur, spread] = [dx, dy, Math.max(0, finite(blur)), finite(spread)].map(finite);
        const c = this.ctx, k = this.scale;
        const corners = radii(w, h, r);
        const far = 100000;
        c.save();
        c.shadowColor = color(ink);
        c.shadowBlur = blur * k;
        c.shadowOffsetX = (dx + far) * k;
        c.shadowOffsetY = dy * k;
        c.fillStyle = '#000';
        c.beginPath();
        if (inset) {
            c.rect(x, y, w, h);
            c.clip();
            c.beginPath();
            c.rect(x - far - w - blur * 4, y - h - blur * 4, w * 3 + blur * 8, h * 3 + blur * 8);
            rounded(c, x - far + spread, y + spread, Math.max(0, w - spread * 2), Math.max(0, h - spread * 2), corners.map(v => Math.max(0, v - spread)));
            c.fill('evenodd');
        } else {
            rounded(c, x - far - spread, y - spread, w + spread * 2, h + spread * 2, corners.map(v => Math.max(0, v + spread)));
            c.fill();
        }
        c.restore();
    }

    step(step) {
        if (this.steps.length < 1 << 20) this.steps.push(step);
    }

    outline(bounds) {
        const steps = this.steps;
        if (steps.length === 0 || steps[0][0] !== 0) return null;
        const p = new Path2D();
        for (const step of steps) {
            switch (step[0]) {
                case 0: p.moveTo(step[1], step[2]); break;
                case 1: p.lineTo(step[1], step[2]); break;
                case 2: p.bezierCurveTo(step[1], step[2], step[3], step[4], step[5], step[6]); break;
                default: p.closePath();
            }
            if (bounds) {
                for (let i = 1; i + 1 < step.length; i += 2) {
                    bounds[0] = Math.min(bounds[0], step[i]);
                    bounds[1] = Math.min(bounds[1], step[i + 1]);
                    bounds[2] = Math.max(bounds[2], step[i]);
                    bounds[3] = Math.max(bounds[3], step[i + 1]);
                }
            }
        }
        return p;
    }

    path(ink, stroke, evenOdd) {
        const bounds = [Infinity, Infinity, -Infinity, -Infinity];
        const p = this.outline(bounds);
        if (!p || (stroke && !(stroke.width > 0))) {
            this.stops = [];
            return;
        }
        const c = this.ctx;
        const style = this.fill(bounds[0], bounds[1], bounds[2] - bounds[0], bounds[3] - bounds[1], ink);
        if (stroke) {
            c.lineWidth = stroke.width;
            c.lineCap = ['butt', 'round', 'square'][Math.min(2, stroke.cap)];
            c.lineJoin = ['miter', 'round', 'bevel'][Math.min(2, stroke.join)];
            c.setLineDash(this.dash);
            c.strokeStyle = style;
            c.stroke(p);
            c.setLineDash([]);
        } else {
            c.fillStyle = style;
            c.fill(p, evenOdd ? 'evenodd' : 'nonzero');
        }
    }

    specks(specks) {
        const list = specks?.data ?? [];
        const count = Math.min(specks?.length ?? list.length, list.length, 1 << 16);
        const c = this.ctx;
        for (let i = 0; i < count; i++) {
            const s = list[i];
            if (!(s.w > 0 && s.h > 0)) continue;
            c.fillStyle = color(s.color >>> 0);
            c.fillRect(s.x, s.y, s.w, s.h);
        }
    }

    picture(source, x, y, w, h, ix, iy, iw, ih, r, opacity, op = null) {
        this.smooth = false;
        if (!(w > 0 && h > 0) || !(opacity > 0)) return;
        const c = this.ctx;
        c.save();
        c.beginPath();
        rounded(c, x, y, w, h, radii(w, h, r));
        c.clip();
        c.globalAlpha = clamp01(opacity);
        if (op) c.globalCompositeOperation = op;
        c.drawImage(source, ix, iy, iw, ih);
        c.restore();
    }

    held(cache, key, make) {
        let held = cache.get(key);
        if (!held) {
            const canvas = make();
            if (!canvas) return null;
            held = { canvas };
            cache.set(key, held);
        }
        held.used = true;
        return held.canvas;
    }

    conic(x, y, w, h, fill) {
        const stops = this.stops;
        this.stops = [];
        if (!(w > 0 && h > 0) || stops.length === 0) return true;
        const k = Math.max(1, this.scale);
        let pw = w * k, ph = h * k;
        const fit = Math.min(1, 2048 / Math.max(pw, ph), Math.sqrt((1 << 20) / (pw * ph)));
        pw = Math.max(1, Math.floor(pw * fit));
        ph = Math.max(1, Math.floor(ph * fit));
        const shape = { ...fill };
        for (const name of ['cx', 'cy', 'rx', 'ry', 'a', 'b', 'c', 'd', 'tx', 'ty', 'width', 'height', 'tl', 'tr', 'br', 'bl']) shape[name] = finite(shape[name] ?? 0);
        const key = JSON.stringify([pw, ph, this.angle, shape, stops]);
        if (this.conics.size > 128 && !this.conics.has(key)) return false;
        const canvas = this.held(this.conics, key, () => conicCanvas(shape, this.angle, stops, pw, ph));
        this.picture(canvas, x, y, w, h, x, y, w, h, [fill.clip_tl, fill.clip_tr, fill.clip_br, fill.clip_bl], 1);
        return true;
    }

    shader(kind, time, x, y, w, h, ix, iy, iw, ih, r, opacity) {
        const args = Array.from({ length: 8 }, (_, i) => this.shaderArgs[i] ?? [0, 0, 0, 0]);
        this.shaderArgs = [];
        const level = Math.round(clamp01(opacity) * 255);
        const key = JSON.stringify([kind, Math.fround(finite(time)), level, args]);
        const canvas = this.held(this.shaders, key, () => shaderCanvas(kind, finite(time), level / 255, args));
        if (canvas) this.picture(canvas, x, y, w, h, ix, iy, iw, ih, r, 1);
        return true;
    }

    backdrop(x, y, w, h, r, look, levels) {
        const numbers = [look.blur, look.saturation, look.brightness, look.edge, look.opacity];
        if (numbers.some(v => !Number.isFinite(v)) || Array.from(levels?.data ?? []).some(v => !Number.isFinite(v))) return false;
        if (!(w > 0 && h > 0)) return true;
        const c = this.ctx, k = this.scale;
        const sigma = Math.min(400, Math.max(0.01, look.blur * k));
        const reach = Math.ceil(sigma * 3);
        const source = this.target.canvas;
        const sx = Math.max(0, Math.floor(x * k) - reach), sy = Math.max(0, Math.floor(y * k) - reach);
        const ex = Math.min(source.width, Math.ceil((x + w) * k) + reach), ey = Math.min(source.height, Math.ceil((y + h) * k) + reach);
        if (!(ex > sx && ey > sy)) return true;
        c.save();
        c.beginPath();
        rounded(c, x, y, w, h, radii(w, h, r));
        c.clip();
        c.globalAlpha = clamp01(look.opacity);
        const filters = [`blur(${sigma}px)`];
        if (look.saturation !== 1) filters.push(`saturate(${Math.max(0, look.saturation)})`);
        if (look.brightness !== 0) filters.push(`brightness(${Math.max(0, 1 + look.brightness)})`);
        c.setTransform(1, 0, 0, 1, 0, 0);
        c.filter = filters.join(' ');
        c.drawImage(source, sx, sy, ex - sx, ey - sy, sx, sy, ex - sx, ey - sy);
        c.filter = 'none';
        c.setTransform(k, 0, 0, k, 0, 0);
        for (const [ink, op] of [[look.tone, 'source-over'], [look.darken, 'darken'], [look.tint, 'source-over']]) {
            if (((ink >>> 0) & 255) === 0) continue;
            c.globalCompositeOperation = op;
            c.fillStyle = color(ink >>> 0);
            c.fillRect(x, y, w, h);
        }
        c.restore();
        return true;
    }

    glass(program) {
        const bytes = program?.data;
        if (!bytes || bytes.length < 32) return false;
        const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.length);
        if (v.getUint32(0, true) !== GLASS_MAGIC) {
            this.onLog(1, `Loom glass: rejected a program of ${bytes.length} bytes`);
            return false;
        }
        const k = this.scale;
        const [x, y, w, h] = [4, 8, 12, 16].map(at => v.getFloat32(at, true) / k);
        if (![x, y, w, h].every(Number.isFinite) || !(w > 0 && h > 0)) return false;
        const corner = Math.min(w, h) / 2;
        this.backdrop(x, y, w, h, [corner, corner, corner, corner], { blur: 12, saturation: 1.6, brightness: 0, edge: 0, opacity: 1, tone: 0xffffff38, darken: 0, tint: 0 }, null);
        return true;
    }

    labelMask(text, familyName, size, weight, scale, x, y, light) {
        this.mask = null;
        const none = { x: 0, y: 0, width: 0, height: 0, advance: 0 };
        if (text.length === 0 || text.length > MAX_LABEL) return none;
        const line = text.replace(/[\n\r]/g, ' ');
        size = Math.min(400, Math.max(1, finite(size)));
        scale = Math.min(8, Math.max(0.5, finite(scale)));
        const style = this.text.style(familyName, size, weight, 0, 0, 0, 0);
        const advance = this.text.width(style, line);
        const face = this.text.face(style);
        const ox = finite(x) * scale, oy = finite(y) * scale, pad = Math.ceil(size * scale * 0.5) + 2;
        const width = Math.ceil(advance * scale) + 2 * pad, height = Math.ceil((face.ascent + face.descent) * scale) + 2 * pad;
        const canvas = makeCanvas(width, height), c = canvas.getContext('2d');
        c.font = this.text.style(familyName, size * scale, weight, 0, 0, 0, 0).font;
        c.fillStyle = '#000';
        c.fillText(line, pad + (ox - Math.floor(ox)), pad + Math.round(face.ascent * scale));
        const data = c.getImageData?.(0, 0, width, height)?.data;
        if (!data) return { ...none, advance: Math.fround(advance) };
        let left = width, top = height, right = -1, bottom = -1;
        for (let row = 0; row < height; row++) {
            for (let col = 0; col < width; col++) {
                if (data[(row * width + col) * 4 + 3] === 0) continue;
                left = Math.min(left, col);
                right = Math.max(right, col);
                top = Math.min(top, row);
                bottom = Math.max(bottom, row);
            }
        }
        if (right < 0) return { ...none, advance: Math.fround(advance) };
        const mw = right - left + 1, mh = bottom - top + 1;
        const mask = new Uint8Array(mw * mh);
        for (let row = 0; row < mh; row++) {
            for (let col = 0; col < mw; col++) mask[row * mw + col] = data[((top + row) * width + left + col) * 4 + 3];
        }
        this.mask = mask;
        const baseline = Math.round(oy) - Math.round(face.ascent * scale) - pad;
        return { x: Math.floor(ox) - pad + left, y: baseline + top, width: mw, height: mh, advance: Math.fround(advance) };
    }

    imageBlur(id, time, x, y, w, h, ix, iy, iw, ih, vx, vy, vw, vh, r, sigma, tint, opacity) {
        if (!(w > 0 && h > 0 && sigma > 0 && Number.isFinite(sigma))) return false;
        const found = this.images.picture(id, time, (tint & 255) === 0 ? 0 : tint, iw * this.scale, ih * this.scale);
        if (!found) return false;
        const k = this.scale, reach = 3 * sigma;
        const pw = Math.ceil((w + 2 * reach) * k), ph = Math.ceil((h + 2 * reach) * k);
        if (!(pw > 0 && ph > 0) || pw * ph > 1 << 24) return false;
        const key = [sigma, k, w, h, ix - x, iy - y, iw, ih, tint].join(' ');
        const blurs = found.item.blurs;
        let held = blurs.get(key);
        if (!held || held.source !== found.source || held.tick !== found.item.tick || found.item.live) {
            const scratch = makeCanvas(pw, ph), s = scratch.getContext('2d', { willReadFrequently: !FILTERS });
            s.setTransform(k, 0, 0, k, (reach - x) * k, (reach - y) * k);
            s.beginPath();
            s.rect(x, y, w, h);
            s.clip();
            s.drawImage(found.source, ix, iy, iw, ih);
            let blurred = scratch;
            if (FILTERS) {
                blurred = makeCanvas(pw, ph);
                const b = blurred.getContext('2d');
                b.filter = `blur(${sigma * k}px)`;
                b.drawImage(scratch, 0, 0);
            } else {
                s.setTransform(1, 0, 0, 1, 0, 0);
                boxBlur(s, 0, 0, pw, ph, Math.max(1, Math.round(sigma * k * 1.22 - 0.5)), 2);
            }
            if (blurs.size >= 4) blurs.delete(blurs.keys().next().value);
            held = { source: found.source, tick: found.item.tick, canvas: blurred };
            blurs.set(key, held);
        }
        const c = this.ctx;
        c.save();
        c.beginPath();
        rounded(c, vx, vy, Math.max(0, vw), Math.max(0, vh), radii(vw, vh, r));
        c.clip();
        c.globalAlpha = clamp01(opacity) * ((tint & 255) > 0 ? alpha(tint) : 1);
        c.drawImage(held.canvas, x - reach, y - reach, pw / k, ph / k);
        c.restore();
        return true;
    }

    pattern(id, mode, x, y, w, h, tx, ty, tw, th, columns, r, opacity) {
        const op = BLENDS[mode] ?? null;
        if (!op || !(tw > 0 && th > 0)) return false;
        const found = this.images.picture(id, 0, 0);
        if (!found) return false;
        if (!(w > 0 && h > 0)) return true;
        const c = this.ctx;
        c.save();
        c.beginPath();
        rounded(c, x, y, w, h, radii(w, h, r));
        c.clip();
        c.globalAlpha = clamp01(opacity);
        c.globalCompositeOperation = op;
        const count = Math.min(256, Math.max(1, columns));
        for (let i = 0; i < count; i++) c.drawImage(found.source, tx + i * tw, ty, tw, th);
        c.restore();
        return true;
    }

    pixelsPaint(bgra, width, x, y, w, h, ix, iy, iw, ih, r, opacity) {
        const row = width * 4;
        if (row === 0 || !bgra || bgra.length === 0 || bgra.length % row !== 0 || bgra.length > 1 << 26) return false;
        const height = bgra.length / row;
        const key = `${width}:${bgra.length}:${hashBytes(bgra)}`;
        const canvas = this.held(this.pixels, key, () => pixelCanvas(bgra, width, height));
        this.picture(canvas, x, y, w, h, ix, iy, iw, ih, r, opacity);
        return true;
    }
    updateField(session, text, secure, anchor, caret, markedStart, markedEnd, x, y, w, h) {
        this.session = session;
        this.field = session ? { text, secure, anchor, caret, marked: markedStart === NONE ? null : [markedStart, markedEnd], x, y, w, h } : null;
        const area = this.textarea;
        if (!area) return;
        if (session) {
            area.style.left = `${Math.round(x)}px`;
            area.style.top = `${Math.round(y)}px`;
            area.style.height = `${Math.max(16, Math.round(h))}px`;
            area.setAttribute('type', secure ? 'password' : 'text');
            area.autocomplete = secure ? 'off' : 'on';
            if (document.activeElement !== area) area.focus({ preventScroll: true });
        }
    }

    edit(kind, text, range = null, selected = null) {
        this.stage(text);
        this.call('loom_web_edit', kind, this.session, range ? range[0] : NONE, range ? range[1] : NONE, selected ? selected[0] : NONE, selected ? selected[1] : NONE);
        this.redraw();
    }

    point(e) {
        const rect = this.canvas.getBoundingClientRect();
        return [e.clientX - rect.left, e.clientY - rect.top];
    }

    static mask(e) {
        const secondary = MAC ? e.metaKey : e.ctrlKey;
        return (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0) | (secondary ? 16 : 0);
    }

    listen() {
        const canvas = this.canvas;
        const parent = canvas.parentElement;
        const area = document.createElement('textarea');
        area.setAttribute('autocapitalize', 'off');
        area.setAttribute('autocorrect', 'off');
        area.setAttribute('spellcheck', 'false');
        area.setAttribute('aria-hidden', 'true');
        Object.assign(area.style, {
            position: 'absolute', left: '0px', top: '0px', width: '2px', height: '16px', opacity: '0', padding: '0', border: '0', margin: '0',
            resize: 'none', overflow: 'hidden', fontSize: '16px', color: 'transparent', background: 'transparent', caretColor: 'transparent', pointerEvents: 'none', zIndex: '-1',
        });
        if (getComputedStyle(parent).position === 'static') parent.style.position = 'relative';
        parent.appendChild(area);
        this.textarea = area;
        const focus = () => {
            if (document.activeElement !== area) area.focus({ preventScroll: true });
        };

        let lastDown = { time: 0, x: 0, y: 0, clicks: 0 };
        let touch = null;
        const button = b => (b === 0 ? 0 : b === 2 ? 1 : b === 1 ? 2 : 3);
        canvas.addEventListener('contextmenu', e => e.preventDefault());
        canvas.addEventListener('pointerdown', e => {
            focus();
            e.preventDefault();
            canvas.setPointerCapture(e.pointerId);
            const [x, y] = this.point(e);
            const now = performance.now();
            const clicks = now - lastDown.time < 450 && Math.hypot(x - lastDown.x, y - lastDown.y) < 5 ? lastDown.clicks + 1 : 1;
            lastDown = { time: now, x, y, clicks };
            if (e.pointerType === 'touch') touch = { id: e.pointerId, x, y, lastX: x, lastY: y, scrolling: false, time: now };
            this.call('loom_web_mouse', 1, x, y, button(e.button), clicks, LoomHost.mask(e));
            this.redraw();
        });
        canvas.addEventListener('pointermove', e => {
            const [x, y] = this.point(e);
            if (touch && touch.id === e.pointerId) {
                if (!touch.scrolling && Math.hypot(x - touch.x, y - touch.y) > 8) {
                    touch.scrolling = true;
                    this.call('loom_web_mouse', 2, -100000, -100000, 0, 1, 0);
                }
                if (touch.scrolling) {
                    this.call('loom_web_scroll', x, y, x - touch.lastX, y - touch.lastY, 1);
                    touch.lastX = x;
                    touch.lastY = y;
                    this.redraw();
                    return;
                }
            }
            this.call('loom_web_mouse', 0, x, y, e.buttons & 1 ? 1 : e.buttons & 2 ? 2 : 0, 0, LoomHost.mask(e));
            this.redraw();
        });
        const up = e => {
            const [x, y] = this.point(e);
            if (touch && touch.id === e.pointerId) {
                const scrolled = touch.scrolling;
                touch = null;
                if (scrolled) {
                    this.call('loom_web_mouse', 3, x, y, 0, 0, 0);
                    this.redraw();
                    return;
                }
            }
            this.call('loom_web_mouse', 2, x, y, button(e.button), lastDown.clicks, LoomHost.mask(e));
            if (e.pointerType === 'touch') this.call('loom_web_mouse', 3, x, y, 0, 0, 0);
            this.redraw();
        };
        canvas.addEventListener('pointerup', up);
        canvas.addEventListener('pointercancel', up);
        canvas.addEventListener('pointerleave', e => {
            if (e.buttons) return;
            const [x, y] = this.point(e);
            this.call('loom_web_mouse', 3, x, y, 0, 0, 0);
            this.redraw();
        });
        canvas.addEventListener('wheel', e => {
            e.preventDefault();
            const [x, y] = this.point(e);
            const unit = e.deltaMode === 1 ? 40 : e.deltaMode === 2 ? this.height : 1;
            let dx = -e.deltaX * unit, dy = -e.deltaY * unit;
            if (e.shiftKey && dx === 0) [dx, dy] = [dy, 0];
            this.scrollModifiers = LoomHost.mask(e);
            this.wheel(x, y, dx, dy, e.deltaMode === 0, e.timeStamp / 1000);
            this.redraw();
        }, { passive: false });

        const key = (e) => {
            if (e.isComposing || e.keyCode === 229) return;
            const secondary = MAC ? e.metaKey : e.ctrlKey;
            if (secondary && e.key.toLowerCase() === 'v') return;
            const name = KEYS[e.key] ?? (secondary && e.key.length === 1 ? e.key.toLowerCase() : null);
            const at = NAMED.indexOf(name);
            if (at < 0 || (at >= 13 && !secondary)) return;
            e.preventDefault();
            this.call('loom_web_key', at, LoomHost.mask(e) | (e.repeat ? 32 : 0));
            this.redraw();
        };
        area.addEventListener('keydown', key);
        window.addEventListener('keydown', e => {
            if (e.target === area || e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
            key(e);
        });
        area.addEventListener('beforeinput', e => {
            if (e.isComposing || e.inputType === 'insertCompositionText') return;
            const keyed = { deleteContentBackward: 1, deleteContentForward: 2, insertLineBreak: 0, insertParagraph: 0 }[e.inputType];
            if (keyed !== undefined) {
                e.preventDefault();
                this.call('loom_web_key', keyed, 0);
                this.redraw();
                return;
            }
            if ((e.inputType === 'insertText' || e.inputType === 'insertReplacementText') && e.data) {
                e.preventDefault();
                if (this.session) this.edit(0, e.data);
            }
        });
        area.addEventListener('compositionupdate', e => {
            if (!this.session) return;
            const length = (e.data ?? '').length;
            this.edit(1, e.data ?? '', null, [length, length]);
        });
        area.addEventListener('compositionend', e => {
            if (this.session) this.edit(0, e.data ?? '');
            area.value = '';
        });
        area.addEventListener('input', () => {
            if (!area.matches(':focus') || area.value === '') return;
            if (!this.composing) area.value = '';
        });
        area.addEventListener('compositionstart', () => { this.composing = true; });
        area.addEventListener('compositionend', () => { this.composing = false; });
        area.addEventListener('paste', e => {
            e.preventDefault();
            const text = e.clipboardData?.getData('text/plain') ?? '';
            if (text && this.session) this.edit(0, text);
        });

        canvas.addEventListener('dragover', e => {
            e.preventDefault();
            const [x, y] = this.point(e);
            this.stage('');
            this.call('loom_web_files', 0, x, y);
            this.redraw();
        });
        canvas.addEventListener('dragleave', () => {
            this.call('loom_web_files', 2, 0, 0);
            this.redraw();
        });
        canvas.addEventListener('drop', async e => {
            e.preventDefault();
            const [x, y] = this.point(e);
            const paths = [];
            for (const file of e.dataTransfer?.files ?? []) {
                const path = `/drop/${Date.now()}-${file.name.replace(/[\/\\]/g, '_')}`;
                this.root.put(path, new Uint8Array(await file.arrayBuffer()));
                paths.push(path);
            }
            this.stage(paths.join('\n'));
            this.call('loom_web_files', 0, x, y);
            this.call('loom_web_files', 1, x, y);
            this.redraw();
        });

        new ResizeObserver(() => this.redraw()).observe(canvas);
        window.addEventListener('focus', () => this.redraw());
    }
}
