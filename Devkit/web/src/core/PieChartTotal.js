import { CGSize } from './geometry.js';
import { characters, characterCount, parseInt64 } from './swift.js';
import { LoomCounterText } from './CounterText.js';

function smax(x, y) { return y >= x ? y : x; }

class Cell {
    constructor(text, glyph, x, advance) {
        this.text = text;
        this.glyph = glyph;
        this.x = x;
        this.advance = advance;
    }
}

const spaceWidth = 4;
function isDigit(text) { return parseInt64(text) !== null; }

export class PieChartTotal {
    static Cell = Cell;

    constructor(text, fontSize, width, digitWidth, height, glyph) {
        const cells = [];
        let remaining = width;
        let x = 0;
        let total = 0;
        for (const string of characters(text)) {
            const made = glyph(string, remaining);
            const slot = isDigit(string) ? smax(made.width, digitWidth) : made.width;
            const isSpace = string === ' ';
            const advance = isSpace ? spaceWidth : made.width;
            remaining -= smax(slot, 4) - 2;
            cells.push(new Cell(string, made.glyph, x, advance));
            x += advance;
            total += isSpace ? spaceWidth : slot;
        }
        this.fontSize = fontSize;
        this.cells = cells;
        this.size = new CGSize(total, characterCount(text) === 0 ? 0 : height);
    }

    get segments() {
        return this.cells.map(c => new LoomCounterText.Segment(c.text, isDigit(c.text)));
    }

    static fitting(limit, make) {
        let fontSize = 15;
        let total = make(fontSize, Number.MAX_VALUE);
        while (total.size.width > limit && fontSize > 1) {
            fontSize -= 1;
            total = make(fontSize, fontSize < 6 ? limit - 4 : Number.MAX_VALUE);
        }
        return total;
    }
}
