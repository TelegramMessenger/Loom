import { hashString, hashCombine } from './swift.js';

export class LoomFontFallback {
    static monospaced(bold, named, fixedPitch, system) {
        return named(bold ? 'Menlo-Bold' : 'Menlo-Regular') ?? fixedPitch() ?? system();
    }
}

export class LoomSlantedFaces {
    static #shared = null;
    static get shared() { return (LoomSlantedFaces.#shared ??= new LoomSlantedFaces()); }
    static limit = 64;

    constructor() {
        this.faces = new Map();
    }

    slanted(font, make) {
        const known = this.faces.get(font)?.slanted;
        if (known !== undefined) return known;
        const made = make();
        if (this.faces.size >= LoomSlantedFaces.limit) this.faces.clear();
        this.faces.set(font, { upright: font, slanted: made });
        return made;
    }
}

export class LoomKeptFaces {
    static #monospaced = null;
    static #designed = null;
    static get monospaced() { return (LoomKeptFaces.#monospaced ??= new LoomKeptFaces()); }
    static get designed() { return (LoomKeptFaces.#designed ??= new LoomKeptFaces()); }
    static limit = 64;
    static attempts = 10;

    constructor() {
        this.fonts = new Map();
    }

    resolve(make) {
        for (let attempt = 0; attempt < LoomKeptFaces.attempts; attempt++) {
            const font = make();
            if (font === null || font === undefined) continue;
            const face = font.fontName;
            if (face.length === 0) continue;
            if (attempt > 0 || !this.fonts.has(face)) {
                if (this.fonts.size >= LoomKeptFaces.limit) this.fonts.clear();
                this.fonts.set(face, font);
            }
            return font;
        }
        return null;
    }
}

export class LoomFont {
    constructor(name, size, ascender, descender, leading = 0, capHeight = 0, isMonospaced = false) {
        this.fontName = name;
        this.pointSize = size;
        this.ascender = ascender;
        this.descender = descender;
        this.leading = leading;
        this.capHeight = capHeight;
        this.isMonospaced = isMonospaced;
    }

    static get hasNativeBaselineReference() { return false; }
    get lineAscent() { return this.ascender; }
    get lineDescent() { return -this.descender; }
    get baselineLineHeight() { return Math.floor(this.ascender - this.descender); }
    get baselineCapHeight() { return this.capHeight; }
    get baselineReferenceFont() { return null; }

    equals(rhs) {
        return rhs instanceof LoomFont && this.fontName === rhs.fontName && this.pointSize === rhs.pointSize && this.ascender === rhs.ascender
            && this.descender === rhs.descender && this.leading === rhs.leading && this.capHeight === rhs.capHeight
            && this.isMonospaced === rhs.isMonospaced;
    }

    hash() {
        let h = hashString(this.fontName);
        h = hashString(String(this.pointSize), h);
        return hashCombine(h, this.isMonospaced ? 1 : 0);
    }
}
