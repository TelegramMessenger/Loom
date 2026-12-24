import { CGPoint, CGSize } from './geometry.js';
import { ChartType } from './ChartTypes.js';
import { ChartAxisLayout } from './ChartAxisLayout.js';
import { ChartColors } from './ChartColors.js';

export class ChartSeriesPaint {
    static get lineWidth() { return 2; }
    static get fillAlpha() { return 0.28; }

    constructor(type, weight, highlighting) {
        this.isMitered = type === ChartType.step;
        this.opacity = highlighting ? 0.5 : (type.startsAtZero ? 1 : weight);
        this.fillOpacity = type === ChartType.area ? weight : null;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartSeriesPaint && this.isMitered === o.isMitered && this.opacity === o.opacity &&
            this.fillOpacity === o.fillOpacity;
    }

    static previewLineWidth(type) { return type === ChartType.step ? 2 : 1; }
}

export class ChartAxisLine {
    constructor(name) { this.name = name; Object.freeze(this); }
    static grid = new ChartAxisLine('grid');
    static barGrid = new ChartAxisLine('barGrid');
    static baseline = new ChartAxisLine('baseline');
    static allCases = Object.freeze([ChartAxisLine.grid, ChartAxisLine.barGrid, ChartAxisLine.baseline]);
    toString() { return this.name; }
}

export class ChartAxisPaint {
    constructor(type, dualAxis, seriesCount) {
        const usesBarGrid = ChartAxisLayout.usesBarGrid(type, dualAxis);
        this.grid = usesBarGrid ? ChartAxisLine.barGrid : ChartAxisLine.grid;
        this.baseline = usesBarGrid ? ChartAxisLine.barGrid : ChartAxisLine.baseline;
        this.leftSeries = dualAxis && seriesCount > 0 ? 0 : null;
        this.rightSeries = dualAxis && seriesCount > 1 ? 1 : null;
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartAxisPaint && this.grid === o.grid && this.baseline === o.baseline && this.leftSeries === o.leftSeries &&
            this.rightSeries === o.rightSeries;
    }
}

export class ChartAxisLabelLayout {
    constructor(textSize, hasIcon) {
        const lead = hasIcon ? 11 : 0;
        this.size = new CGSize(Math.ceil(textSize.width + lead + 2), Math.ceil(textSize.height + 2));
        this.textX = lead + 0.5;
        this.iconOrigin = new CGPoint(0.5, (this.size.height - 8) * 0.5);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof ChartAxisLabelLayout && this.size.equals(o.size) && this.textX === o.textX && this.iconOrigin.equals(o.iconOrigin);
    }
}

export function install() {
    Object.assign(ChartColors.prototype, {
        subscript$line(line) {
            switch (line) {
                case ChartAxisLine.grid: return this.gridLine;
                case ChartAxisLine.barGrid: return this.barGridLine;
                case ChartAxisLine.baseline: return this.baseLine;
            }
            return null;
        },
    });
}
