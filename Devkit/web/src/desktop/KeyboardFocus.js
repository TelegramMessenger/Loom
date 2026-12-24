import { CGPoint, CGRect } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { LoomFocusTraversal } from '../core/FocusTraversal.js';
import { LoomFocusedControlKey } from '../core/FocusedControlKey.js';
import { Field } from './Field.js';
import { H } from './host.js';
import { Screen } from './Screen.js';

class Ring {
    constructor(frame, radius) {
        this.frame = frame;
        this.radius = radius;
    }
    clone() { return new Ring(this.frame.clone(), this.radius); }
    equals(o) { return o != null && this.frame.equals(o.frame) && this.radius === o.radius; }
}

export class KeyboardFocus {
    static Ring = Ring;

    static stops(e) {
        const s = e.style;
        if (s.disabled) return false;
        if (Field.takes(e) || e.kind === NodeKind.timePicker) return true;
        switch (e.kind) {
            case NodeKind.colorPicker: return false;
            case NodeKind.button: case NodeKind.toggle: case NodeKind.slider: case NodeKind.stepSlider: case NodeKind.segments:
            case NodeKind.chart: case NodeKind.chartPreview: case NodeKind.chartLegend: case NodeKind.pieChart:
                return Screen.interactive(e);
            default: return s.onTap != null || s.onLongPress != null;
        }
    }

    static presses(e) {
        const kinds = [NodeKind.slider, NodeKind.stepSlider, NodeKind.segments, NodeKind.chart, NodeKind.chartPreview, NodeKind.chartLegend, NodeKind.pieChart];
        return !kinds.includes(e.kind) && !(e.kind === NodeKind.button && e.style.disabled);
    }
}

export function install() {
    Object.defineProperty(Screen.prototype, 'focusRing', {
        configurable: true,
        get() {
            const e = this.focused;
            if (e == null) return null;
            const frame = this.window(e).bounds(new CGRect(0, 0, e.frame.size.width, e.frame.size.height));
            let ring = frame.insetBy(-3, -3), parent = e.parent;
            const radius = Math.max(4, Math.min(e.style.cornerRadius + 3, ring.height / 2));
            while (parent != null) {
                const x = parent;
                if (x.kind.isScroll) {
                    const port = this.window(x).bounds(new CGRect(0, 0, x.frame.size.width, x.frame.size.height));
                    if (!port.intersects(frame)) return null;
                    ring = ring.intersection(port.insetBy(-3, -3));
                }
                parent = x.parent;
            }
            return new Ring(ring, radius);
        },
    });
    Object.assign(Screen.prototype, {
        tabStops(current) {
            return LoomFocusTraversal.order(this.runtime, current, e => KeyboardFocus.stops(e)).filter(e => e === current || KeyboardFocus.stops(e));
        },

        operate(name) {
            const e = this.focused;
            if (e == null) return this.nestedScreens.some(screen => screen.operate(name));
            const action = LoomFocusedControlKey.action(name, e);
            if (action == null) return false;
            this.hideTooltips();
            H.loom_host_redraw();
            if (action === LoomFocusedControlKey.clear) {
                this.unfocus();
            } else if (this.isBusy(e)) {
                return true;
            } else if (action === LoomFocusedControlKey.activate) {
                if (!KeyboardFocus.presses(e)) return true;
                const center = new CGPoint(e.frame.width / 2, e.frame.height / 2);
                this.activate$_$_$_$_$flipping$to(e, center, this.window(e).apply$_(center), 0, e.kind === NodeKind.toggle ? e : null);
            } else if (action.$ === 'adjust') {
                if (e.style.disabled) return true;
                const style = e.style, isStepSlider = e.kind === NodeKind.stepSlider;
                const current = isStepSlider ? this.shownStep(e) : this.currentValue(style);
                const increment = isStepSlider ? 1 : (style.step != null && style.step > 0 ? style.step : null) ?? (style.maxValue - style.minValue) / 20;
                this.step(e, current + action._0 * increment);
            }
            return true;
        },
    });
}
