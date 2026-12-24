import { CGPoint } from './geometry.js';

export class ChartPieLayoutLabel {
    constructor(center, fontSize) {
        this.center = center;
        this.fontSize = fontSize;
    }
    clone() { return this; }
    equals(o) { return o instanceof ChartPieLayoutLabel && this.center.equals(o.center) && o.fontSize === this.fontSize; }
}

export class ChartPieLayoutSector {
    constructor(center, label) {
        this.center = center;
        this.label = label ?? null;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartPieLayoutSector && this.center.equals(o.center)
            && (this.label === null ? o.label === null : o.label !== null && this.label.equals(o.label));
    }
}

export class ChartPieLayout {
    static Label = ChartPieLayoutLabel;
    static Sector = ChartPieLayoutSector;

    constructor(size) {
        this.center = new CGPoint(size.width / 2, size.height / 2);
        this.radius = Math.min(size.width, size.height) / 2;
        this.sliceRadius = this.radius - this.radius / 15;
    }

    clone() { return this; }
    equals(o) { return o instanceof ChartPieLayout && this.center.equals(o.center) && o.radius === this.radius && o.sliceRadius === this.sliceRadius; }

    sector(slice, sliceCount, pop) {
        const angle = (slice.startAngle + slice.endAngle) / 2, across = Math.cos(angle), down = Math.sin(angle);
        const shift = sliceCount > 1 ? pop * (this.radius - this.sliceRadius) : 0;
        const tip = new CGPoint(this.center.x + across * shift, this.center.y + down * shift);
        if (!(slice.fraction >= 0.015)) return new ChartPieLayoutSector(tip, null);
        const share = Math.min(1, slice.fraction * 8);
        const distance = this.sliceRadius * (1 - share / 2);
        return new ChartPieLayoutSector(tip, new ChartPieLayoutLabel(
            new CGPoint(tip.x + across * distance, tip.y + down * distance),
            Math.max(1, Math.ceil(4 + (this.radius / 7 - 4) * share))));
    }
}
