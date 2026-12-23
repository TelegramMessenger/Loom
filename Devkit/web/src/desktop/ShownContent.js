import { CGPoint, CGRect } from '../core/geometry.js';
import { utf8Count } from '../core/swift.js';
import { LoomContentSwap, LoomContentTransition } from '../core/ContentTransition.js';
import { LoomCounterRoll } from '../core/CounterRoll.js';
import { LoomCounterText } from '../core/CounterText.js';
import { LoomCurve, LoomCurveKind } from '../core/Motion.js';
import { LoomTextMorph } from '../core/TextMorph.js';
import { LoomStreamedText } from '../core/StreamedText.js';
import { StreamedText } from './StreamedText.js';
import { Placed } from './TextSelection.js';

class Face {
    constructor(name, tint = null) {
        this.name = name;
        this.tint = tint;
    }
    clone() { return new Face(this.name, this.tint); }
    equals(o) { return o != null && this.name === o.name && (this.tint === null ? o.tint === null : this.tint.equals(o.tint)); }
}

class Text {
    constructor(placed, count, frame) {
        this.placed = placed;
        this.count = count;
        this.frame = frame;
    }
}

export class ShownContent {
    static Face = Face;

    constructor(e) {
        this.link = e.link;
        this.turn = 0;
        this.text = null;
        this.face = null;
        this.swap = null;
        this.morph = null;
        this.stream = null;
        this.fade = null;
        this.roll = null;
        this.carried = new CGPoint(0, 0);
    }

    get frame() { return (this.text?.frame ?? new CGRect(0, 0, 0, 0)).offsetBy(-this.carried.x, -this.carried.y); }

    follows(e, turn) {
        const follows = turn === this.turn + 1 && this.link === e.link;
        if (this.link !== e.link) this.link = e.link;
        this.turn = turn;
        return follows;
    }

    show$_$_$_$turn$reducesMotion$moves$splits$at(next, e, type, turn, reducesMotion, moves, splits, time) {
        const s = e.style, follows = this.follows(e, turn), before = this.text;
        const count = before?.placed.block === next.block ? before.count : s.counterCount;
        const shown = new Text(next, count ?? null, e.frame.offsetBy(s.offsetX, s.offsetY));
        const old = moves ? (before === null ? null : new Text(before.placed, before.count, shown.frame)) : before;
        this.text = shown;
        if (!follows || this.swap?.isRunning(time) === false) this.swap = null;
        if (!follows || this.morph?.letters.isRunning(time) === false) this.morph = null;
        if (!follows || this.roll?.isRunning(time) === false) this.roll = null;
        if (!follows || s.contentTransition !== 'stream' || reducesMotion || this.stream?.isRunning(time) === false) this.stream = null;
        if (this.swap === null && this.roll === null && this.stream === null) {
            this.carried = new CGPoint(0, 0);
        } else if (moves && before !== null) {
            this.carried = new CGPoint(this.carried.x + shown.frame.minX - before.frame.minX, this.carried.y + shown.frame.minY - before.frame.minY);
        }
        if (!(follows && old !== null && old.placed.block !== next.block)) return false;
        const running = this.morph?.letters ?? null;
        this.morph = null;
        if (s.counter.length === 0) {
            if (s.contentTransition === 'textMorph' && !reducesMotion && splits && next.string !== old.placed.string) {
                const origin = LoomContentTransition.origin(old.frame, shown.frame);
                const shift = new CGPoint(origin.x - shown.frame.minX, origin.y - shown.frame.minY);
                const curve = s.animation > 0 ? s.animationCurve ?? new LoomCurve(LoomCurveKind.timing('default'), s.animation, 0) : null;
                const styles = [];
                const from = type.letters(old.placed, styles), to = from === null ? null : type.letters(next, styles);
                const letters = to === null ? null : LoomTextMorph.init$from$to$sameInk$shift$curve$interrupting$at(from, to,
                    old.placed.content.tint === null ? next.content.tint === null : old.placed.content.tint.equals(next.content.tint), shift, curve, running, time);
                if (letters !== null) {
                    this.swap = null;
                    this.morph = { letters, old: old.placed };
                    return true;
                }
            }
            if (s.contentTransition === 'stream' && !reducesMotion && next.string !== old.placed.string
                && (this.stream !== null || !LoomStreamedText.isNumericUpdate(old.placed.string, next.string))) {
                const origin = LoomContentTransition.origin(old.frame, shown.frame), runningStream = this.stream;
                this.swap = null;
                this.carried = new CGPoint(0, 0);
                this.stream = splits && s.mask.isNull
                    ? StreamedText.init$from$to$size$interrupting$_$at({ placed: old.placed, frame: old.frame, origin }, next, shown.frame.size, runningStream, type, time) : null;
                return true;
            }
            const transition = LoomContentTransition.text(s.contentTransition, old.placed.string, next.string, reducesMotion);
            if (transition === null) return true;
            const swap = this.swap?.clone() ?? new LoomContentSwap();
            const origin = LoomContentTransition.origin(old.frame, shown.frame);
            swap.replace({ placed: old.placed, origin: new CGPoint(origin.x - this.carried.x, origin.y - this.carried.y) }, transition, time);
            this.swap = swap;
        } else if (!next.matches(old.placed) || reducesMotion) {
            this.roll = null;
        } else if (next.string !== old.placed.string) {
            const from = this.line(old, type), to = this.line(shown, type);
            if (from === null || to === null) {
                this.roll = null;
                return true;
            }
            const roll = this.roll?.clone() ?? new LoomCounterRoll(from);
            roll.change(to, s.counterReversed, time);
            this.roll = roll;
        }
        return true;
    }

    line(text, type) {
        const placed = text.placed, string = placed.string, segments = LoomCounterText.segments(string, text.count ?? string);
        const ends = [0];
        for (const segment of segments) ends.push(ends[ends.length - 1] + utf8Count(segment.text));
        const edges = type.edges(placed.block, ends);
        if (edges === null || edges.length === 0) return null;
        const width = edges[edges.length - 1];
        const origin = text.frame.minX - this.carried.x + placed.origin.x + placed.block.lead(0, placed.width, placed.align);
        return new LoomCounterRoll.Line(segments, edges, width, origin);
    }

    show$_$_$_$turn$at(next, e, images, turn, time) {
        const follows = this.follows(e, turn);
        if (!follows || this.fade?.isRunning(time) === false) this.fade = null;
        if (next.equals(this.face)) return false;
        const face = this.face;
        const transition = follows && face !== null
            ? LoomContentTransition.image(e.style.crossfade, images.kind(face.name), images.kind(next.name), e.style.crossfadesHosted) : null;
        if (transition === null) {
            this.face = next;
            this.fade = null;
            return false;
        }
        if (next.name.length !== 0 && images.loading(next.name)) return false;
        const fade = this.fade?.clone() ?? new LoomContentSwap();
        fade.replace(face.name.length === 0 ? null : face, transition, time);
        this.face = next;
        this.fade = fade;
        return true;
    }
}

export function install() {
    Object.defineProperty(Placed.prototype, 'string', {
        configurable: true,
        get() {
            const text = this.text;
            return text === '\u200b' ? '' : text;
        },
    });
    Object.assign(Placed.prototype, {
        matches(other) {
            const a = this.content, b = other.content;
            if (!(a.spans.length === 1 && b.spans.length === 1 && a.marks.length === 0 && b.marks.length === 0 && a.quotes.length === 0 && b.quotes.length === 0
                && (a.tint === null ? b.tint === null : a.tint.equals(b.tint))
                && a.backgrounds.length === b.backgrounds.length && a.backgrounds.every((g, i) => g.color.equals(b.backgrounds[i].color)))) return false;
            const span = a.spans[0].clone();
            span.text = b.spans[0].text;
            return span.equals(b.spans[0]);
        },
    });
}
