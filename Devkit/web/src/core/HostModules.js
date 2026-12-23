import { compareStrings, characters } from './swift.js';

const modules = new Map();
let revisions = 0;

const isLetter = ch => /^\p{Alphabetic}/u.test(ch);
const isNumber = ch => /^\p{N}/u.test(ch);

export class LoomHostModules {
    static register(path, text) {
        if (!LoomHostModules.isHostPath(path)) return;
        if (modules.get(path) === text) return;
        modules.set(path, text);
        revisions += 1;
    }

    static text(path) { return modules.get(path) ?? null; }

    static get names() { return [...modules.keys()].sort(compareStrings); }

    static get source() {
        return [...modules.keys()].sort(compareStrings).map(k => `${k}\n${modules.get(k) ?? ''}`).join('\n');
    }

    static isHostPath(path) {
        const colon = path.indexOf(':');
        if (colon < 0 || colon === 0 || path.startsWith('loom:')) return false;
        const name = path.slice(colon + 1);
        const scheme = path.slice(0, colon);
        if (name.length === 0) return false;
        for (const ch of characters(scheme)) if (!isLetter(ch)) return false;
        for (const ch of characters(name)) if (!(isLetter(ch) || isNumber(ch) || ch === '.' || ch === '-')) return false;
        return true;
    }
}

