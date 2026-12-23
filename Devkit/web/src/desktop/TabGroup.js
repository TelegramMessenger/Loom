import { CGPoint, CGRect } from '../core/geometry.js';
import { Value } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { LoomCurve, LoomCurveKind } from '../core/Motion.js';
import { LoomSlideMotion } from '../core/SlideMotion.js';
import { LoomSegmentsTransition } from '../core/SegmentsState.js';
import { LoomFocusTraversal } from '../core/FocusTraversal.js';
import { LoomTabGroupElements } from '../core/TabGroupElements.js';
import { LoomTabGroupLayout, LoomSegmentsTransitionDuration } from '../core/TabGroupLayout.js';
import { LoomTabGroupState } from '../core/TabGroupState.js';
import { TabGroupPoses } from '../core/TabGroupPill.js';
import { Affine } from './Affine.js';
import { Track, blended } from './Animations.js';
import { Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { Painter } from './Painter.js';
import { H, u32 } from './host.js';

const LOOM_CURSOR_CLOSED_HAND = 6;

function transitionCurve(transition) {
    switch (transition.$) {
        case 'immediate': return null;
        case 'spring': return LoomSlideMotion.curve(transition._0);
        case 'easeOut': return new LoomCurve(LoomCurveKind.timing('easeOut'), transition._0, 0);
    }
    return null;
}

export class TabGroup {
    static settleDuration = 0.22;
    static selectionDuration = 0.4;
    static holdHand = held => { if (held) H.loom_cursor_hold(u32(LOOM_CURSOR_CLOSED_HAND)); else H.loom_cursor_release(); };

    constructor(id, stateName) {
        this.id = id;
        this.stateName = stateName;
        this.group = null;
        this.container = null;
        this.items = [];
        this.state = new LoomTabGroupState(false);
        this.poses = new TabGroupPoses();
        this.moves = new Map();
        this.place = new Track(CGRect.zero);
        this.pill = new Track(1.0);
        this.plate = new Track(0.0);
        this.pickup = null;
        this.pickupFrame = CGRect.zero;
        this.pickupPlate = new Track(0.0);
        this.isStill = false;
    }

    static make(document) {
        const id = document.meta.get('tabGroup')?.asString ?? null;
        if (id === null || id === '') return null;
        return new TabGroup(id, document.meta.get('tabGroupState')?.asString ?? 'tabGroup');
    }

    get isEmpty() { return this.items.length === 0; }
    get isHeld() { return this.state.gesture !== null; }
    get isReordering() { return this.state.reorderGesture !== null; }

    sync(screen) {
        const found = LoomTabGroupElements.init$_$in(this.id, screen.runtime.root);
        if (found === null) {
            this.cancel(screen, false);
            this.items = [];
            this.state.removeItems();
            this.group = null;
            this.container = null;
            return;
        }
        if (found.group.style.disabled || screen.isBusy(found.group)) this.cancel(screen, false);
        const settings = this.settings(screen);
        const contents = new LoomTabGroupState.Contents(LoomFocusTraversal.absoluteFrame(found.group).size, found.items.slice(), found.items.map(e => e.style.id));
        const change = this.state.change(settings, contents, this.group !== found.group);
        if (change.cancels) this.cancel(screen, false);
        this.group = found.group;
        this.container = found.container;
        this.items = found.items;
        this.state.apply(settings, contents);
        if (change.rebuilds) {
            this.poses.keep(contents.keys);
            const keys = new Set(contents.keys);
            for (const key of [...this.moves.keys()]) if (!keys.has(key)) this.moves.delete(key);
        }
        if (settings.hidden) return;
        if (this.isStill !== screen.reducesMotion) {
            this.isStill = !this.isStill;
            this.cancel(screen, false);
            this.select(screen, false);
        }
        if (this.pickup !== null && !this.isReordering && this.pickupPlate.value(screen.clock.now) === 0) this.pickup = null;
        const refresh = this.state.refresh(change, false, this.pickup !== null, () => !this.poses.isPlaced(this.centers, screen.painter.scale));
        if (refresh.placesItems) this.placeItems(screen, LoomSegmentsTransition.immediate);
        switch (refresh.selection.$) {
            case 'jumps': this.select(screen, false); break;
            case 'follows': this.moveMarker(screen, refresh.selection.reordering ? this.settling(screen) : LoomSegmentsTransition.immediate); break;
            case 'slides': this.select(screen, true); break;
        }
    }

    settings(screen) { return new LoomTabGroupState.Settings(screen.runtime.value(this.stateName) ?? Value.null); }

    local(p) {
        const frame = this.group === null ? CGRect.zero : LoomFocusTraversal.absoluteFrame(this.group);
        return new CGPoint(p.x - frame.minX, p.y - frame.minY);
    }

    hits(p) {
        const size = this.state.contents.size, radius = Math.min(size.width, size.height) / 2;
        const x = Math.min(Math.max(p.x, radius), size.width - radius), y = Math.min(Math.max(p.y, radius), size.height - radius);
        return Math.hypot(p.x - x, p.y - y) <= radius;
    }

    press(screen, point) {
        const p = this.local(point), layout = this.layout(screen), now = screen.clock.now;
        const group = this.group;
        if (group === null || group.style.disabled || screen.isBusy(group) || !this.hits(p) || this.settings(screen).hidden) return false;
        const index = this.state.item(p, layout, i => this.shownCenter(i, now));
        if (index === null) return false;
        this.finish(screen, LoomSegmentsTransition.immediate);
        this.pickup = null;
        const rest = this.rest(this.items[index]).midX + this.origin.x;
        const center = this.state.allowsReordering ? this.shownCenter(index, now) : layout.itemFrames[index].midX;
        this.state.press(index, p, center, rest + this.poses.get(this.items[index]).offset, now, layout);
        if (this.state.gesture?.heldPosition != null) this.pose(this.items[index], center - rest, null, LoomSegmentsTransition.immediate, now);
        this.select(screen, true);
        return true;
    }

    drag(screen, p) {
        if (!this.isHeld) return false;
        const drag = this.state.drag(this.local(p), screen.clock.now, this.layout(screen));
        switch (drag.$) {
            case 'none': case 'still': break;
            case 'selects':
                if (drag.moved) this.select(screen, false);
                break;
            case 'reorders': {
                const source = this.state.gesture?.sourceIndex ?? null;
                if (source === null) break;
                if (drag.started) {
                    TabGroup.holdHand(true);
                    this.select(screen, false);
                    if (!screen.reducesMotion) {
                        this.pickup = this.items[source];
                        this.pickupPlate = new Track(1);
                    }
                }
                this.placeItems(screen, this.settling(screen));
                this.moveMarker(screen, source === this.state.selectedIndex ? LoomSegmentsTransition.immediate : this.settling(screen));
                break;
            }
        }
        return true;
    }

    release(screen, p) {
        const pressed = this.state.gesture;
        if (pressed === null) return false;
        if (pressed.reordersTabs) return this.drop(screen, p);
        if (pressed.isDragging) this.drag(screen, p);
        const released = this.state.gesture ?? pressed;
        this.finish(screen, this.settling(screen));
        const choice = this.state.choose(released);
        this.select(screen, true, false);
        switch (choice.$) {
            case 'repeated': screen.runtime.handle('tabRepeat', [Value.int(choice._0)]); break;
            case 'selected': screen.runtime.handle('tabSelect', [Value.int(choice._0), Value.bool(pressed.isDragging)]); break;
        }
        this.preview(screen, true);
        return true;
    }

    drop(screen, p) {
        if (!this.layout(screen).keepsReorder(this.local(p))) return this.cancel(screen);
        const shown = new Map();
        this.items.forEach((e, i) => { if (!shown.has(e.style.id)) shown.set(e.style.id, this.shownCenter(i, screen.clock.now)); });
        this.state.drag(this.local(p), screen.clock.now, this.layout(screen));
        const drag = this.state.reorderGesture;
        if (drag === null) return true;
        const id = this.items[drag.sourceIndex].style.id;
        this.state.reorder(drag);
        this.finish(screen, this.settling(screen), false);
        if (drag.sourceIndex !== drag.destination) {
            screen.runtime.handle('tabReorder', [Value.int(drag.sourceIndex), Value.int(drag.destination)]);
            screen.layOut();
            this.sync(screen);
            if (this.pickup !== null) this.pickup = this.items.find(e => e.style.id === id) ?? null;
        }
        this.placeItems(screen, this.settling(screen), shown);
        this.moveMarker(screen, this.settling(screen));
        return true;
    }

    cancel(screen, animated = true) {
        const transition = animated ? this.settling(screen) : LoomSegmentsTransition.immediate;
        const gesture = this.state.gesture;
        if (gesture === null) {
            if (!animated && this.pickup !== null) {
                this.pickup = null;
                this.moveMarker(screen, LoomSegmentsTransition.immediate);
            }
            return false;
        }
        this.finish(screen, transition);
        if (gesture.reordersTabs) this.moveMarker(screen, transition); else this.select(screen, animated);
        return true;
    }

    settling(screen) { return screen.reducesMotion ? LoomSegmentsTransition.immediate : LoomSegmentsTransition.easeOut(TabGroup.settleDuration); }

    finish(screen, transition, placesItems = true) {
        const ended = this.state.endGesture();
        if (ended === null) return;
        if (placesItems && (ended.reordersTabs || ended.heldPosition !== null)) this.placeItems(screen, transition);
        if (!ended.reordersTabs) return;
        TabGroup.holdHand(false);
        this.pickupPlate.aim(0, transitionCurve(transition), screen.clock.now);
        if (LoomSegmentsTransitionDuration(transition) === 0) this.pickup = null;
    }

    preview(screen, animated) {
        const index = this.state.updatePreview();
        if (index !== null) screen.runtime.handle('tabPreview', [Value.int(index), Value.bool(animated)]);
    }

    select(screen, animated, previews = true) {
        const still = screen.reducesMotion;
        animated = animated && !still;
        const transition = animated ? LoomSegmentsTransition.spring(TabGroup.selectionDuration) : LoomSegmentsTransition.immediate;
        this.items.forEach((e, index) => this.pose(e, null, this.state.itemScale(index, false, still), transition, screen.clock.now));
        this.moveMarker(screen, transition);
        if (previews) this.preview(screen, animated);
    }

    shownCenter(index, time) {
        const e = this.items[index];
        return this.rest(e).midX + this.origin.x + (this.moves.get(e)?.value(time).offset ?? 0);
    }

    layout(screen) {
        return new LoomTabGroupLayout(this.state.contents.size, this.items.length, screen.painter.scale, screen.rightToLeft);
    }

    get origin() {
        const group = this.group, container = this.container;
        if (group === null || container === null || container === group) return CGPoint.zero;
        const outer = LoomFocusTraversal.absoluteFrame(group), inner = LoomFocusTraversal.absoluteFrame(container);
        return new CGPoint(inner.minX - outer.minX, inner.minY - outer.minY);
    }

    rest(e) {
        if (this.container === null) return e.frame;
        const outer = LoomFocusTraversal.absoluteFrame(this.container);
        return LoomFocusTraversal.absoluteFrame(e).offsetBy(-outer.minX, -outer.minY);
    }

    get centers() { return this.items.map(e => ({ item: e, center: this.rest(e).midX })); }

    placeItems(screen, transition, shown = new Map()) {
        const layout = this.layout(screen), origin = this.origin.x, dragged = this.state.reorderGesture?.sourceIndex ?? null;
        this.items.forEach((e, index) => {
            const rest = this.rest(e), center = rest.midX + origin, offset = this.state.itemCenter(index, rest.width, layout) - center;
            const from = shown.get(e.style.id);
            this.pose(e, offset, null, index === dragged ? LoomSegmentsTransition.immediate : transition, screen.clock.now, from === undefined ? null : from - center);
            if (index === dragged) this.pickupFrame = LoomTabGroupLayout.lifted(rest.offsetBy(offset, 0), false);
        });
        this.poses.place(this.centers, screen.painter.scale);
    }

    pose(e, offset, scale, transition, time, shown = null) {
        if (!(this.poses.set(e, offset ?? null, scale ?? null) || shown !== null)) return;
        if (shown !== null) this.moves.set(e, new Track(new TabGroupPoses.Pose(shown, this.poses.get(e).scale)));
        let move = this.moves.get(e);
        if (move === undefined) this.moves.set(e, move = new Track(new TabGroupPoses.Pose()));
        move.aim(this.poses.get(e), transitionCurve(transition), time);
    }

    moveMarker(screen, transition) {
        const look = this.state.pill(this.layout(screen), false, false, screen.reducesMotion, this.origin, null,
            i => ({ rest: this.rest(this.items[i]), offset: this.poses.get(this.items[i]).offset }));
        const duration = LoomSegmentsTransitionDuration(transition);
        const fade = duration > 0 ? transitionCurve(LoomSegmentsTransition.easeOut(duration)) : null;
        const now = screen.clock.now;
        this.place.aim(look.frame, transitionCurve(transition), now);
        this.pill.aim(look.pill, fade, now);
        this.plate.aim(look.plate, fade, now);
    }

    pose$of$at(e, time) {
        const move = this.moves.get(e);
        if (move === undefined) return null;
        const pose = move.value(time), runs = move.moves(time);
        if (!runs && pose.equals(new TabGroupPoses.Pose())) this.moves.delete(e);
        return { pose, moves: runs };
    }

    marker(time) {
        const place = this.place;
        const plates = [
            { frame: place.value(time), radius: place.target.height / 2, opacity: this.plate.value(time) },
            { frame: this.pickupFrame, radius: 28, opacity: this.pickup === null ? 0 : this.pickupPlate.value(time) },
        ];
        const moves = [place.moves(time), this.pill.moves(time), this.plate.moves(time), this.pickup !== null && this.pickupPlate.moves(time)].includes(true);
        return { frame: place.value(time), pill: this.pill.value(time), plates, moves };
    }
}

const painterExtension = {
    drawMarker(tabs, c) {
        if (tabs.isEmpty) return;
        const palette = this.palette;
        const marker = tabs.marker(this.time), text = palette.ink$_$_(ColorRef.token('text'), 'text'), card = palette.ink$_$_(ColorRef.token('card'), 'card');
        if (marker.moves) this.again(1.0 / 60);
        const radii = (radius, size) => {
            const r = Radii.init$_(radius).clamped(size);
            r.isSmooth = true;
            return r;
        };
        c.fill$_$_$_$gradient$border$borderInk$dash(marker.frame, radii(marker.plates[0].radius, marker.frame.size), text.opaque((palette.isDark ? 0.12 : 0.08) * marker.pill));
        for (const plate of marker.plates) {
            if (!(plate.opacity > 0)) continue;
            const plateRadii = radii(plate.radius, plate.frame.size);
            const draw = canvas => {
                canvas.shaded(0, 2, 10, new Ink(0, 0, 0, 0.2), () => {
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(plate.frame, plateRadii, card.opaque(0.85));
                    canvas.fill$_$_$_$gradient$border$borderInk$dash(plate.frame, plateRadii, null, null, 0.5, text.opaque(0.1));
                });
                return true;
            };
            const faded = c.moved(0, 0, plate.opacity);
            if (plate.opacity === 1 || !faded.faded(draw)) draw(faded);
        }
    },
};

export function install() {
    Object.assign(TabGroupPoses.Pose.prototype, {
        blended(to, t) { return new TabGroupPoses.Pose(blended(this.offset, to.offset, t), blended(this.scale, to.scale, t)); },
        affine(e, frame) {
            const anchor = e.style.transformAnchor, x = frame.minX + frame.width * anchor.x, y = frame.minY + frame.height * anchor.y;
            return Affine.translation(-x, -y).then(Affine.scale(this.scale, this.scale)).then(Affine.translation(x + this.offset, y));
        },
    });
    Object.assign(CGRect.prototype, {
        blended(to, t) {
            const origin = this.origin.blended(to.origin, t), size = this.size.blended(to.size, t);
            return new CGRect(origin.x, origin.y, size.width, size.height);
        },
    });
    Object.assign(Painter.prototype, painterExtension);
}
