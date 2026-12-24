import { Value, K } from './Value.js';
import { ColorRef } from './Style.js';

export class LoomThemeListeners {
    constructor() {
        this.listeners = new Map();
        this.next = 0;
    }

    get isEmpty() { return this.listeners.size === 0; }
    get count() { return this.listeners.size; }

    add(changed) {
        const id = this.next;
        this.next += 1;
        this.listeners.set(id, changed);
        return () => { this.listeners.delete(id); };
    }

    notify() {
        const ids = [...this.listeners.keys()].sort((a, b) => a - b);
        for (const id of ids) this.listeners.get(id)?.();
    }
}

export class LoomThemeComponents {
    static mostColorsAtOnce = 64;

    static value(color, resolve) {
        if (color.k !== K.list) return LoomThemeComponents.components(color, resolve);
        const colors = color.v;
        if (!(colors.length <= LoomThemeComponents.mostColorsAtOnce)) return Value.null;
        return Value.list(colors.map(c => LoomThemeComponents.components(c, resolve)));
    }

    static components(color, resolve) {
        const ref = color.equals(Value.string('clear')) ? ColorRef.rgba(0) : ColorRef.init$_(color);
        if (ref == null) return Value.null;
        const components = resolve(ref);
        if (components == null) return Value.null;
        return Value.list(components.map(Value.double));
    }
}
