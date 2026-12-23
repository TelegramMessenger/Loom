import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { NodeKind } from '../core/Document.js';
import { Element } from '../core/Runtime.js';
import { Value } from '../core/Value.js';
import { ColorRef, Align } from '../core/Style.js';
import { LoomSegmentsState, LoomSegmentsLayout } from '../core/SegmentsState.js';
import { LoomSegmentIconStrip } from '../core/SegmentIcons.js';
import { LoomSegmentOption } from '../core/SegmentOptions.js';
import { LoomSegmentSelection } from '../core/SegmentSelection.js';
import { LoomSegmentsGeometry } from '../core/SegmentsGeometry.js';
import { LoomSegmentsInks } from '../core/SegmentsInks.js';
import { LoomSlideMotion } from '../core/SlideMotion.js';
import { Track } from './Animations.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Ink } from './Theme.js';
import { H } from './host.js';

export class SegmentStrip {
    constructor(element) {
        this.element = element;
        this.slides = true;
        this.state = new LoomSegmentsState();
        this.place = null;
        this.options = null;
        this.icons = [];
    }

    get offset() { return this.state.scrollOffset; }
    get isHeld() { return this.state.isTracking; }

    update(e, layout, time) {
        const changed = this.options !== null && !this.options.equals(e.style.steps);
        this.options = e.style.steps;
        this.state.layout = layout.shape;
        const shows = this.state.selectedIndex != null && this.slides;
        if (this.icons.length > layout.icons.length) this.icons.splice(layout.icons.length);
        while (this.icons.length < layout.icons.length) this.icons.push(new LoomSegmentIconStrip());
        layout.icons.forEach((names, index) => this.icons[index].update(names, shows, time));
        if (changed) this.state.dropTracking();
        this.perform(this.state.apply(layout.selected, e.style.position, layout.slots.length, changed && e.style.overlapping, true), time);
        this.state.fitViewport();
    }

    scroll(offset) { this.state.scroll(offset); }

    reveal(index) { this.state.reveal(index); }

    press(p, time) {
        if (this.state.press(p)) this.perform(this.state.lift(false), time);
    }

    drag(p, time) { this.perform(this.state.drag(p), time); }

    release(p, time) {
        const { pick, change } = this.state.release(p);
        this.perform(change, time);
        return pick?.index ?? null;
    }

    cancel(time) { this.perform(this.state.cancel(), time); }

    pill(time) {
        const shown = this.place;
        if (shown === null) return null;
        const value = shown.aim(shown.target, null, time);
        this.place = shown;
        return { place: value, moves: shown.running };
    }

    perform(change, time) {
        if (change.$ !== 'selection') {
            if (this.state.position == null) this.place = null;
            return;
        }
        const target = change._0, animated = change.animated;
        const movement = this.state.select(target, animated && this.slides, time, () => !this.slides);
        if (movement.transition.$ === 'spring' && this.place !== null) {
            this.place.aim(target, LoomSlideMotion.curve(movement.transition._0), time);
        } else {
            this.place = new Track(target);
        }
    }
}

export class SegmentsLayout {
    constructor(e, type, offset = 0) {
        const s = e.style, padding = s.padding, options = LoomSegmentOption.read(s.steps), face = SegmentsLayout.face(e, type);
        const rect = new CGRect(padding.leading, padding.top, Math.max(0, e.frame.width - padding.horizontal), Math.max(0, e.frame.height - padding.top - padding.bottom));
        this.rect = rect;
        this.labels = options.map(o => type.line(o.title, face, new Ink(0, 0, 0)));
        this.icons = options.map(o => o.icons);
        const shape = new LoomSegmentsLayout();
        shape.bounds = new CGRect(0, 0, rect.size.width, rect.size.height);
        shape.labelSizes = SegmentsLayout.sizes(this.labels, options);
        shape.compact = s.compact;
        shape.overlapping = s.overlapping;
        shape.elementRightToLeft = e.rightToLeft;
        shape.fillsHeight = true;
        this.shape = shape;
        this.slots = shape.slots(offset).map(r => r.offsetBy(rect.minX, rect.minY));
        this.selected = LoomSegmentSelection.exactIndex(s.value, this.labels.length);
    }

    get limit() { return this.shape.maximumScrollOffset; }

    static face(e, type) {
        const font = e.effectiveFont.clone();
        font.style = null;
        font.monospaced = null;
        font.digits = null;
        font.size = e.style.compact ? 13 : 14;
        font.weight = 'medium';
        return type.palette.face(font);
    }

    static sizes(labels, options) {
        const n = Math.min(labels.length, options.length), out = [];
        for (let i = 0; i < n; i++) out.push(LoomSegmentsGeometry.itemSize(labels[i].size, options[i].icons.length));
        return out;
    }

    static measure(e, type, maxWidth) {
        const s = e.style, options = LoomSegmentOption.read(s.steps), face = SegmentsLayout.face(e, type);
        const widths = SegmentsLayout.sizes(options.map(o => type.line(o.title, face, new Ink(0, 0, 0))), options).map(z => z.width);
        if (s.overlapping) {
            const height = s.compact ? LoomSegmentsGeometry.compactHeight : LoomSegmentsGeometry.height;
            const frames = LoomSegmentsGeometry.overlappingFrames(widths, height);
            return new CGSize(frames.length > 0 ? frames[frames.length - 1].maxX : 0, height);
        }
        if (!(s.width == null && s.maxWidth !== Infinity && s.widthPercent == null)) return null;
        return LoomSegmentsGeometry.contentSize(widths, s.fit || options.some(o => o.icons.length > 0), s.compact, maxWidth);
    }

    pill(place) { return this.shape.pillFrame(place, this.slots); }

    inner(p) { return new CGPoint(p.x - this.rect.minX, p.y - this.rect.minY); }

    index(p) {
        if (!this.rect.contains(p) || this.slots.length === 0) return null;
        const last = this.slots[this.slots.length - 1];
        if (!(this.shape.overlapping || (this.shape.rightToLeft ? p.x >= last.minX : p.x < last.maxX))) return null;
        return this.shape.pressedSlot(p, this.slots);
    }
}

function titles(painter, e, layout, c) {
    const s = e.style, scale = painter.tilts.scale, strip = painter.strip(e), shown = layout.slots.length === 0 ? null : strip.pill(painter.clock.now);
    const palette = painter.palette;
    if (shown?.moves === true) painter.again(1.0 / 60);
    const inks = new LoomSegmentsInks(s.backdrop, palette.isDark);
    const ink = inks.isWhite ? new Ink(1, 1, 1) : palette.ink$_$_(ColorRef.token('text'), 'text');
    if (shown !== null) {
        const pill = layout.pill(shown.place);
        c.fill$_$_$_$gradient$border$borderInk$dash(pill, Radii.init$_(pill.height / 2), ink.opaque(inks.pillAlpha));
    }
    const n = Math.min(layout.labels.length, layout.slots.length);
    for (let index = 0; index < n; index++) {
        const label = layout.labels[index], slot = layout.slots[index];
        const shape = layout.shape, size = shape.labelSizes[index];
        const frame = shape.labelFrame(size, slot, scale), text = shape.textFrame(label.size, size, scale);
        const top = layout.rect.minY + frame.minY;
        c.text(label, frame.minX + text.minX, top + text.minY, text.width, Align.start, ink);
        const { icons: poses, moves } = strip.icons[index].poses(painter.clock.now, name => !painter.images.loading(name),
            at => shape.iconFrame(at, label.size.width, size, scale));
        if (moves) painter.again(1.0 / 60);
        for (const pose of poses) {
            if (!(pose.opacity > 0)) continue;
            const c2 = c.clone();
            c2.alpha *= pose.opacity;
            painter.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(pose.name, c2, pose.frame.offsetBy(frame.minX, top), new Radii(), 'fit', ink, null);
        }
    }
}

export function install() {
    Object.defineProperty(Element.prototype, 'glassBackdrop', {
        configurable: true,
        get() { return this.kind === NodeKind.segments && !this.style.backdrop.equals(Value.null) ? LoomSegmentsGeometry.glass(this.style.backdrop) : this.style.backdrop; },
    });

    Object.assign(Painter.prototype, {
        strip(e) {
            const known = this.segmentStrips.get(e);
            if (known !== undefined && known.element === e) return known;
            const made = new SegmentStrip(e);
            this.segmentStrips.set(e, made);
            return made;
        },

        segmentsLayout(e) {
            const strip = this.strip(e);
            strip.slides = !this.reducesMotion;
            if (strip.isHeld && (this.pressed !== e || e.style.disabled)) strip.cancel(this.clock.now);
            const layout = new SegmentsLayout(e, this.type, strip.offset), offset = strip.offset;
            strip.update(e, layout, this.clock.now);
            return strip.offset === offset ? layout : new SegmentsLayout(e, this.type, strip.offset);
        },

        scrollsTitles(e) { return e.kind === NodeKind.segments && this.glassControl(e) == null && this.segmentsLayout(e).limit > 0; },

        holdTitles(e, p) {
            const layout = this.segmentsLayout(e);
            if (layout.index(p) === null) return;
            this.strip(e).press(layout.inner(p), this.clock.now);
            H.loom_host_redraw();
        },

        dragTitles(e, p) {
            const strip = this.strip(e);
            if (!strip.isHeld) return;
            strip.drag(this.segmentsLayout(e).inner(p), this.clock.now);
            H.loom_host_redraw();
        },

        releaseTitles(e, p) {
            const strip = this.strip(e);
            if (!strip.isHeld) return null;
            try {
                if (p == null || e.style.disabled) {
                    strip.cancel(this.clock.now);
                    return null;
                }
                const padding = e.style.padding;
                return strip.release(new CGPoint(p.x - padding.leading, p.y - padding.top), this.clock.now);
            } finally {
                H.loom_host_redraw();
            }
        },

        scrollTitles(e, offset) {
            this.segmentsLayout(e);
            this.strip(e).scroll(offset);
            H.loom_host_redraw();
        },

        segments(e, c) {
            const s = e.style, layout = this.segmentsLayout(e);
            if (s.background != null || s.backdrop.equals(Value.null)) c.fill$_$_$_$gradient$border$borderInk$dash(layout.rect, Radii.init$_(layout.rect.height / 2), this.palette.ink$_$_(s.background, 'surface'));
            if (!(layout.limit > 0)) return titles(this, e, layout, c);
            c.clipping(layout.rect, Radii.init$_(layout.rect.height / 2), inner => titles(this, e, layout, inner));
        },

        segment(e, p) {
            const control = this.glassControl(e);
            if (control != null) return control.index(p);
            return this.segmentsLayout(e).index(p);
        },
    });
}
