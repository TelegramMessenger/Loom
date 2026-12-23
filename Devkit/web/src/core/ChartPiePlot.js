import { CGPoint } from './geometry.js';
import { ChartMath } from './ChartMath.js';
import { ChartPieLayout } from './ChartPieLayout.js';

export class ChartPiePlotLabel {
    constructor(text, fontSize, center) {
        this.text = text;
        this.fontSize = fontSize;
        this.center = center;
    }
    clone() { return this; }
    equals(o) { return o instanceof ChartPiePlotLabel && o.text === this.text && o.fontSize === this.fontSize && this.center.equals(o.center); }

    origin(size) {
        return new CGPoint(this.center.x - size.width / 2, this.center.y - size.height / 2);
    }
}

export class ChartPiePlotPiece {
    constructor(seriesIndex, center, radius, startAngle, endAngle, label) {
        this.seriesIndex = seriesIndex;
        this.center = center;
        this.radius = radius;
        this.startAngle = startAngle;
        this.endAngle = endAngle;
        this.label = label ?? null;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof ChartPiePlotPiece && o.seriesIndex === this.seriesIndex && this.center.equals(o.center) && o.radius === this.radius
            && o.startAngle === this.startAngle && o.endAngle === this.endAngle
            && (this.label === null ? o.label === null : o.label !== null && this.label.equals(o.label));
    }
}

export class ChartPiePlot {
    static Label = ChartPiePlotLabel;
    static Piece = ChartPiePlotPiece;

    static slices(data, zoom, visible, weights, range) {
        return ChartMath.pieSlices(zoom?.data ?? data, visible, weights, range, zoom != null ? zoom.selectedIndex : null);
    }

    static pieces(slices, size, pops) {
        const layout = new ChartPieLayout(size);
        return slices.map((slice, index) => {
            const sector = layout.sector(slice, slices.length, index >= 0 && index < pops.length ? pops[index] : 0);
            const label = sector.label !== null ? new ChartPiePlotLabel(slice.percentText, sector.label.fontSize, sector.label.center) : null;
            return new ChartPiePlotPiece(slice.seriesIndex, sector.center, layout.sliceRadius, slice.startAngle, slice.endAngle, label);
        });
    }
}
