import { LoomMenuNavigation } from './MenuNavigation.js';
import { LoomModifierFlags } from './PointerEvents.js';

export class LoomMenuKeyPress {
    constructor(key, characters, command, isRepeat, returnKey, shortcut) {
        this.key = key;
        this.characters = characters;
        this.command = command;
        this.isRepeat = isRepeat;
        this.returnKey = returnKey;
        this.shortcut = shortcut;
    }

    static init$key$characters$command$isRepeat$returnKey$shortcut(key, characters, command, isRepeat, returnKey, shortcut) {
        return new LoomMenuKeyPress(key, characters, command, isRepeat, returnKey, shortcut);
    }

    static init$key$modifiers$isRepeat(key, modifiers = 0, isRepeat = false) {
        return new LoomMenuKeyPress(key, '', (modifiers & LoomModifierFlags.command) !== 0, isRepeat, LoomMenuNavigation.ReturnKey.init$_(modifiers), null);
    }

    static init$command(characters) {
        return new LoomMenuKeyPress(null, characters, true, false, null, LoomMenuNavigation.commandKey(characters, null));
    }
}

const Action = Object.freeze({
    pass: Object.freeze({ $: 'pass' }),
    consume: Object.freeze({ $: 'consume' }),
    close: Object.freeze({ $: 'close' }),
    back: to => ({ $: 'back', to }),
    activate: row => ({ $: 'activate', _0: row }),
    shortcut: s => ({ $: 'shortcut', _0: s }),
    search: row => ({ $: 'search', _0: row }),
    select: row => ({ $: 'select', _0: row }),
    equals: (a, b) => a.$ === b.$ && a._0 === b._0 && a.to === b.to,
});

export class LoomMenuKeyboard {
    static Action = Action;
    static searchReset = 0.3;

    constructor(submenus) {
        this.submenus = submenus;
        this.query = '';
        this.typedAt = -Infinity;
    }

    clone() { return Object.assign(Object.create(LoomMenuKeyboard.prototype), this); }

    endSearch() {
        this.query = '';
    }

    type(text, time, entries, selected) {
        if (time - this.typedAt >= LoomMenuKeyboard.searchReset) this.endSearch();
        const action = this.press(new LoomMenuKeyPress(text === ' ' ? 'space' : null, text, false, false, null, null), entries, selected);
        if (action.$ === 'search') this.typedAt = time;
        return action;
    }

    press(press, entries, selected, hovered = null, parentRow = null, rtl = false) {
        if (this.submenus) {
            if (press.key === 'escape' || press.key === (rtl ? 'right' : 'left')) {
                if (parentRow !== null) {
                    this.query = '';
                    return Action.back(parentRow);
                }
            } else if (press.key === 'left' || press.key === 'right') {
                const row = selected ?? hovered;
                if (!(row !== null && row >= 0 && row < entries.length && entries[row].hasSubmenu)) return Action.consume;
                this.query = '';
                return Action.activate(row);
            }
        }
        if (press.key === 'escape') return Action.close;
        if (press.key === 'return') {
            const row = press.returnKey === null ? null : press.returnKey.selection(entries, selected, press.isRepeat);
            return row === null ? Action.consume : Action.activate(row);
        }
        if (press.shortcut !== null) return Action.shortcut(press.shortcut);
        const typed = press.key === 'space' && this.query.length > 0 ? ' ' : LoomMenuNavigation.typed(press.characters);
        if (typed.length > 0 && !press.command) {
            this.query += typed;
            return Action.search(LoomMenuNavigation.search(entries, this.query, this.submenus));
        }
        switch (press.key) {
            case 'space':
                return press.command ? Action.pass : Action.consume;
            case 'up': case 'down': {
                const current = selected ?? (this.submenus ? hovered : null);
                return Action.select(LoomMenuNavigation.step(entries, current, press.key === 'down', this.submenus));
            }
            default:
                return Action.pass;
        }
    }
}
