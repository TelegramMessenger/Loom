export class LoomGlassPressAnswer {
    static glass(e) { return { $: 'glass', _0: e }; }
    static outside = Object.freeze({ $: 'outside' });
    static nobody = Object.freeze({ $: 'nobody' });
}

function backdropRecord(e) { return e.style.backdrop.asRecord; }

export class LoomGlassTouchPlan {
    static isInteractive(e) {
        const backdrop = backdropRecord(e);
        if (backdrop === null) return false;
        const material = backdrop.get('material');
        if (material === null || material.text !== 'glass') return false;
        const interactive = backdrop.get('interactive');
        return interactive !== null && interactive.isTruthy;
    }

    static target(e) {
        let next = e;
        while (next !== null && next !== undefined) {
            if (LoomGlassTouchPlan.isInteractive(next)) return next;
            next = next.parent;
        }
        return LoomGlassTouchPlan.ancestorPressed(e);
    }

    static answer(e) {
        if (e.style.disabled) return LoomGlassPressAnswer.nobody;
        const glass = LoomGlassTouchPlan.target(e);
        if (glass === null) return LoomGlassPressAnswer.outside;
        return glass.style.disabled ? LoomGlassPressAnswer.nobody : LoomGlassPressAnswer.glass(glass);
    }

    static ancestorPressed(e) {
        for (const child of e.children) {
            if (LoomGlassTouchPlan.isInteractive(child)) {
                const backdrop = backdropRecord(child);
                const press = backdrop === null ? null : backdrop.get('ancestorPress');
                if (press !== null && press.isTruthy) return child;
            }
            if (child.kind.isTransparent) {
                const found = LoomGlassTouchPlan.ancestorPressed(child);
                if (found !== null) return found;
            }
        }
        return null;
    }
}

export class LoomGlassStretch {
    constructor(scaleX, scaleY, tx, ty) {
        this.scaleX = scaleX;
        this.scaleY = scaleY;
        this.tx = tx;
        this.ty = ty;
    }

    static get identity() { return new LoomGlassStretch(1, 1, 0, 0); }

    clone() { return new LoomGlassStretch(this.scaleX, this.scaleY, this.tx, this.ty); }
    equals(o) { return o instanceof LoomGlassStretch && this.scaleX === o.scaleX && this.scaleY === o.scaleY && this.tx === o.tx && this.ty === o.ty; }
}
