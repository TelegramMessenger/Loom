import { CGPoint, CGSize, CGRect } from '../core/geometry.js';
import { rounded } from '../core/swift.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomMagnifyViewPlan {
    static floorPixels(value, scale) {
        const s = smax(1, scale);
        return Math.floor(value * s) / s;
    }

    static contentFrame(frame, magnify) {
        return new CGRect(frame.minX / magnify, frame.minY / magnify, frame.width / magnify, frame.height / magnify);
    }

    static shouldRefocus(previous, next) {
        return Math.abs(previous.width - next.width) > 1 || Math.abs(previous.height - next.height) > 1;
    }

    static magnifiedSize(contentSize, magnify, scale) {
        return new CGSize(LoomMagnifyViewPlan.floorPixels(contentSize.width * magnify, scale), LoomMagnifyViewPlan.floorPixels(contentSize.height * magnify, scale));
    }

    static centeredOrigin(container, content) {
        return new CGPoint(rounded((container.width - content.width) / 2), rounded((container.height - content.height) / 2));
    }

    static focusedRect(container, content) {
        return new CGRect(LoomMagnifyViewPlan.centeredOrigin(container, content), content);
    }

    static smartMagnifyDelta(container, magnified, currentMagnify) {
        if (currentMagnify > 1) return 1 - currentMagnify;
        return smin(smax(Math.floor(container.width / magnified.width), Math.floor(container.height / magnified.height)), 2);
    }

    static clampedMagnify(current, delta, minMagnify, maxMagnify) {
        return smin(smax(minMagnify, current + delta), maxMagnify);
    }

    static clampedOrigin(point, container, content, scale, clampX = true, clampY = true) {
        const result = point.clone();
        if (clampX) result.x = LoomMagnifyViewPlan.floorPixels(smax(smin(0, result.x), result.x + (container.width - (result.x + content.width))), scale);
        if (clampY) result.y = LoomMagnifyViewPlan.floorPixels(smax(smin(0, result.y), result.y + (container.height - (result.y + content.height))), scale);
        return result;
    }

    static zoomedOrigin(location, past, container, nextSize, scale) {
        const focused = LoomMagnifyViewPlan.centeredOrigin(container, nextSize);
        if (!past.contains(location)) return focused;
        let point = past.origin.clone();
        if (nextSize.width < container.width) {
            point.x = focused.x;
        } else {
            point.x -= (nextSize.width - past.width) * ((location.x - past.minX) / past.width);
            point = LoomMagnifyViewPlan.clampedOrigin(point, container, nextSize, scale, true, false);
        }
        if (nextSize.height < container.height) {
            point.y = focused.y;
        } else {
            point.y -= (nextSize.height - past.height) * ((location.y - past.minY) / past.height);
            point = LoomMagnifyViewPlan.clampedOrigin(point, container, nextSize, scale, false, true);
        }
        return point;
    }

    static snappedWheelMagnify(current, deltaY, inverted, precise) {
        const delta = inverted ? -deltaY : deltaY;
        const next = current * Math.exp(delta * (precise ? 0.01 : 0.15));
        const reachesFitted = (current - 1) * (next - 1) < 0 || Math.abs(next - 1) < smin(0.01, Math.abs(current - 1));
        return reachesFitted ? 1 : next;
    }
}
