import { CGPoint, CGRect } from './geometry.js';
import { utf8Count, eq, Range } from './swift.js';
import { LoomAnimationTiming, LoomAnimationTimingKind } from '../coreanimation/Timing.js';
import { TextMorphDiff, TextMorphDiffKind } from './TextMorphDiff.js';
import { TextMorphTiming, TextMorphGlyph, TextMorphGlyphPlan } from './TextMorphGlyphPlan.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomTextMorphLetter {
    constructor(bytes, units) {
        this.bytes = bytes;
        this.units = units;
    }
    clone() { return this; }
    equals(o) {
        return o instanceof LoomTextMorphLetter && this.bytes.lowerBound === o.bytes.lowerBound && this.bytes.upperBound === o.bytes.upperBound
            && this.units.lowerBound === o.units.lowerBound && this.units.upperBound === o.units.upperBound;
    }
    hash() { return ((this.bytes.lowerBound * 31 + this.bytes.upperBound) * 31 + this.units.lowerBound) >>> 0; }
}

export class LoomTextMorphText {
    constructor(string) {
        this.letters = [];
        this.glyphs = [];
        this.string = string;
    }

    clone() {
        const c = new LoomTextMorphText(this.string);
        c.letters = this.letters.slice();
        c.glyphs = this.glyphs.slice();
        return c;
    }

    add(letter, line, frame, baseline, style) {
        this.letters.push(letter);
        this.glyphs.push(new TextMorphGlyph(letter.units.lowerBound, line, new CGPoint(frame.minX, baseline), frame, CGRect.zero, style));
    }

    center(letter) {
        const frame = this.glyphs[letter].frame;
        return new CGPoint(frame.midX, frame.midY);
    }

    get lines() { return (this.glyphs.length > 0 ? this.glyphs[this.glyphs.length - 1].line : 0) + 1; }
}

export class LoomTextMorphPose {
    constructor(x = 0, y = 0, scale = 1, opacity = 1) {
        this.x = x;
        this.y = y;
        this.scale = scale;
        this.opacity = opacity;
    }
    static get rest() { return new LoomTextMorphPose(); }
    clone() { return new LoomTextMorphPose(this.x, this.y, this.scale, this.opacity); }
    equals(o) { return o instanceof LoomTextMorphPose && this.x === o.x && this.y === o.y && this.scale === o.scale && this.opacity === o.opacity; }

    mixed(other, move, fade) {
        return new LoomTextMorphPose(this.x + (other.x - this.x) * move, this.y + (other.y - this.y) * move, this.scale + (other.scale - this.scale) * move,
            this.opacity + (other.opacity - this.opacity) * fade);
    }
}

export class LoomTextMorphStep {
    constructor(letter, isNew, pose) {
        this.letter = letter;
        this.isNew = isNew;
        this.pose = pose;
    }
    clone() { return this; }
    equals(o) { return o instanceof LoomTextMorphStep && this.letter === o.letter && this.isNew === o.isNew && this.pose.equals(o.pose); }
}

class Track {
    constructor(letter, isNew, from, to, move, fade) {
        this.letter = letter;
        this.isNew = isNew;
        this.from = from;
        this.to = to;
        this.move = move;
        this.fade = fade;
    }
    pose(seconds) { return this.from.mixed(this.to, this.move.progress(seconds), this.fade.progress(seconds)); }
}

export class LoomTextMorph {
    static Letter = LoomTextMorphLetter;
    static Text = LoomTextMorphText;
    static Pose = LoomTextMorphPose;
    static Step = LoomTextMorphStep;

    static get maxLetters() { return 600; }

    constructor(old, next, tracks, start, duration) {
        this.old = old;
        this.new = next;
        this.tracks = tracks;
        this.start = start;
        this.duration = duration;
    }

    clone() { return this; }

    static init$from$to$sameInk$shift$curve$interrupting$at(old, next, sameInk, shift, curve, running = null, time) {
        if (!(old.glyphs.length > 0 && next.glyphs.length > 0 && old.glyphs.length + next.glyphs.length <= LoomTextMorph.maxLetters)) return null;
        const timing = new TextMorphTiming(curve), lines = smax(old.lines, next.lines);
        const plan = new TextMorphGlyphPlan(old.glyphs, next.glyphs, TextMorphDiff.pairs(old.string, next.string), sameInk, shift, timing, lines);
        const shown = old.glyphs.map(() => LoomTextMorphPose.rest);
        if (running !== null && running.isRunning(time) && eq(running.new.letters, old.letters)) {
            for (const step of running.steps(time)) if (step.isNew) shown[step.letter] = step.pose;
        }
        const ease = (seconds, delay = 0) => new LoomAnimationTiming(LoomAnimationTimingKind.bezier(0.22, 1, 0.36, 1), seconds, delay);
        const fade = (seconds, delay = 0) => new LoomAnimationTiming(LoomAnimationTimingKind.timing('easeOut'), seconds, delay);
        const move = curve ?? ease(timing.duration);
        const P = LoomTextMorphPose;
        const ghosts = [], moved = [], leaving = [], entering = [];
        for (const step of plan.moves) {
            const known = shown[step.old], target = next.center(step.new), left = old.center(step.old);
            const from = new P(step.from.x - target.x + known.x, step.from.y - target.y + known.y, known.scale, step.ghost === null ? known.opacity : 0);
            moved.push(new Track(step.new, true, from, P.rest, move, fade(timing.duration)));
            const ghost = step.ghost;
            if (ghost === null) continue;
            ghosts.push(new Track(step.old, false,
                new P(ghost.from.x - left.x + known.x, ghost.from.y - left.y + known.y, known.scale, known.opacity),
                new P(ghost.to.x - left.x, ghost.to.y - left.y, 1, 0), move, fade(timing.duration)));
        }
        for (const step of plan.removed) {
            const from = shown[step.glyph].clone();
            from.x += shift.x;
            from.y += shift.y;
            leaving.push(new Track(step.glyph, false, from, new P(from.x, from.y - 2, 0.82, 0), ease(timing.fadeOut, step.delay), fade(timing.fadeOut, step.delay)));
        }
        for (const step of plan.inserted) {
            entering.push(new Track(step.glyph, true, new P(0, 3, 0.88, 0), P.rest, ease(timing.fadeIn, step.delay), fade(timing.fadeIn, step.delay)));
        }
        const duration = smax(smax(timing.settle, plan.insertionEnd), plan.removed.length === 0 ? 0 : plan.removalEnd);
        return new LoomTextMorph(old, next, [...leaving, ...ghosts, ...moved, ...entering], time, duration);
    }

    static letters(string) {
        let bytes = 0;
        const out = [];
        for (const grapheme of TextMorphDiff.graphemes(string)) {
            const start = bytes;
            bytes += utf8Count(grapheme.text);
            if (grapheme.kind === TextMorphDiffKind.space) continue;
            out.push(new LoomTextMorphLetter(new Range(start, bytes), new Range(grapheme.location, grapheme.location + grapheme.text.length)));
        }
        return out;
    }

    isRunning(time) { return time < this.start + this.duration; }

    steps(time) {
        const out = [];
        for (const track of this.tracks) {
            const pose = track.pose(time - this.start);
            if (pose.opacity > 0) out.push(new LoomTextMorphStep(track.letter, track.isNew, pose));
        }
        return out;
    }
}
