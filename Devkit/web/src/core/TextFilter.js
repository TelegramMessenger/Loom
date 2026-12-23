import { LoomRegex } from './LoomRegex.js';
import { utf8Count, characters } from './swift.js';

const CAPACITY = 32;
const compiled = new Map();
const LINE_ENDS = new Set(['\n', '\r', '\r\n', '\u{85}', '\u{2028}', '\u{2029}']);

export class LoomTextFilter {
    static get capacity() { return CAPACITY; }

    static allows(pattern, replacement) {
        if (pattern.length === 0 || replacement.length === 0) return true;
        const program = LoomTextFilter.expression(pattern);
        if (program === null) return true;
        if (!program.admits(utf8Count(replacement))) return false;
        if (LoomRegex.matches$_$program(replacement, program)) return true;
        const chars = characters(replacement);
        const last = chars[chars.length - 1];
        if (!LINE_ENDS.has(last)) return false;
        return LoomRegex.matches$_$program(chars.slice(0, -1).join(''), program);
    }

    static expression(pattern) {
        if (!(utf8Count(pattern) <= LoomRegex.patternLimit)) return null;
        if (compiled.has(pattern)) return compiled.get(pattern);
        if (compiled.size >= CAPACITY) compiled.clear();
        const program = LoomRegex.filter(pattern);
        compiled.set(pattern, program);
        return program;
    }
}
