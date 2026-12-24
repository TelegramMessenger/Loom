import { LoomModifierFlags } from './PointerEvents.js';
import { characters as swiftCharacters, characterCount } from './swift.js';

let flags = null;
const letters = 'asdfhgzxcv_bqweryt123465_97_80_ou_ip_lj_k____nm';

export class LoomKeyChord {
    constructor(key, keyCode, characters, modifiers) {
        this.key = key;
        this.keyCode = keyCode;
        this.characters = characters;
        this.modifiers = modifiers;
    }

    equals(o) {
        return o instanceof LoomKeyChord && this.key === o.key && this.keyCode === o.keyCode && this.characters === o.characters && this.modifiers === o.modifiers;
    }

    static init$_(text) {
        const parts = text.toLowerCase().split('+').filter(p => p.length > 0);
        if (parts.length === 0) return null;
        const key = parts[parts.length - 1];
        const found = LoomKeyChord.named(key) ?? LoomKeyChord.typed(key);
        if (found === null) return null;
        flags ??= new Map([['shift', LoomModifierFlags.shift], ['cmd', LoomModifierFlags.command], ['ctrl', LoomModifierFlags.control], ['option', LoomModifierFlags.option]]);
        let modifiers = 0;
        for (const part of parts.slice(0, -1)) {
            const flag = flags.get(part);
            if (flag === undefined) return null;
            modifiers |= flag;
        }
        return new LoomKeyChord(key, found[0], found[1], modifiers);
    }

    static typed(key) {
        if (characterCount(key) !== 1 || key === '_') return null;
        const index = swiftCharacters(letters).indexOf(key);
        if (index < 0) return null;
        return [index, key];
    }

    static named(key) {
        switch (key) {
            case 'tab': return [48, '\t'];
            case 'space': return [49, ' '];
            case 'return': return [36, '\r'];
            case 'enter': return [76, '\r'];
            case 'escape': return [53, '\u{1b}'];
            case 'left': return [123, '\u{f702}'];
            case 'right': return [124, '\u{f703}'];
            case 'down': return [125, '\u{f701}'];
            case 'up': return [126, '\u{f700}'];
            case 'delete': return [51, '\u{7f}'];
            case 'pageup': return [116, '\u{f72c}'];
            case 'pagedown': return [121, '\u{f72d}'];
            case 'home': return [115, '\u{f729}'];
            case 'end': return [119, '\u{f72b}'];
            case 'forwarddelete': return [117, '\u{f728}'];
            default: return null;
        }
    }
}
