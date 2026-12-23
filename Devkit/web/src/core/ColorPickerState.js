import { CGPoint, CGRect, CGSize } from './geometry.js';
import { rounded, characters } from './swift.js';
import { LoomHSBColor } from './ThemeColors.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export class LoomHSV {
    constructor(hue, saturation, brightness) {
        this.hue = hue;
        this.saturation = saturation;
        this.brightness = brightness;
    }

    static init$packed(packed) {
        const part = shift => ((packed >>> shift) & 0xff) / 255;
        const color = LoomHSBColor.init$red$green$blue(part(16), part(8), part(0));
        return new LoomHSV(color.hue, color.saturation, color.brightness);
    }

    clone() { return new LoomHSV(this.hue, this.saturation, this.brightness); }
    equals(o) { return o instanceof LoomHSV && this.hue === o.hue && this.saturation === o.saturation && this.brightness === o.brightness; }

    get rgb() {
        const color = new LoomHSBColor(this.hue, this.saturation, this.brightness).rgb;
        return { red: color.red, green: color.green, blue: color.blue };
    }

    get packed() {
        const color = this.rgb;
        const byte = part => rounded(smax(0, smin(1, part)) * 255);
        return ((byte(color.red) << 16) | (byte(color.green) << 8) | byte(color.blue)) >>> 0;
    }

    get hex() {
        const digits = this.packed.toString(16);
        return '#' + '0'.repeat(Math.max(0, 6 - digits.length)) + digits;
    }

    static packed(text) {
        const rest = text.startsWith('#') ? characters(text).slice(1) : characters(text);
        const digits = rest.slice(0, 6).join('');
        if (!/^[0-9A-Fa-f]{6}$/.test(digits)) return null;
        return parseInt(digits, 16);
    }
}

export class LoomColorPickerGeometryPart {
    constructor(name) { this.name = name; Object.freeze(this); }
    static color = new LoomColorPickerGeometryPart('color');
    static brightness = new LoomColorPickerGeometryPart('brightness');
    toString() { return this.name; }
}

const INSET = 42;

export class LoomColorPickerGeometry {
    static get Part() { return LoomColorPickerGeometryPart; }
    static get knobSide() { return 45; }
    static get pointerSize() { return new CGSize(12, 42); }

    constructor(size) {
        this.plane = new CGRect(0, 0, size.width, smax(0, size.height - 40));
        this.bar = new CGRect(INSET, size.height - 40, smax(0, size.width - INSET * 2), 29);
    }

    knob(color) {
        const side = LoomColorPickerGeometry.knobSide;
        const plane = this.plane;
        const x = plane.width * color.hue - side / 2, y = plane.height * (1 - color.saturation) - side / 2;
        return new CGRect(smax(0, smin(x, plane.width - side)), smax(0, smin(y, plane.height - side)), side, side);
    }

    pointer(brightness) {
        const size = LoomColorPickerGeometry.pointerSize;
        const bar = this.bar;
        return new CGRect(bar.minX - size.width / 2 + bar.width * (1 - brightness), bar.minY - 6, size.width, size.height);
    }

    part(point, pointer) {
        return this.bar.width > 0 && (this.bar.contains(point) || pointer.contains(point)) ? LoomColorPickerGeometryPart.brightness : LoomColorPickerGeometryPart.color;
    }

    pick(part, point, color) {
        const unit = value => value > 0 ? smin(1, value) : 0;
        const next = color.clone();
        switch (part) {
            case LoomColorPickerGeometryPart.color:
                if (!(this.plane.width > 0 && this.plane.height > 0)) return color;
                next.hue = unit(point.x / this.plane.width);
                next.saturation = unit(1 - point.y / this.plane.height);
                break;
            case LoomColorPickerGeometryPart.brightness:
                if (!(this.bar.width > 0)) return color;
                next.brightness = unit(1 - (point.x - this.bar.minX) / this.bar.width);
                break;
        }
        return next;
    }
}

export class LoomColorPickerState {
    constructor() {
        this.color = new LoomHSV(0, 1, 1);
        this.shown = null;
        this.part = null;
    }

    clone() {
        const c = new LoomColorPickerState();
        c.color = this.color.clone();
        c.shown = this.shown;
        c.part = this.part;
        return c;
    }

    show(text, components = packed => LoomHSV.init$packed(packed)) {
        const next = text == null ? null : LoomHSV.packed(text);
        if (next === null || next === this.shown) return;
        if (this.shown === null || next !== this.color.packed) this.color = components(next);
        this.shown = next;
    }

    press(point, size, shownPointer = null) {
        const geometry = new LoomColorPickerGeometry(size);
        const part = geometry.part(point, shownPointer ?? geometry.pointer(this.color.brightness));
        this.part = part;
        this.color = geometry.pick(part, point, this.color);
        return this.color.hex;
    }

    drag(point, size) {
        const part = this.part;
        if (part === null) return null;
        const before = this.color.packed;
        const at = new CGPoint(part === LoomColorPickerGeometryPart.color ? smax(1, point.x) : point.x, point.y);
        this.color = new LoomColorPickerGeometry(size).pick(part, at, this.color);
        return this.color.packed === before ? null : this.color.hex;
    }

    release() {
        if (this.part === null) return null;
        this.part = null;
        return this.color.hex;
    }

    cancel() { this.part = null; }
}
