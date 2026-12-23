import { CGRect, CGSize } from './geometry.js';
import { Range, rounded, intTrunc, eq } from './swift.js';
import { K } from './Value.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomStepOption {
    constructor(title, image, label) {
        this.title = title;
        this.image = image;
        this.label = label;
    }
    clone() { return new LoomStepOption(this.title, this.image, this.label); }
    equals(o) { return o instanceof LoomStepOption && this.title === o.title && this.image === o.image && this.label === o.label; }

    static read(steps) {
        return (steps.asList ?? []).map(step => {
            if (step.k !== K.record) return new LoomStepOption(step.text, '', step.text);
            const fields = step.v;
            const title = fields.get('title')?.text ?? '';
            return new LoomStepOption(title, fields.get('image')?.text ?? '', fields.get('label')?.text ?? title);
        });
    }

    static markers(value) {
        const list = value.asList;
        if (list == null || list.length !== 2) return [];
        const low = list[0].asDouble, high = list[1].asDouble;
        if (low == null || high == null) return [];
        return [low, high];
    }
}

export class LoomStepSliderGeometry {
    static get thumbSize() { return new CGSize(32, 20); }
    static get liftedThumbSize() { return new CGSize(46, 28); }
    static square = 10;
    static dot = 4;

    constructor(size, count, insets, titled, markerWidths, scale) {
        this.size = size.clone();
        this.count = count;
        this.leading = insets.leading;
        this.trailing = insets.trailing;
        this.top = insets.top;
        this.shift = titled ? 24 - insets.bottom : 0;
        this.markerWidths = markerWidths.slice();
        const minWidth = markerWidths.length > 0 ? markerWidths[0] : 0;
        const maxWidth = markerWidths.length > 1 ? markerWidths[1] : 0;
        const gap = markerWidths.length === 0 ? 0 : 20;
        this.lineWidth = smax(0, size.width - (insets.leading + minWidth) - (insets.trailing + maxWidth) - gap * 2);
        this.minX = insets.leading + minWidth + gap;
        const s = smax(1, scale);
        const even = this.lineWidth / smax(1, count - 1);
        this.per = even < LoomStepSliderGeometry.dot ? even : rounded(even * s, 'down') / s;
    }

    clone() { return Object.assign(Object.create(LoomStepSliderGeometry.prototype), this, { size: this.size.clone(), markerWidths: this.markerWidths.slice() }); }
    equals(o) {
        return o instanceof LoomStepSliderGeometry && this.size.equals(o.size) && this.count === o.count && this.leading === o.leading
            && this.trailing === o.trailing && this.top === o.top && this.shift === o.shift && eq(this.markerWidths, o.markerWidths)
            && this.minX === o.minX && this.lineWidth === o.lineWidth && this.per === o.per;
    }

    focusX(width) { return rounded((this.size.width - width) / 2); }
    focusY(height) { return rounded((this.size.height - height) / 2) + this.shift; }

    get lineY() { return this.focusY(2); }
    get lineEnd() { return this.minX + this.lineWidth; }
    get squareY() { return this.focusY(LoomStepSliderGeometry.square); }
    get thumbCenterY() { const t = LoomStepSliderGeometry.thumbSize; return this.focusY(t.height) + t.height / 2; }

    get marks() { return new Range(0, this.per < LoomStepSliderGeometry.dot ? 0 : smax(0, this.count)); }

    get titleStride() {
        return this.per < LoomStepSliderGeometry.dot
            ? intTrunc(smin(smax(1, this.count), rounded(LoomStepSliderGeometry.dot / this.per, 'up')))
            : 1;
    }

    center(index) { return this.minX + this.per * index; }

    static index(value, count) {
        if (!(Number.isFinite(value) && count > 0)) return 0;
        return intTrunc(smin(smax(rounded(value), 0), count - 1));
    }

    centerX(position) {
        if (!(this.count > 0)) return this.minX;
        const clamped = smin(smax(position, 0), this.count - 1);
        const lower = intTrunc(rounded(clamped, 'down'));
        const upper = smin(lower + 1, this.count - 1);
        return this.center(lower) + (this.center(upper) - this.center(lower)) * (clamped - lower);
    }

    static isPassed(index, position) { return index <= position + 0.001; }

    remainder(position) { return smax(0, this.lineEnd - (this.minX + this.per * position)); }

    position(x) {
        if (!(this.count > 1 && this.per > 0)) return 0;
        return smax(0, smin((x - this.minX) / this.per, this.count - 1));
    }

    get lineRect() { return new CGRect(this.minX, this.lineY, this.lineWidth, 2); }

    squareRect(index) {
        const sq = LoomStepSliderGeometry.square;
        return new CGRect(this.center(index) - (index > 0 ? sq / 2 : 0), this.squareY, sq, sq);
    }

    dotRect(index) {
        const inset = (LoomStepSliderGeometry.square - LoomStepSliderGeometry.dot) / 2;
        return this.squareRect(index).insetBy(inset, inset);
    }

    markerRect(index, marker) {
        return new CGRect(index === 0 ? this.leading : this.size.width - this.trailing - marker.width, this.focusY(marker.height), marker.width, marker.height);
    }

    captionRect(caption) {
        return new CGRect(this.focusX(caption.width), this.top, caption.width, caption.height);
    }

    titleRects(index, title, image) {
        const square = this.squareRect(index);
        let x = smin(smax(square.minX - title.width / 2 + 4, this.minX), this.lineEnd - title.width);
        if (index === this.count - 1) x = smin(x, square.minX + 5 - title.width);
        const y = square.minY - 15 - title.height;
        const icon = image == null ? null : new CGRect(x - image.width + 4, y, image.width, image.height);
        return { title: new CGRect(icon == null ? x : x + 6, y, title.width, title.height), image: icon };
    }

    thumbRect(position) {
        const s = LoomStepSliderGeometry.thumbSize;
        return new CGRect(this.centerX(position) - s.width / 2, this.thumbCenterY - s.height / 2, s.width, s.height);
    }

    liftedRect(rest) {
        const s = LoomStepSliderGeometry.liftedThumbSize;
        return new CGRect(rest.midX - s.width / 2, rest.midY - s.height / 2, s.width, s.height);
    }

    get pressArea() {
        if (!(this.count > 0)) return CGRect.null;
        const first = this.center(0), last = this.center(this.count - 1);
        return new CGRect(first - 20, this.thumbCenterY - 16, last - first + 40, 32);
    }

    get stepRects() {
        const y = this.focusY(20);
        const out = [];
        for (let i = 0; i < this.count; i++) out.push(new CGRect(this.center(i) - 10, y, 20, 20));
        return out;
    }
}
