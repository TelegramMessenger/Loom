import { CGRect } from '../core/geometry.js';
import { VectorVerb } from '../core/Vector.js';
import { MetalGlassPathSDF } from '../core/MetalGlassPathSDF.js';
import { GlassProgramOutline } from '../core/GlassProgramBuilder.js';

const glassBox = r => [r.minX, r.minY, r.width, r.height];

function rawSteps(content, node) {
    const raw = [];
    content.steps(node, (verb, points) => raw.push([verb, [...points].map(p => ({ x: p.x, y: p.y }))]));
    return raw;
}

function sameStep(a, b) {
    if (a.$ !== b.$) return false;
    const same = (x, y) => x === y || (x != null && y != null && x.length === y.length && x.every((v, i) => v === y[i]));
    return same(a._0, b._0) && same(a._1, b._1) && same(a._2, b._2);
}

export class GlassPath {
    constructor(steps, box) {
        this.steps = steps;
        this.box = box;
    }

    static init$_$_$into$frame(content, node, rect, frame = null) {
        let raw = rawSteps(content, node);
        const source = GlassPath.bounds(raw);
        if (source === null || !(source.width > 0 && source.height > 0 && rect.width > 0 && rect.height > 0)) return null;
        const k = Math.min(rect.width / source.width, rect.height / source.height);
        const dx = rect.minX + (rect.width - source.width * k) / 2 - source.minX * k;
        const dy = rect.minY + (rect.height - source.height * k) / 2 - source.minY * k;
        let visible;
        if (frame != null) {
            raw = rawSteps(frame.content, frame.node);
            const bounds = GlassPath.bounds(raw);
            if (bounds === null) return null;
            visible = bounds;
        } else {
            visible = source;
        }
        const Step = MetalGlassPathSDF.Step;
        const steps = raw.map(([verb, points]) => {
            const p = points.map(q => [q.x * k + dx, q.y * k + dy]);
            switch (verb) {
                case VectorVerb.move: return Step.move(p[0]);
                case VectorVerb.line: return Step.line(p[0]);
                case VectorVerb.quad: return Step.quad(p[0], p[1]);
                case VectorVerb.cubic: return Step.cubic(p[0], p[1], p[2]);
                default: return Step.close;
            }
        });
        return new GlassPath(steps, new CGRect(visible.minX * k + dx, visible.minY * k + dy, visible.width * k, visible.height * k));
    }

    clone() { return new GlassPath(this.steps.slice(), this.box); }

    equals(o) {
        return o instanceof GlassPath && this.box.equals(o.box) && this.steps.length === o.steps.length && this.steps.every((s, i) => sameStep(s, o.steps[i]));
    }

    static flatten(raw, pieces) {
        const rings = [];
        let ring = [], last = { x: 0.0, y: 0.0 }, start = last;
        const finish = () => {
            if (ring.length > 1) rings.push(ring);
            ring = [];
        };
        for (const [verb, p] of raw) {
            switch (verb) {
                case VectorVerb.move:
                    finish();
                    start = p[0];
                    ring = [p[0]];
                    last = p[0];
                    break;
                case VectorVerb.line:
                    if (ring.length === 0) ring = [last];
                    ring.push(p[0]);
                    last = p[0];
                    break;
                case VectorVerb.quad: case VectorVerb.cubic: {
                    if (ring.length === 0) ring = [last];
                    const from = last;
                    for (let i = 1; i <= pieces; i++) {
                        const t = i / pieces, u = 1 - t;
                        if (verb === VectorVerb.quad) {
                            ring.push({ x: u * u * from.x + 2 * u * t * p[0].x + t * t * p[1].x, y: u * u * from.y + 2 * u * t * p[0].y + t * t * p[1].y });
                        } else {
                            ring.push({
                                x: u * u * u * from.x + 3 * u * u * t * p[0].x + 3 * u * t * t * p[1].x + t * t * t * p[2].x,
                                y: u * u * u * from.y + 3 * u * u * t * p[0].y + 3 * u * t * t * p[1].y + t * t * t * p[2].y,
                            });
                        }
                    }
                    last = p[p.length - 1];
                    break;
                }
                default:
                    finish();
                    last = start;
            }
        }
        finish();
        return rings;
    }

    static bounds(raw) {
        const points = GlassPath.flatten(raw, 256).flat();
        if (points.length === 0) return null;
        let lowX = points[0].x, lowY = points[0].y, highX = lowX, highY = lowY;
        for (const p of points) {
            lowX = Math.min(lowX, p.x);
            lowY = Math.min(lowY, p.y);
            highX = Math.max(highX, p.x);
            highY = Math.max(highY, p.y);
        }
        return new CGRect(lowX, lowY, highX - lowX, highY - lowY);
    }

    get raw() {
        const p = v => ({ x: v[0], y: v[1] });
        return this.steps.map(step => {
            switch (step.$) {
                case 'move': return [VectorVerb.move, [p(step._0)]];
                case 'line': return [VectorVerb.line, [p(step._0)]];
                case 'quad': return [VectorVerb.quad, [p(step._0), p(step._1)]];
                case 'cubic': return [VectorVerb.cubic, [p(step._0), p(step._1), p(step._2)]];
                default: return [VectorVerb.close, []];
            }
        });
    }

    outline(rect, origin, scale) {
        const move = v => [v[0] - origin.x, v[1] - origin.y];
        const Step = MetalGlassPathSDF.Step;
        const moved = this.steps.map(step => {
            switch (step.$) {
                case 'move': return Step.move(move(step._0));
                case 'line': return Step.line(move(step._0));
                case 'quad': return Step.quad(move(step._0), move(step._1));
                case 'cubic': return Step.cubic(move(step._0), move(step._1), move(step._2));
                default: return Step.close;
            }
        });
        const rings = GlassPath.flatten(this.raw, 24);
        return new GlassProgramOutline(moved, glassBox(this.box.offsetBy(-origin.x, -origin.y)), glassBox(rect.offsetBy(-origin.x, -origin.y)),
            (width, height) => GlassPath.coverage(rings, rect, scale, width, height));
    }

    static coverage(rings, rect, scale, width, height) {
        if (!(width > 0 && height > 0 && width <= 4096 && height <= 4096)) return null;
        const samples = 4;
        const out = new Array(width * height).fill(0);
        const row = new Array(width).fill(0);
        for (let j = 0; j < height; j++) {
            row.fill(0);
            for (let s = 0; s < samples; s++) {
                const y = rect.maxY - (j + (s + 0.5) / samples) / scale;
                const crossings = [];
                for (const ring of rings) {
                    for (let i = 0; i < ring.length; i++) {
                        const a = ring[i], b = ring[(i + 1) % ring.length];
                        if ((a.y <= y) === (b.y <= y)) continue;
                        crossings.push({ x: (a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) - rect.minX) * scale, turn: b.y > a.y ? 1 : -1 });
                    }
                }
                crossings.sort((p, q) => p.x - q.x);
                let winding = 0;
                for (let k = 0; k < crossings.length - 1; k++) {
                    winding += crossings[k].turn;
                    if (winding === 0) continue;
                    const from = Math.max(0, crossings[k].x), to = Math.min(width, crossings[k + 1].x);
                    if (!(to > from)) continue;
                    const stop = Math.min(width, Math.trunc(Math.ceil(to)));
                    for (let i = Math.trunc(from); i < stop; i++) row[i] += Math.max(0, Math.min(i + 1, to) - Math.max(i, from));
                }
            }
            for (let i = 0; i < width; i++) out[j * width + i] = Math.max(0, Math.min(255, Math.round(row[i] * 255 / samples)));
        }
        return out;
    }
}
