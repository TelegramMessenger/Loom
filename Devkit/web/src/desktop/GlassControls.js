import { GlassSegmentedSelection } from '../core/GlassSegmentedSelection.js';
import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { doubleText } from '../core/swift.js';
import { now as monotonic } from '../core/dispatch.js';
import { MetalGlassPress, MetalGlassSpring, MetalGlassSpringValue, MetalGlassSegmentedLens, MetalGlassSegmentedLayout } from '../core/MetalGlassControls.js';
import { GlassProgramMask, GlassProgramBuilder } from '../core/GlassProgramBuilder.js';
import { GlassProgramSegmented } from '../core/GlassProgramSegmented.js';
import { Palette } from './Theme.js';
import { GlassHost } from './Glass.js';
import { GlassRenderer, GlassKey, GlassCacheID } from './GlassRenderer.js';
import { H, f32, bool, boolResult, f32Result, u32Result } from './host.js';

let stamp = monotonic();

export class GlassClock {
    static override = null;
    static frameTime = 0.0;

    static frame(time) {
        GlassClock.frameTime = time;
        stamp = monotonic();
    }

    static now() {
        if (GlassClock.override !== null) return GlassClock.override();
        if (GlassHost.capturing) return GlassClock.frameTime;
        return GlassClock.frameTime + (monotonic() - stamp);
    }
}

export class GlassLabel {
    constructor(fields) {
        this.x = 0;
        this.y = 0;
        this.width = 0;
        this.height = 0;
        this.advance = 0.0;
        this.coverage = [];
        if (fields) Object.assign(this, fields);
    }
    clone() { return new GlassLabel(this); }
}

export class GlassLabels {
    constructor() {
        this.rasterize = (text, scale, at, light) => {
            const made = H.loom_label_mask(text, Palette.system, f32(MetalGlassSegmentedLayout.fontSize), f32(400), f32(scale), f32(at.x), f32(at.y), bool(light));
            const label = new GlassLabel({ x: Number(made.x) | 0, y: Number(made.y) | 0, width: u32Result(made.width), height: u32Result(made.height), advance: f32Result(made.advance) });
            const count = label.width * label.height;
            if (count > 0) {
                const pixels = new Uint8Array(count);
                if (boolResult(H.loom_label_mask_read({ data: pixels, length: count }))) label.coverage = Array.from(pixels);
            }
            return label;
        };
        this.cache = new Map();
    }

    label(text, scale, at, light) {
        const fx = at.x * scale, fy = at.y * scale;
        const wholeX = Math.floor(fx), wholeY = Math.floor(fy);
        const key = `${light}|${doubleText(scale)}|${Math.trunc((fx - wholeX) * 16)}|${Math.trunc((fy - wholeY) * 16)}|${text}`;
        let made;
        const kept = this.cache.get(key);
        if (kept !== undefined) {
            made = kept.clone();
        } else {
            made = this.rasterize(text, scale, at, light);
            made.x -= Math.trunc(wholeX);
            made.y -= Math.trunc(wholeY);
            if (this.cache.size > 256) this.cache.clear();
            this.cache.set(key, made.clone());
        }
        made.x += Math.trunc(wholeX);
        made.y += Math.trunc(wholeY);
        return made;
    }

    advance(text, scale) { return this.label(text, scale, CGPoint.zero, false).advance; }

    mask(text, scale, at, light) {
        const made = this.label(text, scale, at, light);
        if (!(made.width > 0 && made.coverage.length === made.width * made.height)) return null;
        return new GlassProgramMask(made.coverage, made.width, made.height, new CGRect(made.x / scale, made.y / scale, made.width / scale, made.height / scale));
    }
}

export class SegmentedGlass {
    constructor(element, layout, selected) {
        this.element = element;
        this.labels = layout.labels;
        this.size = layout.size;
        this.model = new MetalGlassSegmentedLens(layout, selected ?? 0);
        this.selection = new GlassSegmentedSelection(selected);
        this.origin = CGPoint.zero;
    }

    configure(labels, size, selected, layout) {
        if (!sameStrings(labels, this.labels) || size !== this.size) {
            this.labels = labels;
            this.size = size;
            this.model.setLayout(layout(), selected ?? this.model.selected);
            this.selection = new GlassSegmentedSelection(selected);
        }
        if (selected == null) return;
        const next = this.selection.follow(selected, this.model.pressing);
        if (next === null) return;
        this.model.setSelected(next.index, next.animated, GlassClock.now());
    }

    local(p) { return new CGPoint(p.x - this.origin.x, p.y - this.origin.y); }

    press(p) {
        const q = this.local(p);
        this.model.mouseDown(q.x, q.y, GlassClock.now());
    }

    drag(p) {
        const q = this.local(p);
        this.model.mouseDragged(q.x, q.y, GlassClock.now());
    }

    release(p) {
        if (!this.model.pressing) return null;
        const q = this.local(p);
        this.model.mouseUp(q.x, q.y, GlassClock.now());
        const index = this.model.releasedSelection ?? this.model.selected;
        this.selection.release(index);
        return index;
    }

    hover(p) {
        if (p != null) return this.model.pointerMoved(this.local(p).x, GlassClock.now());
        return this.model.pointerExited(GlassClock.now());
    }

    cancel() {
        if (this.model.pressing) this.model.cancel(GlassClock.now());
    }

    index(p) { return this.model.layout.pill(this.local(p).x); }
}

function sameStrings(a, b) { return a.length === b.length && a.every((s, i) => s === b[i]); }

export class PressGlass {
    constructor(element, local) {
        this.element = element;
        this.press = MetalGlassPress.init$width$height(element.frame.width, element.frame.height);
        this.press.press(local, GlassClock.now());
    }

    state(t) {
        const now = this.press.state(t);
        const moving = [0.02, 0.05, 0.11].some(offset => {
            const later = this.press.state(t + offset);
            return Math.abs(later.scale - now.scale) > 1e-4 || Math.abs(later.glowOpacity - now.glowOpacity) > 1e-3 || Math.abs(later.bigGlowOpacity - now.bigGlowOpacity) > 1e-3
                || Math.abs(later.glowSize - now.glowSize) > 0.05 || Math.hypot(later.glowCenter.x - now.glowCenter.x, later.glowCenter.y - now.glowCenter.y) > 0.05;
        });
        return { state: now, moving };
    }
}

export class LensGlass {
    constructor(element) {
        this.element = element;
        this.lifted = false;
        this.width = new MetalGlassSpringValue(0);
        this.height = new MetalGlassSpringValue(0);
        this.progress = new MetalGlassSpringValue(0);
    }

    lift(value, rest, size) {
        if (value === this.lifted) return;
        this.lifted = value;
        const t = GlassClock.now(), q = MetalGlassPress.clockStep;
        if (value && this.progress.target === 0 && this.progress.isSettled(t)) {
            this.width = new MetalGlassSpringValue(rest.width);
            this.height = new MetalGlassSpringValue(rest.height);
        }
        const spring = value ? MetalGlassSpring.lift : MetalGlassSpring.drop;
        const goal = value ? size : rest;
        this.width.retarget(goal.width, spring, t, q);
        this.height.retarget(goal.height, spring, t, q);
        this.progress.retarget(value ? 1 : 0, spring, t, q);
    }

    shown(t) {
        return { progress: Math.min(1, Math.max(0, this.progress.value$at(t))), size: new CGSize(Math.max(0, this.width.value$at(t)), Math.max(0, this.height.value$at(t))) };
    }

    moving(t) { return ![this.width, this.height, this.progress].every(v => v.isSettled(t)); }

    resting(t) { return !this.lifted && !this.moving(t) && this.progress.target === 0; }
}

export function install() {
    Object.assign(GlassRenderer.prototype, {
        lens(element, rect, progress, dark) {
            const key = new GlassKey({ numbers: [rect.minX, rect.minY, rect.width, rect.height, progress, dark ? 1 : 0], text: [] });
            return this.draw(new GlassCacheID({ element, part: 2 }), key, () => {
                const canvas = GlassRenderer.canvas, scale = GlassHost.scale;
                const plan = GlassProgramBuilder.lensPlan(rect, canvas, scale);
                if (plan == null) return rect.intersects(GlassRenderer.visible) ? null : [];
                return GlassRenderer.program(plan, b => b.lens(rect, canvas, scale, progress, dark, true, plan));
            });
        },

        segmented(element, frame, labels) {
            const picture = frame.picture;
            return this.draw(new GlassCacheID({ element, part: 3 }), new GlassKey({ numbers: picture.numbers, text: picture.text }), () => {
                const scale = GlassHost.scale;
                const planned = frame.plan$canvas$scale$gamma(GlassRenderer.canvas, scale, GlassRenderer.gamma);
                if (planned == null) {
                    return new CGRect(frame.origin.x, frame.origin.y, frame.layout.controlSize.width, frame.layout.controlSize.height).intersects(GlassRenderer.visible) ? null : [];
                }
                const plan = planned.plan;
                const masks = frame.layout.labels.map((text, i) => {
                    const at = GlassProgramSegmented.labelBaseline(frame.layout, i);
                    return labels.mask(text, scale, new CGPoint(at.x + frame.origin.x, at.y + frame.origin.y), frame.dark);
                });
                return GlassRenderer.program(plan, b => b.segmented(frame, plan, masks));
            });
        },
    });
}
