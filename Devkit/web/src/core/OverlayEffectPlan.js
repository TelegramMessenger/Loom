import { CGPoint, CGSize, CGRect } from './geometry.js';
import { intTrunc } from './swift.js';
import { LoomParabola } from './OverlayOptions.js';
import { LoomTrust } from './Library.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class Flight {
    constructor(from, to, elevation, scale) {
        this.from = from;
        this.to = to;
        this.elevation = elevation;
        this.scale = scale;
    }
    equals(o) {
        return o instanceof Flight && this.from.equals(o.from) && this.to.equals(o.to) && this.elevation === o.elevation && this.scale === o.scale;
    }
}

export class OverlayEffectPlan {
    static Flight = Flight;

    constructor(frame, duration, flight = null) {
        this.frame = frame;
        this.duration = duration;
        this.flight = flight;
    }

    static init$size$center$duration$flight(size, center, duration, flight = null) {
        if (!(size.width > 0 && size.height > 0)) return null;
        return new OverlayEffectPlan(new CGRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height), duration, flight);
    }

    equals(o) {
        return o instanceof OverlayEffectPlan && this.frame.equals(o.frame) && this.duration === o.duration
            && (this.flight === o.flight || (this.flight !== null && this.flight.equals(o.flight)));
    }

    static play(target, options, rightToLeft) {
        return OverlayEffectPlan.init$size$center$duration$flight(options.size(target.size), options.center(target, rightToLeft),
            options.duration(3));
    }

    static fly(start, target, options) {
        const duration = options.duration(0.2), end = new CGPoint(target.midX, target.midY);
        if (!(duration > 0)) return null;
        return OverlayEffectPlan.init$size$center$duration$flight(options.size(target.size), end, duration,
            new Flight(new CGPoint(start.midX, start.midY), end, options.elevation, options.scale));
    }

    static limit(trust) { return trust === LoomTrust.app ? 64 : 8; }

    frame$at(elapsed) {
        const flight = this.flight;
        if (flight === null || !(this.duration > 0)) return this.frame.clone();
        const progress = smin(1, smax(0, elapsed / this.duration));
        const path = LoomParabola.points(flight.from, flight.to, flight.elevation);
        const place = progress * (path.length - 1), leg = smin(path.length - 2, intTrunc(place)), along = place - leg;
        const center = new CGPoint(path[leg].x + (path[leg + 1].x - path[leg].x) * along, path[leg].y + (path[leg + 1].y - path[leg].y) * along);
        const scale = 1 + (flight.scale - 1) * (1 - Math.abs(progress * 2 - 1));
        const size = new CGSize(this.frame.width * scale, this.frame.height * scale);
        return new CGRect(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height);
    }
}
