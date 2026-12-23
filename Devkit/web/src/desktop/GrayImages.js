import { LoomVector } from '../core/Vector.js';
import { LoomLinearGray } from '../core/LinearGray.js';
import { H, u32, u32Result, boolResult } from './host.js';

export class GrayImages {
    constructor() {
        this.vectors = new Map();
        this.pictures = new Map();
    }

    vector(name, vector) {
        const known = this.vectors.get(name);
        if (known !== undefined) return known;
        const made = LoomVector.init$_(vector.content.recolored(LoomLinearGray.rgba));
        this.vectors.set(name, made);
        return made;
    }

    picture(id) {
        const known = this.pictures.get(id);
        if (known !== undefined) return known;
        const width = u32Result(H.loom_image_width(u32(id))), height = u32Result(H.loom_image_height(u32(id)));
        if (!(width > 0 && height > 0)) return null;
        const count = width * height * 4;
        const pixels = new Uint8Array(count);
        if (!(count > 0 && boolResult(H.loom_image_read(u32(id), { data: pixels, length: count })))) return null;
        if (!LoomLinearGray.convert(pixels, width, height, width * 4)) return null;
        const made = count > 0 ? u32Result(H.loom_image_from({ data: pixels, length: count }, u32(width))) : 0;
        if (!(made > 0)) return null;
        this.pictures.set(id, made);
        return made;
    }
}
