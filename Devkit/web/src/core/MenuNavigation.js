import { Value } from './Value.js';
import { LoomModifierFlags } from './PointerEvents.js';

const EMOJI = /\p{Emoji}/u;
const WHITESPACE_OR_NEWLINE = /^[\p{Z}\u0009-\u000d\u0085]$/u;
const ALPHANUMERIC = /^[\p{L}\p{M}\p{N}]$/u;

function swiftLowercased(s) {
    if (/^[\x00-\x7f]*$/.test(s)) return s.toLowerCase();
    let out = '';
    for (const ch of s) out += ch.toLowerCase();
    return out;
}
function swiftUppercased(s) {
    if (/^[\x00-\x7f]*$/.test(s)) return s.toUpperCase();
    let out = '';
    for (const ch of s) out += ch.toUpperCase();
    return out;
}

function trimScalars(s, drop) {
    const scalars = Array.from(s);
    let start = 0, end = scalars.length;
    while (start < end && drop(scalars[start])) start++;
    while (end > start && drop(scalars[end - 1])) end--;
    return scalars.slice(start, end).join('');
}

function characterIsASCII(ch) {
    return ch === '\r\n' || (ch.length === 1 && ch.charCodeAt(0) < 0x80);
}

const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' });

export class LoomMenuEntry {
    constructor(title, enabled = true, separator = false, key = '', submenu = [], data = Value.null, hovers = false, source = null, loadSubmenu = null) {
        this.title = title;
        this.enabled = enabled;
        this.separator = separator;
        this.key = key;
        this.submenu = submenu;
        this.data = data;
        this.menuHeightLimit = null;
        this.hovers = hovers;
        this.source = source;
        this.inert = false;
        this.picksWithSubmenu = false;
        this.loadSubmenu = loadSubmenu;
    }

    clone() {
        const c = Object.assign(Object.create(LoomMenuEntry.prototype), this);
        c.submenu = this.submenu.slice();
        return c;
    }

    get selectable() { return !this.separator && !this.inert; }

    get hasSubmenu() { return this.submenu.length > 0 || this.loadSubmenu !== null; }

    opensSubmenu(title, source) {
        return this.hasSubmenu && this.source === source && (source !== null || this.title === title);
    }

    get searchable() {
        let kept = '';
        for (const { segment } of segmenter.segment(this.title)) {
            if (characterIsASCII(segment) || !EMOJI.test(segment)) kept += segment;
        }
        return trimScalars(swiftLowercased(kept), ch => WHITESPACE_OR_NEWLINE.test(ch));
    }

    static purify(entries) {
        const result = [];
        for (const original of entries) {
            if (original.separator && (result.length === 0 ? true : result[result.length - 1].separator)) continue;
            const entry = original.clone();
            entry.submenu = LoomMenuEntry.purify(entry.submenu);
            result.push(entry);
        }
        if (result.length > 0 && result[result.length - 1].separator === true) result.pop();
        return result;
    }
}

class ReturnKey {
    constructor(control, option, shift, command) {
        let prefix = '';
        if (control) prefix += '⌃';
        if (option) prefix += '⌥';
        if (shift) prefix += '⇧';
        if (command) prefix += '⌘';
        this.prefix = prefix;
    }

    static init$_(flags) {
        const F = LoomModifierFlags;
        return new ReturnKey((flags & F.control) !== 0, (flags & F.option) !== 0, (flags & F.shift) !== 0, (flags & F.command) !== 0);
    }

    clone() { const c = Object.create(ReturnKey.prototype); c.prefix = this.prefix; return c; }

    label(key) {
        switch (key) {
            case '\r': return this.prefix + '↩';
            case '\u0003': return this.prefix + '⌤';
            default: return null;
        }
    }

    match(entries) {
        const enter = this.prefix + '⌤';
        const returnKey = this.prefix + '↩';
        const i = entries.findIndex(entry => entry.selectable && entry.enabled && !entry.hasSubmenu && (entry.key === returnKey || entry.key === enter));
        return i < 0 ? null : i;
    }

    selection(entries, selected, isRepeat) {
        const row = this.match(entries);
        if (row !== null) return isRepeat ? null : row;
        if (!(this.prefix.length === 0 && selected !== null && selected >= 0 && selected < entries.length
            && entries[selected].selectable && entries[selected].enabled)) return null;
        return selected;
    }
}

export class LoomMenuNavigation {
    static ReturnKey = ReturnKey;

    static next(entries, selected) {
        return LoomMenuNavigation.step(entries, selected, true, false);
    }

    static previous(entries, selected) {
        return LoomMenuNavigation.step(entries, selected, false, false);
    }

    static step(entries, selected, forward, wrap) {
        let index = selected ?? (forward ? -1 : entries.length);
        for (let n = 0; n < entries.length; n++) {
            index += forward ? 1 : -1;
            if (!(index >= 0 && index < entries.length)) {
                if (!wrap) return selected;
                index = forward ? 0 : entries.length - 1;
            }
            if (entries[index].selectable && (!wrap || entries[index].enabled)) return index;
        }
        return null;
    }

    static search(entries, query, enabledOnly = false) {
        const q = swiftLowercased(query);
        const i = entries.findIndex(e => e.selectable && (!enabledOnly || e.enabled) && e.searchable.startsWith(q));
        return i < 0 ? null : i;
    }

    static keyEquivalent(entries, key) {
        for (let i = entries.length - 1; i >= 0; i--) {
            const e = entries[i];
            if (e.selectable && e.enabled && e.key === key) return i;
        }
        return null;
    }

    static commandKey(characters, fallback) {
        const character = swiftLowercased(characters);
        const scalar = character.codePointAt(0);
        if (scalar === undefined || !(scalar >= 0x21 && scalar <= 0x7e)) return fallback;
        return ['s', 'c', 'r', 'e'].includes(character) ? '⌘' + swiftUppercased(character) : null;
    }

    static typed(characters) {
        return trimScalars(characters, ch => !ALPHANUMERIC.test(ch));
    }
}
