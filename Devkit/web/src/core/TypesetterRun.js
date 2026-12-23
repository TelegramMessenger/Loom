import { eq } from './swift.js';

class Run {
    constructor(text, font = null, kern = 0, token = false) {
        this.text = text;
        this.font = font;
        this.kern = kern;
        this.token = token;
    }
    clone() { return new Run(this.text, this.font, this.kern, this.token); }
    equals(o) { return o instanceof Run && this.text === o.text && eq(this.font, o.font) && this.kern === o.kern && this.token === o.token; }
}

const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
function composedLength(string, index) {
    for (const { index: start, segment } of segmenter.segment(string)) {
        if (index < start + segment.length) return index >= start ? segment.length : 1;
    }
    return 0;
}

export class LoomTypesetter {
    static Run = Run;

    static lineBreakLength(suggested, string, index) {
        return suggested > 0 ? suggested : composedLength(string, index);
    }
}
