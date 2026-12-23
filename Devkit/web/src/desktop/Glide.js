import { CGPoint } from '../core/geometry.js';
import { Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { DocumentWindowInput } from '../core/DocumentEvents.js';
import { LoomEventPhase } from '../core/PointerEvents.js';
import { LoomPagingState } from '../core/PagingState.js';
import { LoomScrollRoute } from '../core/ScrollRoute.js';
import { LayoutEngine } from '../core/Layout.js';
import { Screen } from './Screen.js';
import { FieldLayout } from './Field.js';
import { TitleWheel } from './TitleWheel.js';
import { ScrollBar } from './ScrollBar.js';
import { ScrollStep, ScrollAxis } from './ScrollRouter.js';
import { H } from './host.js';

class GlideOwnerKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    static scroll = new GlideOwnerKind('scroll');
    static action = new GlideOwnerKind('action');
    static field = new GlideOwnerKind('field');
    static screen = new GlideOwnerKind('screen');
    static titles = new GlideOwnerKind('titles');
}

export class GlideOwner {
    static Kind = GlideOwnerKind;

    constructor() {
        this.kind = null;
        this.element = null;
        this.field = null;
        this.screen = null;
        this.last = null;
        this.time = null;
    }

    clone() { return Object.assign(new GlideOwner(), this); }

    static init$_$_(element, kind) {
        const o = new GlideOwner();
        o.element = element;
        o.kind = kind;
        return o;
    }

    static init$screen(screen) {
        const o = new GlideOwner();
        o.screen = screen;
        o.kind = GlideOwnerKind.screen;
        return o;
    }

    static init$of$in$field(id, elements, field) {
        const o = new GlideOwner();
        if (field != null) {
            o.field = field;
            o.kind = GlideOwnerKind.field;
            return o;
        }
        const e = id == null ? null : elements.get(id) ?? null;
        if (e === null || e.isPager) return null;
        o.element = e;
        o.kind = e.kind === NodeKind.segments ? GlideOwnerKind.titles : GlideOwnerKind.scroll;
        return o;
    }

    static step(offset, limit, delta) {
        const wanted = offset - delta, reached = Math.min(Math.max(0, wanted), Math.max(0, limit));
        return { offset: reached, moves: Math.abs(wanted - reached) <= 1e-6 };
    }
}

export class PageSwipe {
    constructor(pager, width) {
        this.pager = pager;
        this.width = width;
        this.samples = [];
        this.cancel = () => {};
    }

    clone() {
        const s = new PageSwipe(this.pager, this.width);
        s.samples = this.samples.slice();
        s.cancel = this.cancel;
        return s;
    }
}

export function install() {
    Object.defineProperty(Screen, 'endsScrollAtRest', { configurable: true, writable: true, value: true });
    Object.defineProperty(Screen, 'wheelLineHeight', { configurable: true, writable: true, value: 40.0 });

    Object.assign(Screen.prototype, {
        cancelScroll() {
            this.endScrollGesture(LoomEventPhase.cancelled);
            this.releaseEdge();
            this.scrollRouter.reset();
            this.titleWheel = new TitleWheel();
            this.endGlide();
            this.endLiveScroll();
            this.painter.swipes.lift(true);
            for (const id of [...this.pageSwipes.keys()]) this.settlePage(id, true);
            for (const child of this.nested.values()) child.cancelScroll();
        },

        liftScroll() {
            const pending = this.titleWheel.finish();
            for (const child of this.nested.values()) if (child.lift()) return true;
            if (pending != null) {
                this.scroll(pending.point, pending.dx, pending.dy, true, true);
                this.endScrollGesture(LoomEventPhase.ended);
            }
            const pages = [...this.pageSwipes.keys()], still = this.glideOwner != null && this.reducesMotion;
            for (const id of pages) this.settlePage(id);
            this.scrollRouter.reset();
            if (still) this.glideOwner = null;
            return still || pages.length > 0;
        },

        glide(p, dx, dy) {
            if (!(dx !== 0 || dy !== 0)) {
                this.endGlide();
                return false;
            }
            this.announce(DocumentWindowInput.wheel(dx, dy, true, true), p);
            const moves = this.moveGlide(p, dx, dy);
            if (moves) {
                if (this.glideOwner != null) this.glideOwner.last = p;
                if (this.glideOwner != null) this.glideOwner.time = this.clock.now;
            } else {
                this.glideOwner = null;
            }
            return moves;
        },

        endGlide() {
            const owner = this.glideOwner;
            if (owner == null) return;
            this.glideOwner = null;
            if (owner.kind === GlideOwnerKind.screen) owner.screen?.endGlide();
            const last = owner.last, e = owner.element;
            if (!(owner.kind === GlideOwnerKind.action && last != null && e != null && this.fieldIsVisible(e) && !e.style.disabled)) return;
            const action = e.style.onScroll;
            if (action == null) return;
            const local = this.window(e).inverse?.apply$_(last) ?? null;
            if (local === null) return;
            this.performScroll(action, e, local, 0, 0, true, '', 'ended');
        },

        scrollView(found, p, dx, dy, precise) {
            if (precise) {
                this.scrollPoint = p;
                this.cancelScrollEnd();
                if (Screen.endsScrollAtRest) {
                    this.cancelScrollEnd = this.clock.schedule(this.scrollRouter.gestureTimeout, () => this.endOwnScrollRoute(LoomEventPhase.ended));
                }
            }
            const unit = precise ? 1 : Screen.wheelLineHeight;
            return this.deliverScroll(precise ? (this.scrollRoute.isResolved ? LoomEventPhase.changed : LoomEventPhase.began) : 0, found, p, dx / unit, dy / unit, precise);
        },

        endScrollGesture(phase) {
            this.endWindowScroll(phase === LoomEventPhase.cancelled ? DocumentWindowInput.Phase.cancelled : DocumentWindowInput.Phase.ended);
            this.endScrollRoute(phase);
        },

        endScrollRoute(phase) {
            for (const child of this.nested.values()) child.endScrollRoute(phase);
            this.endOwnScrollRoute(phase);
        },

        endOwnScrollRoute(phase) {
            if (!this.scrollRoute.isResolved) return;
            this.cancelScrollEnd();
            this.deliverScroll(phase, null, this.scrollPoint, 0, 0, true);
        },

        deliverScroll(phase, found, p, dx, dy, precise) {
            const outcome = this.scrollRoute.route(phase, 0, () => found);
            if (outcome.$ !== 'delivers') return null;
            const delivery = outcome._0, e = delivery.element;
            if (!this.fieldIsVisible(e) || e.style.disabled) return null;
            const action = e.style.onScroll;
            if (action == null) return null;
            const local = this.window(e).inverse?.apply$_(p) ?? null;
            if (local === null) return null;
            this.performScroll(action, e, local, dx, dy, precise, delivery.phase);
            return e;
        },

        performScroll(action, e, local, dx, dy, precise, phase = '', momentum = '') {
            this.painter.followsPointer = true;
            this.runtime.perform(action, e, LoomScrollRoute.arguments(e, dx, dy, new CGPoint(this.logicalX(local.x, e), local.y), phase, momentum, this.clock.now, precise, Screen.modifiers(this.scrollModifiers)));
        },

        moveGlide(p, dx, dy) {
            const owner = this.glideOwner;
            if (owner == null || this.painter.menu != null) return false;
            this.tooltips.dismiss();
            if (owner.kind === GlideOwnerKind.screen) {
                const child = owner.screen;
                if (child == null || ![...this.nested.values()].some(s => s === child)) return false;
                return child.glide(child.local$_(p), dx, dy);
            }
            if (owner.kind === GlideOwnerKind.field) {
                const field = owner.field;
                if (field == null || field !== this.painter.field) return false;
                const e = field.element;
                if (e == null) return false;
                const limit = new FieldLayout(e, this.type, field, this.painter.texts).overflow, step = GlideOwner.step(Math.min(field.scroll, limit), limit, dy);
                field.scroll = step.offset;
                this.hoverAfterScroll(p);
                return step.moves;
            }
            const e = owner.element;
            if (e == null || !this.fieldIsVisible(e)) return false;
            if (owner.kind === GlideOwnerKind.action) {
                const action = e.style.onScroll;
                if (action == null || e.style.disabled) return false;
                const local = this.window(e).inverse?.apply$_(p) ?? null;
                if (local === null) return false;
                this.performScroll(action, e, local, dx, dy, true, '', owner.last == null ? 'began' : 'changed');
                this.hoverAfterScroll(p);
                return true;
            }
            if (owner.kind === GlideOwnerKind.titles) {
                const offset = this.painter.strip(e).offset;
                this.painter.scrollTitles(e, offset - (e.rightToLeft ? -dx : dx));
                this.hoverAfterScroll(p);
                return this.painter.strip(e).offset !== offset;
            }
            if (!(e.kind === NodeKind.hscroll || ScrollBar.scrolls(e))) return false;
            const vertical = e.kind !== NodeKind.hscroll, wheel = !vertical && !e.style.stripWheel && dy !== 0, delta = vertical || wheel ? dy : dx;
            const limit = vertical ? e.maxScrollOffset : e.contentSize.width - e.frame.width;
            const step = GlideOwner.step(vertical ? e.scrollOffset.y : e.scrollOffset.x, limit, delta);
            this.scrollLive(new ScrollStep('', vertical ? ScrollAxis.vertical : ScrollAxis.horizontal, step.offset, 0), e, true);
            if (vertical && !step.moves) {
                this.endLiveScroll();
                this.bounceEdge(e, p, dy, owner.time);
            }
            this.hoverAfterScroll(p);
            return step.moves;
        },

        swipe$_$to(pager, x) {
            const width = pager.pageWidth;
            if (!(width > 0)) return;
            const selected = pager.selectedPage, id = pager;
            const offset = Math.max(-width, Math.min(width, pager.pagerOffset$showing(x)));
            const swipe = this.pageSwipes.get(id)?.clone() ?? new PageSwipe(pager, width);
            swipe.cancel();
            swipe.samples.push(new LoomPagingState.Sample(this.clock.now, offset - pager.pagerOffset));
            swipe.samples = swipe.samples.filter(s => !(this.clock.now - s.timestamp > LoomPagingState.velocityWindow));
            swipe.cancel = this.clock.schedule(this.scrollRouter.gestureTimeout, () => this.settlePage(id));
            this.pageSwipes.set(id, swipe);
            pager.pagerOffset = offset;
            pager.pagerKeep = LoomPagingState.neighbor(selected, offset) ?? -1;
            pager.scrollOffset = new CGPoint(LayoutEngine.pagerScroll(pager, selected, offset, width), pager.scrollOffset.y);
            this.firePage(pager, selected - offset / width, false);
        },

        settlePage(id, cancelled = false) {
            const swipe = this.pageSwipes.get(id);
            if (swipe === undefined) return;
            this.pageSwipes.delete(id);
            swipe.cancel();
            const pager = swipe.pager;
            if (pager == null || !(pager.parent != null || pager === this.runtime.root)) return;
            const selected = pager.selectedPage, velocity = LoomPagingState.velocity(this.clock.now, swipe.samples);
            const target = Math.max(0, Math.min(pager.pageCount - 1, LoomPagingState.target(selected, pager.pagerOffset, swipe.width, velocity)));
            pager.revealAnimationFrom = pager.scrollOffset.x;
            pager.pagerOffset = 0;
            pager.scrollOffset = new CGPoint(LayoutEngine.pagerRest(pager, selected, swipe.width), pager.scrollOffset.y);
            if (cancelled) {
                pager.pagerKeep = -1;
                H.loom_host_redraw();
            } else if (target !== selected) {
                if (pager.style.binding != null) {
                    this.runtime.writeBinding(pager, Value.int(target));
                } else if (pager.style.onChange != null) {
                    this.runtime.perform(pager.style.onChange, pager, [Value.int(target)], true);
                }
                this.relayout();
            }
            this.firePage(pager, pager.selectedPage, true);
            H.loom_host_redraw();
        },
    });
}
