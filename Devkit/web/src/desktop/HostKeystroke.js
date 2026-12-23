import { LoomKeyChord } from '../core/KeyChord.js';
import { LoomModifierFlags } from '../core/PointerEvents.js';

export class HostKeystroke {
    static name(text) {
        const chord = LoomKeyChord.init$_(text);
        if (chord == null) return text;
        const held = [[LoomModifierFlags.control, 'ctrl'], [LoomModifierFlags.option, 'alt'], [LoomModifierFlags.shift, 'shift'], [LoomModifierFlags.command, 'cmd']];
        return [...held.filter(([flag]) => (chord.modifiers & flag) !== 0).map(([, name]) => name), HostKeystroke.key(chord.key)].join('-');
    }

    static key(name) {
        switch (name) {
            case 'return': return 'enter';
            case 'delete': return 'backspace';
            case 'forwarddelete': return 'delete';
            default: return name;
        }
    }
}
