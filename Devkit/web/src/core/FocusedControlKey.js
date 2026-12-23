import { NodeKind } from './Document.js';

const Proto = {
    equals(o) { return o != null && o.$ === this.$ && o._0 === this._0; },
};

export const LoomFocusedControlKey = Object.freeze({
    activate: Object.freeze(Object.assign(Object.create(Proto), { $: 'activate' })),
    clear: Object.freeze(Object.assign(Object.create(Proto), { $: 'clear' })),
    adjust(delta) { return Object.freeze(Object.assign(Object.create(Proto), { $: 'adjust', _0: delta })); },

    action(name, element) {
        switch (name) {
            case 'space': case 'return': case 'enter': return LoomFocusedControlKey.activate;
            case 'escape': return LoomFocusedControlKey.clear;
            case 'left': case 'right': {
                if (!(element.kind === NodeKind.slider || element.kind === NodeKind.stepSlider)) return null;
                const increases = (name === 'right') !== element.style.flipsForRightToLeft;
                return LoomFocusedControlKey.adjust(increases ? 1 : -1);
            }
            case 'up': case 'down':
                if (!(element.kind === NodeKind.slider && element.style.vertical)) return null;
                return LoomFocusedControlKey.adjust(name === 'up' ? 1 : -1);
            default: return null;
        }
    },
});
