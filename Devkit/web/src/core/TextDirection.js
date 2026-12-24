import { utf8Count } from './swift.js';

const LETTER = /^[\p{Lu}\p{Ll}\p{Lt}\p{Lm}\p{Lo}]$/u;

export class LoomTextDirection {
    static limit = 4096;

    static containsRightToLeft(text) {
        for (const scalar of text) {
            const v = scalar.codePointAt(0);
            if (LoomTextDirection.belongsToRightToLeftScript(v) || LoomTextDirection.strongDirection(v) === true) return true;
        }
        return false;
    }

    static isRightToLeft(text) {
        if (!(text.length <= LoomTextDirection.limit)) return false;
        for (const scalar of text) {
            const decided = LoomTextDirection.strongDirection(scalar.codePointAt(0));
            if (decided != null) return decided;
        }
        return false;
    }

    static lines(text, starts) {
        const paragraphs = [];
        let isRightToLeft = false;
        const separator = /\r\n|[\n\r\u000B\u000C\u0085\u2028\u2029]/g;
        let from = 0;
        const pieces = [];
        for (let m; (m = separator.exec(text)) !== null;) {
            pieces.push([from, text.slice(from, m.index)]);
            from = m.index + m[0].length;
        }
        pieces.push([from, text.slice(from)]);
        for (const [offset, paragraph] of pieces) {
            let decided = null;
            for (const scalar of paragraph) {
                decided = LoomTextDirection.strongDirection(scalar.codePointAt(0));
                if (decided != null) break;
            }
            isRightToLeft = decided ?? isRightToLeft;
            paragraphs.push({ start: utf8Count(text.slice(0, offset)), isRightToLeft });
        }
        return starts.map(line => {
            for (let i = paragraphs.length - 1; i >= 0; i--) if (paragraphs[i].start <= line) return paragraphs[i].isRightToLeft;
            return false;
        });
    }

    static strongDirection(scalar) {
        switch (scalar) {
            case 0x200E: return false;
            case 0x200F: case 0x061C: return true;
            default: return LoomTextDirection.isLetter(scalar) ? LoomTextDirection.belongsToRightToLeftScript(scalar) : null;
        }
    }

    static isLetter(scalar) { return LETTER.test(String.fromCodePoint(scalar)); }

    static belongsToRightToLeftScript(v) {
        return (v >= 0x0590 && v <= 0x08FF) || (v >= 0xFB1D && v <= 0xFDFF) || (v >= 0xFE70 && v <= 0xFEFF)
            || (v >= 0x10800 && v <= 0x10FFF) || (v >= 0x1E800 && v <= 0x1EFFF);
    }
}
