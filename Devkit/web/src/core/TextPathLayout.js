import { CGPoint, CGRect } from './geometry.js';
import { eq } from './swift.js';
import { LoomRoundedRectPath } from './TextPathGeometry.js';

const fmod = (x, y) => x % y;

class PenKey {
    constructor(line, location) {
        this.line = line;
        this.location = location;
    }
    get hashKey() { return `${this.line}:${this.location}`; }
    equals(o) { return o instanceof PenKey && this.line === o.line && this.location === o.location; }
}

class Pen {
    constructor(x, advance, lineStart) {
        this.x = x;
        this.advance = advance;
        this.lineStart = lineStart;
    }
    equals(o) { return o instanceof Pen && this.x === o.x && this.advance === o.advance && this.lineStart === o.lineStart; }
}

class GlyphInput {
    constructor(line, location, frame, origin) {
        this.line = line;
        this.location = location;
        this.frame = frame;
        this.origin = origin;
    }
    equals(o) { return o instanceof GlyphInput && this.line === o.line && this.location === o.location && this.frame.equals(o.frame) && this.origin.equals(o.origin); }
}

class ClusterLayout {
    constructor(glyphIndex, copy, center, anchorPoint, distance) {
        this.glyphIndex = glyphIndex;
        this.copy = copy;
        this.center = center;
        this.anchorPoint = anchorPoint;
        this.distance = distance;
    }
    equals(o) {
        return o instanceof ClusterLayout && this.glyphIndex === o.glyphIndex && this.copy === o.copy && this.center.equals(o.center)
            && this.anchorPoint.equals(o.anchorPoint) && this.distance === o.distance;
    }
}

class ClusterSpec {
    constructor(distance, copy) {
        this.distance = distance;
        this.copy = copy;
    }
    equals(o) { return o instanceof ClusterSpec && this.distance === o.distance && this.copy === o.copy; }
}

class StaticPlacement {
    constructor(point, angle) {
        this.point = point;
        this.angle = angle;
    }
    equals(o) { return o instanceof StaticPlacement && this.point.equals(o.point) && this.angle === o.angle; }
}

class AnimationPlan {
    constructor(steps, duration, points, angles, keyTimes, timeOffsets) {
        this.steps = steps;
        this.duration = duration;
        this.points = points;
        this.angles = angles;
        this.keyTimes = keyTimes;
        this.timeOffsets = timeOffsets;
    }
    equals(o) {
        return o instanceof AnimationPlan && this.steps === o.steps && this.duration === o.duration && eq(this.points, o.points)
            && eq(this.angles, o.angles) && eq(this.keyTimes, o.keyTimes) && eq(this.timeOffsets, o.timeOffsets);
    }
}

class PlacementPlan {
    constructor(carried, placements, animation) {
        this.carried = carried;
        this.placements = placements;
        this.animation = animation;
    }
    equals(o) { return o instanceof PlacementPlan && this.carried === o.carried && eq(this.placements, o.placements) && eq(this.animation, o.animation); }
}

class State {
    constructor() {
        this.placed = null;
        this.carried = 0;
        this.animatedFrom = null;
    }

    clone() { return Object.assign(new State(), this); }
    equals(o) { return o instanceof State && eq(this.placed, o.placed) && this.carried === o.carried && this.animatedFrom === o.animatedFrom; }

    travelled(spec, now) {
        const from = this.animatedFrom;
        if (!(eq(this.placed, spec) && spec.speed > 0 && from !== null)) return null;
        return this.carried + (now - from) * spec.speed;
    }

    place(spec, bounds, animate, incomingCarried, now, clusters) {
        if (eq(this.placed, spec)) return null;
        const path = new LoomRoundedRectPath(spec.rect ?? rectAtZero(bounds), spec.radius);
        const moving = animate && spec.speed > 0 && path.length > 0;
        this.placed = spec;
        this.carried = moving ? fmod(incomingCarried, Math.max(1, path.length)) : 0;
        this.animatedFrom = null;
        const spacing = spec.copies > 0 ? path.length / spec.copies : 0;
        const placements = [];
        for (const c of clusters) {
            const at = path.point$at$inset(c.distance + spec.offset + this.carried + c.copy * spacing, spec.inset);
            placements.push(new StaticPlacement(at.point, at.angle));
        }
        let animation = null;
        if (moving) {
            const steps = LoomTextPathLayout.animationSteps(path.length);
            const points = [], angles = [], times = [];
            path.unwrappedAngles(steps, spec.inset).forEach((at, step) => {
                points.push(at.point);
                angles.push(at.angle);
                times.push(step / steps);
            });
            const begin = now();
            this.animatedFrom = begin;
            const duration = path.length / spec.speed;
            const timeOffsets = [];
            for (const c of clusters) {
                const start = LoomTextPathLayout.wrappedStartOffset(c.distance + spec.offset + this.carried + c.copy * spacing, path.length);
                timeOffsets.push(start / spec.speed);
            }
            animation = new AnimationPlan(steps, duration, points, angles, times, timeOffsets);
        }
        return new PlacementPlan(this.carried, placements, animation);
    }
}

function rectAtZero(bounds) { return new CGRect(0, 0, bounds.size.width, bounds.size.height); }

export class LoomTextPathLayout {
    static maxClusters = 2000;
    static animationKey = 'loom.alongPath';
    static rotationAnimationKey = 'loom.alongPath.rotation';
    static PenKey = PenKey;
    static Pen = Pen;
    static GlyphInput = GlyphInput;
    static ClusterLayout = ClusterLayout;
    static ClusterSpec = ClusterSpec;
    static StaticPlacement = StaticPlacement;
    static AnimationPlan = AnimationPlan;
    static PlacementPlan = PlacementPlan;
    static State = State;

    static clusterLayouts(lineCount, boxHeight, atlasOrigin, pens, glyphs, centered, copies, tracking) {
        if (!(copies > 0)) return [];
        const lineBox = lineCount === 0 ? 0 : boxHeight / lineCount;
        const ordered = [...pens.values()].sort((a, b) => {
            const x = a.value.lineStart + a.value.x, y = b.value.lineStart + b.value.x;
            if (x !== y) return x < y ? -1 : 1;
            return a.key.location - b.key.location;
        });
        const rank = new Map();
        ordered.forEach((pen, k) => rank.set(pen.key.hashKey, k));
        const result = [];
        for (let copy = 0; copy < copies; copy++) {
            glyphs.forEach((g, glyphIndex) => {
                const key = new PenKey(g.line, g.location).hashKey;
                const pen = pens.get(key)?.value;
                if (pen === undefined || !(g.frame.width > 0) || !(g.frame.height > 0)) return;
                const y = centered ? atlasOrigin.y + g.line * lineBox + lineBox / 2 : atlasOrigin.y + g.origin.y;
                const center = new CGPoint(atlasOrigin.x + g.origin.x + pen.x + pen.advance / 2, y);
                const anchorPoint = new CGPoint((center.x - g.frame.minX) / g.frame.width, (center.y - g.frame.minY) / g.frame.height);
                const distance = pen.lineStart + pen.x + pen.advance / 2 + tracking * ((rank.get(key) ?? 0) + 0.5);
                result.push(new ClusterLayout(glyphIndex, copy, center, anchorPoint, distance));
            });
        }
        return result;
    }

    static animationSteps(pathLength) {
        if (!(pathLength > 0)) return 8;
        if (!Number.isFinite(pathLength)) return 4096;
        return Math.trunc(Math.max(8, Math.min(4096, Math.ceil(pathLength / 2))));
    }

    static wrappedStartOffset(rawOffset, pathLength) {
        if (!(Number.isFinite(rawOffset) && Number.isFinite(pathLength) && pathLength > 0)) return 0;
        let start = fmod(rawOffset, pathLength);
        if (start < 0) start += pathLength;
        return start === 0 ? 0 : start;
    }
}
