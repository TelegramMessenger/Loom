import { CGRect, CGSize } from '../core/geometry.js';
import { ColorRef, FontSpec, Align } from '../core/Style.js';
import { LoomStepSliderGeometry, LoomStepOption } from '../core/StepSliderGeometry.js';
import { LoomStepSliderMotion, LoomStepSliderState } from '../core/StepSliderState.js';
import { LoomLazyAnchor } from '../core/LazyAnchor.js';
import { Value } from '../core/Value.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Screen } from './Screen.js';
import { Ink } from './Theme.js';

export class StepThumb {
    constructor(element) {
        this.element = element;
        this.state = new LoomStepSliderState();
        this.waiting = null;
        this.sent = null;
    }

    stopWaiting() {
        this.waiting?.cancel();
        this.waiting = null;
    }
}

const screenMembers = {
    stepThumb(e) {
        const known = this.painter.stepThumbs.get(e);
        if (known !== undefined) return known;
        const thumb = new StepThumb(e);
        thumb.state.show(this.currentValue(e.style), e.style.stepCount, false, this.clock.now);
        this.painter.stepThumbs.set(e, thumb);
        return thumb;
    },

    shownStep(e) {
        const thumb = this.painter.stepThumbs.get(e);
        const value = thumb !== undefined ? thumb.state.target : this.currentValue(e.style);
        return LoomStepSliderGeometry.index(value, e.style.stepCount);
    },

    slideStep(e, local) {
        const thumb = this.stepThumb(e), track = this.painter.track$_(e);
        if (!thumb.state.drag(local.x, track)
            && thumb.state.press(local, track, this.painter.glass.enabled, this.reducesMotion, this.clock.now) != null) thumb.stopWaiting();
    },

    releaseStep(e) {
        if (e.style.disabled || this.isBusy(e)) {
            this.painter.stepThumbs.delete(e);
            return;
        }
        const thumb = this.painter.stepThumbs.get(e);
        if (thumb === undefined) return;
        const release = thumb.state.release(this.reducesMotion, this.clock.now);
        if (release == null || !(release.changes || (thumb.sent ?? release.index) !== release.index)) return;
        thumb.waiting = { index: release.index, cancel: this.clock.schedule(LoomStepSliderMotion.applyDelay, () => this.report$_(thumb)) };
    },

    report$_(thumb) {
        const index = thumb.waiting?.index ?? null;
        if (index === null) return;
        thumb.stopWaiting();
        if (thumb.element.style.disabled || !LoomLazyAnchor.isAttached(thumb.element, this.runtime)) return;
        thumb.sent = index;
        this.change$_$_$Element(thumb.element, Value.int(index));
    },

    reportSteps() {
        for (const thumb of [...this.painter.stepThumbs.values()]) this.report$_(thumb);
        for (const child of this.nestedScreens) child.reportSteps();
    },

    chooseStep(step, e) {
        const thumb = this.stepThumb(e);
        const index = thumb.state.step(LoomStepSliderGeometry.index(step, e.style.stepCount) - thumb.state.current);
        if (index == null) return;
        thumb.stopWaiting();
        this.change$_$_$Element(e, Value.int(index));
    },

    followSteps(dragged, time) {
        for (const [id, thumb] of [...this.painter.stepThumbs]) {
            const e = thumb.element;
            thumb.state.show(this.currentValue(e.style), e.style.stepCount, false, time);
            const rests = e !== dragged && thumb.waiting === null && thumb.state.heldUntil == null && thumb.state.settle(time) == null;
            if (rests || e.style.disabled || !LoomLazyAnchor.isAttached(e, this.runtime)) this.painter.stepThumbs.delete(id);
        }
    },
};

function markers(painter, e) {
    return LoomStepOption.markers(e.style.markers).map(size => painter.type.line('A', painter.palette.face(new FontSpec(null, size)), new Ink(0, 0, 0)));
}

function track(painter, e, markers) {
    const s = e.style;
    return new LoomStepSliderGeometry(e.frame.size, s.stepCount, s.logicalPadding, s.stepsTitled, markers.map(m => m.size.width), painter.scale);
}

export function install() {
    Object.assign(Screen.prototype, screenMembers);
    Object.assign(Painter.prototype, {
        track$_(e) { return track(this, e, markers(this, e)); },

        steps(e, canvas) {
            const palette = this.palette;
            const s = e.style, marks0 = markers(this, e), geometry = track(this, e, marks0);
            if (!(geometry.count > 0)) return;
            const width = e.frame.width, mirrored = s.flipsForRightToLeft;
            const c = canvas.clone();
            if (mirrored) c.t = Affine.scale(-1, 1).then(Affine.translation(width, 0)).then(canvas.t);
            const place = r => mirrored ? new CGRect(width - r.maxX, r.minY, r.width, r.height) : r;
            const write = (block, frame, ink) => {
                const r = place(frame);
                c.text(block, r.minX, r.minY, r.width, Align.start, ink);
            };
            const thumb = this.stepThumbs.get(e)?.state ?? null;
            if (thumb !== null && thumb.settle(this.time) != null) this.again(1.0 / 60);
            const end = thumb?.heldUntil ?? null;
            if (end !== null) this.again(Math.max(0, end - this.time));
            const position = thumb?.position(this.time) ?? LoomStepSliderGeometry.index(s.value, s.stepCount);
            const knob = geometry.thumbRect(position), line = geometry.lineRect, marks = geometry.marks;
            const on = palette.ink$_$_(s.tint, 'accent'), off = palette.ink$_$_(s.offTint, 'secondary'), card = palette.ink$_$_(ColorRef.token('card'), 'card');
            c.fill$_$_(place(new CGRect(line.minX, line.minY, knob.midX - line.minX, line.height)), on);
            c.fill$_$_(place(new CGRect(knob.midX, line.minY, line.maxX - knob.midX, line.height)), off);
            for (const step of marks) c.fill$_$_(place(geometry.squareRect(step)), card);
            for (const step of marks) {
                c.fill$_$_$_$gradient$border$borderInk$dash(place(geometry.dotRect(step)), Radii.init$_(LoomStepSliderGeometry.dot / 2), LoomStepSliderGeometry.isPassed(step, position) ? on : off);
            }
            const text = palette.ink$_$_(ColorRef.token('text'), 'text');
            marks0.forEach((block, index) => write(block, geometry.markerRect(index, block.size), text));
            if (s.stepsTitled && geometry.per > 0) {
                const face = palette.face(new FontSpec(null, 12)), secondary = palette.ink$_$_(ColorRef.token('secondary'), 'secondary');
                let next = 0;
                LoomStepOption.read(s.steps).forEach((option, step) => {
                    if (!(option.title.length > 0 || option.image.length > 0)) return;
                    if (!(step >= next || step === geometry.count - 1)) return;
                    next = step + geometry.titleStride;
                    const block = this.type.line(option.title, face, new Ink(0, 0, 0));
                    if (!(geometry.count > 1)) {
                        write(block, geometry.captionRect(block.size), secondary);
                        return;
                    }
                    const picture = option.image.length === 0 ? null : (this.images.size(option.image) ?? new CGSize(0, 0));
                    const frames = geometry.titleRects(step, block.size, picture);
                    const frame = frames.image;
                    if (frame != null && !frame.isEmpty) this.image(e, this.face(e, option.image), c, place(frame), new Radii());
                    write(block, frames.title, secondary);
                });
            }
            if (this.drawGlassStep(e, c, place(knob))) return;
            c.fill$_$_$_$gradient$border$borderInk$dash(place(knob), Radii.init$_(10), new Ink(1, 1, 1), null, 0.5, palette.ink$_$_(ColorRef.token('separator'), 'separator'));
        },
    });
}
