import { CGRect } from '../core/geometry.js';
import { U64 } from '../core/u64.js';
import { LoomVoiceBlobModel, LoomVoiceBlobRandom } from '../core/VoiceBlob.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { H, u32, bool } from './host.js';

const GOLDEN = new U64(0x9E3779B9, 0x7F4A7C15);

export class VoiceBlob {
    static frame = 1.0 / 60;

    constructor(seed) {
        this.model = new LoomVoiceBlobModel(new LoomVoiceBlobRandom(seed));
    }
}

function model(painter, e) {
    const known = e.renderObject;
    if (known instanceof VoiceBlob) return known;
    painter.voiceBlobs += 1;
    const blob = new VoiceBlob(U64.ofInt(painter.voiceBlobs).mul(GOLDEN));
    e.renderObject = blob;
    return blob;
}

const painterMembers = {
    voiceBlob(e, c, bounds, visible) {
        const s = e.style, blob = model(this, e);
        blob.model.update(s.value, s.maxValue, s.animated, s.blobs, bounds.size, this.reducesMotion, this.time);
        const shapes = blob.model.shapes(this.time);
        let most = null;
        for (const shape of shapes) if (most === null || shape.scale > most) most = shape.scale;
        const reach = Math.max(1, most ?? 0);
        if (!(Number.isFinite(reach) && c.t.area(bounds.insetBy(bounds.width * (1 - reach) / 2, bounds.height * (1 - reach) / 2)).touches(visible))) return;
        const ink = this.palette.ink$_$_(s.foreground ?? s.tint, 'accent');
        for (const shape of shapes) {
            if (!(shape.scale > 0)) continue;
            const canvas = c.clone();
            canvas.t = Affine.scale(shape.scale, shape.scale).then(Affine.translation(bounds.midX, bounds.midY)).then(c.t);
            const outline = shape.outline;
            if (outline == null) {
                canvas.fill$_$_$_$gradient$border$borderInk$dash(new CGRect(-bounds.width / 2, -bounds.width / 2, bounds.width, bounds.height), Radii.init$_(bounds.width / 2).clamped(bounds.size), ink);
                continue;
            }
            H.loom_path_begin();
            canvas.move(outline.start.x, outline.start.y);
            for (const curve of outline.curves) {
                canvas.cubic(curve.control1.x, curve.control1.y, curve.control2.x, curve.control2.y, curve.end.x, curve.end.y);
            }
            H.loom_path_close();
            H.loom_path_fill(u32(ink.faded(shape.opacity * c.alpha).packed), bool(false));
        }
        if (blob.model.isMoving(this.time)) this.again(VoiceBlob.frame);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
