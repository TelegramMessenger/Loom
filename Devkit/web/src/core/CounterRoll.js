import { eq } from './swift.js';
import { LoomAnimationTiming } from '../coreanimation/Timing.js';
import { LoomContentPose } from './ContentTransition.js';
import { LoomCounterText } from './CounterText.js';

function smax(x, y) { return y >= x ? y : x; }

export class LoomCounterRollLine {
    constructor(segments, edges, width, origin) {
        this.segments = segments;
        this.offsets = edges.slice(0, edges.length - 1);
        this.advances = [];
        for (let i = 0; i + 1 < edges.length; i++) this.advances.push(edges[i + 1] - edges[i]);
        this.width = width;
        this.origin = origin;
    }

    static init$segments$edges$width$origin(segments, edges, width, origin) {
        if (edges.length !== segments.length + 1) return null;
        return new LoomCounterRollLine(segments, edges, width, origin);
    }

    clone() { return this; }
    equals(o) {
        return o instanceof LoomCounterRollLine && eq(this.segments, o.segments) && eq(this.offsets, o.offsets) &&
            eq(this.advances, o.advances) && this.width === o.width && this.origin === o.origin;
    }
}

export class LoomCounterRollGlyph {
    constructor(text, x, advance, pose) {
        this.text = text;
        this.x = x;
        this.advance = advance;
        this.pose = pose;
    }
}

class Slide {
    constructor(distance, start) { this.distance = distance; this.start = start; }
}

class Piece {
    constructor(segment, x, advance) {
        this.segment = segment;
        this.x = x;
        this.advance = advance;
        this.slides = [];
        this.from = LoomContentPose.rest;
        this.to = LoomContentPose.rest;
        this.start = -Infinity;
    }

    clone() {
        const c = new Piece(this.segment, this.x, this.advance);
        c.slides = this.slides.slice();
        c.from = this.from;
        c.to = this.to;
        c.start = this.start;
        return c;
    }
}

let timingCache = null;

export class LoomCounterRoll {
    static get Line() { return LoomCounterRollLine; }
    static get Glyph() { return LoomCounterRollGlyph; }

    static get timing() { return timingCache ??= new LoomAnimationTiming(LoomAnimationTiming.Kind.bezier(0.3, 0, 0.2, 1), 0.42, 0); }
    static get travel() { return 0.6; }
    static get minScale() { return 0.3; }

    constructor(line) {
        this.line = line;
        this.current = line.segments.map((_, i) => LoomCounterRoll.piece(line, i));
        this.outgoing = [];
        this.slides = [];
        this.end = -Infinity;
    }

    clone() {
        const c = Object.create(LoomCounterRoll.prototype);
        c.line = this.line;
        c.current = this.current.slice();
        c.outgoing = this.outgoing.slice();
        c.slides = this.slides.slice();
        c.end = this.end;
        return c;
    }

    isRunning(time) { return time < this.end; }

    glyphs(time) {
        const shift = LoomCounterRoll.shift(this.slides, time);
        const gone = this.outgoing.filter(p => LoomCounterRoll.moves(p, time));
        return gone.concat(this.current).map(piece => new LoomCounterRollGlyph(piece.segment.text,
            piece.x + LoomCounterRoll.shift(piece.slides, time) + shift, piece.advance, LoomCounterRoll.pose$_$_(piece, time)));
    }

    change(next, reversed, time) {
        if (this.current.length === 0) {
            this.current = next.segments.map((_, i) => LoomCounterRoll.piece(next, i));
            this.line = next;
            return;
        }
        this.outgoing = this.outgoing.filter(p => LoomCounterRoll.moves(p, time));
        this.slides = this.slides.filter(s => LoomCounterRoll.runs(s.start, time));
        const dx = this.line.origin - next.origin;
        if (dx !== 0 && Math.abs(dx) <= smax(this.line.width, next.width)) this.slides.push(new Slide(dx, time));
        const match = new LoomCounterText.Match(this.current.map(p => p.segment.text), next.segments.map(s => s.text));
        const grows = LoomCounterText.isNondecreasing(this.line.segments, next.segments);
        const direction = grows !== reversed ? 1.0 : -1.0;
        const old = this.current;
        for (const i of match.removed) this.leave(old[i], direction, time);
        this.current = next.segments.map((_, j) => {
            const fresh = LoomCounterRoll.piece(next, j);
            const kept = match.kept$_(j);
            if (kept !== null) return LoomCounterRoll.moved(old[kept], fresh, time);
            let returning = this.outgoing.findIndex(p => p.segment.equals(fresh.segment) && Math.abs(p.x - fresh.x) < 0.01 && LoomCounterRoll.moves(p, time));
            if (returning < 0) returning = null;
            const replaced = match.replaced$_(j);
            if (replaced !== null) {
                if (returning === null && LoomCounterRoll.moves(old[replaced], time)) return LoomCounterRoll.moved(old[replaced], fresh, time);
                this.leave(LoomCounterRoll.moved(old[replaced], fresh, time, true), direction, time);
            }
            if (returning !== null) return LoomCounterRoll.animated(this.outgoing.splice(returning, 1)[0], LoomContentPose.rest, time);
            const entering = fresh;
            entering.from = LoomCounterRoll.pose$_(direction);
            entering.start = time;
            return entering;
        });
        this.line = next;
        this.end = time + LoomCounterRoll.timing.duration;
    }

    leave(piece, direction, time) {
        this.outgoing.push(LoomCounterRoll.animated(piece, LoomCounterRoll.pose$_(-direction), time));
    }

    static piece(line, i) {
        return new Piece(line.segments[i], line.offsets[i], line.advances[i]);
    }

    static moved(source, next, time, keepsText = false) {
        const piece = source.clone();
        const centre = piece.x + piece.advance / 2;
        if (!keepsText) { piece.segment = next.segment; piece.advance = next.advance; }
        piece.x = next.x + (next.advance - piece.advance) / 2;
        piece.slides = piece.slides.filter(s => LoomCounterRoll.runs(s.start, time));
        const distance = centre - (piece.x + piece.advance / 2);
        if (distance !== 0) piece.slides.push(new Slide(distance, time));
        return piece;
    }

    static animated(source, pose, time) {
        const piece = source.clone();
        piece.from = LoomCounterRoll.pose$_$_(piece, time);
        piece.to = pose;
        piece.start = time;
        return piece;
    }

    static pose$_(distance) {
        return new LoomContentPose(distance * LoomCounterRoll.travel, LoomCounterRoll.minScale, 0);
    }

    static pose$_$_(piece, time) {
        return piece.from.mixed(piece.to, LoomCounterRoll.timing.progress(time - piece.start));
    }

    static shift(slides, time) {
        let sum = 0;
        for (const s of slides) sum = sum + s.distance * (1 - LoomCounterRoll.timing.progress(time - s.start));
        return sum;
    }

    static moves(piece, time) { return LoomCounterRoll.runs(piece.start, time); }

    static runs(start, time) { return time < start + LoomCounterRoll.timing.duration; }
}
