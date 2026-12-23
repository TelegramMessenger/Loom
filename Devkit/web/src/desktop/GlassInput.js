import { Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { LoomGlassTouchPlan } from '../core/GlassTouchPlan.js';
import { LoomStepSliderGeometry } from '../core/StepSliderGeometry.js';
import { Screen } from './Screen.js';
import { GlassClock, PressGlass, LensGlass } from './GlassControls.js';
import { H } from './host.js';

export function install() {
    Object.assign(Screen.prototype, {
        segmentFrames(e) { return this.painter.segmentFrames(e); },

        pressGlass(e, p) {
            if (!this.painter.glass.enabled || e.kind === NodeKind.segments || e.kind === NodeKind.chart || e.kind === NodeKind.chartLegend) return;
            const answer = LoomGlassTouchPlan.answer(e);
            if (answer.$ !== 'glass') return;
            const target = answer._0;
            const local = this.window(target).inverse?.apply$_(p) ?? null;
            if (local === null) return;
            const held = this.painter.swells.get(target);
            if (held !== undefined && held.element === target) {
                held.press.press(local, GlassClock.now());
            } else {
                this.painter.swells.set(target, new PressGlass(target, local));
            }
            this.pressingGlass = target;
            H.loom_host_redraw();
        },

        liftStep(e) {
            if (!this.painter.glass.enabled || e.kind !== NodeKind.stepSlider || e.style.disabled || e.style.vertical) return;
            this.lens(e).lift(true, LoomStepSliderGeometry.thumbSize, LoomStepSliderGeometry.liftedThumbSize);
            this.stepping = e;
        },

        lens(e) {
            const held = this.painter.lenses.get(e);
            if (held !== undefined && held.element === e) return held;
            const made = new LensGlass(e);
            this.painter.lenses.set(e, made);
            return made;
        },

        dragGlass(p) {
            const segmenting = this.segmenting;
            if (segmenting != null) {
                const control = this.painter.glassControl(segmenting);
                const at = control === null ? null : this.window(segmenting).inverse?.apply$_(p) ?? null;
                if (at !== null) {
                    control.drag(at);
                    return true;
                }
            }
            const pressing = this.pressingGlass;
            if (pressing != null) {
                const held = this.painter.swells.get(pressing);
                const at = held === undefined ? null : this.window(pressing).inverse?.apply$_(p) ?? null;
                if (at !== null) {
                    held.press.drag(at, GlassClock.now());
                    H.loom_host_redraw();
                }
            }
            this.dragToggle(p);
            return false;
        },

        releaseGlass(p, modifiers) {
            const pressing = this.pressingGlass;
            if (pressing != null) {
                const held = this.painter.swells.get(pressing);
                if (held !== undefined) held.press.endPress(this.window(pressing).inverse?.apply$_(p) ?? held.press.pointer, GlassClock.now());
            }
            this.pressingGlass = null;
            const e = this.segmenting;
            if (e != null) {
                this.segmenting = null;
                const control = this.painter.glassControl(e);
                const at = control === null ? null : this.window(e).inverse?.apply$_(p) ?? null;
                const index = at === null ? null : control.release(at);
                if (index != null) {
                    if (index !== Math.trunc(this.currentValue(e.style))) this.change$_$_$Element(e, Value.int(index));
                    const action = e.style.onTap;
                    if (action != null) this.runtime.perform(action, e, [Value.int(index)], true);
                }
                return true;
            }
            const stepping = this.stepping;
            if (stepping != null) {
                this.stepping = null;
                this.painter.lenses.get(stepping)?.lift(false, LoomStepSliderGeometry.thumbSize, LoomStepSliderGeometry.liftedThumbSize);
            }
            return this.releaseToggle(p, modifiers);
        },

        cancelGlass() {
            for (const child of this.nested.values()) child.cancelGlass();
            const pressing = this.pressingGlass;
            if (pressing != null) {
                const held = this.painter.swells.get(pressing);
                if (held !== undefined) held.press.endPress(held.press.pointer, GlassClock.now());
            }
            if (this.segmenting != null) this.painter.glassControl(this.segmenting)?.cancel();
            if (this.stepping != null) {
                this.painter.lenses.get(this.stepping)?.lift(false, LoomStepSliderGeometry.thumbSize, LoomStepSliderGeometry.liftedThumbSize);
            }
            if (this.painter.toggleDrag?.motion.isDragged === true) this.painter.pressed = null;
            const dropped = this.dropToggle();
            if (this.pressingGlass != null || this.segmenting != null || this.stepping != null || dropped) H.loom_host_redraw();
            this.pressingGlass = null;
            this.segmenting = null;
            this.stepping = null;
        },

        hoverSegments(p, top) {
            if (!this.painter.glass.enabled) return;
            const next = top != null && this.painter.glassControl(top) !== null ? top : null;
            const old = this.hoveredSegments;
            if (old != null && old !== next) this.painter.glassControl(old)?.hover(null);
            this.hoveredSegments = next;
            if (next !== null && p != null) {
                const at = this.window(next).inverse?.apply$_(p) ?? null;
                if (at !== null) this.painter.glassControl(next)?.hover(at);
            }
        },
    });
}
