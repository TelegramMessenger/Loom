import { CGSize } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { LoomLazyAnchor } from '../core/LazyAnchor.js';
import { LoomToggleChoice } from '../core/ToggleChoice.js';
import { LoomToggleDrag } from '../core/ToggleDrag.js';
import { H } from './host.js';
import { Screen } from './Screen.js';

export class ToggleDrag {
    constructor(element, motion) {
        this.element = element;
        this.motion = motion;
    }

    clone() { return new ToggleDrag(this.element, this.motion.clone()); }
}

function unit(e) { return Math.max(0, Math.min(e.frame.width / 44, e.frame.height / 24)); }

function lift(lens, lifted, k) {
    lens.lift(lifted, new CGSize(26 * k, 16 * k), new CGSize(40 * k, 24 * k));
}

export function install() {
    Object.assign(Screen.prototype, {
        liftToggle(e, p) {
            const found = e.kind === NodeKind.toggle ? e : this.hit$_$_(p, x => x.kind === NodeKind.toggle && !x.style.disabled)?.element ?? null;
            const painter = this.painter;
            if (found === null || found.style.disabled || !painter.below(e, found)) return false;
            const local = this.window(found).inverse?.apply$_(p) ?? null;
            if (local === null) return false;
            painter.toggleDrag = new ToggleDrag(found, new LoomToggleDrag(local, this.isOn(found), this.currentValue(found.style) !== 0));
            if (painter.glass.enabled && !this.reducesMotion) lift(this.lens(found), true, unit(found));
            return true;
        },

        dragToggle(p) {
            const painter = this.painter;
            const e = painter.toggleDrag?.element ?? null;
            if (e === null) return;
            const local = this.window(e).inverse?.apply$_(p) ?? null;
            if (local === null) return;
            if (painter.toggleDrag?.motion.move(local, unit(e)) === true) H.loom_host_redraw();
        },

        dropToggle() {
            const painter = this.painter;
            const e = painter.toggleDrag?.element ?? null;
            if (e === null) return false;
            painter.toggleDrag = null;
            const lens = painter.lenses.get(e);
            if (lens !== undefined) lift(lens, false, unit(e));
            return true;
        },

        cancelToggle() {
            let cancelled = false;
            for (const child of this.nested.values()) if (child.cancelToggle()) cancelled = true;
            const held = this.painter.toggleDrag?.element ?? null;
            if (held === null) return cancelled;
            this.painter.toggleDrag = null;
            this.painter.lenses.delete(held);
            this.painter.look(held).slide = null;
            this.painter.pressed = null;
            this.endPress();
            H.loom_host_redraw();
            return true;
        },

        releaseToggle(p, modifiers) {
            const painter = this.painter;
            const drag = painter.toggleDrag;
            this.dropToggle();
            if (drag == null || !drag.motion.isDragged) return false;
            const e = painter.pressed;
            painter.pressed = null;
            if (e == null || e.style.tapOnPress || this.isBusy(e) || drag.element.style.disabled || !LoomLazyAnchor.isAttached(e, this.runtime) || !painter.below(e, drag.element)
                || !drag.motion.turns(drag.motion.side, this.currentValue(drag.element.style) !== 0)) return true;
            const local = this.window(e).inverse?.apply$_(p) ?? null;
            if (local === null) return true;
            this.activate$_$_$_$_$flipping$to(e, local, p, modifiers, drag.element, drag.motion.side);
            return true;
        },

        isOn(toggle) { return this.painter.toggleChoice(toggle) ?? (this.currentValue(toggle.style) !== 0); },

        activate$_$_$_$_$flipping$to(e, local, p, modifiers, toggle, side = null) {
            if (toggle == null) return this.activate$_$_$_$_$turning(e, local, p, modifiers);
            side = side ?? !this.isOn(toggle);
            const isKept = toggle.style.binding == null && LoomToggleChoice.isKept(toggle, e);
            this.activate$_$_$_$_$turning(e, local, p, modifiers, side);
            if (isKept) this.painter.toggleChoices.set(toggle, new LoomToggleChoice(toggle, side));
        },
    });
}
