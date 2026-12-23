import { characterCount, compareStrings, doubleText, rounded } from '../core/swift.js';
import { ColorRef } from '../core/Style.js';
import { LoomHSBColor } from '../core/ThemeColors.js';
import { LoomColorLookup } from '../core/ColorLookup.js';
import { Failure } from './Options.js';
import { FS, io } from './host.js';

export class Ink {
    constructor(r, g, b, a = 1) {
        this.r = r;
        this.g = g;
        this.b = b;
        this.a = a;
    }

    static init$rgb$_(rgb, alpha = 1) {
        return new Ink(((rgb >>> 16) & 0xff) / 255, ((rgb >>> 8) & 0xff) / 255, (rgb & 0xff) / 255, alpha);
    }

    static init$rgba(rgba) { return Ink.init$rgb$_(rgba >>> 8, (rgba & 0xff) / 255); }

    static init$h$s$v$a(h, s, v, a) {
        const c = new LoomHSBColor(h, s, v).rgb;
        return new Ink(c.red, c.green, c.blue, a);
    }

    static get clear() { return new Ink(0, 0, 0, 0); }

    clone() { return new Ink(this.r, this.g, this.b, this.a); }
    equals(o) { return o != null && this.r === o.r && this.g === o.g && this.b === o.b && this.a === o.a; }
    get key() { return `${this.r},${this.g},${this.b},${this.a}`; }

    get packed() {
        const byte = v => rounded(Math.max(0, Math.min(1, v)) * 255) >>> 0;
        return ((byte(this.r) << 24) | (byte(this.g) << 16) | (byte(this.b) << 8) | byte(this.a)) >>> 0;
    }

    faded(k) { return new Ink(this.r, this.g, this.b, this.a * k); }
    opaque(alpha) { return new Ink(this.r, this.g, this.b, alpha); }

    mixed(o, t) { return new Ink(this.r + (o.r - this.r) * t, this.g + (o.g - this.g) * t, this.b + (o.b - this.b) * t, this.a + (o.a - this.a) * t); }

    get hsb() {
        const c = LoomHSBColor.init$red$green$blue(this.r, this.g, this.b);
        return { h: c.hue, s: c.saturation, b: c.brightness };
    }

    static init$_$components(c) { return new Ink(c[0], c[1], c[2], c[3]); }
    get components() { return [this.r, this.g, this.b, this.a]; }

    shaded(k) {
        const value = Math.max(this.r, this.g, this.b);
        if (!(value > 0)) return this;
        const ratio = Math.min(1, value * k) / value;
        return new Ink(this.r * ratio, this.g * ratio, this.b * ratio, this.a);
    }

    mixedPremultiplied(o, t) {
        const a = this.a, alpha = a + (o.a - a) * t;
        if (!(alpha > 0)) return Ink.clear;
        const nr = (this.r * a + (o.r * o.a - this.r * a) * t) / alpha;
        const ng = (this.g * a + (o.g * o.a - this.g * a) * t) / alpha;
        const nb = (this.b * a + (o.b * o.a - this.b * a) * t) / alpha;
        return new Ink(nr, ng, nb, alpha);
    }
    blended(o, t) { return Ink.init$_$components(ColorRef.blendedComponents(this.components, o.components, t)); }
    blendedHSB(o, t) { return Ink.init$_$components(ColorRef.blendedHSBComponents(this.components, o.components, t)); }
}

export class Face {
    constructor(family, size, weight, tabular = false, features = 0) {
        this.family = family;
        this.size = size;
        this.weight = weight;
        this.tabular = tabular;
        this.features = features;
    }
    clone() { return new Face(this.family, this.size, this.weight, this.tabular, this.features); }
    equals(o) { return o != null && this.family === o.family && this.size === o.size && this.weight === o.weight && this.tabular === o.tabular && this.features === o.features; }
    get key() { return `${this.family}\u0001${this.size}\u0001${this.weight}\u0001${this.tabular ? 1 : 0}\u0001${this.features}`; }

    get flags() { return ((this.features << 16) | (this.tabular ? 8 : 0)) >>> 0; }
}

export class SystemTheme {
    static isDark = false;
}

const base = new Map(Object.entries({
    text: [0x000000, 0xffffff], secondary: [0x8e8e93, 0x8e8e93], muted: [0x6e6e73, 0x98989d], accent: [0x2481cc, 0x3e88f7], accentText: [0xffffff, 0xffffff],
    background: [0xefeff3, 0x1c1c1e], groupedBackground: [0xefeff3, 0x1c1c1e], surface: [0xf4f4f5, 0x2c2c2e], card: [0xffffff, 0x242426], separator: [0xe3e3e8, 0x3a3a3c],
    red: [0xff3b30, 0xff453a], green: [0x34c759, 0x30d158], orange: [0xff9500, 0xff9f0a], blue: [0x007aff, 0x0a84ff], yellow: [0xffcc00, 0xffd60a],
    purple: [0xaf52de, 0xbf5af2], pink: [0xff2d55, 0xff375f], gray: [0x8e8e93, 0x8e8e93], teal: [0x30b0c7, 0x40c8e0], indigo: [0x5856d6, 0x5e5ce6],
    white: [0xffffff, 0xffffff], black: [0x000000, 0x000000], track: [0xe5e5ea, 0x3a3a3c], highlight: [0xf0f0f3, 0x323236], grayIcon: [0x9e9ea3, 0x7d7d82],
    systemBlue: [0x007aff, 0x0a84ff], systemTeal: [0x30b0c7, 0x40c8e0], systemOrange: [0xff9500, 0xff9f0a], systemYellow: [0xffcc00, 0xffd60a],
    storyUnreadStart: [0x34c76f, 0x34c76f], storyUnreadEnd: [0x3da1fd, 0x3da1fd], storyRead: [0xd8d8e1, 0x55555a],
}));

const derived = [
    ['link', 'accent'], ['chatName', 'text'], ['chatListHover', 'highlight'], ['sidebar', 'background'], ['sidebarSelected', 'clear'], ['sidebarIcon', 'text'], ['sidebarText', 'text'],
    ['sidebarIconSelected', 'accent'], ['sidebarTextSelected', 'accent'], ['sidebarBadge', 'accent'], ['sidebarBadgeMuted', 'grayIcon'],
    ['searchField', 'surface'], ['searchFieldFocused', 'surface'], ['searchFieldBorder', 'separator'], ['onlineDot', 'accent'], ['accentIcon', 'accent'], ['delivery', 'accentIcon'], ['draftLabel', 'red'],
    ['chatListService', 'secondary'], ['chatListPreview', 'secondary'], ['chatListDate', 'secondary'], ['chatListArchiveName', 'text'], ['sectionBar', 'surface'], ['sectionBarText', 'secondary'],
    ['accentFill', 'accent'], ['panelBackground', 'card'], ['boxTitle', 'text'], ['rowText', 'text'], ['controlOff', 'grayIcon'], ['toggleOff', 'track'], ['disabledTrack', 'track'],
    ['buttonHover', 'highlight'], ['buttonRipple', 'highlight'], ['dangerHover', 'highlight'], ['divider', 'background'], ['shadowLine', 'separator'],
    ['tooltip', 'background'], ['tooltipText', 'text'], ['tooltipBorder', 'separator'], ['toast', 'background'], ['toastText', 'text'],
    ['filledButton', 'accent'], ['accentHighlight', 'accent'], ['filledButtonHover', 'accentHighlight'], ['filledButtonText', 'accentText'],
];

const isObject = x => x !== null && typeof x === 'object' && !Array.isArray(x);

function decodeEntry(json) {
    if (!isObject(json)) return null;
    const { colors, fonts, isDark } = json;
    if (!isObject(colors) || !isObject(fonts) || typeof isDark !== 'boolean') return null;
    const outColors = new Map();
    for (const [k, v] of Object.entries(colors)) {
        if (typeof v !== 'string') return null;
        outColors.set(k, v);
    }
    const outFonts = new Map();
    for (const [k, v] of Object.entries(fonts)) {
        if (!Array.isArray(v) || v.length < 2 || typeof v[0] !== 'number' || typeof v[1] !== 'string') return null;
        outFonts.set(k, { size: v[0], weight: v[1] });
    }
    return { colors: outColors, fonts: outFonts, isDark };
}

function hex32(text) {
    if (!/^\+?[0-9a-fA-F]+$/.test(text)) return null;
    const v = parseInt(text.replace(/^\+/, ''), 16);
    return v <= 0xffffffff ? v : null;
}

export class Palette {
    constructor(file, name) {
        let entries = new Map();
        if (file != null) {
            const json = FS.json(file);
            if (!isObject(json)) throw new Failure(`The data couldn’t be read because it isn’t in the correct format.`);
            for (const [key, slot] of Object.entries(json)) {
                const entry = isObject(slot) && 'colors' in slot ? decodeEntry(slot) : null;
                if (entry) entries.set(key, entry);
            }
        }
        const entry = entries.get(name) ?? null;
        if (entry === null && file != null) throw new Failure(`no theme ${name} in ${file}; available: ${[...entries.keys()].sort(compareStrings).join(', ')}`);
        const dark = entry?.isDark ?? (name === 'Night' || name === 'dark');
        this.isDark = dark;
        this.colors = new Map();
        for (const [key, pair] of base) this.colors.set(key, Ink.init$rgb$_(dark ? pair[1] : pair[0]));
        this.colors.set('clear', Ink.clear);
        this.colors.set('overlay', Ink.init$rgb$_(0, dark ? 0.6 : 0.4));
        this.fonts = new Map([['largeTitle', { size: 26, weight: 'bold' }], ['title', { size: 20, weight: 'semibold' }], ['title2', { size: 17, weight: 'semibold' }],
            ['headline', { size: 15, weight: 'semibold' }], ['body', { size: 13, weight: 'regular' }], ['callout', { size: 12, weight: 'regular' }],
            ['subheadline', { size: 12, weight: 'regular' }], ['caption', { size: 11, weight: 'regular' }], ['footnote', { size: 10, weight: 'regular' }]]);
        for (const [key, text] of entry?.colors ?? new Map()) {
            const value = text.startsWith('#') ? hex32(text.slice(1)) : null;
            if (value === null) throw new Failure(`bad color ${text} for ${key}`);
            this.colors.set(key, characterCount(text) > 7 ? Ink.init$rgba(value) : Ink.init$rgb$_(value));
        }
        for (const [key, font] of entry?.fonts ?? new Map()) this.fonts.set(key, { size: font.size, weight: font.weight });
        for (const [key, source] of derived) if (!this.colors.has(key)) {
            const ink = this.colors.get(source);
            if (ink !== undefined) this.colors.set(key, ink);
        }
    }

    clone() {
        const p = Object.create(Palette.prototype);
        p.isDark = this.isDark;
        p.colors = new Map(this.colors);
        p.fonts = new Map(this.fonts);
        return p;
    }

    apply(layers) {
        const base = this.clone();
        for (const o of ColorRef.tokenOverrides(layers)) {
            const ink = base.resolve(o.color);
            if (ink !== null) this.colors.set(o.token, ink);
        }
    }

    ink$_$_(ref, fallback) { return (ref == null ? null : this.resolve(ref)) ?? this.colors.get(fallback) ?? new Ink(0, 0, 0); }
    ink$_(ref) { return ref == null ? null : this.resolve(ref); }

    hasFonts(other) {
        if (this.fonts.size !== other.fonts.size) return false;
        for (const [name, font] of this.fonts) {
            const theirs = other.fonts.get(name);
            if (theirs === undefined || theirs.size !== font.size || theirs.weight !== font.weight) return false;
        }
        return true;
    }

    get identity() {
        const colors = [...this.colors].map(([k, v]) => `${k}=${v.key}`).sort(compareStrings);
        const fonts = [...this.fonts].map(([k, v]) => `${k}=${doubleText(v.size)} ${v.weight}`).sort(compareStrings);
        const text = `${this.isDark}|${colors.join(';')}|${fonts.join(';')}`;
        let h1 = 0x811c9dc5, h2 = 0x01000193;
        for (let i = 0; i < text.length; i++) {
            const c = text.charCodeAt(i);
            h1 = Math.imul(h1 ^ c, 0x01000193) >>> 0;
            h2 = Math.imul(h2 ^ c, 0x5bd1e995) >>> 0;
        }
        return (h2 & 0x1fffff) * 0x100000000 + h1;
    }

    named(token) { return this.colors.get(token) ?? null; }
    literal(rgba) { return Ink.init$rgba(rgba); }
    faded(color, opacity) { return color.faded(opacity); }
    opaque(color, alpha) { return color.opaque(alpha); }
    shaded(color, factor) { return color.shaded(factor); }
    mixed(from, to, fraction) { return from.mixedPremultiplied(to, fraction); }
    blended(from, to, fraction) { return from.blended(to, fraction); }
    blendedHSB(from, to, fraction) { return from.blendedHSB(to, fraction); }
    missing(token) { Log.missing('color', token); }

    static system = '.SystemUIFont';
    static medium = 500.0;
    static monospaced = 'DejaVu Sans Mono';
    static serif = 'DejaVu Serif';
    static rounded = '.SystemUIFont';

    static weight(name) {
        switch (name) {
            case 'ultraLight': return 100;
            case 'thin': return 200;
            case 'light': return 300;
            case 'medium': return Palette.medium;
            case 'semibold': return 600;
            case 'bold': return 700;
            case 'heavy': return 800;
            case 'black': return 900;
            default: return 400;
        }
    }

    face(spec) {
        const base = this.fonts.get(spec.style ?? 'body') ?? this.fonts.get('body') ?? { size: 13, weight: 'regular' };
        const style = { size: Math.max(1, Math.min(200, spec.size ?? base.size)), weight: spec.weight ?? base.weight };
        const face = new Face(Palette.system, style.size, Palette.weight(style.weight));
        face.tabular = spec.digits === true;
        face.features = spec.featureSet;
        if (spec.monospaced === true || spec.designName === 'monospaced') {
            face.family = Palette.monospaced;
        } else if (spec.designName === 'serif') {
            face.family = Palette.serif;
        } else if (spec.designName === 'rounded') {
            face.family = Palette.rounded;
        }
        return face;
    }
}

export class Log {
    static verbose = false;
    static record = null;
    static seen = new Set();

    static missing(kind, name) {
        if (Log.verbose) Log.note(`missing ${kind}: ${name}`);
    }

    static note(text) {
        if (!Log.verbose || Log.seen.has(text)) return;
        Log.seen.add(text);
        Log.warn(text);
    }

    static warn(text) {
        Log.record?.(text);
        io.stderr('LoomDesktop: ' + text + '\n');
    }
}

export function install() {
    LoomColorLookup.adopt(Palette);
}
