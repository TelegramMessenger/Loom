import { CGPoint, CGRect } from '../core/geometry.js';
import { Area } from './Affine.js';
import { Radii } from './Canvas.js';

const maximumRows = 16_384;

export class RoundedClip {
    constructor(rect, radii) {
        this.rect = rect;
        this.radii = radii;
    }

    clone() { return new RoundedClip(this.rect, this.radii); }

    get core() {
        const r = Math.max(this.radii.tl, this.radii.tr, this.radii.br, this.radii.bl), area = Area.init$_(this.rect);
        return new Area(area.left + r, area.top + r, area.right - r, area.bottom - r);
    }

    reaches(view) {
        const r = Math.max(this.radii.tl, this.radii.tr, this.radii.br, this.radii.bl), rect = this.rect;
        return (view.minX < rect.minX + r || view.maxX > rect.maxX - r) && (view.minY < rect.minY + r || view.maxY > rect.maxY - r);
    }

    quad(view, own) {
        const rect = this.rect, radii = this.radii;
        const shared = view.intersection(rect);
        if (shared.isNull || !(shared.width > 0) || !(shared.height > 0)) return { rect: CGRect.zero, radii: own, isExact: true };
        if (!this.reaches(shared)) return { rect: view, radii: own, isExact: true };
        let meets = false, crosses = false, cutsOwn = false;
        const radius = (right, low, ownRadius, outer) => {
            const corner = r => new CGPoint(right ? r.maxX : r.minX, low ? r.maxY : r.minY);
            const isKept = r => Math.abs(corner(r).x - corner(shared).x) < 0.5 && Math.abs(corner(r).y - corner(shared).y) < 0.5;
            const bends = (r, radius) => {
                const at = corner(r), side = radius;
                const arc = new CGRect(right ? at.x - side : at.x, low ? at.y - side : at.y, side, side).intersection(shared);
                return arc.width > 0 && arc.height > 0;
            };
            const ends = isKept(view), rounds = outer > 0 && isKept(rect);
            if (rounds) meets = true;
            else if (bends(rect, outer)) crosses = true;
            if (!ends && bends(view, ownRadius)) cutsOwn = true;
            return Math.max(ends ? ownRadius : 0, rounds ? outer : 0);
        };
        const out = new Radii();
        out.isSmooth = own.isSmooth || radii.isSmooth;
        out.tl = radius(false, false, own.tl, radii.tl);
        out.tr = radius(true, false, own.tr, radii.tr);
        out.br = radius(true, true, own.br, radii.br);
        out.bl = radius(false, true, own.bl, radii.bl);
        if (!meets) return { rect: view, radii: own, isExact: !crosses };
        return { rect: shared, radii: out, isExact: !crosses && !cutsOwn && out.equals(out.clamped(shared.size)) };
    }

    pieces(view, own) {
        const rect = this.rect, radii = this.radii;
        const r = radii.map(v => Math.ceil(v));
        const top = rect.minY + Math.max(r.tl, r.tr), bottom = Math.max(top, rect.maxY - Math.max(r.bl, r.br));
        const out = [];
        const add = (x0, y0, x1, y1, isOwn) => {
            if (!(x1 > x0 && y1 > y0)) return;
            const area = new CGRect(x0, y0, x1 - x0, y1 - y0).intersection(view);
            if (area.width > 0 && area.height > 0) out.push({ area, isOwn });
        };
        const corner = (x0, x1, right, y0, y1) => {
            const edge = (r, radii, y) => {
                const inset = right ? RoundedClip.inset(y, r, radii.tr, radii.br) : RoundedClip.inset(y, r, radii.tl, radii.bl);
                return right ? -r.maxX + inset : r.minX + inset;
            };
            let from = Math.max(y0, view.minY), isOwn = false;
            const end = Math.min(y1, view.maxY), step = Math.max(1, Math.ceil((end - from) / maximumRows));
            const first = from;
            for (let i = 0, y = first; y < end; i++, y = first + i * step) {
                const next = edge(view, own, y + 0.5) >= edge(rect, radii, y + 0.5);
                if (next === isOwn) continue;
                add(x0, from, x1, y, isOwn);
                from = y;
                isOwn = next;
            }
            add(x0, from, x1, y1, isOwn);
        };
        const band = (left, right, y0, y1) => {
            const x0 = rect.minX + left, x1 = Math.max(x0, rect.maxX - right);
            corner(rect.minX, x0, false, y0, y1);
            add(x0, y0, x1, y1, true);
            corner(x1, rect.maxX, true, y0, y1);
        };
        band(r.tl, r.tr, rect.minY, top);
        add(rect.minX, top, rect.maxX, bottom, true);
        band(r.bl, r.br, bottom, rect.maxY);
        return out;
    }

    static inset(y, r, top, bottom) {
        const arc = (radius, distance) => {
            const left = radius - Math.max(0, distance);
            return left <= 0 ? 0 : radius - Math.sqrt(radius * radius - left * left);
        };
        return Math.max(arc(top, y - r.minY), arc(bottom, r.maxY - y));
    }
}
