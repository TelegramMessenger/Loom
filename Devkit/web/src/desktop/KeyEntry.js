import { NodeKind } from '../core/Document.js';
import { LoomKeyEntry } from '../core/KeyEntryModel.js';

export { LoomKeyEntry as KeyEntry };

export function install() {
    Object.assign(LoomKeyEntry, {
        init$_(e) { return LoomKeyEntry.init$text$markers(e.style.text, e.style.markers); },

        holds(e) { return e.kind === NodeKind.keyEntry; },

        command$_$modifiers(key, modifiers) {
            const far = (modifiers & (4 | 16)) !== 0, extends_ = (modifiers & 1) !== 0;
            switch (key) {
                case 'backspace': return LoomKeyEntry.command(far ? 'deleteToStart' : 'deleteBackward');
                case 'delete': return LoomKeyEntry.command(far ? 'deleteToEnd' : 'deleteForward');
                case 'left': return LoomKeyEntry.command(far ? 'home' : 'left', extends_);
                case 'right': return LoomKeyEntry.command(far ? 'end' : 'right', extends_);
                case 'home': case 'up': return LoomKeyEntry.command('home', extends_);
                case 'end': case 'down': return LoomKeyEntry.command('end', extends_);
                case 'a': return LoomKeyEntry.command('selectAll');
                default: return null;
            }
        },

        pointer$_$at$clicks$modifiers$wasFocused(kind, p, clicks, modifiers, wasFocused) {
            return LoomKeyEntry.pointer(kind, p, clicks, (modifiers & 1) !== 0, wasFocused);
        },
    });
}
