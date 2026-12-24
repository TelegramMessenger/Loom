import { VectorContent, VectorVerb } from './Vector.js';

export class VectorStepPoints {
    constructor(scalars, start = 0, end = scalars.length) {
        this.scalars = scalars;
        this.start = start;
        this.end = end;
    }

    get startIndex() { return 0; }
    get endIndex() { return Math.trunc((this.end - this.start) / 2); }
    get count() { return this.endIndex; }

    at(index) {
        const i = this.start + index * 2;
        return { x: this.scalars[i], y: this.scalars[i + 1] };
    }

    *[Symbol.iterator]() { for (let i = 0; i < this.endIndex; i++) yield this.at(i); }
}

export function install() {
    Object.assign(VectorContent.prototype, {
        steps(node, visit) {
            let next = node.pointStart;
            for (let i = node.verbStart; i < node.verbStart + node.verbCount; i++) {
                const verb = i >= 0 && i < this.verbs.length ? VectorVerb.fromRaw(this.verbs[i]) : null;
                if (verb === null) return;
                const end = next + verb.pointCount * 2;
                if (!(end <= this.points.length)) return;
                visit(verb, new VectorStepPoints(this.points, next, end));
                next = end;
            }
        },
    });
}
