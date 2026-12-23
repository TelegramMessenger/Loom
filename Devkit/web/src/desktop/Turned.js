import { Affine } from './Affine.js';
import { Canvas } from './Canvas.js';
import { H, f32, boolResult } from './host.js';

function finite(t) {
    return [t.a, t.b, t.c, t.d, t.tx, t.ty].every(v => Number.isFinite(Math.fround(v))) ? t : null;
}

const canvasMembers = {
    get place() { return this.frame != null ? this.t.then(this.frame) : this.t; },

    get unturned() {
        const canvas = this.clone();
        canvas.t = this.place;
        canvas.frame = null;
        canvas.alpha = this.alpha * this.fade;
        canvas.fade = 1;
        return canvas;
    },

    turned(visible, body) {
        const t = this.t;
        if (t.isStraight) return false;
        const back = t.inverse;
        if (back === null) return false;
        const rounded = d => (d < 0 ? -Math.round(-d) : Math.round(d));
        const size = Math.max(1 / 4096, rounded(t.magnitude * 4096) / 4096);
        const shown = finite(back.then(Affine.scale(size, size))), turn = finite(Affine.scale(1 / size, 1 / size).then(t));
        if (shown === null || turn === null) return false;
        if (!boolResult(H.loom_turn_begin())) return false;
        const canvas = this.clone();
        canvas.alpha = 1;
        canvas.fade = this.fade * this.alpha;
        canvas.t = Affine.scale(size, size);
        canvas.frame = this.frame != null ? turn.then(this.frame) : turn;
        canvas.clips = [];
        body(canvas, shown.area(visible.rect));
        for (const clip of this.clips) {
            const area = this.points(clip.rect), radii = clip.radii.map(v => v / this.scale);
            H.loom_turn_clip(f32(area.left), f32(area.top), f32(area.width), f32(area.height), f32(radii.tl), f32(radii.tr), f32(radii.br), f32(radii.bl));
        }
        return boolResult(H.loom_turn_end(f32(turn.a), f32(turn.b), f32(turn.c), f32(turn.d), f32(turn.tx), f32(turn.ty), f32(this.alpha)));
    },
};

export function install() {
    Object.defineProperties(Canvas.prototype, Object.getOwnPropertyDescriptors(canvasMembers));
}
