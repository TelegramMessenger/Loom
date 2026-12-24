import { CGSize } from '../core/geometry.js';
import { LoomScrollBendLayout } from '../geometry/ScrollBendLayout.js';

export const LoomScrollBendPortal = Object.freeze({ requirements: Object.freeze(['place', 'disconnect']) });

export class LoomScrollBendStrips {
    constructor(make) {
        this.portals = [];
        for (let i = 0; i < LoomScrollBendLayout.stripCount; i++) this.portals.push(make());
        this.size = CGSize.zero;
    }

    layout(size, apply) {
        if (this.size.equals(size)) return;
        this.size = size.clone();
        const layout = new LoomScrollBendLayout(size);
        apply(layout, () => {
            const n = Math.min(this.portals.length, layout.strips.length);
            for (let i = 0; i < n; i++) this.portals[i].place(layout.strips[i]);
        });
    }

    remove(detach) {
        for (const portal of this.portals) portal.disconnect();
        detach();
    }
}
