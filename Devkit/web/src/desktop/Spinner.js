import { CGPoint } from '../core/geometry.js';
import { SpinnerDrawing } from '../geometry/SpinnerDrawing.js';
import { LoomPoint, LoomSize } from '../geometry/LoomGeometry.js';
import { Painter } from './Painter.js';
import { H, u32, f32 } from './host.js';

export class SpinnerSegment {
    constructor(start, end, width, alpha) {
        this.start = start;
        this.end = end;
        this.width = width;
        this.alpha = alpha;
    }
    clone() { return new SpinnerSegment(this.start, this.end, this.width, this.alpha); }
    equals(o) { return o != null && this.start.equals(o.start) && this.end.equals(o.end) && this.width === o.width && this.alpha === o.alpha; }
}

export class DesktopSpinner {
    static phase(time) {
        const steps = Math.floor(time / SpinnerDrawing.stepInterval);
        return (steps % SpinnerDrawing.finCount + SpinnerDrawing.finCount) % SpinnerDrawing.finCount;
    }

    static wake(time) {
        const step = SpinnerDrawing.stepInterval;
        return Math.max(0.001, Math.floor(time / step) * step + step - time);
    }

    static colorRef(e) {
        return e.style.foreground ?? e.style.tint;
    }

    static segments(rect, time) {
        const geometry = SpinnerDrawing.geometry(new LoomSize(rect.width, rect.height));
        if (!(geometry.lineWidth > 0) || geometry.finStart.equals(geometry.finEnd)) return [];
        const phase = DesktopSpinner.phase(time), center = new CGPoint(rect.minX + geometry.center.x, rect.minY + geometry.center.y);
        const out = [];
        for (let fin = 0; fin < SpinnerDrawing.finCount; fin++) {
            const angle = SpinnerDrawing.stepAngle * fin;
            const start = DesktopSpinner.rotated(geometry.finStart, angle), end = DesktopSpinner.rotated(geometry.finEnd, angle);
            const alpha = Math.max(SpinnerDrawing.alpha(SpinnerDrawing.finCount - fin, phase), SpinnerDrawing.stoppedAlpha);
            out.push(new SpinnerSegment(new CGPoint(center.x + start.x, center.y + start.y), new CGPoint(center.x + end.x, center.y + end.y), geometry.lineWidth, alpha));
        }
        return out;
    }

    static rotated(point, angle) {
        const cosine = Math.cos(angle), sine = Math.sin(angle);
        return new LoomPoint(point.x * cosine - point.y * sine, point.x * sine + point.y * cosine);
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        spinnerFins(c, rect, ink) {
            const segments = DesktopSpinner.segments(rect, this.time);
            if (segments.length === 0) return;
            for (const segment of segments) {
                H.loom_path_begin();
                c.move(segment.start.x, segment.start.y);
                c.line(segment.end.x, segment.end.y);
                H.loom_path_stroke(u32(ink.faded(c.alpha * segment.alpha).packed), f32(segment.width * c.t.magnitude), u32(1), u32(1));
            }
            this.again(DesktopSpinner.wake(this.time));
        },
    });
}
