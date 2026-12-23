import { CGAffineTransform, CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { VectorNode, VectorClip, VectorPaint } from '../core/Vector.js';
import { SVGBuilder, SVGError, PathSink, NumberScanner, concat, paintKeyString, trimWSNL } from './SVG.js';

export class SVGMarkers {
    constructor() {
        this.start = null;
        this.mid = null;
        this.end = null;
    }

    get isEmpty() { return this.start === null && this.mid === null && this.end === null; }

    clone() {
        const m = new SVGMarkers();
        m.start = this.start;
        m.mid = this.mid;
        m.end = this.end;
        return m;
    }

    equals(o) { return o instanceof SVGMarkers && this.start === o.start && this.mid === o.mid && this.end === o.end; }
}

export class SVGMarkerDrawing {
    constructor(nodes, placement, angle, reverseStart) {
        this.nodes = nodes;
        this.placement = placement;
        this.angle = angle;
        this.reverseStart = reverseStart;
    }

    transform(vertex, start) {
        const rotation = this.angle ?? (vertex.angle + (this.reverseStart && start ? Math.PI : 0));
        return concat(concat(this.placement, CGAffineTransform.rotation(rotation)), CGAffineTransform.translation(vertex.x, vertex.y));
    }
}

const markerAngleUnits = [['deg', 1], ['grad', 0.9], ['rad', 180 / Math.PI], ['turn', 360]];

const builderMembers = {
    appendLayers(shape, style, marked, joins) {
        const node = shape.clone();
        if (node.strokeWidth === 0) node.stroke = VectorPaint.none;
        const group = this.c.nodes.length;
        const grouped = node.opacity < 1 || (marked && (node.transform >= 0 || node.clip >= 0));
        if (grouped) {
            this.spend();
            const parent = new VectorNode();
            parent.group = true;
            [parent.transform, parent.opacity, parent.clip] = [node.transform, node.opacity, node.clip];
            this.c.nodes.push(parent);
            [node.transform, node.opacity, node.clip] = [-1, 1, -1];
        }
        try {
            const position = marked ? style.markerIndex : 2;
            if (position === 0) this.drawMarkers(style.markers, shape, joins);
            if (position === 1 || (style.strokeFirst && !node.fill.isNone && !node.stroke.isNone)) {
                const stroke = node.clone(), fill = node.clone();
                stroke.fill = VectorPaint.none;
                fill.stroke = VectorPaint.none;
                const [first, last] = style.strokeFirst ? [stroke, fill] : [fill, stroke];
                if (!first.fill.isNone || !first.stroke.isNone) this.appendShape(first);
                if (position === 1) this.drawMarkers(style.markers, shape, joins);
                if (!last.fill.isNone || !last.stroke.isNone) this.appendShape(last);
            } else if (!node.fill.isNone || !node.stroke.isNone || this.boxClipDepth > 0) {
                this.appendShape(node);
            }
            if (marked && position >= 2) this.drawMarkers(style.markers, shape, joins);
        } finally {
            if (grouped) this.closeGroup(group);
        }
    },

    drawMarkers(markers, shape, joins) {
        if (!(this.c.verbs.length <= this.limits.maxPoints * 2)) throw new SVGError('too many path points');
        const vertices = this.c.markerVertices(shape, joins);
        const drawings = new Map();
        const previous = this.markerContext;
        this.markerContext = shape;
        try {
            for (let i = 0; i < vertices.length; i++) {
                const vertex = vertices[i];
                if (i === 0 && markers.start !== null) {
                    this.drawMarker(markers.start, vertex, true, drawings);
                }
                if (i > 0 && i < vertices.length - 1 && markers.mid !== null) {
                    this.drawMarker(markers.mid, vertex, false, drawings);
                }
                if (i === vertices.length - 1 && markers.end !== null) {
                    this.drawMarker(markers.end, vertex, false, drawings);
                }
            }
        } finally {
            this.markerContext = previous;
        }
    },

    drawMarker(target, vertex, start, drawings) {
        this.spendVisit();
        const id = target;
        const index = this.c.nodes.length;
        let drawing;
        if (drawings.has(id)) {
            const cached = drawings.get(id);
            if (cached === null) return;
            drawing = cached;
            const offset = index - drawing.nodes.lowerBound;
            for (let original = drawing.nodes.lowerBound; original < drawing.nodes.upperBound; original++) {
                this.spend();
                const copy = this.c.nodes[original].clone();
                copy.end += offset;
                this.c.nodes.push(copy);
            }
        } else {
            const made = this.markerDrawing(target);
            drawings.set(id, made);
            if (made === null) return;
            drawing = made;
        }
        const transform = drawing.transform(vertex, start);
        const placement = this.addTransform(transform);
        if (!(placement >= 0 || transform.isIdentity)) throw new SVGError('bad marker transform');
        this.c.nodes[index].transform = placement;
    },

    markerDrawing(target) {
        const id = target;
        if (this.expanding.has(id)) { this.warn('a marker cycle is ignored'); return null; }
        if (!(this.useDepth < this.limits.maxUseDepth)) throw new SVGError(`marker nested deeper than ${this.limits.maxUseDepth}`);
        const p = this.props(target);
        const lengthOf = (key, axis) => { const v = p.get(key); return v === undefined ? null : this.length(v, axis); };
        const width = lengthOf('markerWidth', 0) ?? 3;
        const height = lengthOf('markerHeight', 1) ?? 3;
        const scale = p.get('markerUnits') === 'userSpaceOnUse' ? 1 : (this.markerContext?.strokeWidth ?? 1);
        if (!(scale > 0 && width > 0 && height > 0)) return null;

        const outer = this.viewport;
        this.expanding.add(id);
        this.useDepth += 1;
        try {
            const size = new CGSize(width, height);
            const box = SVGBuilder.numbers(p.get('viewBox') ?? '');
            let fit = CGAffineTransform.identity;
            this.viewport = size;
            if (box.length === 4) {
                if (!(box[2] > 0 && box[3] > 0)) return null;
                const bounds = new CGRect(box[0], box[1], box[2], box[3]);
                const [align, slice] = SVGBuilder.aspect(p.get('preserveAspectRatio') ?? null);
                fit = SVGBuilder.fit(bounds, size, align, slice);
                if (![fit.a, fit.d, fit.tx, fit.ty].every(v => Math.abs(v) < 1e7)) throw new SVGError('bad marker viewBox');
                this.viewport = new CGSize(bounds.width, bounds.height);
            }
            const ref = new CGPoint(this.markerReference(p.get('refX') ?? null, 0), this.markerReference(p.get('refY') ?? null, 1)).applying(fit);
            const placement = concat(CGAffineTransform.translation(-ref.x, -ref.y), CGAffineTransform.scale(scale, scale));
            const index = this.c.nodes.length;
            this.spend();
            const group = new VectorNode();
            group.group = true;
            this.c.nodes.push(group);
            const style = this.inheritedStyle(target);
            for (const child of target.children) this.element(child, false, style, fit);
            this.closeGroup(index);
            if (!(index < this.c.nodes.length)) return null;
            if (p.get('overflow') !== 'visible') {
                const key = paintKeyString(id, size.width, size.height, 0);
                if (!this.clipIndex.has(key)) this.clipIndex.set(key, this.rectangleClip(new CGRect(0, 0, size.width, size.height)));
                this.c.nodes[index].clip = this.clipIndex.get(key) ?? -1;
            }
            const orient = trimWSNL(p.get('orient') ?? '0');
            const reverse = orient === 'auto-start-reverse';
            const angle = reverse || orient === 'auto' ? null : SVGBuilder.markerAngle(orient);
            return new SVGMarkerDrawing({ lowerBound: index, upperBound: this.c.nodes.length }, placement, angle, reverse);
        } finally {
            this.expanding.delete(id);
            this.useDepth -= 1;
            this.viewport = outer;
        }
    },

    markerReference(value, axis) {
        if (value === null) return 0;
        const keywords = axis === 0 ? ['left', 'center', 'right'] : ['top', 'center', 'bottom'];
        const index = keywords.indexOf(value);
        if (index >= 0) {
            return index * (axis === 0 ? this.viewport.width : this.viewport.height) / 2;
        }
        return this.length(value, axis) ?? 0;
    },

    rectangleClip(bounds, transform = -1) {
        this.spend();
        const rectangle = new PathSink([], []);
        rectangle.rect(bounds.minX, bounds.minY, bounds.width, bounds.height, 0, 0);
        const clip = new VectorClip();
        clip.transform = transform;
        const shape = new VectorNode();
        clip.start = this.c.clipNodes.length;
        clip.end = clip.start + 1;
        shape.end = clip.end;
        shape.verbStart = this.c.verbs.length;
        shape.verbCount = rectangle.verbs.length;
        shape.pointStart = this.c.points.length;
        for (const v of rectangle.points) this.c.points.push(v);
        for (const v of rectangle.verbs) this.c.verbs.push(v);
        this.c.clipNodes.push(shape);
        return this.addClip(clip);
    },
};

function markerAngle(value) {
    const scanner = new NumberScanner(value);
    const number = scanner.number();
    if (number === null) return 0;
    const factor = scanner.unit(markerAngleUnits);
    const angle = number * factor * Math.PI / 180;
    return scanner.atEnd && Number.isFinite(angle) ? angle : 0;
}

export function install() {
    Object.assign(SVGBuilder.prototype, builderMembers);
    SVGBuilder.markerAngle = markerAngle;
}
