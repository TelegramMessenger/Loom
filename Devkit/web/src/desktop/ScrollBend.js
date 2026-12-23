import { CGRect, CGSize } from '../core/geometry.js';
import { LoomScrollBendLayout } from '../geometry/ScrollBendLayout.js';
import { Radii } from './Canvas.js';
import { H, f32, boolResult } from './host.js';

const fround = Math.fround;
let alphas = null, profile;

export class ScrollBend {
    constructor(head, edge, source, fade, geometry) {
        this.head = head;
        this.edge = edge;
        this.source = source;
        this.fade = fade;
        this.geometry = geometry;
    }

    static get alphas() { return alphas ??= LoomScrollBendLayout.maskAlphas.map(a => fround(a)); }

    static get band() { return LoomScrollBendLayout.depth - LoomScrollBendLayout.lead; }

    static get profile() {
        if (profile !== undefined) return profile;
        const band = ScrollBend.band;
        const layout = new LoomScrollBendLayout(new CGSize(band, band));
        const points = [];
        profile = null;
        for (const strip of layout.strips) {
            const m = strip.transform;
            const offset = layout.edgeFrame.minY + strip.position.y - layout.clipFrame.maxY;
            for (const y of [strip.bounds.minY, strip.bounds.maxY]) {
                const w = m.m24 * y + m.m44;
                if (!(Number.isFinite(w) && w > 0)) return profile = null;
                const projected = (m.m22 * y + m.m42) / w;
                points.push([offset + projected, fround(m.m11 / w)]);
            }
            const last = points[points.length - 1];
            if (last !== undefined && last[0] >= band) return profile = { length: Math.trunc(points.length / 2) * layout.stripLength, points };
        }
        return profile;
    }

    static init$_$_$_(size, canvas, clips) {
        const t = canvas.t, band = ScrollBend.band;
        if (!(Number.isFinite(size.width) && Number.isFinite(size.height)
            && size.width >= band && size.height >= band
            && t.isStraight && t.b === 0 && t.c === 0
            && Number.isFinite(t.a) && Number.isFinite(t.d) && Number.isFinite(t.tx) && Number.isFinite(t.ty))) return null;
        const profile = ScrollBend.profile;
        if (profile === null) return null;

        const start = size.height - band;
        const head = t.area(new CGRect(0, 0, size.width, start));
        const edge = t.area(new CGRect(0, start, size.width, band));
        const source = t.area(new CGRect(0, start, size.width, profile.length));
        const fade = fround(LoomScrollBendLayout.fade * t.d);
        if (edge.isEmpty || source.isEmpty || !Number.isFinite(fade)
            || ![head.left, head.top, head.width, head.height, edge.top, edge.height, source.height, source.bottom, source.right].every(v => Number.isFinite(fround(v)))) return null;

        const values = [];
        const view = canvas.pixels$_(t.area(new CGRect(0, 0, size.width, size.height)));
        let radii = new Radii();
        for (const clip of clips) {
            const shape = clip.quad(view, radii);
            if (!(shape.isExact && shape.rect.equals(view))) return null;
            radii = shape.radii;
        }
        radii.map(radius => {
            values.push(fround(radius / canvas.scale));
            return radius;
        });
        if (values.length !== 4) return null;

        for (const [y, scale] of profile.points) {
            values.push(fround(y * t.d));
            values.push(scale);
        }
        if (!values.every(v => Number.isFinite(v))) return null;
        return new ScrollBend(head, edge, source, fade, values);
    }

    finish(cancelled) {
        return boolResult(H.loom_bend_end(f32(cancelled ? 0 : this.edge.height), this.fade, f32(this.head.height),
            Float32Array.from(this.geometry), Float32Array.from(ScrollBend.alphas)));
    }
}
