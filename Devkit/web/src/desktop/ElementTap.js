import { CGPoint, CGRect } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { LoomElementReach } from '../core/ElementReach.js';
import { LoomRasterPlan } from '../core/RasterPlan.js';
import { Value } from '../core/Value.js';
import { Field } from './Field.js';
import { Failure } from './Options.js';
import { Screen } from './Screen.js';

let advice = null;
function tapAdvice() {
    advice ??= new LoomElementReach.Advice('scroll to it with --scroll or choose a larger --size', 'scroll to it with --scroll');
    return advice;
}

export function install() {
    Object.assign(Screen.prototype, {
        find(id) {
            const root = this.runtime.root;
            let found = root.style.id === id ? root : null;
            root.forEachDescendant(e => { if (found === null && e.style.id === id) found = e; });
            return found;
        },

        hasElement(id) { return this.find(id) !== null; },

        reach$_(element) {
            return new LoomElementReach(element, new CGRect(0, 0, this.size.width, this.size.height),
                e => this.window(e).bounds(new CGRect(0, 0, e.frame.size.width, e.frame.size.height)));
        },

        reach$_$to(id, act) {
            const found = this.find(id);
            if (found === null) throw new Failure(`cannot ${act} #${id}: no element has this id`);
            return this.reach$_(found);
        },

        elementCut(id, scale) {
            const reach = this.reach$_$to(id, 'save a picture of');
            const cut = LoomRasterPlan.cut(this.placement.bounds(reach.visibleFrame), this.top.viewport, scale);
            if (cut == null) throw new Failure(`cannot save a picture of #${id}: ${reach.hiddenReason(tapAdvice()) ?? 'it has no visible pixels'}`);
            return cut;
        },

        tapPoint(id) {
            const reach = this.reach$_$to(id, 'tap');
            const problem = reach.tapProblem(tapAdvice(), e => Screen.interactive(e));
            if (problem != null) throw new Failure(`cannot tap #${id}: ${problem}`);
            const shown = reach.visibleFrame;
            return this.placement.apply$_(new CGPoint(shown.midX, shown.midY));
        },

        fill(id, text) {
            let found = null;
            this.runtime.root.forEachDescendant(e => { if (found === null && e.style.id === id) found = e; });
            if (found === null || !Field.takes(found) || found.style.disabled) return false;
            const value = Value.string(found.style.text + text);
            if (found.style.binding != null) {
                this.runtime.writeBinding(found, value);
            } else if (found.style.onChange != null) {
                this.runtime.perform(found.style.onChange, found, [value]);
            } else {
                return false;
            }
            return true;
        },

        scrollFirst(distance) {
            let found = null;
            this.runtime.root.forEachDescendant(e => { if (found === null && e.kind.isScroll) found = e; });
            if (found === null || found.kind !== NodeKind.scroll) return;
            const offset = found.scrollOffset.clone();
            offset.y = Math.min(found.maxScrollOffset, Math.max(0, offset.y + distance));
            found.scrollOffset = offset;
            found.invalidateLayout();
        },
    });
}
