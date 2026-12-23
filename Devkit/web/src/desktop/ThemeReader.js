import { Value } from '../core/Value.js';
import { LoomThemeComponents } from '../core/ThemeListeners.js';
import { Screen } from './Screen.js';

export function install() {
    Object.defineProperties(Screen.prototype, {
        loomThemeKey: { configurable: true, get() { return Value.int(this._type.palette.identity); } },
        loomBackingScale: { configurable: true, get() { return Value.double(this.scale); } },
    });
    Object.assign(Screen.prototype, {
        loomColorComponents(color) {
            return LoomThemeComponents.value(color, ref => {
                const ink = this._type.palette.ink$_(ref);
                return ink == null ? null : [ink.r, ink.g, ink.b, ink.a];
            });
        },

        loomObserveTheme(changed) { return this.themeListeners.add(changed); },
    });
}
