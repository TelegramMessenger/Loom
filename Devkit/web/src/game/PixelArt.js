import { characters, characterCount, utf8 } from '../core/swift.js';

const WHITE_SPACE = /^[\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]/;
export function characterIsWhitespace(ch) { return WHITE_SPACE.test(ch); }

export function characterKey(ch) { return ch.normalize('NFC'); }

export function parseRadixInteger(text, radix, min, max) {
    let i = 0, negative = false;
    if (text[0] === '+' || text[0] === '-') { negative = text[0] === '-'; i = 1; }
    if (i >= text.length) return null;
    let value = 0;
    for (; i < text.length; i++) {
        const d = parseInt(text[i], radix);
        if (Number.isNaN(d) || !/^[0-9a-zA-Z]$/.test(text[i])) return null;
        value = value * radix + d;
        if (value > Math.max(max, -min) + 1) return null;
    }
    if (negative) value = -value;
    if (value < min || value > max) return null;
    return value === 0 ? 0 : value;
}

export class LoomPixelArtError extends Error {
    constructor(message) {
        super(message);
        this.name = 'LoomPixelArtError';
    }
    get description() { return this.message; }
    equals(o) { return o instanceof LoomPixelArtError && o.message === this.message; }
}

export class LoomPixelArt {
    static maxSide = 512;
    static maxColors = 60;

    constructor(width, height, palette, indices) {
        this.width = width;
        this.height = height;
        this.palette = palette;
        this.indices = indices;
    }

    clone() { return new LoomPixelArt(this.width, this.height, this.palette.slice(), this.indices.slice()); }
    equals(o) {
        if (!(o instanceof LoomPixelArt) || o.width !== this.width || o.height !== this.height) return false;
        if (o.palette.length !== this.palette.length || o.indices.length !== this.indices.length) return false;
        for (let i = 0; i < this.palette.length; i++) if (o.palette[i] !== this.palette[i]) return false;
        for (let i = 0; i < this.indices.length; i++) if (o.indices[i] !== this.indices[i]) return false;
        return true;
    }

    static parse(data, width, height, palette) {
        const maxSide = LoomPixelArt.maxSide, maxColors = LoomPixelArt.maxColors;
        if (!(width >= 1 && height >= 1 && width <= maxSide && height <= maxSide)) throw new LoomPixelArtError(`pixels size: is [width, height], each 1…${maxSide}`);
        if (!(palette.length !== 0 && palette.length <= maxColors)) throw new LoomPixelArtError(`pixels palette: has 1…${maxColors} colours`);
        const index = new Map();
        palette.forEach((p, i) => {
            if (!(p.key !== '.' && !characterIsWhitespace(p.key) && !index.has(characterKey(p.key)))) throw new LoomPixelArtError('pixels palette keys are distinct single characters other than "." and space');
            index.set(characterKey(p.key), i + 1);
        });
        const count = width * height;
        const colors = [0, ...palette.map(p => p.rgba)];
        const fast = LoomPixelArt.asciiCells(data, index, count);
        if (fast !== null) return new LoomPixelArt(width, height, colors, fast);
        const cells = [];
        for (const ch of characters(data)) {
            if (characterIsWhitespace(ch)) continue;
            if (!(cells.length < count)) throw new LoomPixelArtError(`pixels data has more than ${width * height} pixels`);
            if (ch === '.') { cells.push(0); continue; }
            const i = index.get(characterKey(ch));
            if (i === undefined) throw new LoomPixelArtError(`pixels data uses "${ch}", which is not in the palette`);
            cells.push(i);
        }
        if (cells.length !== count) throw new LoomPixelArtError(`pixels data has ${cells.length} pixels, size [${width}, ${height}] needs ${width * height}`);
        return new LoomPixelArt(width, height, colors, cells);
    }

    static asciiCells(data, index, count) {
        const table = new Array(128).fill(255);
        table[46] = 0;
        for (const [key, color] of index) {
            const byte = asciiValue(key);
            if (byte === null) return null;
            table[byte] = color;
        }
        const cells = [];
        for (const byte of utf8(data)) {
            if (byte === 32 || (byte >= 9 && byte <= 13)) continue;
            if (!(byte < 128 && cells.length < count)) return null;
            const color = table[byte];
            if (color === 255) return null;
            cells.push(color);
        }
        return cells.length === count ? cells : null;
    }

    static color(text) {
        let s = text;
        if (characters(s)[0] === '#') s = characters(s).slice(1).join('');
        let n = characterCount(s);
        if (n === 3 || n === 4) { s = characters(s).map(c => c + c).join(''); n = characterCount(s); }
        if (!(n === 6 || n === 8) || !/^[0-9a-fA-F]*$/.test(s)) return null;
        const value = parseRadixInteger(s, 16, 0, 0xffffffff);
        if (value === null) return null;
        return n === 6 ? ((value * 256) | 0xff) >>> 0 : value;
    }

    encoded() {
        let out = '';
        const indices = this.indices;
        let i = 0;
        while (i < indices.length) {
            let j = i + 1;
            while (j < indices.length && indices[j] === indices[i]) j += 1;
            if (j - i > 1) out += String(j - i);
            out += String.fromCharCode(65 + indices[i]);
            i = j;
        }
        return out;
    }

    static decode(s, width, height, colors) {
        if (!(width >= 1 && height >= 1 && width <= LoomPixelArt.maxSide && height <= LoomPixelArt.maxSide && colors >= 1 && colors <= LoomPixelArt.maxColors + 1)) return null;
        const total = width * height;
        const bytes = utf8(s);
        if (!(bytes.length <= total * 2)) return null;
        const out = [];
        let run = 0;
        let hasRun = false;
        for (const u of bytes) {
            if (u >= 48 && u <= 57) {
                if (!hasRun && u === 48) return null;
                hasRun = true;
                run = run * 10 + (u - 48);
                if (!(run <= total)) return null;
                continue;
            }
            const v = u - 65;
            if (!(v >= 0 && v < colors)) return null;
            const n = hasRun ? run : 1;
            if (!(out.length + n <= total)) return null;
            for (let k = 0; k < n; k++) out.push(v);
            run = 0;
            hasRun = false;
        }
        if (!(!hasRun && out.length === total)) return null;
        return out;
    }
}

function asciiValue(ch) {
    if (ch === '\r\n') return 10;
    return ch.length === 1 && ch.charCodeAt(0) < 128 ? ch.charCodeAt(0) : null;
}
