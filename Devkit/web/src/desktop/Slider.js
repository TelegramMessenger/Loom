import { CGRect } from '../core/geometry.js';
import { LoomSliderLayout } from '../core/SliderLayout.js';
import { LoomLinearGeometry } from '../core/LinearProgress.js';
import { NodeKind } from '../core/Document.js';
import { rounded } from '../core/swift.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Ink } from './Theme.js';

export class VerticalSlider {
    constructor(size, padding) {
        this.content = new CGRect(padding.leading, padding.top, Math.max(0, size.width - padding.horizontal), Math.max(0, size.height - padding.vertical));
        this.top = this.content.minY + this.content.width / 2;
        this.length = Math.max(0, this.content.height - this.content.width);
    }

    static init$_(e) {
        if (!(e.kind === NodeKind.slider && e.style.vertical)) return null;
        return new VerticalSlider(e.frame.size, e.style.padding);
    }

    knob(fraction, scale) {
        const side = this.content.width, device = Math.max(1, scale);
        return new CGRect(LoomLinearGeometry.floor(this.content.midX - side / 2, scale), rounded((this.top - side / 2 + (1 - fraction) * this.length) * device) / device, side, side);
    }

    nudged(fraction, points) {
        return this.length > 0 && points !== 0 ? Math.max(0, Math.min(1, fraction + points / this.length)) : null;
    }

    clicked(y, step, span) {
        if (!(this.length > 0)) return null;
        let fromTop = (y - this.top) / this.length;
        if (step != null && step > 0 && span > 0) {
            const unit = step / span;
            fromTop = rounded(fromTop / unit) * unit;
        }
        return Math.max(0, Math.min(1, 1 - fromTop));
    }
}

class Upright {
    constructor(track, fill, knob) {
        this.track = track;
        this.fill = fill;
        this.knob = knob;
    }
}

export class SliderBar {
    static Upright = Upright;

    static fraction$_(e) {
        return LoomSliderLayout.fraction$of$from$to(e.style.value, e.style.minValue, e.style.maxValue);
    }

    static upright(size, fraction, inset, width, scale) {
        const slider = new VerticalSlider(size, inset), knob = slider.knob(fraction, scale);
        const track = new CGRect(LoomLinearGeometry.floor(slider.content.midX - width / 2, scale), slider.top, width, slider.length);
        return new Upright(track, new CGRect(track.minX, knob.midY, width, Math.max(0, track.maxY - knob.midY)), knob);
    }

    static fraction$_$atY$scale(e, y, scale) {
        const track = SliderBar.upright(e.frame.size, 0, e.style.padding, 4, scale).track;
        return track.height > 0 ? (track.maxY - y) / track.height : 1 - y / Math.max(1, e.frame.height);
    }
}

function track(painter, e, c, size, device) {
    const palette = painter.palette;
    const s = e.style, isFlat = s.lineWidth != null, isSmall = !isFlat && s.knob != null;
    const origin = s.origin == null ? null : LoomSliderLayout.fraction$of$from$to(s.origin, s.minValue, s.maxValue);
    const layout = new LoomSliderLayout(LoomSliderLayout.Form.init(s), size, SliderBar.fraction$_(e), origin, device);
    const radii = isSmall ? new Radii() : Radii.init$_(layout.track.height / 2), ink = palette.ink$_$_(isFlat ? s.tint : s.tint ?? s.foreground, 'accent');
    c.fill$_$_$_$gradient$border$borderInk$dash(layout.track, radii, palette.ink$_$_(s.background, 'track'));
    if (isFlat) {
        c.clipping(layout.track, radii, inner => inner.fill$_$_$_$gradient$border$borderInk$dash(layout.fill, radii, ink));
    } else {
        c.fill$_$_$_$gradient$border$borderInk$dash(layout.fill, radii.clamped(layout.fill.size), ink);
    }
    if (layout.tick != null) c.fill$_$_(layout.tick, ink);
    const knob = layout.knob;
    if (knob == null) return;
    const radius = knob.width / 2;
    if (isFlat) {
        c.fill$_$_$_$gradient$border$borderInk$dash(knob, Radii.init$_(radius), palette.ink$_$_(s.borderColor, 'separator'));
        c.fill$_$_$_$gradient$border$borderInk$dash(knob.insetBy(1, 1), Radii.init$_(radius - 1), palette.ink$_$_(s.foreground, 'card'));
    } else {
        c.shadow$_$radius$dx$dy$blur$_(knob, radius, 0, isSmall ? 0.5 : 1, isSmall ? 0.75 : 2, new Ink(0, 0, 0, isSmall ? 0.5 : 0.25));
        c.fill$_$_$_$gradient$border$borderInk$dash(knob, Radii.init$_(radius), new Ink(1, 1, 1));
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        slider(e, canvas, rect) {
            const c = canvas.moved(rect.minX, rect.minY, 1), size = rect.size;
            const palette = this.palette;
            const s = e.style, device = Math.max(1, this.scale);
            const scrub = this.scrub;
            const fraction = (scrub != null && scrub.element === e ? scrub.fraction : null) ?? SliderBar.fraction$_(e);
            if (s.vertical) {
                const bar = SliderBar.upright(size, fraction, s.padding, s.lineWidth ?? 4, device), radii = Radii.init$_(bar.track.width / 2), radius = bar.knob.width / 2;
                c.fill$_$_$_$gradient$border$borderInk$dash(bar.track, radii, palette.ink$_$_(s.background, 'track'));
                c.fill$_$_$_$gradient$border$borderInk$dash(bar.fill, radii, palette.ink$_$_(s.tint, 'accent'));
                c.shadow$_$radius$dx$dy$blur$_(bar.knob, radius, 0, 2, 5, new Ink(0, 0, 0, 0.3));
                c.fill$_$_$_$gradient$border$borderInk$dash(bar.knob, Radii.init$_(radius), palette.ink$_$_(s.foreground, 'card'), null, 2,
                    palette.ink$_$_(fraction === 0 ? s.offTint ?? s.borderColor : s.borderColor, 'accent'));
                return;
            }
            track(this, e, c, size, device);
        },
    });
}
