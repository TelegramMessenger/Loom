import { utf8Count } from '../core/swift.js';
import { LoomFontFeatures } from '../core/Style.js';
import { NSRange } from '../core/Markdown.js';
import { LoomClusterStyle, LoomGlyphCluster } from '../core/ClusterLine.js';
import { LoomFont } from '../core/Font.js';
import { H, u32, f32, f32Result, u32Result, boolResult } from './host.js';

class Cut {
    constructor(face, italic) {
        this.face = face;
        this.italic = italic;
    }
    equals(o) { return o != null && this.face.equals(o.face) && this.italic === o.italic; }
    get key() { return `${this.face.key}\u0001${this.italic ? 1 : 0}`; }
}

class Metrics {
    constructor(ascent, descent, font) {
        this.ascent = ascent;
        this.descent = descent;
        this.font = font;
    }
}

class Paragraph {
    constructor(text, face, kern) {
        this.text = text;
        this.face = face;
        this.kern = kern;
    }
    equals(o) { return o != null && this.face === o.face && this.kern === o.kern && this.text === o.text; }
    get key() { return `${this.face}\u0001${this.kern}\u0001${this.text}`; }
}

const clusterStride = 32;

class ParagraphCache {
    constructor(byteLimit = 4 * 1024 * 1024) {
        this.byteLimit = byteLimit;
        this.bytes = 0;
        this.known = new Map();
        this.kept = new Map();
    }

    clusters(key, remember, make) {
        const k = key.key;
        const known = this.known.get(k);
        if (known !== undefined) return known;
        const made = this.kept.get(k) ?? make();
        if (!remember) return made;
        const cost = utf8Count(key.text) + made.length * clusterStride;
        if (!(cost <= this.byteLimit)) return made;
        if (this.known.size >= HostTextShaper.capacity || this.bytes > this.byteLimit - cost) {
            this.kept = this.known;
            this.known = new Map();
            this.bytes = 0;
        }
        this.known.set(k, made);
        this.bytes += cost;
        return made;
    }
}

export class HostTextShaper {
    static Cut = Cut;
    static Metrics = Metrics;
    static Paragraph = Paragraph;
    static ParagraphCache = ParagraphCache;
    static capacity = 1024;

    constructor() {
        this.cuts = [];
        this._metrics = [];
        this.indices = new Map();
        this.paragraphs = new ParagraphCache();
        this.remembers = true;
    }

    withoutRemembering(body) {
        const before = this.remembers;
        this.remembers = false;
        try {
            return body();
        } finally {
            this.remembers = before;
        }
    }

    index(cut) {
        const known = this.indices.get(cut.key);
        if (known !== undefined) return known;
        const face = cut.face;
        const tags = LoomFontFeatures.tags(face.features);
        if (tags !== null) H.loom_text_features(u32(face.features), tags);
        const made = H.loom_text_face(face.family, f32(face.size), f32(face.weight), u32(HostTextShaper.flags(cut)));
        const ascent = f32Result(made.ascent), descent = f32Result(made.descent), capHeight = f32Result(made.cap_height);
        const font = new LoomFont(face.family, face.size, ascent, -descent, 0, capHeight, false);
        this.cuts.push(cut);
        this._metrics.push(new Metrics(ascent, descent, font));
        this.indices.set(cut.key, this.cuts.length - 1);
        return this.cuts.length - 1;
    }

    metrics(face) { return this._metrics[this.index(new Cut(face, false))]; }

    style(face, italic = false, kern = 0, attachment = null, gap = 0) {
        const index = this.index(new Cut(face, italic));
        const style = new LoomClusterStyle(this._metrics[index].font, null, kern);
        style.face = index;
        style.attachment = attachment;
        style.gap = gap;
        return style;
    }

    clusters(text, style) {
        if (text.length === 0) return [];
        const kern = style.kern;
        const key = new Paragraph(text, style.face, kern);
        const known = this.paragraphs.known.get(key.key);
        if (known !== undefined) return known;
        let start = 0;
        let result = [];
        let location = 0;
        const appendLine = (end) => {
            const string = text.slice(start, end);
            const shaped = this.paragraph(new Paragraph(string, style.face, kern));
            if (location === 0) {
                result = shaped.slice();
            } else {
                for (const cluster of shaped) {
                    result.push(new LoomGlyphCluster(new NSRange(location + cluster.range.location, cluster.range.length), cluster.advance, cluster.rightToLeft));
                }
            }
            location += string.length;
        };
        let cursor = start;
        for (;;) {
            const newline = text.indexOf('\n', cursor);
            if (newline < 0) break;
            cursor = newline + 1;
            if (newline !== start && text.charCodeAt(newline - 1) === 0x0d) continue;
            appendLine(newline);
            const space = this.paragraph(new Paragraph(' ', style.face, kern))[0]?.advance ?? 0;
            result.push(new LoomGlyphCluster(new NSRange(location, 1), space));
            location += 1;
            start = cursor;
        }
        if (start === 0) return this.paragraph(key);
        appendLine(text.length);
        return result;
    }

    lineBreaks(text) {
        const count = u32Result(H.loom_text_breaks(HostTextShaper.plain(text)));
        const out = [];
        for (let i = 0; i < count; i++) out.push(u32Result(H.loom_text_break(u32(i))));
        return out;
    }

    static plain(text) { return text.includes('\0') ? text.replaceAll('\0', ' ') : text; }

    static flags(cut) { return ((cut.italic ? 1 : 0) | cut.face.flags) >>> 0; }

    paragraph(key) {
        if (key.text.length === 0) return [];
        return this.paragraphs.clusters(key, this.remembers, () => this.shape(key));
    }

    shape(key) {
        const cut = this.cuts[key.face];
        const count = u32Result(H.loom_text_shape(HostTextShaper.plain(key.text), cut.face.family, f32(cut.face.size), f32(cut.face.weight),
            u32(HostTextShaper.flags(cut)), f32(key.kern)));
        const out = [];
        for (let index = 0; index < count; index++) {
            const cluster = H.loom_text_cluster(u32(index));
            out.push(new LoomGlyphCluster(new NSRange(u32Result(cluster.start), u32Result(cluster.length)), f32Result(cluster.advance), boolResult(cluster.rtl)));
        }
        return out;
    }
}
