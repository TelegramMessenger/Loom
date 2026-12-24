import { CGPoint, CGRect } from '../core/geometry.js';
import { DocumentWindowInput } from '../core/DocumentEvents.js';
import { Screen } from './Screen.js';
import { H } from './host.js';

const Phase = DocumentWindowInput.Phase;

export function windowInputButton(button, modifiers) {
    const control = false;
    switch (button) {
        case 0: return DocumentWindowInput.primary(control);
        case 1: return DocumentWindowInput.context;
        default: return null;
    }
}

export function windowInputWheel(dx, dy, precise, momentum) {
    const unit = precise ? 1 : Screen.wheelLineHeight;
    return DocumentWindowInput.scroll(dx / unit, dy / unit, precise && !momentum ? DocumentWindowInput.Phase.changed : DocumentWindowInput.Phase.none, precise, momentum);
}

export function install() {
    if (Object.isExtensible(DocumentWindowInput)) Object.assign(DocumentWindowInput, { init$button$modifiers: windowInputButton, wheel: windowInputWheel });
    Object.assign(Screen.prototype, {
        hearsWindowInput() {
            if (this.runtime.hasHandler(Screen.windowInputHandler)) return true;
            for (const child of this.nested.values()) if (child.hearsWindowInput()) return true;
            return false;
        },

        menuTakes(p) {
            if (this.painter.menu != null) return true;
            const child = this.child(p);
            return child == null ? false : child.menuTakes(child.local$_(p));
        },

        announce(input, p) {
            if (!(this.parent === null && this.painter.hostMenu == null && this.hearsWindowInput() && !this.menuTakes(p))) return;
            switch (input.$) {
                case 'scroll':
                    if (input.phase === Phase.changed) {
                        const phase = this.windowScroll == null ? Phase.began : Phase.changed;
                        this.holdWindowScroll(p);
                        this.report$_$at(DocumentWindowInput.scroll(input.dx, input.dy, phase, input.precise, input.momentum), p);
                    } else {
                        this.report$_$at(input, p);
                    }
                    break;
                default:
                    this.endWindowScroll(Phase.ended);
                    this.report$_$at(input, p);
            }
        },

        holdWindowScroll(p) {
            if (this.windowScroll != null) this.windowScroll();
            else H.loom_host_redraw();
            this.scrollPoint = p;
            this.windowScroll = Screen.endsScrollAtRest ? this.clock.schedule(this.scrollRouter.gestureTimeout, () => this.endWindowScroll(Phase.ended)) : () => {};
        },

        endWindowScroll(phase) {
            const cancel = this.windowScroll;
            if (cancel == null) return;
            this.windowScroll = null;
            cancel();
            this.report$_$at(DocumentWindowInput.scroll(0, 0, phase, true, false), this.scrollPoint);
        },

        report$_$at(input, p) {
            this.report$_$at$over(input, p, new CGRect(CGPoint.zero, this.size).contains(p));
        },

        report$_$at$over(input, p, over) {
            if (this.runtime.hasHandler(Screen.windowInputHandler)) this.reportWindowInput(input, over);
            const under = over ? this.child(p) : null;
            for (const child of this.nested.values()) {
                if (!this.fieldIsVisible(child.hostElement)) continue;
                child.report$_$at$over(input, child.local$_(p), child === under);
            }
        },
    });
}
