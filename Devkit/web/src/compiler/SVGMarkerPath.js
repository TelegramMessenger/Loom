import { VectorContent, VectorVerb } from '../core/Vector.js';

export class SVGMarkerVertex {
    constructor(x, y, angle) {
        this.x = x;
        this.y = y;
        this.angle = angle;
    }

    clone() { return new SVGMarkerVertex(this.x, this.y, this.angle); }

    equals(o) { return o instanceof SVGMarkerVertex && this.x === o.x && this.y === o.y && this.angle === o.angle; }
}

export function vectorSteps(content, node, visit) {
    const verbs = content.verbs, points = content.points;
    let next = node.pointStart;
    for (let i = node.verbStart; i < node.verbStart + node.verbCount; i++) {
        if (!(i >= 0 && i < verbs.length)) return;
        const verb = VectorVerb.fromRaw(verbs[i]);
        if (verb === null || verb === undefined) return;
        const end = next + verb.pointCount * 2;
        if (!(end <= points.length)) return;
        const list = [];
        for (let k = next; k < end; k += 2) list.push({ x: points[k], y: points[k + 1] });
        visit(verb, list);
        next = end;
    }
}

function markerBisector(incoming, outgoing) {
    const mid = (incoming + outgoing) / 2;
    if (Math.abs(outgoing - incoming) <= Math.PI) return mid;
    return mid > 0 ? mid - Math.PI : mid + Math.PI;
}

const contentMembers = {
    markerVertices(node, skipping) {
        const vertices = [];
        let index = node.verbStart, subpath = 0, pending = 0;
        let current = { x: 0.0, y: 0.0 };
        let departure = null;
        let arrival = 0.0;

        const advance = point => {
            if (point.x === current.x && point.y === current.y) return;
            arrival = Math.atan2(point.y - current.y, point.x - current.x);
            if (departure === null) departure = arrival;
            current = point;
        };

        vectorSteps(this, node, (verb, points) => {
            try {
                if (verb === VectorVerb.move || subpath === vertices.length) {
                    if (verb === VectorVerb.move) current = points[0];
                    subpath = vertices.length;
                    pending = subpath;
                    arrival = 0;
                    vertices.push(new SVGMarkerVertex(current.x, current.y, 0));
                    if (verb === VectorVerb.move) return;
                }

                if (verb === VectorVerb.close) {
                    advance({ x: vertices[subpath].x, y: vertices[subpath].y });
                } else {
                    for (const point of points) advance(point);
                }
                if (skipping.has(index)) return;

                if (departure !== null) {
                    const last = vertices.length - 1;
                    const incoming = pending === subpath ? departure : vertices[pending].angle;
                    const mid = markerBisector(incoming, departure);
                    for (let i = pending; i <= last; i++) vertices[i].angle = mid;
                    if (pending < last) {
                        vertices[pending].angle = incoming;
                        vertices[last].angle = departure;
                    }
                    pending = vertices.length;
                }
                departure = null;
                vertices.push(new SVGMarkerVertex(current.x, current.y, arrival));
                if (verb === VectorVerb.close) {
                    const join = markerBisector(arrival, vertices[subpath].angle);
                    vertices[subpath].angle = join;
                    vertices[vertices.length - 1].angle = join;
                    subpath = vertices.length;
                }
            } finally {
                index += 1;
            }
        });
        return vertices;
    },
};

export function install() {
    Object.assign(VectorContent.prototype, contentMembers);
}
