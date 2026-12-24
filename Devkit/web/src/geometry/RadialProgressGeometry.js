import { LoomPoint } from './LoomGeometry.js';
import { hypot } from '../core/DiscPlacement.js';
import { idiv } from '../core/swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class RadialProgressSegment {
    constructor(from, to) {
        this.from = from;
        this.to = to;
    }

    clone() { return new RadialProgressSegment(this.from.clone(), this.to.clone()); }

    interpolated(other, t) {
        return new RadialProgressSegment(
            new LoomPoint(this.from.x + (other.from.x - this.from.x) * t, this.from.y + (other.from.y - this.from.y) * t),
            new LoomPoint(this.to.x + (other.to.x - this.to.x) * t, this.to.y + (other.to.y - this.to.y) * t));
    }

    get length() { return hypot(this.to.x - this.from.x, this.to.y - this.from.y); }
}

export class RadialProgressGlyphGeometry {
    constructor(stem, first, second, lineWidth) {
        this.stem = stem;
        this.first = first;
        this.second = second;
        this.lineWidth = lineWidth;
    }

    static arrow(diameter) {
        const factor = diameter / 50.0;
        const arrowHeadSize = 15.0 * factor;
        const arrowLength = 18.0 * factor;
        const arrowHeadOffset = 1.0 * factor;
        const tip = new LoomPoint(diameter / 2.0, diameter / 2.0 + arrowLength / 2.0 + arrowHeadOffset);
        return new RadialProgressGlyphGeometry(
            new RadialProgressSegment(new LoomPoint(diameter / 2.0, diameter / 2.0 - arrowLength / 2.0 + arrowHeadOffset), new LoomPoint(diameter / 2.0, diameter / 2.0 + arrowLength / 2.0 - 1.0 + arrowHeadOffset)),
            new RadialProgressSegment(new LoomPoint(diameter / 2.0 - arrowHeadSize / 2.0, diameter / 2.0 + arrowLength / 2.0 - arrowHeadSize / 2.0 + arrowHeadOffset), tip),
            new RadialProgressSegment(new LoomPoint(diameter / 2.0 + arrowHeadSize / 2.0, diameter / 2.0 + arrowLength / 2.0 - arrowHeadSize / 2.0 + arrowHeadOffset), tip.clone()),
            diameter < 24.0 ? 1.3 : 2.0);
    }

    static ringGap = 1.0;

    static ringPathDiameter(diameter, lineWidth, twist) {
        return twist ? diameter - lineWidth - lineWidth * lineWidth : diameter - lineWidth;
    }

    static ringInnerRadius(diameter, lineWidth, twist) {
        return RadialProgressGlyphGeometry.ringPathDiameter(diameter, lineWidth, twist) / 2.0 - lineWidth / 2.0;
    }

    static cross(diameter, ringInnerRadius) {
        const lineWidth = 2.0;
        const crossSize = smin(diameter < 40 ? 9 : 14.0, smax(0, ringInnerRadius - lineWidth / 2.0 - RadialProgressGlyphGeometry.ringGap) * Math.sqrt(2.0));
        const center = new LoomPoint(diameter / 2.0, diameter / 2.0);
        return new RadialProgressGlyphGeometry(
            new RadialProgressSegment(center, center.clone()),
            new RadialProgressSegment(new LoomPoint(center.x - crossSize / 2.0, center.y - crossSize / 2.0), new LoomPoint(center.x + crossSize / 2.0, center.y + crossSize / 2.0)),
            new RadialProgressSegment(new LoomPoint(center.x + crossSize / 2.0, center.y - crossSize / 2.0), new LoomPoint(center.x - crossSize / 2.0, center.y + crossSize / 2.0)),
            lineWidth);
    }

    static morph(diameter, ringInnerRadius, value) {
        const arrow = RadialProgressGlyphGeometry.arrow(diameter);
        const cross = RadialProgressGlyphGeometry.cross(diameter, ringInnerRadius);
        return new RadialProgressGlyphGeometry(
            arrow.stem.interpolated(cross.stem, value),
            arrow.first.interpolated(cross.first, value),
            arrow.second.interpolated(cross.second, value),
            arrow.lineWidth + (cross.lineWidth - arrow.lineWidth) * value);
    }
}

export class RadialProgressFlowPath {
    constructor(points, distances, stemLength, entryDistance, entryAngle, radius, arrowLineWidth, diameter) {
        this.points = points;
        this.distances = distances;
        this.stemLength = stemLength;
        this.entryDistance = entryDistance;
        this.entryAngle = entryAngle;
        this.radius = radius;
        this.arrowLineWidth = arrowLineWidth;
        this.diameter = diameter;
    }

    get total() { return this.distances[this.distances.length - 1]; }

    get handoffProgress() { return this.stemLength / (2.0 * Math.PI * this.radius); }

    static make(diameter, ringCenter, ringRadius) {
        const factor = diameter / 50.0;
        const center = new LoomPoint(diameter / 2.0, diameter / 2.0);
        const arrow = RadialProgressGlyphGeometry.arrow(diameter);
        const design = (x, y) => new LoomPoint(center.x + x * factor, center.y + y * factor);
        const tip = arrow.first.to;
        const curveStart = design(-18.283, 11.771);
        let lastControl = design(-19.755, 9.240);
        let entry = design(-20.299, 7.769);
        const entryAngle = Math.atan2(entry.y - ringCenter.y, entry.x - ringCenter.x);
        const projected = new LoomPoint(ringCenter.x + Math.cos(entryAngle) * ringRadius, ringCenter.y + Math.sin(entryAngle) * ringRadius);
        lastControl = new LoomPoint(lastControl.x + projected.x - entry.x, lastControl.y + projected.y - entry.y);
        entry = projected;

        const points = [arrow.stem.from, arrow.stem.to, tip];
        const cubic = (p0, p1, p2, p3) => {
            const steps = 48;
            for (let step = 1; step <= steps; step++) {
                const t = step / steps;
                const u = 1 - t;
                const a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t;
                points.push(new LoomPoint(a * p0.x + b * p1.x + c * p2.x + d * p3.x, a * p0.y + b * p1.y + c * p2.y + d * p3.y));
            }
        };
        cubic(tip, design(0, 21.719), design(-12.189, 21.021), curveStart);
        cubic(curveStart, design(-19.07, 10.577), lastControl, entry);
        const entryIndex = points.length - 1;
        const arcSteps = 180;
        for (let step = 1; step <= arcSteps; step++) {
            const angle = entryAngle + step / arcSteps * 2.0 * Math.PI;
            points.push(new LoomPoint(ringCenter.x + Math.cos(angle) * ringRadius, ringCenter.y + Math.sin(angle) * ringRadius));
        }
        const distances = [0];
        for (let index = 1; index < points.length; index++) {
            distances.push(distances[index - 1] + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y));
        }
        return new RadialProgressFlowPath(points, distances, arrow.stem.length, distances[entryIndex], entryAngle, ringRadius, arrow.lineWidth, diameter);
    }

    point(at) {
        const distances = this.distances;
        const distance = smin(smax(0, at), distances[distances.length - 1]);
        let low = 0;
        let high = distances.length - 1;
        while (high - low > 1) {
            const middle = idiv(low + high, 2);
            if (distances[middle] <= distance) low = middle;
            else high = middle;
        }
        const span = distances[high] - distances[low];
        const t = span > 0 ? (distance - distances[low]) / span : 0;
        const a = this.points[low], b = this.points[high];
        return new LoomPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t);
    }

    segment(start, end) {
        const result = [this.point(start)];
        for (let index = 0; index < this.distances.length; index++) {
            if (this.distances[index] > start && this.distances[index] < end) result.push(this.points[index]);
        }
        result.push(this.point(end));
        return result;
    }

    travel(value) { return value * this.entryDistance; }
}
