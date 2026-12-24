import { CGRect, CGSize } from '../core/geometry.js';
import { Value } from '../core/Value.js';
import { ColorRef, FontSpec, Align } from '../core/Style.js';
import { LoomSwipeOptionFields, LoomSwipeOptionLists } from '../core/SwipeOptions.js';
import { LoomSwipeLayout, LoomSwipeMetrics } from '../core/SwipeMotion.js';
import { LoomSwipeRun } from '../core/SwipeRun.js';
import { LoomSwipeSamples } from '../core/SwipeSamples.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { Ink } from './Theme.js';
import { H } from './host.js';

export { LoomSwipeOptionFields as SwipeOption };

function sameStrings(a, b) { return a.length === b.length && a.every((x, i) => x === b[i]); }
function sameOptions(a, b) { return a.length === b.length && a.every((x, i) => x.equals(b[i])); }

export class RowSwipe {
    constructor(e, direction, lists, options, layout, time) {
        this.element = e;
        this.id = e.style.id;
        this.rowSize = e.frame.size;
        this.lists = lists;
        this.options = options;
        this.layout = layout;
        this.run = new LoomSwipeRun(direction, time);
        this.pressed = null;
        this.aimed = false;
        this.delivered = false;
        this.refills = false;
        this.configure(false);
    }

    get direction() { return this.run.direction; }
    get motion() { return this.run.motion; }

    get primary() {
        if (this.options.length === 0) return null;
        return this.direction > 0 ? this.options[0] : this.options[this.options.length - 1];
    }
    get filling() { return this.run.isFilling; }

    configure(animated) {
        this.run.configure(this.layout.parameters(this.primary?.destructive ?? false), animated);
    }

    button(p) { return this.layout.button$at$in(p, this.motion); }
}

const Gesture = {
    row: Object.freeze({ $: 'row' }),
    drag: (_0, _1) => ({ $: 'drag', _0, _1 }),
    view: (_0, _1) => ({ $: 'view', _0, _1 }),
};

export class RowSwipes {
    constructor(type, images, clock) {
        this.type = type;
        this.images = images;
        this.clock = clock;
        this.perform = (_a, _b, _c) => {};
        this.reducesMotion = () => false;
        this.open = null;
        this.closing = [];
        this.gesture = null;
    }

    get tracks() { return this.gesture !== null; }
    get isEmpty() { return this.open === null && this.closing.length === 0; }
    get elements() { return [this.open, ...this.closing].map(s => s?.element ?? null).filter(e => e != null); }

    swipe(e) {
        if (this.open === null && this.closing.length === 0) return null;
        if (this.open?.element === e) return this.open;
        return this.closing.find(s => s.element === e) ?? null;
    }

    offset(e) {
        const swipe = this.swipe(e);
        return swipe === null ? 0 : swipe.layout.header(swipe.motion).offset;
    }

    static claims(e, x) {
        const fields = LoomSwipeOptionFields.fields(e);
        if (fields === null || !LoomSwipeOptionLists.isOffered(fields)) return false;
        return LoomSwipeOptionLists.edgeClaims(fields, () => ({ x, width: e.frame.width }));
    }

    begin(e, dx) {
        const fields = LoomSwipeOptionFields.fields(e);
        if (fields === null) return false;
        const now = this.clock.now;
        if (!LoomSwipeOptionFields.drags(fields)) {
            const swipe = this.take(e, fields, dx > 0 ? 1 : -1, now);
            if (swipe === null) return false;
            swipe.run.begin();
            swipe.run.samples.add(0, now);
            swipe.pressed = null;
            swipe.delivered = false;
            this.gesture = Gesture.row;
            this.move(dx);
            return true;
        }
        if (!LoomSwipeOptionLists.allowsDrag(fields, dx, e.rightToLeft)) return false;
        this.shut();
        const samples = new LoomSwipeSamples();
        samples.add(0, now);
        this.gesture = Gesture.drag(e, samples);
        this.report(e, samples, 'began', now);
        this.move(dx);
        return true;
    }

    beginView(e, dx) {
        this.gesture = Gesture.view(e, dx);
    }

    move(dx) {
        const now = this.clock.now;
        H.loom_host_redraw();
        const gesture = this.gesture;
        switch (gesture?.$) {
            case 'row': {
                const swipe = this.open;
                if (swipe === null) {
                    this.gesture = null;
                    return;
                }
                swipe.run.drag(swipe.run.samples.translation + dx, null, now, now, this.reducesMotion());
                break;
            }
            case 'drag': {
                const e = gesture._0, samples = gesture._1;
                samples.add(samples.translation + dx, now);
                this.gesture = Gesture.drag(e, samples);
                this.report(e, samples, 'changed', now);
                break;
            }
            case 'view': this.gesture = Gesture.view(gesture._0, gesture._1 + dx); break;
            default: break;
        }
    }

    lift(cancelled = false) {
        const ended = this.gesture;
        if (ended === null) return;
        const now = this.clock.now;
        this.gesture = null;
        H.loom_host_redraw();
        switch (ended.$) {
            case 'row': {
                const swipe = this.open;
                if (swipe === null) return;
                if (swipe.run.lift(swipe.run.samples.translation, null, now, now, cancelled, !this.reducesMotion())) {
                    const option = swipe.primary;
                    if (option !== null) this.deliver(swipe, option);
                }
                break;
            }
            case 'drag': this.report(ended._0, ended._1, cancelled ? 'cancelled' : 'ended', now); break;
            case 'view': {
                const e = ended._0, moved = ended._1;
                const action = e.style.onSwipe;
                if (cancelled || !(Math.abs(moved) > 50) || e.style.disabled || action == null) return;
                this.perform(action, e, [Value.int((moved > 0) !== e.rightToLeft ? -1 : 1)]);
                break;
            }
        }
    }

    close() {
        this.lift(true);
        const swipe = this.open;
        if (swipe === null || swipe.filling || !swipe.motion.wantsOpen) return false;
        this.settle(swipe);
        return true;
    }

    press(p, inside) {
        this.lift(true);
        const swipe = this.open;
        if (swipe === null) return false;
        swipe.run.catchUp(this.clock.now);
        const index = swipe.button(p);
        if (index !== null) {
            swipe.pressed = index;
            swipe.aimed = true;
            H.loom_host_redraw();
            return true;
        }
        this.close();
        return inside;
    }

    aim(p) {
        const swipe = this.open;
        if (swipe === null || swipe.pressed === null) return;
        swipe.aimed = swipe.button(p) === swipe.pressed;
        H.loom_host_redraw();
    }

    release(p) {
        const swipe = this.open;
        if (swipe === null || swipe.pressed === null) return;
        const pressed = swipe.pressed;
        swipe.pressed = null;
        H.loom_host_redraw();
        if (swipe.button(p) === pressed && pressed >= 0 && pressed < swipe.options.length) this.deliver(swipe, swipe.options[pressed]);
    }

    update(root) {
        const now = this.clock.now;
        for (const swipe of [this.open, ...this.closing]) {
            if (swipe !== null && !this.sync(swipe, root, now)) this.drop(swipe);
        }
        return [this.open, ...this.closing].some(s => s !== null && s.motion.isAtRest === false);
    }

    sync(swipe, root, now) {
        const e = swipe.element;
        if (e == null || !(e.parent != null || e === root)) return false;
        for (let x = e; x != null; x = x.parent) if (x.style.hidden) return false;
        if (e.style.id !== swipe.id || !e.frame.size.equals(swipe.rowSize)) return false;
        const fields = LoomSwipeOptionFields.fields(e);
        if (fields === null || LoomSwipeOptionFields.drags(fields)) return false;
        const lists = new LoomSwipeOptionLists(fields);
        if (!lists.equals(swipe.lists)) {
            const options = lists.options(swipe.direction, e.rightToLeft);
            if (!(sameStrings(options.map(o => o.group), swipe.options.map(o => o.group)) && sameStrings(options.map(o => o.destructive), swipe.options.map(o => o.destructive)))) return false;
            swipe.lists = lists;
            if (!sameOptions(options, swipe.options)) {
                swipe.run.catchUp(now);
                swipe.options = options;
                swipe.pressed = null;
                swipe.layout = this.layout(options, swipe.direction, swipe.layout.size, fields.get('style')?.asString === 'pills');
                swipe.configure(!this.reducesMotion());
            }
            if (swipe.run.awaitsUpdate) this.settle(swipe);
        }
        swipe.run.catchUp(now);
        if (!swipe.motion.isAtRest) return true;
        if (swipe.filling && !swipe.refills) {
            swipe.refills = true;
            this.clock.schedule(LoomSwipeRun.fillHold, () => {
                if (swipe.filling) this.settle(swipe);
            });
        }
        return swipe.filling || swipe.motion.wantsOpen;
    }

    take(e, fields, direction, now) {
        if (this.open?.element !== e) this.shut();
        if (this.open === null) {
            const index = this.closing.findIndex(s => s.element === e);
            if (index >= 0) this.open = this.closing.splice(index, 1)[0];
        }
        const swipe = this.open;
        if (swipe !== null) {
            const resume = swipe.run.resume(direction, now);
            if (resume === LoomSwipeRun.Resume.refused) return null;
            if (resume === LoomSwipeRun.Resume.ended) this.open = null;
        }
        if (this.open === null) {
            const lists = new LoomSwipeOptionLists(fields), options = lists.options(direction, e.rightToLeft);
            if (options.length === 0) return null;
            const size = new CGSize(Math.max(0, e.frame.width - Math.max(0, fields.get('trailingInset')?.asDouble ?? 0)), e.frame.height);
            this.open = new RowSwipe(e, direction, lists, options, this.layout(options, direction, size, fields.get('style')?.asString === 'pills'), now);
        }
        return this.open;
    }

    shut() {
        const swipe = this.open;
        if (swipe === null) return;
        this.open = null;
        this.closing.push(swipe);
        if (!swipe.filling) this.settle(swipe);
    }

    drop(swipe) {
        if (this.open === swipe) {
            this.open = null;
            if (this.gesture?.$ === 'row') this.gesture = null;
        }
        this.closing = this.closing.filter(s => s !== swipe);
    }

    settle(swipe) {
        swipe.pressed = null;
        swipe.run.close(this.clock.now, !this.reducesMotion());
        H.loom_host_redraw();
    }

    deliver(swipe, option) {
        const e = swipe.element, action = e?.style.onReveal;
        if (swipe.delivered || swipe.run.awaitsUpdate || swipe.filling || e == null || action == null) return;
        swipe.delivered = true;
        if (option.fill) {
            swipe.refills = false;
            swipe.run.fill(swipe.layout.size.width, this.clock.now, !this.reducesMotion());
        } else if (option.closeOnUpdate) {
            swipe.run.awaitUpdate();
            this.clock.schedule(LoomSwipeRun.updateTimeout, () => {
                if (swipe.run.awaitsUpdate) this.settle(swipe);
            });
        } else {
            this.settle(swipe);
        }
        this.perform(action, e, [Value.string(option.id)]);
    }

    report(e, samples, phase, now) {
        const action = e.style.onReveal;
        if (action == null) return;
        this.perform(action, e, [LoomSwipeSamples.report(phase, samples.translation, samples.velocity(now), e.frame.width, e.rightToLeft)]);
    }

    title(option, inside) {
        const palette = this.type.palette;
        const face = palette.face(new FontSpec(null, inside ? 13 : 11, 'medium'));
        return this.type.line(option.title, face, inside ? palette.ink$_$_(option.iconColor, 'white') : palette.ink$_$_(option.textColor, 'secondary'));
    }

    layout(options, direction, size, pills) {
        const buttons = options.map(option => {
            const iconSize = option.icon.length === 0 ? null : this.images.size(option.icon);
            const icon = iconSize == null ? null : new LoomSwipeLayout.Icon(iconSize);
            const title = this.title(option, icon === null);
            return new LoomSwipeLayout.Button(new CGSize(Math.ceil(title.widths[0] ?? 0), Math.ceil(title.ascent + title.descent)), icon);
        });
        const sample = this.type.line('', this.type.palette.face(new FontSpec(null, 11, 'medium')), Ink.clear);
        const metrics = LoomSwipeMetrics.fitting(size.height, buttons, pills, Math.ceil(sample.ascent + sample.descent));
        return new LoomSwipeLayout(metrics, buttons, direction, size, 2);
    }
}

export function install() {
    Object.assign(LoomSwipeOptionFields, {
        fields(e) {
            if (e.style.disabled || e.style.onReveal == null) return null;
            return e.style.reveal.asRecord;
        },

        drags(fields) { return LoomSwipeOptionLists.drags(fields); },

        all(e) {
            const fields = LoomSwipeOptionFields.fields(e);
            if (fields === null || LoomSwipeOptionFields.drags(fields)) return [];
            return [...LoomSwipeOptionFields.list(fields.get('leading')), ...LoomSwipeOptionFields.list(fields.get('trailing'))];
        },
    });

    Object.assign(Painter.prototype, {
        paint$_$under$on$at(swipe, e, canvas, row) {
            const header = swipe.layout.header(swipe.motion);
            if (!(header.surfaceOpacity > 0)) return;
            const fields = LoomSwipeOptionFields.fields(e);
            if (fields === null) return;
            const surface = fields.get('surface');
            const ref = surface == null ? null : ColorRef.init$_(surface);
            const ink = this.palette.ink$_(ref);
            if (ink === null) return;
            const inset = fields.get('surfaceInset')?.asDouble ?? 3, bounds = new CGRect(0, 0, swipe.layout.size.width, swipe.layout.size.height);
            if (!(bounds.width > 2 * inset && bounds.height > 2 * inset)) return;
            const c = canvas.clone();
            c.t = row;
            c.alpha *= header.surfaceOpacity;
            c.fill$_$_$_$gradient$border$borderInk$dash(bounds.insetBy(inset, inset), Radii.init$_(fields.get('surfaceRadius')?.asDouble ?? 14).clamped(bounds.size), ink);
        },

        paint$_$_(swipe, canvas) {
            const layout = swipe.layout, header = layout.header(swipe.motion);
            if (!(header.distance > 0)) return;
            canvas.clipping(header.strip, new Radii(), strip => {
                for (const index of layout.drawingOrder) {
                    const frame = layout.buttonFrame(swipe.motion, index, header.distance);
                    if (!(frame.opacity > 0)) continue;
                    const option = swipe.options[index], inside = layout.buttons[index].icon == null;
                    const middle = { x: frame.slot.width / 2, y: frame.slot.height / 2 }, scale = frame.scale;
                    const c = strip.clone();
                    c.alpha *= frame.opacity;
                    c.t = Affine.translation(-middle.x, -middle.y).then(Affine.scale(scale, scale))
                        .then(Affine.translation(middle.x + header.strip.minX + frame.slot.minX, middle.y)).then(strip.t);
                    const color = this.palette.ink$_$_(option.color, 'accent');
                    c.fill$_$_$_$gradient$border$borderInk$dash(frame.background, Radii.init$_(frame.radius).clamped(frame.background.size), swipe.pressed === index && swipe.aimed ? color.shaded(0.9) : color);
                    if (!inside) {
                        this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(option.icon, c, frame.icon.offsetBy(frame.background.minX, frame.background.minY), new Radii(), 'fit',
                            this.palette.ink$_$_(option.iconColor, 'white'), null);
                    }
                    c.alpha *= frame.titleOpacity;
                    c.text(this.swipes.title(option, inside), frame.title.minX, frame.title.minY, frame.title.width, Align.center);
                }
            });
        },
    });
}
