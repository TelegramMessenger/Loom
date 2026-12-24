export class LoomToggleChoice {
    constructor(toggle, side) {
        this.toggle = toggle;
        this.side = side;
        this.stamp = null;
    }

    clone() {
        const c = new LoomToggleChoice(this.toggle, this.side);
        c.stamp = this.stamp;
        return c;
    }

    static isKept(toggle, pressed) {
        return !toggle.style.controlled && !toggle.style.disabled && !pressed.style.disabled;
    }

    outlivesRender() {
        const toggle = this.toggle;
        if (toggle == null) return false;
        if (this.stamp !== null) return this.stamp === toggle.styleStamp;
        this.stamp = toggle.styleStamp;
        return this.side !== (toggle.style.value !== 0);
    }
}
