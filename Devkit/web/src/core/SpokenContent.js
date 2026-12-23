import { Value } from './Value.js';
import { NodeKind } from './Document.js';
import { Foundation } from './StandardLibrary.js';
import { characters } from './swift.js';

class State {
    constructor(name) { this.name = name; Object.freeze(this); }
    static checkBox = new State('checkBox');
    static radioButton = new State('radioButton');
    static toggle = new State('toggle');

    static init$role(name) {
        if (name.length === 0) return null;
        switch (name) {
            case 'checkBox': case 'checkbox': return State.checkBox;
            case 'radioButton': case 'radio': return State.radioButton;
            case 'switch': return State.toggle;
            default: return null;
        }
    }
}

export class LoomSpokenContent {
    static State = State;

    constructor() {
        this.parts = [];
        this.help = '';
        this.state = null;
    }

    static init$of$readsSensitive$text(e, readsSensitive, text) {
        const c = new LoomSpokenContent();
        c.gather(e, readsSensitive, text);
        return c;
    }

    gather(e, readsSensitive, text) {
        for (const child of e.children) {
            if (child.style.hidden || !e.hostsChosenAlternative(child)) continue;
            const s = child.style;
            if (s.accessibilityRole === 'none' || (s.accessibilityRole === 'sensitive' && !readsSensitive())) continue;
            if (this.state === null) {
                const kind = State.init$role(s.accessibilityRole);
                if (kind !== null) {
                    this.state = { kind, on: s.accessibilityValue.isNull && s.checkmark.length !== 0 ? s.value !== 0 : s.accessibilityValue.isTruthy };
                } else if (child.kind === NodeKind.toggle || (child.kind === NodeKind.image && s.checkmark.length !== 0)) {
                    this.state = { kind: child.kind === NodeKind.toggle ? State.toggle : State.checkBox, on: s.value !== 0 };
                }
            }
            if (this.help.length === 0) this.help = s.accessibilityHelp;
            if (s.accessibilityLabel.length !== 0) {
                this.parts.push(s.accessibilityLabel);
            } else if (child.kind === NodeKind.text) {
                const words = text(child);
                if (words.length !== 0) this.parts.push(words);
            } else {
                this.gather(child, readsSensitive, text);
            }
        }
    }

    named(label) {
        return label.length === 0 ? { label: this.parts[0] ?? '', details: this.parts.slice(1) } : { label, details: [] };
    }

    isOn(value) {
        return value.isNull ? this.state?.on ?? false : value.isTruthy;
    }

    static isChevron(character) {
        return character === '>' || character === '›' || character === '→' || character === '❯';
    }

    static trimmed(text) {
        let result = Foundation.trimmingWhitespacesAndNewlines(text);
        for (;;) {
            const chars = characters(result);
            if (chars.length === 0 || !LoomSpokenContent.isChevron(chars[chars.length - 1]) || !(chars.length > 1)) break;
            result = Foundation.trimmingWhitespacesAndNewlines(chars.slice(0, -1).join(''));
        }
        return result;
    }
}
