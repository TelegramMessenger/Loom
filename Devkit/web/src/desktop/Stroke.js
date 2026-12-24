import { VectorContent, VectorVerb } from '../core/Vector.js';
import { VectorStepPoints } from '../core/VectorSteps.js';

export function stepPoints(p) {
    if (Array.isArray(p)) return p;
    const count = p.count ?? p.endIndex ?? p.length;
    if (typeof p.at === 'function' && typeof count === 'number') {
        const out = [];
        for (let i = 0; i < count; i++) out.push(p.at(i));
        return out;
    }
    if (typeof p.subscript === 'function' && typeof count === 'number') {
        const out = [];
        for (let i = 0; i < count; i++) out.push(p.subscript(i));
        return out;
    }
    const s = p.scalars, out = [];
    for (let i = 0; i + 1 < s.length; i += 2) out.push({ x: s[i], y: s[i + 1] });
    return out;
}

function coreSteps(c, node, visit) {
    return (c.steps$_$_ ?? c.steps).call(c, node, visit);
}

export class StrokePoint {
    constructor(x = 0, y = 0) { this.x = x; this.y = y; }
    static get zero() { return new StrokePoint(0, 0); }
    plus(o) { return new StrokePoint(this.x + o.x, this.y + o.y); }
    minus(o) { return new StrokePoint(this.x - o.x, this.y - o.y); }
    times(k) { return new StrokePoint(this.x * k, this.y * k); }
}

export class StrokeEdge {
    constructor(start, end, controls = null) {
        this.start = start;
        this.end = end;
        this.controls = controls;
    }

    split(t) {
        const mix = (a, b) => a.plus(b.minus(a).times(t));
        if (this.controls === null) {
            const p = mix(this.start, this.end);
            return [new StrokeEdge(this.start, p), new StrokeEdge(p, this.end)];
        }
        const [a, b] = this.controls;
        const l = mix(this.start, a), m = mix(a, b), r = mix(b, this.end);
        const u = mix(l, m), v = mix(m, r);
        const p = mix(u, v);
        return [new StrokeEdge(this.start, p, [l, u]), new StrokeEdge(p, this.end, [v, r])];
    }

    length(depth = 0) {
        const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
        const chord = distance(this.start, this.end);
        if (this.controls === null) return chord;
        const [a, b] = this.controls;
        const polygon = distance(this.start, a) + distance(a, b) + distance(b, this.end);
        if (depth === 10 || polygon - chord <= polygon * 0.0001) return (polygon + chord) / 2;
        const [left, right] = this.split(0.5);
        return left.length(depth + 1) + right.length(depth + 1);
    }

    parameter(distance, length) {
        if (distance <= 0) return 0;
        if (distance >= length) return 1;
        if (this.controls === null) return distance / length;
        let curve = this, remaining = distance, t = 0.0, step = 1.0;
        for (let i = 0; i < 18; i++) {
            step /= 2;
            const [left, right] = curve.split(0.5);
            const first = left.length();
            if (remaining < first) {
                curve = left;
            } else {
                remaining -= first;
                curve = right;
                t += step;
            }
        }
        return t + step / 2;
    }
}

export class StrokeDash {
    constructor(lengths, index, remaining) {
        this.lengths = lengths;
        this.index = index;
        this.remaining = remaining;
    }

    clone() { return new StrokeDash(this.lengths, this.index, this.remaining); }

    get draws() { return this.index % 2 === 0; }

    static init$_$phase$scale(pattern, phase, scale) {
        if (!(phase !== 0 && Number.isFinite(phase) && Number.isFinite(scale) && scale > 0 && pattern.length > 0)) return null;
        const base = pattern.slice(0, 32).map(x => Math.max(0, x) * scale);
        const lengths = base.length % 2 === 0 ? base : base.concat(base);
        let cycle = 0;
        for (const x of lengths) cycle += x;
        if (!(Number.isFinite(cycle) && cycle > 0)) return null;
        let offset = (phase * scale) % cycle;
        if (!(Number.isFinite(offset) && offset !== 0)) return null;
        if (offset < 0) offset += cycle;
        const dash = new StrokeDash(lengths, 0, lengths[0]);
        while (offset >= dash.remaining) {
            offset -= dash.remaining;
            dash.advance();
        }
        dash.remaining -= offset;
        return dash;
    }

    advance() {
        do {
            this.index = (this.index + 1) % this.lengths.length;
            this.remaining = this.lengths[this.index];
        } while (this.remaining === 0);
    }

    consume(distance) {
        if (distance >= this.remaining) this.advance();
        else this.remaining -= distance;
    }
}

function ulp(x) {
    x = Math.abs(x);
    if (!Number.isFinite(x)) return NaN;
    if (x < 2.2250738585072014e-308) return 5e-324;
    let e = Math.floor(Math.log2(x));
    if (2 ** e > x) e--;
    if (2 ** (e + 1) <= x) e++;
    return 2 ** (e - 52);
}

const contentMembers = {
    steps$_$stroke$dash$_(node, stroke, dash, visit) {
        const start = stroke?.start ?? 0, end = stroke?.end ?? 1;
        if (!(start < end)) return true;
        if (start === 0 && end === 1 && dash === null) {
            coreSteps(this, node, visit);
            return true;
        }

        const edges = [];
        let last = StrokePoint.zero, first = last, move = true, total = 0.0;
        coreSteps(this, node, (verb, raw) => {
            const points = stepPoints(raw);
            const point = i => new StrokePoint(points[i].x, points[i].y);
            let edge;
            switch (verb) {
                case VectorVerb.move:
                    first = point(0);
                    last = first;
                    move = true;
                    return;
                case VectorVerb.line:
                    edge = new StrokeEdge(last, point(0));
                    break;
                case VectorVerb.quad: {
                    const a = last.plus(point(0).minus(last).times(2.0 / 3.0));
                    const b = point(1).plus(point(0).minus(point(1)).times(2.0 / 3.0));
                    edge = new StrokeEdge(last, point(1), [a, b]);
                    break;
                }
                case VectorVerb.cubic:
                    edge = new StrokeEdge(last, point(2), [point(0), point(1)]);
                    break;
                case VectorVerb.close:
                    edge = new StrokeEdge(last, first);
                    break;
            }
            last = edge.end;
            const length = edge.length();
            if (!(length > 0 || (verb === VectorVerb.close && !move))) return;
            total += length;
            edges.push({ edge, length, move, close: verb === VectorVerb.close });
            move = verb === VectorVerb.close;
        });

        let scalars = [];
        const append = point => {
            scalars.push(Math.fround(point.x));
            scalars.push(Math.fround(point.y));
        };
        const emit = verb => {
            visit(verb, new VectorStepPoints(scalars));
            scalars = [];
        };

        const draw = (edge, length, offset, lower, upper, move) => {
            const t0 = lower > offset ? edge.parameter(lower - offset, length) : 0;
            const t1 = upper < offset + length ? edge.parameter(upper - offset, length) : 1;
            let part = t1 < 1 ? edge.split(t1)[0] : edge;
            if (t0 > 0) part = part.split(t0 / t1)[1];
            if (move) {
                append(part.start);
                emit(VectorVerb.move);
            }
            if (part.controls !== null) {
                append(part.controls[0]);
                append(part.controls[1]);
            }
            append(part.end);
            emit(part.controls === null ? VectorVerb.line : VectorVerb.cubic);
        };

        let cursor = dash;
        let needsMove = true;
        let budget = 32768;
        let lower = total * start, upper = total * end;
        let offset = 0.0, contourStart = 0.0;
        for (const { edge, length, move: moved, close } of edges) {
            if (moved) {
                contourStart = offset;
                cursor = dash;
                needsMove = true;
            }
            const next = offset + length;
            if (Math.abs(lower - next) <= 4 * ulp(next)) lower = next;
            if (Math.abs(upper - next) <= 4 * ulp(next)) upper = next;
            if (dash === null && close && contourStart >= lower && next <= upper) {
                emit(VectorVerb.close);
            } else if (next > lower && offset < upper && length > 0) {
                if (cursor !== null) {
                    const pattern = cursor.clone();
                    let position = Math.max(offset, lower);
                    const limit = Math.min(next, upper);
                    while (position < limit) {
                        const amount = Math.min(pattern.remaining, limit - position);
                        const stop = position + amount;
                        if (!(budget > 0 && stop > position)) return false;
                        budget -= 1;
                        if (pattern.draws) draw(edge, length, offset, position, stop, needsMove);
                        needsMove = !pattern.draws;
                        pattern.consume(amount);
                        position = stop;
                    }
                    cursor = pattern;
                } else {
                    draw(edge, length, offset, lower, upper, moved || offset <= lower);
                }
            }
            offset = next;
            if (offset > upper) break;
        }
        return true;
    },
};

export function install() {
    Object.assign(VectorContent.prototype, contentMembers);
}
