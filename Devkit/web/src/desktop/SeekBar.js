import { NodeKind } from '../core/Document.js';
import { Value } from '../core/Value.js';
import { LoomLinearOptions, LoomLinearGeometry } from '../core/LinearProgress.js';

export class SeekBar {
    static takes(e) { return e.kind === NodeKind.slider && !e.style.vertical && e.style.lineWidth != null; }

    static isLinear(e) { return SeekBar.takes(e) && !e.style.linear.equals(Value.null); }

    static hasKnob(e) { return e.kind === NodeKind.slider && !e.style.vertical && e.style.lineWidth == null && e.style.knob != null; }

    static usesControlWidth(e) { return SeekBar.isLinear(e) && new LoomLinearOptions(e.style.linear).scrubUsesControlWidth; }

    static isLive(e) { return new LoomLinearOptions(e.style.linear).live; }

    static geometry(e) {
        const geometry = new LoomLinearGeometry();
        geometry.options = new LoomLinearOptions(e.style.linear);
        geometry.height = Math.max(0, e.style.lineWidth ?? 0);
        geometry.insets = e.style.padding;
        return geometry;
    }
}
