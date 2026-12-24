import { NodeKind } from './Document.js';
import { Element } from './Runtime.js';

export function install() {
    Object.defineProperty(Element.prototype, 'isInteractive', {
        configurable: true,
        get() {
            const style = this.style;
            if (style.disabled && style.onTap == null) return false;
            switch (this.kind) {
                case NodeKind.toggle: return style.binding != null || style.onTap != null || style.onChange != null;
                case NodeKind.slider: return style.binding != null || style.onChange != null;
                case NodeKind.stepSlider: return !style.disabled && (style.binding != null || style.onChange != null);
                case NodeKind.pieChart: return true;
                case NodeKind.segments: case NodeKind.chart: case NodeKind.chartPreview: case NodeKind.chartLegend: case NodeKind.button:
                    return !style.disabled;
                default: return style.onTap != null || style.onLongPress != null;
            }
        },
    });
}
