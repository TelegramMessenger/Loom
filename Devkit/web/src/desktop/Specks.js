import { CGRect } from '../core/geometry.js';
import { Area } from './Affine.js';
import { H, f32, u32 } from './host.js';

export class Specks {
    constructor(canvas, ink, bounds) {
        this.canvas = canvas;
        this.ink = ink;
        this.bounds = bounds;
        this.color = (ink.packed & 0xffff_ff00) >>> 0;
        const t = canvas.t;
        this.isUpright = t.b === 0 && t.c === 0 && t.a > 0 && t.d > 0 && canvas.blend == null;
        this.cores = canvas.clips.map(clip => clip.core);
        this.batch = [];
    }

    add(x, y, side, alpha) {
        const bounds = this.bounds, canvas = this.canvas;
        if (!(side > 0 && x >= bounds.left && y >= bounds.top && x + side <= bounds.right && y + side <= bounds.bottom)) return;
        if (!this.isUpright) return this.fill(x, y, side, alpha);
        const t = canvas.t, opacity = Math.max(0, Math.min(1, this.ink.a * alpha * canvas.alpha));
        let area = new Area(t.a * x + t.tx, t.d * y + t.ty, t.a * (x + side) + t.tx, t.d * (y + side) + t.ty);
        if (!(opacity > 0) || area.isEmpty) return;
        if (this.cores.length > 0) {
            const edges = canvas.edges(area), scale = canvas.scale;
            const isCut = this.cores.some(c => (edges.left < c.left || edges.right > c.right) && (edges.top < c.top || edges.bottom > c.bottom));
            if (isCut) return this.fill(x, y, side, alpha);
            area = new Area(edges.left / scale, edges.top / scale, edges.right / scale, edges.bottom / scale);
        }
        const k = opacity * 255;
        this.batch.push({ x: f32(area.left), y: f32(area.top), w: f32(area.width), h: f32(area.height), color: u32(this.color | (k < 0 ? -Math.round(-k) : Math.round(k))) });
    }

    fill(x, y, side, alpha) {
        this.paint();
        this.canvas.fill$_$_(new CGRect(x, y, side, side), this.ink.faded(alpha));
    }

    paint() {
        if (this.batch.length === 0) return;
        H.loom_specks(this.batch);
        this.batch = [];
    }
}
