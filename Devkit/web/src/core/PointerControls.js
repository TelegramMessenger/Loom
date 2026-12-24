import { Element } from './Runtime.js';
import { NodeKind } from './Document.js';

export function install() {
    Object.assign(Element.prototype, {
        isDescendant(ancestor) {
            let p = this.parent;
            while (p != null) {
                if (p === ancestor) return true;
                p = p.parent;
            }
            return false;
        },

        isPointerControl(scrollOnly = false, isInteractive) {
            if (this.kind.isScroll || this.kind === NodeKind.list || this.kind === NodeKind.hlist) return true;
            if (scrollOnly) return false;
            return isInteractive(this) || this.style.onPress != null || this.kind === NodeKind.textField || this.kind.isFieldInput;
        },

        isBelowControl(scrollOnly = false, isInteractive, hit) {
            const top = hit(x => x === this || x.isDescendant(this) || x.isPointerControl(scrollOnly, isInteractive));
            if (top == null) return false;
            return top !== this && !top.isDescendant(this);
        },
    });
}
