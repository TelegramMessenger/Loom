import { CGSize } from './geometry.js';

const smax = (x, y) => (y >= x ? y : x);

const NEWLINE = /[\n\v\f\r\u0085\u2028\u2029]/;
const NEWLINES = /[\n\v\f\r\u0085\u2028\u2029]/g;

export class LoomSingleLine {
    static joined(text) {
        if (!NEWLINE.test(text)) return null;
        return text.split(NEWLINES).filter(s => s.length !== 0).join(' ');
    }

    static editorSize(text, viewport) {
        return new CGSize(smax(text.width + 10, viewport.width), text.height);
    }
}
