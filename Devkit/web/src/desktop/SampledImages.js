import { CGSize } from '../core/geometry.js';
import { LoomImageSampling } from '../core/ImageSampling.js';
import { Painter } from './Painter.js';
import { H, u32, u32Result, boolResult } from './host.js';

export class SampledImages {
    constructor() {
        this.made = new Map();
    }

    discard(id) {
        for (const key of [...this.made.keys()]) if (key.startsWith(`${id}:`)) this.made.delete(key);
    }

    picture(id, sampling, shown, registered = null) {
        if (sampling === LoomImageSampling.linear || !(u32Result(H.loom_image_frame_count(u32(id))) <= 1)) return id;
        const width = u32Result(H.loom_image_width(u32(id))), height = u32Result(H.loom_image_height(u32(id)));
        const step = sampling.step(width, height, shown);
        if (step == null) return id;
        const key = `${id}:${step.$}:${step._0}`;
        const known = this.made.get(key);
        if (known !== undefined) return known;
        const count = width * height * 4;
        const pixels = new Uint8Array(count);
        if (!(count > 0 && boolResult(H.loom_image_read(u32(id), { data: pixels, length: count })))) return id;
        const picture = LoomImageSampling.apply(step, pixels, width, height);
        if (picture == null) return id;
        const bytes = { data: picture.pixels, length: picture.pixels.length };
        const sampled = registered !== null
            ? (picture.pixels.length > 0 ? u32Result(H.loom_image_lottie_sample(registered, bytes, u32(picture.width))) : 0)
            : (picture.pixels.length > 0 ? u32Result(H.loom_image_from(bytes, u32(picture.width))) : 0);
        if (!(sampled > 0)) return id;
        this.made.set(key, sampled);
        return sampled;
    }
}

const painterMembers = {
    sampled(id, sampling, c, picture, registered = null) {
        const pixels = c.t.magnitude * this.scale;
        return sampling === LoomImageSampling.linear ? id : this.images.samples.picture(id, sampling, new CGSize(picture.width * pixels, picture.height * pixels), registered);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
