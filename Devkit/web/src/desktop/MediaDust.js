import { CGPoint } from '../core/geometry.js';
import { Dust } from './Spoilers.js';

class Hole {
    constructor(rect, radii) {
        this.rect = rect;
        this.radii = radii;
    }

    contains(point) {
        const rect = this.rect, radii = this.radii;
        if (!rect.contains(point)) return false;
        const left = point.x < rect.midX, top = point.y < rect.midY;
        const radius = top ? (left ? radii.tl : radii.tr) : (left ? radii.bl : radii.br);
        const x = Math.max(0, radius - (left ? point.x - rect.minX : rect.maxX - point.x));
        const y = Math.max(0, radius - (top ? point.y - rect.minY : rect.maxY - point.y));
        return x * x + y * y <= radius * radius;
    }
}

export class MediaDust {
    static Hole = Hole;

    constructor() {
        this.target = null;
        this.start = 0.0;
        this.from = 0.0;
        this.fading = false;
    }

    update(revealed, time) {
        const next = revealed ? 0.0 : 1.0;
        const target = this.target;
        if (target === null) {
            this.target = next;
            return next;
        }
        const t = Math.min(1, Math.max(0, (time - this.start) / (target === 0 ? 0.3 : 0.4)));
        const opacity = this.fading && t < 1 ? this.from + (target - this.from) * t : target;
        if (next !== target) {
            this.start = time;
            this.from = opacity;
            this.target = next;
        }
        this.fading = opacity !== next;
        return opacity;
    }

    static area(bounds, stationary) { return stationary ? bounds : bounds.insetBy(-20, -20); }

    draw(bounds, stationary, time, limit, holes, paint) {
        if (!(bounds.width > 0 && bounds.height > 0)) return;
        const area = MediaDust.area(bounds, stationary);
        const width = area.width, height = area.height;
        const births = Math.min(100000, width * height * (stationary ? 0.016 : 0.02), (limit ?? 800000) / 8);
        if (!(births > 0 && Number.isFinite(time))) return;
        const clock = time % 86400;
        const last = Math.floor(clock * births), first = Math.floor((clock - 8) * births) + 1;
        if (!(first <= last)) return;
        const attractors = stationary ? [] : [0.0, 2.4].map(phase =>
            new CGPoint(area.midX + width * 0.4 * Math.cos(clock * 0.73 + phase), area.midY + height * 0.4 * Math.sin(clock * 0.51 + phase)));
        for (let number = first; number <= last; number++) {
            const random = new Dust.Random(3, number);
            const age = clock - number / births;
            const alpha = Math.min(1, random.next() * 2 - 1 + Dust.glow(age % 1));
            if (!(alpha > 0)) continue;
            let x = area.minX + random.next() * width;
            let y = area.minY + random.next() * height;
            for (const point of attractors) {
                const dx = point.x - x, dy = point.y - y;
                const pull = Math.max(0, 1 - (dx * dx + dy * dy) / (35 * 35)) * 0.5;
                x += dx * pull;
                y += dy * pull;
            }
            const center = new CGPoint(x, y);
            if (holes.some(h => h.contains(center))) continue;
            const side = Math.min(1, age / 0.4) * 10 / 9;
            paint(x - side / 2, y - side / 2, side, alpha);
        }
    }
}
