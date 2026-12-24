import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { ColorRef, Align } from '../core/Style.js';
import { LoomTiming, LoomTimingCurve } from '../core/Motion.js';
import { LoomSearchFieldModel, LoomSearchFieldLayout, LoomSearchFieldState } from '../core/SearchFieldModel.js';
import { LoomSearchFieldIcon } from '../core/SearchFieldIcon.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { H, u32, bool, f32 } from './host.js';

export class SearchLayout {
    static textPadding = 5;
    static promptPadding = 2;

    constructor(e, block, focused, hasText) {
        const s = e.style, padding = s.logicalPadding;
        this.promptSize = new CGSize(Math.ceil(block.size.width), Math.ceil(block.size.height));
        this.mirrored = e.rightToLeft;
        this.model = new LoomSearchFieldModel(focused ? LoomSearchFieldState.focus : LoomSearchFieldState.none, hasText, false, s.loading, false, s.stripWheel);
        this.frames = new LoomSearchFieldLayout(e.frame.size, new CGSize(this.promptSize.width + SearchLayout.promptPadding * 2, this.promptSize.height),
            LoomSearchFieldIcon.magnifier.size, LoomSearchFieldIcon.clear.size, 0, this.model.showsText,
            s.stripWheel ? new LoomSearchFieldLayout.BareInsets(padding.leading, padding.trailing) : null);
    }

    get area() {
        const input = this.frames.inputFrame;
        return this.placed(new CGRect(input.minX + SearchLayout.textPadding, 0, Math.max(0, input.width - SearchLayout.textPadding * 2), this.frames.size.height));
    }

    get icon() {
        if (this.model.isBare) return null;
        return this.placed(this.frames.iconFrame.offsetBy(this.frames.holderFrame.minX, this.frames.holderFrame.minY));
    }

    get prompt() {
        if (this.model.isBare || this.model.hasText) return null;
        return this.placed(new CGRect(this.frames.holderFrame.minX + this.frames.placeholderFrame.minX + SearchLayout.promptPadding, 0, this.promptSize.width, this.frames.size.height));
    }

    get spinner() { return this.model.showsSpinner ? this.placed(this.frames.spinnerFrame) : null; }

    clear(scale) { return this.model.showsClear && !this.model.isBare ? this.placed(this.frames.clearFrame(scale)) : null; }

    cancels(point, scale) {
        const p = this.mirrored ? new CGPoint(this.frames.size.width - point.x, point.y) : point;
        return this.model.release(p, this.model.pressesClear(p, this.frames, scale), true, this.frames, scale) === LoomSearchFieldModel.Release.cancel;
    }

    placed(rect) {
        return this.mirrored ? new CGRect(this.frames.size.width - rect.maxX, rect.minY, rect.width, rect.height) : rect;
    }
}

let slideCurve = null;

export class SearchSlide {
    static duration = 0.2;
    static get curve() { return slideCurve ??= new LoomTimingCurve(LoomTiming.named('easeOut')); }

    constructor() {
        this.target = null;
        this.focused = false;
        this.from = 0.0;
        this.start = 0.0;
    }

    static of(e) {
        if (e.renderObject instanceof SearchSlide) return e.renderObject;
        const slide = new SearchSlide();
        e.renderObject = slide;
        return slide;
    }

    offset(x, focused, still, time) {
        if (this.target !== null && focused !== this.focused && !still) {
            this.from = this.target + this.remaining(time) - x;
            this.start = time;
        } else if (x !== this.target || still) {
            this.from = 0;
        }
        this.target = x;
        this.focused = focused;
        return this.remaining(time);
    }

    remaining(time) {
        const progress = (time - this.start) / SearchSlide.duration;
        return this.from === 0 || progress >= 1 ? 0 : this.from * (1 - SearchSlide.curve.value(Math.max(0, progress)));
    }
}

function disc(c, center, r) {
    const x = center.x, y = center.y, k = r * 0.5522847498;
    c.move(x + r, y);
    c.cubic(x + r, y + k, x + k, y + r, x, y + r);
    c.cubic(x - k, y + r, x - r, y + k, x - r, y);
    c.cubic(x - r, y - k, x - k, y - r, x, y - r);
    c.cubic(x + k, y - r, x + r, y - k, x + r, y);
    H.loom_path_close();
}

export function install() {
    Object.assign(Painter.prototype, {
        search(e, search, block, c) {
            const palette = this.palette;
            const gray = palette.ink$_$_(ColorRef.token('grayIcon'), 'secondary');
            const spinner = search.spinner;
            if (spinner !== null) this.spinnerFins(c, spinner, palette.ink$_$_(e.effectiveForeground, 'text'));
            const clear = search.clear(this.scale);
            if (clear !== null) this.icon(LoomSearchFieldIcon.clear, c, clear, gray);
            const frame = search.icon;
            if (frame === null) return 0;
            const shift = SearchSlide.of(e).offset(frame.minX, search.model.state === LoomSearchFieldState.focus, this.reducesMotion, this.time);
            if (shift !== 0) this.again(1.0 / 60);
            c.clipping(new CGRect(0, 0, e.frame.size.width, e.frame.size.height), new Radii(), inner => {
                this.icon(LoomSearchFieldIcon.magnifier, inner, frame.offsetBy(shift, 0), palette.ink$_(e.style.tint) ?? gray);
                const prompt = search.prompt;
                if (prompt === null) return;
                inner.text(block, prompt.minX + shift, (prompt.height - block.size.height) / 2, prompt.width, Align.start);
            });
            return shift;
        },

        icon(icon, canvas, frame, ink) {
            const c = canvas.clone();
            const fit = frame.width / icon.side;
            c.t = Affine.scale(fit, fit).then(Affine.translation(frame.minX, frame.minY)).then(c.t);
            const center = new CGPoint(icon.circle.midX, icon.circle.midY), radius = icon.circle.width / 2, width = LoomSearchFieldIcon.lineWidth;
            if (!icon.isSolid) {
                c.arc(center, radius, 0, 2 * Math.PI, width, ink);
                H.loom_path_begin();
                for (const line of icon.lines) {
                    c.move(line.start.x, line.start.y);
                    c.line(line.end.x, line.end.y);
                }
                H.loom_path_stroke(u32(ink.faded(c.alpha).packed), f32(width * c.t.magnitude), u32(1), u32(1));
                return;
            }
            H.loom_path_begin();
            disc(c, center, radius);
            const half = width / 2, bend = half * 0.5522847498;
            const arms = icon.lines.flatMap(l => [l.start, l.end]);
            arms.sort((a, b) => {
                const x = Math.atan2(a.y - center.y, a.x - center.x), y = Math.atan2(b.y - center.y, b.x - center.x);
                return x < y ? -1 : y < x ? 1 : 0;
            });
            arms.forEach((arm, index) => {
                const dx = arm.x - center.x, dy = arm.y - center.y, length = Math.hypot(dx, dy), ux = dx / length, uy = dy / length;
                const at = (along, across) => [center.x + ux * along - uy * across, center.y + uy * along + ux * across];
                const inner = at(half, -half), near = at(length, -half), a = at(length + bend, -half), b = at(length + half, -bend), tip = at(length + half, 0);
                const d = at(length + half, bend), f = at(length + bend, half), far = at(length, half);
                if (index === 0) c.move(inner[0], inner[1]);
                else c.line(inner[0], inner[1]);
                c.line(near[0], near[1]);
                c.cubic(a[0], a[1], b[0], b[1], tip[0], tip[1]);
                c.cubic(d[0], d[1], f[0], f[1], far[0], far[1]);
            });
            H.loom_path_close();
            H.loom_path_fill(u32(ink.faded(c.alpha).packed), bool(true));
        },
    });
}
