import { CGRect } from '../core/geometry.js';
import { LoomColorPickerState, LoomColorPickerGeometry } from '../core/ColorPickerState.js';
import { Gradient, Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { H, u32, bool, f32 } from './host.js';

export class ColorPicker {
    constructor() {
        this.state = new LoomColorPickerState();
    }

    static of(e) {
        const picker = e.renderObject instanceof ColorPicker ? e.renderObject : new ColorPicker();
        e.renderObject = picker;
        picker.state.show(e.style.markers.asString ?? null);
        return picker;
    }

    get color() { return this.state.color; }
    get hex() { return this.color.hex; }

    press(p, size) { return this.state.press(p, size); }

    drag(p, size) { return this.state.drag(p, size); }

    paint(c, bounds, clip) {
        if (clip != null) return c.clipping(bounds, clip, inner => this.paint(inner, bounds, null));
        const color = this.color;
        const layout = new LoomColorPickerGeometry(bounds.size), hue = color.hue, saturation = color.saturation, brightness = color.brightness;
        const white = new Ink(1, 1, 1), black = new Ink(0, 0, 0), gray = new Ink(brightness, brightness, brightness);
        c.fill$_$_(new CGRect(0, layout.plane.height, bounds.width, bounds.height - layout.plane.height), gray);
        if (layout.plane.height > 0) {
            const hues = [0, 1, 2, 3, 4, 5, 6].map(i => ({ at: i / 6, ink: Ink.init$h$s$v$a(i / 6, 1, brightness, 1) }));
            c.fill$_$_$_$gradient$border$borderInk$dash(layout.plane, new Radii(), null, new Gradient(hues, 90));
            c.fill$_$_$_$gradient$border$borderInk$dash(layout.plane, new Radii(), null, new Gradient([{ at: 0, ink: gray.opaque(0) }, { at: 1, ink: gray }], 180));
        }
        if (layout.bar.width > 0) {
            const full = Ink.init$h$s$v$a(hue, saturation, 1, 1);
            c.fill$_$_$_$gradient$border$borderInk$dash(layout.bar, Radii.init$_(14.5).clamped(layout.bar.size), null,
                new Gradient([{ at: 0, ink: full }, { at: 1, ink: black }], 90), 1, white);
        }
        if (layout.plane.height > 0) {
            const knob = layout.knob(color);
            c.shadow$_$radius$dx$dy$blur$_(knob.insetBy(4, 4), 18.5, 0, 0.75, 1.125, black.faded(0.25));
            c.fill$_$_$_$gradient$border$borderInk$dash(knob.insetBy(3, 3), Radii.init$_(19.5), Ink.init$h$s$v$a(hue, saturation, brightness, 1), null, 1, white);
        }
        if (!(layout.bar.width > 0)) return;
        const pointer = layout.pointer(color.brightness);
        c.clipping(pointer, new Radii(), c => {
            const left = pointer.minX + 0.5, right = pointer.maxX - 0.5, top = pointer.minY + 0.5, bottom = pointer.maxY - 0.5;
            for (const [base, tip] of [[top, top + 6], [bottom, bottom - 6]]) {
                H.loom_path_begin();
                c.move(left, base);
                c.line(right, base);
                c.line((left + right) / 2, tip);
                H.loom_path_close();
                H.loom_path_fill(u32(black.faded(c.alpha).packed), bool(false));
                H.loom_path_stroke(u32(white.faded(c.alpha).packed), f32(c.t.magnitude), u32(0), u32(0));
            }
        });
    }
}
