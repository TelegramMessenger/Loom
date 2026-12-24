import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { LoomMagnifyViewPlan } from '../geometry/MagnifyViewPlan.js';
import { LoomEventKind } from './InputEvents.js';
import { LoomEventPhase, LoomModifierFlags } from './PointerEvents.js';

function centeredIn(size, bounds) {
    return new CGRect(rounded((bounds.width - size.width) / 2), rounded((bounds.height - size.height) / 2), size.width, size.height);
}

class Canvas {
    constructor(size, scale) {
        this.size = size;
        this.scale = scale;
    }
    clone() { return new Canvas(this.size.clone(), this.scale); }
    equals(o) { return o instanceof Canvas && this.size.equals(o.size) && this.scale === o.scale; }
}

const Wheel = Object.freeze({
    ignore: Object.freeze({ $: 'ignore' }),
    zoom: x => ({ $: 'zoom', _0: x }),
    scroll: (forwards, pans) => ({ $: 'scroll', forwards, pans }),
    equals: (a, b) => a.$ === b.$ && a._0 === b._0 && a.forwards === b.forwards && a.pans === b.pans,
});

class PinchReport {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }
    static none = new PinchReport('none');
    static cancelSize = new PinchReport('cancelSize');
    static schedule = new PinchReport('schedule');
}

export class LoomMagnifyModel {
    static Canvas = Canvas;
    static Wheel = Wheel;
    static PinchReport = PinchReport;

    static step = 0.5;
    static reportDelay = 0.2;
    static pinchSizeDelay = 0.3;

    constructor(contentSize) {
        this.minimum = 1;
        this.maximum = 8;
        this.contentSize = contentSize.clone();
        this.magnify = 1;
        this.layoutSize = null;
        this.drag = null;
        this.reportedMagnify = 1;
        this.reportedSize = contentSize.clone();
    }

    clone() {
        const m = Object.assign(Object.create(LoomMagnifyModel.prototype), this);
        m.contentSize = this.contentSize.clone();
        m.layoutSize = this.layoutSize?.clone() ?? null;
        m.drag = this.drag === null ? null : { pointer: this.drag.pointer.clone(), origin: this.drag.origin.clone() };
        m.reportedSize = this.reportedSize.clone();
        return m;
    }

    magnifiedSize(scale) {
        return LoomMagnifyViewPlan.magnifiedSize(this.contentSize, this.magnify, scale);
    }

    centered(canvas) {
        return LoomMagnifyViewPlan.focusedRect(canvas.size, this.magnifiedSize(canvas.scale));
    }

    unmagnified(frame) {
        return LoomMagnifyViewPlan.contentFrame(frame, this.magnify);
    }

    resize(next) {
        const result = LoomMagnifyViewPlan.shouldRefocus(this.contentSize, next);
        this.contentSize = next.clone();
        return result;
    }

    reset() {
        this.magnify = 1;
        this.reportedMagnify = 1;
        this.reportedSize = this.contentSize.clone();
    }

    layout(size, content) {
        if (this.layoutSize !== null && this.layoutSize.equals(size)) return null;
        this.layoutSize = size.clone();
        return centeredIn(content, size);
    }

    smartStep(canvas) {
        return LoomMagnifyViewPlan.smartMagnifyDelta(canvas.size, this.magnifiedSize(canvas.scale), this.magnify);
    }

    zoom(delta, location, past, canvas) {
        const next = LoomMagnifyViewPlan.clampedMagnify(this.magnify, delta, this.minimum, this.maximum);
        if (next === this.magnify) return null;
        this.layoutSize = canvas.size.clone();
        this.magnify = next;
        const size = this.magnifiedSize(canvas.scale);
        return new CGRect(LoomMagnifyViewPlan.zoomedOrigin(location, past, canvas.size, size, canvas.scale), size);
    }

    panned(origin, target, canvas) {
        const size = this.magnifiedSize(canvas.scale);
        const moved = LoomMagnifyViewPlan.clampedOrigin(target, canvas.size, size, canvas.scale);
        return new CGPoint(size.width > canvas.size.width ? moved.x : origin.x, size.height > canvas.size.height ? moved.y : origin.y);
    }

    press(pointer, origin) { this.drag = { pointer: pointer.clone(), origin: origin.clone() }; }

    release() { this.drag = null; }

    dragged(origin, pointer, canvas) {
        const drag = this.drag;
        if (drag === null) return origin;
        return this.panned(origin, new CGPoint(drag.origin.x + pointer.x - drag.pointer.x, drag.origin.y + pointer.y - drag.pointer.y), canvas);
    }

    wheel(event) {
        if (event.eventKind === LoomEventKind.scroll && (event.eventModifiers & LoomModifierFlags.command) !== 0) {
            return event.eventMomentum === 0 ? Wheel.zoom(this.zoomStep(event)) : Wheel.ignore;
        }
        return Wheel.scroll(this.magnify === this.minimum, event.eventKind !== LoomEventKind.smartMagnify && event.eventKind !== LoomEventKind.magnify);
    }

    zoomStep(event) {
        return LoomMagnifyViewPlan.snappedWheelMagnify(this.magnify, event.scrollingDeltaY, event.isDirectionInvertedFromDevice,
            event.hasPreciseScrollingDeltas) - this.magnify;
    }

    scrolled(origin, event, canvas) {
        const moved = this.panned(origin, new CGPoint(origin.x + event.scrollingDeltaX, origin.y - event.scrollingDeltaY), canvas);
        return new CGPoint(event.scrollingDeltaX !== 0 ? moved.x : origin.x, event.scrollingDeltaY !== 0 ? moved.y : origin.y);
    }

    static pinchReport(phase) {
        if (phase === LoomEventPhase.ended || phase === LoomEventPhase.cancelled) return PinchReport.schedule;
        if (phase === LoomEventPhase.began) return PinchReport.cancelSize;
        return PinchReport.none;
    }

    takeMagnify() {
        if (this.magnify === this.reportedMagnify) return null;
        this.reportedMagnify = this.magnify;
        return this.magnify;
    }

    takeSize(size) {
        if (size.equals(this.reportedSize)) return null;
        this.reportedSize = size.clone();
        return size;
    }
}
