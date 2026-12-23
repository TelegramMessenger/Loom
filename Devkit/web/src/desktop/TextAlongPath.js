import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { characters, utf8, utf8Count, Range } from '../core/swift.js';
import { LoomTextPathLayout } from '../core/TextPathLayout.js';
import { LoomRoundedRectPath } from '../core/TextPathGeometry.js';
import { Affine } from './Affine.js';
import { H, u32, bool, u32Result } from './host.js';

const decoder = new TextDecoder();
const isWhitespace = letter => /^\p{White_Space}/u.test(letter);

class Shape {
    constructor(block, align, width, origin, centered, copies, tracking) {
        this.block = block;
        this.align = align;
        this.width = width;
        this.origin = origin;
        this.centered = centered;
        this.copies = copies;
        this.tracking = tracking;
    }
    equals(o) {
        return o instanceof Shape && this.block === o.block && this.align === o.align && this.width === o.width && this.origin.equals(o.origin)
            && this.centered === o.centered && this.copies === o.copies && this.tracking === o.tracking;
    }
}

export class TextAlongPath {
    constructor() {
        this.block = null;
        this.letters = [];
        this.shape = null;
        this.places = [];
        this.spec = null;
        this.last = null;
        this.turn = null;
        this.travelled = 0;
        this.isMoving = false;
    }

    free() {
        for (const letter of this.letters) H.loom_text_free(u32(letter.piece.id));
        this.letters = [];
    }

    static takes(content) {
        return content.backgrounds.length === 0 && content.quotes.length === 0 && !content.marks.some(m => m.spoiler || m.image != null)
            && !content.spans.some(s => s.attachment != null);
    }

    advance(spec, time, moves) {
        if (!spec.equals(this.spec)) {
            this.spec = spec;
            this.last = null;
            this.travelled = 0;
        }
        if (moves && this.last !== null) this.travelled += Math.max(0, time - this.last) * spec.speed;
        this.last = moves ? time : null;
    }

    shapeText(placed, spec) {
        const block = placed.block;
        const next = new Shape(block, placed.align, placed.width, placed.origin, spec.centered, spec.copies, spec.tracking);
        if (next.equals(this.shape)) return;
        if (block !== this.block) {
            this.free();
            this.block = block;
            this.letters = TextAlongPath.letters(placed);
        }
        this.shape = next;
        const pens = new Map();
        for (const letter of this.letters) {
            const advance = letter.extent.upperBound - letter.extent.lowerBound;
            const key = new LoomTextPathLayout.PenKey(letter.line, letter.location);
            pens.set(key.hashKey, { key, value: new LoomTextPathLayout.Pen(letter.extent.lowerBound, advance, letter.lineStart) });
        }
        const glyphs = this.letters.map(letter => {
            const origin = new CGPoint(block.lead(letter.line, placed.width, placed.align), block.baselines[letter.line]);
            const size = letter.piece.id === 0 ? CGSize.zero : new CGSize(Math.max(1, letter.extent.upperBound - letter.extent.lowerBound), Math.max(1, block.ascent + block.descent));
            const corner = new CGPoint(placed.origin.x + origin.x + letter.extent.lowerBound, placed.origin.y + origin.y - block.ascent);
            return new LoomTextPathLayout.GlyphInput(letter.line, letter.location, new CGRect(corner.x, corner.y, size.width, size.height), origin);
        });
        this.places = LoomTextPathLayout.clusterLayouts(block.lines, block.size.height, placed.origin, pens, glyphs, spec.centered, spec.copies, spec.tracking);
    }

    static letters(placed) {
        const block = placed.block, bytes = utf8(placed.text);
        const letters = [];
        let lineStart = 0;
        for (let line = 0; line < block.lines; line++) {
            const cut = block.truncated && line === block.lines - 1;
            const start = Math.min(block.start(line), bytes.length), end = cut ? bytes.length : Math.min(block.end(line), bytes.length);
            let from = start;
            for (const letter of characters(decoder.decode(bytes.subarray(start, Math.max(start, end))))) {
                if (!(letters.length < LoomTextPathLayout.maxClusters)) return letters;
                const next = from + utf8Count(letter), extent = block.extent(line, new Range(from, next));
                if (extent.left < extent.right) {
                    let piece = { id: 0, count: 0 };
                    if (!isWhitespace(letter)) {
                        piece = TextAlongPath.piece(block, from, next, false);
                        if (piece.id === 0 && cut) piece = TextAlongPath.piece(block, from, next, true);
                    }
                    letters.push({ piece, line, extent: { lowerBound: extent.left, upperBound: extent.right }, lineStart, location: from });
                }
                from = next;
            }
            lineStart += block.widths[line];
        }
        return letters;
    }

    static piece(block, from, to, token) {
        const made = H.loom_text_piece(u32(block.id), u32(from), u32(to), bool(token));
        return { id: u32Result(made.id), count: u32Result(made.count) };
    }

    draw(placed, spec, bounds, c, visible, time, lag, turn, moves) {
        if (!TextAlongPath.takes(placed.content)) return false;
        if (turn !== this.turn) {
            this.turn = turn;
            this.advance(spec, time, moves);
        }
        this.shapeText(placed, spec);
        this.isMoving = false;
        const path = new LoomRoundedRectPath(spec.rect ?? bounds, spec.radius), spacing = path.length / spec.copies;
        const passed = Math.max(0, this.travelled - lag * spec.speed), ascent = placed.block.ascent, descent = placed.block.descent;
        for (const place of this.places) {
            const letter = this.letters[place.glyphIndex];
            const at = path.point$at$inset(place.distance + spec.offset + passed + place.copy * spacing, spec.inset);
            const away = Affine.translation(-place.center.x, -place.center.y), back = Affine.translation(at.point.x, at.point.y);
            const turned = c.clone();
            turned.t = away.then(Affine.rotation(at.angle)).then(back).then(c.t);
            const width = letter.extent.upperBound - letter.extent.lowerBound, height = ascent + descent;
            const reach = new CGRect(place.center.x - width / 2 - height, place.center.y - height * 2, width + height * 2, height * 4);
            if (!turned.t.area(reach).touches(visible)) continue;
            this.isMoving = this.isMoving || moves && spec.speed > 0 && path.length > 0;
            if (turned.turned(visible, inner => inner.textPiece(letter.piece, placed))) continue;
            if (!turned.t.isStraight) turned.t = away.then(back).then(c.t);
            turned.textPiece(letter.piece, placed);
        }
        return true;
    }
}
